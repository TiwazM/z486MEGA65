; ****************************************************************************
; z486 for MEGA65
;
; QNICE firmware (the M2M "Shell" plus the core's callbacks)
;
; The Shell does almost everything: SD cards, the settings file, the menu. The
; callbacks below are the ones the Megamiga fork's Shell needs: the M2M
; template's plus HANDLE_CORE_IO (core-io-hook), BROWSE_EXTRA (cfg-strings),
; FAR_CALL (code-banks) and CFG_SIGCHECK / CFG_SIGSET (the settings file
; signature). PREP_START loads the PC's BIOS ROMs and mounts the hard disk
; the menu mounted last (the settings file's "hdd="; else /z486/hdd.img),
; /z486/cdrom.iso and /z486/floppy.img, if they are there; the menu's
; "Floppy A:", "Floppy B:", "Hard disk:" and "CD-ROM:" lines mount others
; (PREP_LOAD_IMAGE, DISK_PREP).
;
; Based on the MiSTer2MEGA65 template (sy2002 and MJoergen) and pc10-iii's
; firmware (Johan Smolinski); licensed under GPL v3
; ****************************************************************************

#define RELEASE

; ----------------------------------------------------------------------------
; Firmware: M2M system
; ----------------------------------------------------------------------------

#include "../../M2M/rom/main.asm"
#include "../../M2M/rom/shell.asm"

; ----------------------------------------------------------------------------
; Firmware: Main Code
; ----------------------------------------------------------------------------

START_FIRMWARE  RBRA    START_SHELL, 1

; ----------------------------------------------------------------------------
; Core specific constants
; ----------------------------------------------------------------------------

#include "osm_const.asm"

; ----------------------------------------------------------------------------
; Core specific callback functions: Submenus
;
; SUBMENU_SUMMARY: R8 = 0 = the standard semantics (the selected item of the
; submenu's first group replaces the %s).
; ----------------------------------------------------------------------------

SUBMENU_SUMMARY XOR     R8, R8
                RET

; ----------------------------------------------------------------------------
; Core specific callback functions: File browsing and image mounting
; ----------------------------------------------------------------------------

; FILTER_FILES: R8 = 0 = show every file
FILTER_FILES    XOR     R8, R8
                RET

; PREP_LOAD_IMAGE: R8 = file handle, R9 = context, R10 = the menu line's group.
; The manual loads are the "Floppy A:", "Floppy B:", "Hard disk:" and
; "CD-ROM:" lines: DISK_PREP mounts the image and the Shell streams nothing
; into the device.
; The browser's "<No Disk>" (BROWSE_EXTRA, SF_VIRTUAL /= 0: an empty handle)
; ejects the line's drive instead (DISK_EJECT); the line then shows
; "<No Disk>". Its "<SD card info>" (SF_VIRTUAL = 2) shows the cards' state
; (sd_diag.asm) and changes nothing.
; Output: R8: 0 = OK, else an error code; R9: image type (0) or the error text
PREP_LOAD_IMAGE XOR     R9, R9                  ; R9: the unit
                CMP     PC_OPTM_G_FDD_B, R10
                RBRA    _PLI_HDD, !Z
                MOVE    1, R9
_PLI_HDD        CMP     PC_OPTM_G_HDD, R10
                RBRA    _PLI_CD, !Z
                MOVE    2, R9
_PLI_CD         CMP     PC_OPTM_G_CD, R10
                RBRA    _PLI_GO, !Z
                MOVE    3, R9
_PLI_GO         MOVE    R10, @--SP
                MOVE    SF_VIRTUAL, R10
                CMP     0, @R10
                RBRA    _PLI_EJECT, !Z
                MOVE    @SP++, R10
                MOVE    R9, @--SP               ; the unit
                RSUB    DISK_PREP, 1
                CMP     0, R8                   ; mounted
                RBRA    _PLI_RET, !Z
                CMP     2, @SP                  ; the hard disk: the settings
                RBRA    _PLI_RET, !Z            ; file remembers it
                RSUB    HDD_REM_FILE, 1
_PLI_RET        ADD     1, SP
                RET
_PLI_EJECT      MOVE    @SP++, R10
                MOVE    SF_VIRTUAL, R8          ; "<SD card info>" (id 1, on
                CMP     2, @R8                  ; the list of the cards): the
                RBRA    _PLI_NOINFO, !Z         ; cards' state as the error
                RSUB    SDD_RESTORE, 1          ; text; the drive and its line
                XOR     R8, R8                  ; stay as they were
                RSUB    SD_DIAG, 1              ; (sd_diag.asm)
                MOVE    R8, R9                  ; no error: information
                MOVE    M2M$LOAD_INFO, R8       ; (shell.asm shows no code)
                RET
_PLI_NOINFO     CMP     2, R9                   ; the hard disk: remembered
                RBRA    _PLI_EJ, !Z             ; as none
                RSUB    HDD_REM_NONE, 1
_PLI_EJ         RSUB    DISK_EJECT, 1
                RET

; The hard disk the menu mounted last is the one PREP_START mounts: the
; settings file's text keeps it as "hdd=<path>" (cfgstr.asm), "hdd=none"
; after "<No Disk>"; without the key /z486/hdd.img. The path is the file
; browser's directory (FB_PATH, M2M-UPSTREAM fb-path) and the file's name
; (LI_FNAME); one the browser could not track is not remembered. The menu's
; close (ROSM_SAVE) writes the file.
;
; HDD_REM_FILE: remember the image LOAD_IMAGE has just mounted. Registers
; preserved.
HDD_REM_FILE    SYSCALL(enter, 1)
                MOVE    FB_PATH_OK, R0
                CMP     0, @R0
                RBRA    _HRF_RET, Z
                MOVE    FB_PATH, R8             ; R8: the directory
                SYSCALL(strlen, 1)
                MOVE    R9, R2                  ; R2: its length
                MOVE    LI_FNAME, R0
                MOVE    @R0, R8                 ; R8: the name
                SYSCALL(strlen, 1)
                ADD     R2, R9
                ADD     2, R9                   ; '/' and the zero
                CMP     R9, HDD_PATH_MAX        ; too long: not remembered
                RBRA    _HRF_RET, N
                MOVE    FB_PATH, R8
                MOVE    HDD_PATH, R9
                SYSCALL(strcpy, 1)
                ADD     R2, R9                  ; R9: the path's end
                CMP     0, R2
                RBRA    _HRF_SL, Z
                MOVE    R9, R1
                SUB     1, R1
                CMP     0x002F, @R1             ; a root ends with '/'
                RBRA    _HRF_NM, Z
_HRF_SL         MOVE    0x002F, @R9++
_HRF_NM         MOVE    LI_FNAME, R0
                MOVE    @R0, R8
                SYSCALL(strcpy, 1)
                MOVE    HDD_KEY, R8
                MOVE    HDD_PATH, R9
                RSUB    CFGS_SET, 1
_HRF_RET        SYSCALL(leave, 1)
                RET

; HDD_REM_NONE: remember that the hard disk was ejected. Registers preserved.
HDD_REM_NONE    SYSCALL(enter, 1)
                MOVE    HDD_KEY, R8
                MOVE    HDD_NONE, R9
                RSUB    CFGS_SET, 1
                SYSCALL(leave, 1)
                RET

HDD_KEY         .ASCII_W "hdd"
HDD_NONE        .ASCII_W "none"

; DISK_EJECT: unit R9 (0 A:, 1 B:, 2 the hard disk, 3 the CD-ROM) has no
; image any more: MODE 0, which pc_mgmt.vhd sees as an eject (a floppy's
; change line; the hard disk is gone for the PC at once; the CD-ROM drive has
; no disc). Output: R8 = R9 = 0; R10..R12 kept.
DISK_EJECT      INCRB
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    PC_DEV_DISK, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0, @R0
                MOVE    R9, R0
                AND     0xFFFD, SR              ; (SHL shifts X in)
                SHL     5, R0
                ADD     M2M$RAMROM_DATA, R0
                MOVE    0, @R0                  ; MODE: no image
                DECRB
                XOR     R8, R8
                XOR     R9, R9
                RET

; ----------------------------------------------------------------------------
; The disks (disk_sd.vhd): floppy drives A: and B:, the hard disk and the
; CD-ROM's disc. An image file is read and written in place through the SD
; host controller's engine port; its extent map tells the hardware where the
; sectors are (Megamac's DISK_PREP).
;
; DISK_PREP: mount the image file R8 (an open handle) as unit R9 (0 = A:,
; 1 = B:, 2 = the hard disk, 3 = the CD-ROM; its registers at 0x20 * R9, its
; extent map at map word 2048 * R9: window 1 + R9 / 2, offset 2048 *
; (R9 & 1)):
;   1. a floppy's size must be a standard one (FDD_SIZES): its geometry; a
;      hard disk's any whole number of 512-byte sectors, a CD-ROM's (an ISO
;      image) of 2048-byte sectors;
;   2. the unit goes away (MODE 0) while it changes;
;   3. the file's extent map (FAT32$FILE_MAP: up to 511 extents, so
;      fragmented files are fine);
;   4. sectors, the cluster base (DEV_CLUSTER - (2 << shift)), shift and a
;      floppy's geometry, then MODE (mounted, the card's slot; a CD-ROM write
;      protected) last: pc_mgmt.vhd then inserts the floppy, or has the hard
;      disk for the PC's next start; pc_cdrom.vhd has a new disc;
;   5. the handle to its end: the Shell's manual load streams nothing.
; Output: R8 = 0 (OK) or an error code with R9 = the message; R10..R12 kept.
; ----------------------------------------------------------------------------

DISK_E_SIZE     .EQU    0x00F1
DISK_E_FRAG     .EQU    0x00F2

DISK_PREP       INCRB
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                MOVE    R9, @--SP               ; @SP: the unit
                MOVE    R8, R0                  ; R0: the handle
                MOVE    R9, R7                  ; R7: the unit's registers
                AND     0xFFFD, SR
                SHL     5, R7
                ADD     M2M$RAMROM_DATA, R7

                ; 1. the size
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_HI, R1
                MOVE    @R1, R2                 ; R2: size hi
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    @R1, R3                 ; R3: size lo
                MOVE    0x01FF, R4              ; R4: the sector size - 1
                CMP     3, @SP
                RBRA    _DP_HDD, !Z
                RBRA    _DP_CD, 1               ; the CD-ROM: cdimage.asm
_DP_HDD         CMP     2, @SP
                RBRA    _DP_FDD, !Z
_DP_WHOLE       MOVE    R3, R1                  ; the hard disk, the CD-ROM: whole
                AND     R4, R1                  ; sectors, at least one
                RBRA    _DP_BADHD, !Z
                MOVE    R3, R5                  ; R6:R5 = size >> 9
                AND     0xFFFB, SR
                SHR     9, R5
                MOVE    R2, R6
                AND     0xFFFD, SR
                SHL     7, R6
                OR      R6, R5
                MOVE    R2, R6
                AND     0xFFFB, SR
                SHR     9, R6
                MOVE    R5, R1
                OR      R6, R1
                RBRA    _DP_BADHD, Z
                RBRA    _DP_FOUND, 1
_DP_FDD         MOVE    FDD_SIZES, R4
_DP_SIZE        MOVE    @R4, R5                 ; R5: sectors (0: the end)
                RBRA    _DP_BADSZ, Z
                MOVE    R4, R6
                ADD     1, R6
                CMP     @R6++, R2
                RBRA    _DP_NEXT, !Z
                CMP     @R6++, R3
                RBRA    _DP_FOUND, Z            ; R6: cylinders, sectors/track
_DP_NEXT        ADD     5, R4
                RBRA    _DP_SIZE, 1

                ; 2. the unit away while it changes
_DP_FOUND       MOVE    M2M$RAMROM_DEV, R1
                MOVE    PC_DEV_DISK, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1
                MOVE    0, @R7                  ; MODE: no image

                ; 3. the extent map: window 1 + unit / 2, offset 2048 * (unit & 1)
                MOVE    @SP, R1
                AND     0xFFFB, SR
                SHR     1, R1
                ADD     1, R1
                MOVE    M2M$RAMROM_4KWIN, R4
                MOVE    R1, @R4
                MOVE    @SP, R9
                AND     1, R9
                AND     0xFFFD, SR
                SHL     11, R9
                ADD     M2M$RAMROM_DATA, R9
                MOVE    R0, R8
                MOVE    2048, R10
                RSUB    FAT32$FILE_MAP, 1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1
                CMP     0, R9
                RBRA    _DP_MAPOK, Z
                CMP     FAT32$ERR_MAPSIZE, R9
                RBRA    _DP_FRAG, Z
                MOVE    R9, R8                  ; another FAT32 error: its code
                MOVE    ERR_DISK_FAT, R9
                RBRA    _DP_RET, 1

                ; the CD-ROM: away, then CD_PREP writes the track table and the
                ; extent map of an ISO, a raw .bin or a .cue's files; R6:R5 =
                ; the virtual image's sectors
_DP_CD          MOVE    M2M$RAMROM_DEV, R1
                MOVE    PC_DEV_DISK, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1
                MOVE    0, @R7                  ; MODE: no image
                MOVE    R0, R8
                RSUB    CD_PREP_X, 1
                MOVE    R9, R5
                MOVE    R10, R6
                MOVE    CD_ERRS, R1             ; its error: the message
_DP_CDE         CMP     0, R8
                RBRA    _DP_MAPOK, Z
                CMP     0, @R1
                RBRA    _DP_CDEX, Z             ; (the table's end: unknown)
                CMP     @R1++, R8
                RBRA    _DP_CDEM, Z
                ADD     1, R1
                RBRA    _DP_CDE, 1
_DP_CDEM        MOVE    @R1, R9
                RBRA    _DP_RET, 1
_DP_CDEX        MOVE    ERR_DISK_FAT, R9
                RBRA    _DP_RET, 1

                ; 4. shift = log2(sectors per cluster), base, sectors, geometry,
                ; mode
_DP_MAPOK       MOVE    @R0, R4                 ; R4: the device (FDH_DEVICE = 0)
                MOVE    R4, R1
                ADD     FAT32$DEV_SECT_PER_CLUS, R1
                MOVE    @R1, R1                 ; R1: sectors per cluster
                XOR     R3, R3                  ; R3: the shift
_DP_SHL         CMP     R1, 1
                RBRA    _DP_SHD, !N             ; R1 <= 1: done
                AND     0xFFFB, SR
                SHR     1, R1
                ADD     1, R3
                RBRA    _DP_SHL, 1
_DP_SHD         MOVE    2, R2
                AND     0xFFFD, SR
                SHL     R3, R2                  ; R2: 2 << shift
                MOVE    R4, R1
                ADD     FAT32$DEV_CLUSTER_LO, R1
                MOVE    @R1++, R10              ; R11:R10 = DEV_CLUSTER
                MOVE    @R1, R11
                SUB     R2, R10
                SUBC    0, R11
                MOVE    R4, R8                  ; the card the file is on
                RSUB    SDC$SLOT, 1             ; R8: its slot
                AND     0xFFFD, SR
                SHL     1, R8
                OR      1, R8                   ; R8: MODE = mounted, the slot
                MOVE    M2M$RAMROM_DEV, R1
                MOVE    PC_DEV_DISK, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1
                MOVE    R7, R1
                ADD     1, R1
                MOVE    R5, @R1++               ; 1 SECTS lo
                MOVE    @SP, R4
                AND     2, R4                   ; units 2 and 3: no floppy
                RBRA    _DP_FSECT, Z
                MOVE    R6, @R1++               ; 2 SECTS hi (the hard disk, the CD-ROM)
                RBRA    _DP_BASE, 1
_DP_FSECT       MOVE    0, @R1++                ; 2 SECTS hi (a floppy)
_DP_BASE        MOVE    R10, @R1++              ; 3 BASE lo
                MOVE    R11, @R1++              ; 4 BASE hi
                MOVE    R3, @R1++               ; 5 SHIFT
                MOVE    @SP, R4
                AND     2, R4
                RBRA    _DP_MODE, !Z            ; (the hard disk, the CD-ROM: no geometry)
                MOVE    @R6++, @R1++            ; 6 cylinders
                MOVE    @R6, @R1++              ; 7 sectors per track
                MOVE    2, @R1                  ; 8 heads
_DP_MODE        CMP     3, @SP
                RBRA    _DP_MODE2, !Z
                OR      4, R8                   ; the CD-ROM: write protected
_DP_MODE2       MOVE    R8, @R7                 ; MODE last

                ; 5. the handle to its end
                MOVE    R0, R8
                MOVE    R0, R9
                ADD     FAT32$FDH_SIZE_LO, R9
                MOVE    @R9, R9
                MOVE    R0, R10
                ADD     FAT32$FDH_SIZE_HI, R10
                MOVE    @R10, R10
                RSUB    FAT32$FILE_SEEK, 1
                CMP     0, R9
                RBRA    _DP_OK, Z
                MOVE    R9, R8
                MOVE    ERR_DISK_FAT, R9
                RBRA    _DP_RET, 1

_DP_OK          XOR     R8, R8
                XOR     R9, R9
                RBRA    _DP_RET, 1
_DP_BADHD       MOVE    DISK_E_SIZE, R8
                MOVE    ERR_HDD_SIZE, R9
                RBRA    _DP_RET, 1
_DP_BADSZ       MOVE    DISK_E_SIZE, R8
                MOVE    ERR_FDD_SIZE, R9
                RBRA    _DP_RET, 1
_DP_FRAG        MOVE    DISK_E_FRAG, R8
                MOVE    ERR_DISK_FRAG, R9
_DP_RET         ADD     1, SP                   ; (the unit)
                MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                DECRB
                RET

; The floppy sizes: sectors, size in bytes (hi, lo), cylinders, sectors per
; track (all with two heads); sectors 0 ends the table
FDD_SIZES       .DW     720,  0x0005, 0xA000, 40, 9      ; 360 KB
                .DW     1440, 0x000B, 0x4000, 80, 9      ; 720 KB
                .DW     2400, 0x0012, 0xC000, 80, 15     ; 1.2 MB
                .DW     2880, 0x0016, 0x8000, 80, 18     ; 1.44 MB
                .DW     5760, 0x002D, 0x0000, 80, 36     ; 2.88 MB
                .DW     0

ERR_FDD_SIZE    .ASCII_P "Not a floppy image: it\n"
                .ASCII_W "must be 360K, 720K,\n1.2M, 1.44M or 2.88M.\n"
ERR_HDD_SIZE    .ASCII_P "Not a disk image: its\n"
                .ASCII_W "size must be whole\n512-byte sectors.\n"
ERR_CD_SIZE     .ASCII_P "Not a CD image: an ISO\n"
                .ASCII_P "must be whole 2048-byte\n"
                .ASCII_W "sectors, a BIN 2352.\n"
ERR_DISK_FRAG   .ASCII_W "The image file has too\nmany fragments.\n"
ERR_DISK_FAT    .ASCII_W "Cannot read the image\nfile (FAT32 error).\n"
ERR_CUE         .ASCII_P "Cannot read the cue\n"
                .ASCII_W "sheet (TRACK, INDEX).\n"
ERR_CUE_FILE    .ASCII_P "A FILE of the cue sheet\n"
                .ASCII_W "is not in its folder.\n"
ERR_CUE_LONG    .ASCII_W "The cue sheet is too\nlong (16K at most).\n"
ERR_CUE_WAVE    .ASCII_P "A WAVE file must be\n"
                .ASCII_W "PCM, 16-bit stereo,\n44.1 kHz.\n"
ERR_CUE_TYPE    .ASCII_P "MP3 and other compressed\n"
                .ASCII_W "audio: convert it to\nBIN or WAVE.\n"
; CD_PREP's errors (cdimage.asm, CDI_E_*) and their messages
CD_ERRS         .DW     0x00F1, ERR_CD_SIZE
                .DW     0x00F2, ERR_DISK_FRAG
                .DW     0x00F3, ERR_CUE
                .DW     0x00F4, ERR_CUE_FILE
                .DW     0x00F5, ERR_DISK_FAT
                .DW     0x00F6, ERR_CUE_LONG
                .DW     0x00F7, ERR_CUE_WAVE
                .DW     0x00F8, ERR_CUE_TYPE
                .DW     0
FDD_AUTO        .ASCII_W "/z486/floppy.img"
HDD_AUTO        .ASCII_W "/z486/hdd.img"
CD_AUTO         .ASCII_W "cdrom.cue"
CD_AUTO_DIR     .ASCII_W "/z486"
CD_AUTO_ROOT    .ASCII_W "/"
CD_AUTO_ISO     .ASCII_W "/z486/cdrom.iso"

; DISK_AUTO: mount the file R10 (a path) from the device R8 as unit R9, if it
; is there; its menu line then shows its name. Output: C = 1: mounted.
; Registers preserved.
DISK_AUTO       SYSCALL(enter, 1)
                MOVE    R9, R0                  ; R0: the unit
                MOVE    R10, R1                 ; R1: the path
                MOVE    PC_ROM_FILE, R9
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _DA_NO, !Z              ; not there
                MOVE    PC_ROM_FILE, R8
                MOVE    R0, R9
                RSUB    DISK_PREP, 1
                CMP     0, R8
                RBRA    _DA_NO, !Z              ; not an image
                MOVE    R1, R8
                MOVE    R0, R9
                RSUB    DISK_AUTO_NAME, 1
                SYSCALL(leave, 1)
                OR      0x0004, SR              ; C = 1
                RET
_DA_NO          SYSCALL(leave, 1)
                AND     0xFFFB, SR              ; C = 0
                RET

; DISK_AUTO_NAME: the menu line of manual load R9 (0 A:, 1 B:, 2 the hard
; disk, 3 the CD-ROM) shows the auto-mounted image R8 (a path) like a manual load
; (Megamac's DISK_AUTO_NAME): its device's CSR (PC_DEV_DISK + R9) says
; "loaded", and DAN_FLUSH puts the name into the line once the menu has its
; heap. At PREP_START it has none yet (HELP_MENU makes it when the menu first
; opens): before, the name was skipped, the menu drew the line unloaded (the
; line's text in its buffer), then the Shell's poll of the CSR marked it loaded
; and put that text in for the name: "Hard disk:  Hard dis...". Registers
; preserved.
DISK_AUTO_NAME  SYSCALL(enter, 1)
                MOVE    PC_DEV_DISK, R4         ; its device's CSR: loaded
                ADD     R9, R4
                MOVE    M2M$RAMROM_DEV, R5
                MOVE    R4, @R5
                MOVE    M2M$RAMROM_4KWIN, R5
                MOVE    CRTROM_CSR_4KWIN, @R5
                MOVE    CRTROM_CSR_STATUS, R5
                MOVE    CRTROM_CSR_ST_OK, @R5
                MOVE    DAN_PEND, R4            ; the name, for DAN_FLUSH
                ADD     R9, R4
                MOVE    R8, @R4
                SYSCALL(leave, 1)
                RET

; DAN_FLUSH (from HANDLE_CORE_IO): once the Shell has the menu heap, the
; names that DISK_AUTO_NAME keeps for the auto-mounted images go into their
; lines' OPTM_HEAP buffers ((vdrives + submenus + unit) * @SCR$OSM_O_DX): the
; file name after the last '/', at most the width - 2 characters, one more for
; the ellipsis, the "%s is replaced" flag in the buffer's last word = 0, as
; shell.asm's _HM_SDMOUNTED3..5 do it. In the menu's key loop HANDLE_IO comes
; before the Shell's poll of the CSRs (CRTROM_MLST_GET), which then sees the
; line loaded and draws it with the name. With the menu closed a name goes in
; only if the Shell has its line loaded already (CRTROM_MAN_LDF); the others
; wait for the menu's key loop. Registers preserved.
DAN_FLUSH       SYSCALL(enter, 1)
                XOR     R1, R1                  ; R1: the unit
_DANF_UNIT      MOVE    OPTM_HEAP, R4
                MOVE    @R4, R4                 ; R4: the heap (0: no menu yet)
                RBRA    _DAN_RET, Z
                MOVE    DAN_PEND, R2
                ADD     R1, R2
                MOVE    @R2, R0                 ; R0: the unit's path (0: none)
                RBRA    _DANF_NEXT, Z
                MOVE    M2M$CSR, R5             ; the menu shown: now (the poll
                MOVE    @R5, R5                 ; of the CSRs comes next)
                AND     M2M$CSR_OSM, R5
                RBRA    _DANF_NOW, !Z
                MOVE    CRTROM_MAN_LDF, R5      ; closed: now only if the Shell
                ADD     R1, R5                  ; has the line loaded already;
                CMP     1, @R5                  ; else the menu's first draw
                RBRA    _DANF_NEXT, !Z          ; would write the line's "No
                                                ; Disk" text over the name
                                                ; (the same heap buffer), and
                                                ; the poll that then sees the
                                                ; CSR loaded takes that text
                                                ; for the name: "CD-ROM:  CD-
                                                ; ROM:  No..." (a remote mount
                                                ; into an empty drive while the
                                                ; menu is closed): pending until
                                                ; the menu's key loop
_DANF_NOW       MOVE    0, @R2
                MOVE    R0, R5                  ; R5: the name = after the last '/'
                MOVE    R0, R6
_DAN_BN         CMP     0, @R6
                RBRA    _DAN_BN1, Z
                CMP     0x002F, @R6             ; '/'
                RBRA    _DAN_BN2, !Z
                MOVE    R6, R5
                ADD     1, R5
_DAN_BN2        ADD     1, R6
                RBRA    _DAN_BN, 1
_DAN_BN1        MOVE    VDRIVES_NUM, R8
                MOVE    @R8, R8
                MOVE    OPTM_SCOUNT, R9
                ADD     @R9, R8
                ADD     R1, R8                  ; vdrives + submenus + the load
                MOVE    SCR$OSM_O_DX, R9
                MOVE    @R9, R9                 ; R9: the line's width
                SYSCALL(mulu, 1)                ; R10: the buffer's offset
                ADD     R10, R4                 ; R4: the line's buffer
                MOVE    R9, R6
                SUB     2, R6                   ; R6: the longest name
                MOVE    R5, R8
                SYSCALL(strlen, 1)              ; R9: the name's length
                CMP     R9, R6                  ; longer than the frame?
                RBRA    _DAN_LONG, N            ; yes
                MOVE    R5, R8
                MOVE    R4, R9
                SYSCALL(strcpy, 1)
                RBRA    _DAN_FLAG, 1
_DAN_LONG       MOVE    R5, R8                  ; the longest + 1: the ellipsis
                MOVE    R4, R9
                MOVE    R6, R10
                ADD     1, R10
                SYSCALL(memcpy, 1)
                ADD     R10, R9
                MOVE    0, @R9
_DAN_FLAG       MOVE    SCR$OSM_O_DX, R8        ; "%s is replaced" = 0
                MOVE    @R8, R8
                SUB     1, R8
                ADD     R4, R8
                MOVE    0, @R8
_DANF_NEXT      ADD     1, R1
                CMP     4, R1
                RBRA    _DANF_UNIT, !Z
_DAN_RET        SYSCALL(leave, 1)
                RET

; BROWSE_EXTRA (M2M-UPSTREAM cfg-strings): the browser's entries that are no
; files. Input: R8 = the entry's index, R9 = the context, R10 = its data, R11
; = 0xFFFF in a directory, else the slot (the list of the cards). Output: R8 =
; its name (0: no more), R9 = its id; R10..R12 preserved.
; The disk lines (manual loads) start every directory with "<No Disk>", right
; after "<..>": it ejects the line's drive (PREP_LOAD_IMAGE, DISK_EJECT). On
; the list of the cards, every card has "<SD card info>" (id 1, sd_diag.asm).
BROWSE_EXTRA    CMP     0, R8                   ; one entry
                RBRA    _BX_NONE, !Z
                CMP     CTX_LOAD_ROM, R9
                RBRA    _BX_NONE, !Z
                CMP     0xFFFF, R11             ; in a directory
                RBRA    _BX_INFO, !Z
                MOVE    BX_NO_DISK, R8
                XOR     R9, R9
                RET
_BX_INFO        RSUB    SDD_SNAP, 1             ; on the list of the cards:
                MOVE    BX_SD_INFO, R8          ; "<SD card info>"; keep the
                MOVE    1, R9                   ; line (sd_diag.asm)
                RET
_BX_NONE        XOR     R8, R8
                RET

BX_NO_DISK      .ASCII_W "<No Disk>"

; ----------------------------------------------------------------------------
; Core specific callback functions: Core startup
;
; PREP_START is called after the Shell's reset management, before it connects
; keyboard and joysticks. It loads the PC's BIOS ROMs. z486's boot loader
; copies the ROM window 0xC0000..0xFFFFF (256 KB) from its DDR3 window into
; the SDRAM the moment the PC leaves reset (on MiSTer, Main_MiSTer stages the
; ROMs there). Here that window is HyperRAM 0x3C0000 (globals.vhd,
; mega65.vhd), and the PC stays in reset until PC_DEV_CTL says the ROMs are
; in:
;
;   /z486/boot1.rom  the VGA BIOS     at 0xC0000 (/z486/w32i.rom with the
;                    menu's "ET4000/W32i", on by default, when the file is
;                    there: the W32i's BIOS, ET4KW32I.VBI)
;   /z486/boot0.rom  the system BIOS  at 0xF0000 (0xE0000 above 64 KB)
;
; from the SD card of the settings file. The window is cleared first: the PC
; copies all of it, and the BIOS scans the rest for option ROMs. Once the PC
; runs, MT32_LOAD loads the Roland MT-32's ROMs (while the PC boots: the
; loader in z486_mega65.sv is held in reset with the PC).
;
; Output: R8: 0 = OK, else pointer to the error message (fatal)
;         R9: 0 = OK, else error code
; ----------------------------------------------------------------------------

PC_ROM_WIN      .EQU    0x01E0                  ; HyperRAM 0x3C0000 = 0xC0000
PC_ROM_WINS     .EQU    0x0020                  ; 32 4K word windows: 256 KB
PC_BIOS_WIN     .EQU    0x01F8                  ; 0xF0000
PC_BIOS128_WIN  .EQU    0x01F0                  ; 0xE0000

PREP_START      INCRB
                MOVE    R10, R0                 ; R10..R12 preserved
                MOVE    R11, R1
                MOVE    R12, R2
                MOVE    SDD_SV_UNIT, R3         ; no disk line kept yet (RAM
                MOVE    0xFFFF, @R3             ; outlives a reset; sd_diag.asm)

                ; clear the window
                MOVE    PC_ROM_WIN, R3          ; R3: 4K window
                MOVE    PC_ROM_WINS, R4         ; R4: windows left
_PCS_CLR1       MOVE    M2M$RAMROM_DEV, R5
                MOVE    M2M$HYPERRAM, @R5
                MOVE    M2M$RAMROM_4KWIN, R5
                MOVE    R3, @R5
                MOVE    M2M$RAMROM_DATA, R5
                MOVE    0x1000, R6
_PCS_CLR2       MOVE    0, @R5++
                SUB     1, R6
                RBRA    _PCS_CLR2, !Z
                ADD     1, R3
                SUB     1, R4
                RBRA    _PCS_CLR1, !Z

                ; the SD card
                RSUB    WAIT_FOR_SD, 1          ; stability workaround
                RSUB    SDC$HOMEDEV, 1          ; R8: device handle
                CMP     0, R9                   ; R9: error code
                RBRA    _PCS_VGA, Z
                MOVE    ERR_PC_NOSD, R8
                RBRA    _PCS_RET, 1

                ; the VGA BIOS from 0xC0000 (at most 128 KB), the system BIOS
                ; up to 0xFFFFF
_PCS_VGA        MOVE    R8, R7                  ; R7: device handle
                ; the menu's "ET4000/W32i" (item PC_OSM_W32, loaded from the
                ; settings by now; on by default): bit (item mod 16) of
                ; M2M$CFM_DATA's window (item / 16)
                MOVE    PC_OSM_W32, R3          ; R3: the bit
                MOVE    R3, R4
                AND     0xFFFD, SR              ; (SHR shifts X in)
                SHR     4, R4                   ; R4: the window
                AND     0x000F, R3
                MOVE    M2M$CFM_ADDR, R5
                MOVE    R4, @R5
                MOVE    M2M$CFM_DATA, R5
                MOVE    @R5, R4
_PCS_W32B       CMP     0, R3
                RBRA    _PCS_W32T, Z
                SHR     1, R4
                SUB     1, R3
                RBRA    _PCS_W32B, 1
                ; R5: what _PCS_GO writes to PC_DEV_CTL: bit 0 the ROMs are in,
                ; bit 1 the VGA BIOS is the W32i's (mega65.vhd: the VGA is a
                ; W32i only then, whatever the menu says later)
_PCS_W32T       MOVE    1, R5
                AND     1, R4
                RBRA    _PCS_AX, Z
                MOVE    R7, R8                  ; the W32i's BIOS (ET4KW32I.VBI,
                MOVE    ERR_PC_BOOT1, R9        ; not ours to ship): without the
                MOVE    PC_W32ROM, R10          ; file the ET4000AX (until
                MOVE    PC_ROM_WIN, R11         ; 2026-12-12 a fatal error)
                MOVE    PC_ROM_WIN, R12
                RSUB    PC_ROM_LOAD, 1
                RBRA    _PCS_AX, C
                MOVE    3, R5
                MOVE    PC_ROM_FILE, R8         ; VESA 116h/117h
                RSUB    W32_PATCH, 1            ; (bios_patch.asm)
                RBRA    _PCS_SYS, 1
_PCS_AX         MOVE    R7, R8                  ; the ET4000AX's BIOS
                MOVE    ERR_PC_BOOT1, R9
                MOVE    PC_BOOT1, R10
                MOVE    PC_ROM_WIN, R11
                MOVE    PC_ROM_WIN, R12
                RSUB    PC_ROM_LOAD, 1
                RBRA    _PCS_RET, C
_PCS_SYS        MOVE    R7, R8
                MOVE    ERR_PC_BOOT0, R9
                MOVE    PC_BOOT0, R10
                MOVE    PC_BIOS_WIN, R11
                MOVE    PC_BIOS128_WIN, R12
                RSUB    PC_ROM_LOAD, 1
                RBRA    _PCS_RET, C
                MOVE    PC_ROM_FILE, R8         ; z486_MiSTer's: the mouse
                RSUB    BIOS_PATCH, 1           ; handler's sync check

                ; the hard disk /z486/hdd.img, the CD-ROM /z486/cdrom.iso and
                ; floppy drive A: /z486/floppy.img, if they are there (then
                ; 150 ms for a floppy, so that pc_mgmt.vhd has inserted it,
                ; 100 ms after the eject, before the BIOS looks for drives)
                MOVE    DAN_PEND, R8            ; no names kept (RAM outlives
                MOVE    0, @R8++                ; a QNICE reset)
                MOVE    0, @R8++
                MOVE    0, @R8++
                MOVE    0, @R8
                MOVE    HDD_KEY, R8             ; the hard disk the menu
                MOVE    HDD_PATH, R9            ; mounted last (HDD_REM_FILE),
                MOVE    HDD_PATH_MAX, R10       ; else /z486/hdd.img
                RSUB    CFGS_GET, 1
                RBRA    _PCS_HDDEF, !C          ; none remembered
                CMP     0x002F, @R9             ; "none": no hard disk
                RBRA    _PCS_CD, !Z
                MOVE    R7, R8
                MOVE    2, R9
                MOVE    HDD_PATH, R10
                RSUB    DISK_AUTO, 1
                RBRA    _PCS_CD, C              ; (gone: /z486/hdd.img)
_PCS_HDDEF      MOVE    R7, R8
                MOVE    2, R9
                MOVE    HDD_AUTO, R10
                RSUB    DISK_AUTO, 1
_PCS_CD         MOVE    R7, R8                  ; the CD-ROM: /z486/cdrom.cue
                MOVE    CD_AUTO_DIR, R9         ; from its folder (its FILEs are
                XOR     R10, R10                ; relative to it), else
                SYSCALL(f32_cd, 1)              ; /z486/cdrom.iso
                CMP     0, R9
                RBRA    _PCS_CDISO, !Z
                MOVE    R7, R8
                MOVE    3, R9
                MOVE    CD_AUTO, R10
                RSUB    DISK_AUTO, 1
                MOVE    0, R6                   ; R6: 1 = mounted
                RBRA    _PCS_CDROOT, !C
                MOVE    1, R6
_PCS_CDROOT     MOVE    R7, R8                  ; back to the root
                MOVE    CD_AUTO_ROOT, R9
                XOR     R10, R10
                SYSCALL(f32_cd, 1)
                CMP     1, R6
                RBRA    _PCS_FDD, Z
_PCS_CDISO      MOVE    R7, R8
                MOVE    3, R9
                MOVE    CD_AUTO_ISO, R10
                RSUB    DISK_AUTO, 1
_PCS_FDD        MOVE    R7, R8
                XOR     R9, R9
                MOVE    FDD_AUTO, R10
                RSUB    DISK_AUTO, 1
                RBRA    _PCS_GO, !C             ; no floppy: no wait
                MOVE    150, R3                 ; 150 x about 1 ms
_PCS_FDW1       MOVE    0x2000, R4              ; (OSM_SEL_POST's 1 ms loop)
_PCS_FDW2       SUB     1, R4
                RBRA    _PCS_FDW2, !Z
                SUB     1, R3
                RBRA    _PCS_FDW1, !Z

                ; the PC may leave reset
_PCS_GO         MOVE    M2M$RAMROM_DEV, R8
                MOVE    PC_DEV_CTL, @R8
                MOVE    M2M$RAMROM_4KWIN, R8
                MOVE    0, @R8
                MOVE    M2M$RAMROM_DATA, R8
                MOVE    R5, @R8                 ; 1, or 3 with the W32i's BIOS
                MOVE    R7, R8                  ; the MT-32's ROMs (optional)
                RSUB    MT32_LOAD, 1
                XOR     R8, R8
                XOR     R9, R9

_PCS_RET        CMP     0, R8                   ; fatal: the SD cards' state
                RBRA    _PCS_RET2, Z            ; after the message
                RSUB    SD_DIAG, 1              ; (sd_diag.asm)
_PCS_RET2       MOVE    R0, R10
                MOVE    R1, R11
                MOVE    R2, R12
                DECRB
                RET

; PC_ROM_LOAD: loads the file R10 (its path) from the device R8 into HyperRAM:
; from 4K window R11 if it has at most 64 KB, from R12 if it has up to 128 KB.
; Two bytes per word, the first one in the low byte: z486 reads the window as
; little-endian 64-bit words. Output: C=0: loaded; C=1: R8 = R9 (the message
; for the error), R9 = the error code (FAT32's; 0: larger than 128 KB).
; R10..R12 preserved.
PC_ROM_LOAD     INCRB
                MOVE    R9, R0                  ; R0: the message
                MOVE    R10, R1                 ; R1..R3: preserved
                MOVE    R11, R2
                MOVE    R12, R3
                MOVE    PC_ROM_FILE, R9
                XOR     R11, R11                ; / separates the path
                SYSCALL(f32_fopen, 1)
                CMP     0, R10                  ; R10: error code
                RBRA    _PRL_ERR, !Z

                ; the size in 64 KB, rounded up, chooses the window
                MOVE    PC_ROM_FILE, R4
                ADD     FAT32$FDH_SIZE_HI, R4
                MOVE    @R4, R4                 ; R4: 64 KB units
                MOVE    PC_ROM_FILE, R5
                ADD     FAT32$FDH_SIZE_LO, R5
                CMP     0, @R5
                RBRA    _PRL_1, Z
                ADD     1, R4
_PRL_1          MOVE    R2, R6                  ; R6: 4K window
                CMP     R4, 1                   ; above 64 KB?
                RBRA    _PRL_2, !N              ; no
                MOVE    R3, R6
                CMP     R4, 2                   ; above 128 KB?
                RBRA    _PRL_2, !N              ; no
                XOR     R10, R10
                RBRA    _PRL_ERR, 1

_PRL_2          MOVE    M2M$RAMROM_DATA, R5     ; R5: target address
                MOVE    M2M$RAMROM_DATA, R7
                ADD     0x1000, R7              ; R7: end of the 4K window
                RSUB    BPT_CLR, 1              ; the file's sums (bios_patch.asm)
_PRL_RD         MOVE    PC_ROM_FILE, R8
                SYSCALL(f32_fread, 1)           ; R9: the low byte
                CMP     FAT32$EOF, R10
                RBRA    _PRL_OK, Z
                CMP     0, R10
                RBRA    _PRL_ERR, !Z
                MOVE    R9, R4                  ; R4: the word
                MOVE    PC_ROM_FILE, R8
                SYSCALL(f32_fread, 1)           ; R9: the high byte
                CMP     FAT32$EOF, R10          ; odd size: 0
                RBRA    _PRL_WR, Z
                CMP     0, R10
                RBRA    _PRL_ERR, !Z
                SWAP    R9, R9
                OR      R9, R4
_PRL_WR         MOVE    M2M$RAMROM_DEV, R8      ; (the FAT32 routines use
                MOVE    M2M$HYPERRAM, @R8       ; devices of their own)
                MOVE    M2M$RAMROM_4KWIN, R8
                MOVE    R6, @R8
                MOVE    R4, @R5++
                MOVE    R4, R8
                RSUB    BPT_ADD, 1
                CMP     R5, R7                  ; end of the window?
                RBRA    _PRL_RD, !Z
                MOVE    M2M$RAMROM_DATA, R5     ; yes: the next one
                ADD     1, R6
                RBRA    _PRL_RD, 1

_PRL_OK         MOVE    R1, R10
                MOVE    R2, R11
                MOVE    R3, R12
                DECRB
                AND     0xFFFB, SR              ; C=0
                RET

_PRL_ERR        MOVE    R0, R8
                MOVE    R10, R9
                MOVE    R1, R10
                MOVE    R2, R11
                MOVE    R3, R12
                DECRB
                OR      0x0004, SR              ; C=1
                RET

; ----------------------------------------------------------------------------
; MT32_LOAD (PREP_START, once the PC runs): the Roland MT-32's or CM-32L's ROMs
; (mt32_z486.sv: Rollin' Llama's machine with Roland's own firmware) from the
; device R8 (the SD card of the settings file), unless the menu's "Sound" is
; "SB16" alone (MT32_GET):
;
;   the control ROM, 64 KB: the MT-32's v1.07 (MT32_CONTROL.ROM), or with the
;     menu's "MT-32 model" CM-32L the CM-32L's v1.02 (CM32L_CONTROL.ROM):
;     C_DEV_PC_MT32's windows 0x080-0x087, the board's block RAM
;   the PCM ROM, 512 KB (MT32_PCM.ROM, or the first half of the CM-32L's
;     CM32L_PCM.ROM, which begins with the same 512 KB): windows 0x000-0x07F,
;     128 tiles of block RAM
;
; in /z486, by Munt's and ScummVM's names (MT32_FILES; the short names
; mt32ctrl.rom, cm32lctrl.rom and mt32pcm.rom of the first MT-32 builds too),
;
; then PC_DEV_CTL 0x0056 = the module (bit 1) and, written after it, bit 0:
; the machine runs (its firmware boots in about 80 ms). A file missing or of
; another size: no MT-32, MIDI at 330h goes nowhere. HANDLE_CORE_IO's
; MT32_CHECK loads again when the menu's choice changes. Registers preserved.
; ----------------------------------------------------------------------------
MT32_LOAD       INCRB
                MOVE    R8, R0                  ; R0: the device handle
                MOVE    R9, R1                  ; R1..R3, R6: preserved
                MOVE    R10, R2
                MOVE    R11, R3
                MOVE    R12, R6
                MOVE    MT32_FAIL, R5           ; R5: nothing failed yet (RAM
                MOVE    0, @R5                  ; outlives a reset)
                RSUB    MT32_WANT, 1            ; R8: 0 none, 1 MT-32, 2 CM-32L
                CMP     0, R8
                RBRA    _MTL_RET, Z
                MOVE    R8, R4                  ; R4: the choice
                MOVE    R8, R9
                MOVE    R0, R8
                RSUB    MT32_GET, 1
                RBRA    _MTL_RET, !C
                MOVE    R4, @R5                 ; failed: MT32_CHECK leaves it
_MTL_RET        MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                MOVE    R3, R11
                MOVE    R6, R12
                DECRB
                RET

; MT32_CHECK (HANDLE_CORE_IO): once the PC runs, loads the ROMs again when the
; menu's choice differs from what is in (the module switched, or "Sound" left
; "SB16" alone after a start without the MT-32); a load that failed is not
; tried again until the choice changes. Registers preserved.
MT32_CHECK      SYSCALL(enter, 1)
                MOVE    M2M$RAMROM_DEV, R0      ; R4, R5: the Shell's device
                MOVE    @R0, R4                 ; and window
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    @R0, R5
                MOVE    M2M$RAMROM_DEV, R0      ; the PC runs? (CTL 0 bit 0,
                MOVE    PC_DEV_CTL, @R0         ; _PCS_GO's; cleared with
                MOVE    M2M$RAMROM_4KWIN, R0    ; QNICE)
                MOVE    0, @R0
                MOVE    M2M$RAMROM_DATA, R0
                MOVE    @R0, R1
                AND     1, R1
                RBRA    _MTC_RET, Z
                RSUB    MT32_WANT, 1            ; R8: the choice
                CMP     0, R8
                RBRA    _MTC_RET, Z
                MOVE    R8, R2                  ; R2: the choice
                MOVE    M2M$RAMROM_DATA, R0     ; what is in: CTL 0x0056
                ADD     0x0056, R0
                MOVE    @R0, R1
                MOVE    R1, R3
                AND     1, R3
                RBRA    _MTC_GO, Z              ; nothing
                AND     0xFFFD, SR              ; (SHR shifts X in)
                SHR     1, R1
                AND     1, R1
                ADD     1, R1                   ; R1: 1 MT-32, 2 CM-32L
                CMP     R1, R2
                RBRA    _MTC_RET, Z             ; the choice is in
_MTC_GO         MOVE    MT32_FAIL, R0
                CMP     @R0, R2
                RBRA    _MTC_RET, Z             ; it failed: not again
                RSUB    SDC$HOMEDEV, 1          ; R8: the device handle
                CMP     0, R9
                RBRA    _MTC_RET, !Z            ; no card
                MOVE    R2, R9
                RSUB    MT32_GET, 1
                RBRA    _MTC_RET, !C
                MOVE    MT32_FAIL, R0
                MOVE    R2, @R0
_MTC_RET        MOVE    M2M$RAMROM_DEV, R0      ; the Shell's device and window
                MOVE    R4, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    R5, @R0
                SYSCALL(leave, 1)
                RET

; MT32_WANT: R8 = the menu's choice: 0 no MT-32 ("Sound" is "SB16" alone),
; 1 the MT-32, 2 the CM-32L ("MT-32 model"). Other registers preserved.
MT32_WANT       INCRB
                MOVE    PC_OSM_SND_SB, R8
                RSUB    MT32_MENUBIT, 1
                CMP     0, R8
                RBRA    _MTW_ON, Z
                XOR     R8, R8                  ; SB16 alone
                RBRA    _MTW_RET, 1
_MTW_ON         MOVE    PC_OSM_MT32M_CM, R8
                RSUB    MT32_MENUBIT, 1
                ADD     1, R8
_MTW_RET        DECRB
                RET

; MT32_MENUBIT: R8 = the menu item R8's bit (bit (item mod 16) of
; M2M$CFM_DATA's window (item / 16)); the Shell's window is put back. Other
; registers preserved.
MT32_MENUBIT    INCRB
                MOVE    M2M$CFM_ADDR, R6
                MOVE    @R6, R7                 ; R7: the Shell's window
                MOVE    R8, R4                  ; R4: the bit
                MOVE    R8, R5
                AND     0xFFFD, SR              ; (SHR shifts X in)
                SHR     4, R5                   ; R5: the window
                AND     0x000F, R4
                MOVE    R5, @R6
                MOVE    M2M$CFM_DATA, R5
                MOVE    @R5, R5
_MTB_BIT        CMP     0, R4
                RBRA    _MTB_BITT, Z
                SHR     1, R5
                SUB     1, R4
                RBRA    _MTB_BIT, 1
_MTB_BITT       AND     1, R5
                MOVE    R7, @R6                 ; the Shell's window
                MOVE    R5, R8
                DECRB
                RET

; MT32_GET: the module R9 (1 the MT-32, 2 the CM-32L) from the device R8: the
; machine held (CTL 0x0056 = only bit 2 kept), the PCM ROM if it was not in, the
; module's control ROM, for the CM-32L its sound effects (the PCM ROM's second
; half, into HyperRAM) if they were not in, then 0x0056 = bit 2 the effects, bit
; 1 the module, and after that bit 0 too.
; Output: C=0 it runs, C=1 a file failed (the machine stays held). R8..R12
; changed.
MT32_GET        INCRB
                MOVE    R8, R0                  ; R0: the device handle
                MOVE    R9, R1                  ; R1: the module
                MOVE    M2M$RAMROM_DEV, R8      ; was the PCM ROM in? (bit 0)
                MOVE    PC_DEV_CTL, @R8
                MOVE    M2M$RAMROM_4KWIN, R8
                MOVE    0, @R8
                MOVE    M2M$RAMROM_DATA, R2
                ADD     0x0056, R2              ; R2: CTL 0x0056
                MOVE    @R2, R3
                MOVE    R3, R4
                AND     4, R4                   ; R4: bit 2 = the effects are in HyperRAM
                AND     1, R3                   ; R3: 1 = the PCM ROM is in
                MOVE    R4, @R2                 ; hold the machine
                MOVE    MT32_TDEV, R5           ; into the MT-32's block RAM, from the
                MOVE    PC_DEV_MT32, @R5        ; files' start
                MOVE    MT32_SKIP, R5
                MOVE    0, @R5

                CMP     0, R3
                RBRA    _MTG_CTRL, !Z
                MOVE    R0, R8                  ; the PCM ROM: 512 KB
                MOVE    MT32_PCM_L, R9
                MOVE    0x0000, R10
                MOVE    8, R11
                RSUB    MT32_TRY, 1
                RBRA    _MTG_ERR, C

_MTG_CTRL       MOVE    R0, R8                  ; the control ROM: 64 KB
                MOVE    MT32_CTRL_L, R9
                CMP     2, R1
                RBRA    _MTG_CTRL2, !Z
                MOVE    CM32L_CTRL_L, R9
_MTG_CTRL2      MOVE    0x0080, R10
                MOVE    1, R11
                RSUB    MT32_TRY, 1
                RBRA    _MTG_ERR, C

                ; the CM-32L's sound effects: the PCM ROM's second half into HyperRAM
                ; 0x600000 (mt32_z486.sv reads them there), once a core start; without the
                ; file they stay silent
                CMP     2, R1
                RBRA    _MTG_GO, !Z
                CMP     0, R4
                RBRA    _MTG_GO, !Z
                MOVE    MT32_TDEV, R5
                MOVE    M2M$HYPERRAM, @R5
                MOVE    MT32_SKIP, R5
                MOVE    8, @R5                  ; from 512 KB on
                MOVE    R0, R8
                MOVE    CM32L_PCM_L, R9
                MOVE    0x0300, R10             ; HyperRAM 0x600000: window 0x300
                MOVE    8, R11
                RSUB    MT32_TRY, 1
                RBRA    _MTG_GO, C
                MOVE    4, R4

_MTG_GO         MOVE    M2M$RAMROM_DEV, R8      ; the module, then it may run
                MOVE    PC_DEV_CTL, @R8
                MOVE    M2M$RAMROM_4KWIN, R8
                MOVE    0, @R8
                MOVE    R4, R3                  ; R3: bit 2 the effects, bit 1 the CM-32L
                CMP     2, R1
                RBRA    _MTG_RUN, !Z
                OR      2, R3
_MTG_RUN        MOVE    R3, @R2
                OR      1, R3
                MOVE    R3, @R2
                DECRB
                AND     0xFFFB, SR              ; C=0
                RET
_MTG_ERR        DECRB
                OR      0x0004, SR              ; C=1
                RET

; MT32_TRY: the first file of the list R9 that is there (entries: its path,
; its size in 64 KB units; 0 ends the list): R11 x 64 KB of it from the device
; R8 into the device MT32_TDEV from 4K-word window R10, from MT32_SKIP x 64 KB
; of the file on. Output: C=0 loaded, C=1 none of them. R8..R12 changed.
MT32_TRY        INCRB
                MOVE    R8, R0                  ; R0: the device
                MOVE    R9, R1                  ; R1: the list
                MOVE    R10, R2                 ; R2: the window
                MOVE    R11, R3                 ; R3: the units to load
_MTT_NEXT       MOVE    @R1++, R9               ; the path
                CMP     0, R9
                RBRA    _MTT_NONE, Z
                MOVE    @R1++, R12              ; its size
                MOVE    R0, R8
                MOVE    R2, R10
                MOVE    R3, R11
                RSUB    MT32_FILE, 1
                RBRA    _MTT_NEXT, C
                DECRB
                AND     0xFFFB, SR              ; C=0
                RET
_MTT_NONE       DECRB
                OR      0x0004, SR              ; C=1
                RET

; MT32_FILE: loads the file R9 (its path) from the device R8 into the device
; MT32_TDEV (C_DEV_PC_MT32 or M2M$HYPERRAM) from 4K-word window R10 on: R11 x 64
; KB of it from MT32_SKIP x 64 KB on; it must have exactly R12 x 64 KB. Output:
; C=0 loaded, C=1 not (no file, another size, a read error). R8..R11 changed.
MT32_FILE       INCRB
                MOVE    R10, R6                 ; R6: the window
                MOVE    R11, R7                 ; R7: 64 KB units to load
                MOVE    R12, R2                 ; R2: the file's, in 64 KB units
                MOVE    R9, R10                 ; the path
                MOVE    PC_ROM_FILE, R9         ; (free: the BIOS is in)
                XOR     R11, R11                ; / separates the path
                SYSCALL(f32_fopen, 1)
                CMP     0, R10                  ; R10: error code
                RBRA    _MTF_ERR, !Z
                MOVE    PC_ROM_FILE, R4         ; the size: R2 x 64 KB
                ADD     FAT32$FDH_SIZE_HI, R4
                CMP     R2, @R4
                RBRA    _MTF_ERR, !Z
                MOVE    PC_ROM_FILE, R4
                ADD     FAT32$FDH_SIZE_LO, R4
                CMP     0, @R4
                RBRA    _MTF_ERR, !Z
                MOVE    MT32_SKIP, R4           ; from MT32_SKIP x 64 KB on
                MOVE    @R4, R4
                CMP     0, R4
                RBRA    _MTF_GO, Z
                MOVE    PC_ROM_FILE, R8
                XOR     R9, R9
                MOVE    R4, R10
                SYSCALL(f32_fseek, 1)
                CMP     0, R9
                RBRA    _MTF_ERR, !Z
_MTF_GO         MOVE    MT32_TDEV, R2           ; R2: the device to fill
                MOVE    @R2, R2

                AND     0xFFFD, SR              ; (SHL shifts X in)
                SHL     3, R7                   ; R7: 4K-word windows left
                MOVE    M2M$RAMROM_DATA, R5     ; R5: the target
                MOVE    M2M$RAMROM_DATA, R4
                ADD     0x1000, R4              ; R4: the window's end
_MTF_RD         MOVE    PC_ROM_FILE, R8
                SYSCALL(f32_fread, 1)           ; R9: the low byte
                CMP     0, R10                  ; (EOF too: the size is known)
                RBRA    _MTF_ERR, !Z
                MOVE    R9, R3                  ; R3: the word
                MOVE    PC_ROM_FILE, R8
                SYSCALL(f32_fread, 1)           ; R9: the high byte
                CMP     0, R10
                RBRA    _MTF_ERR, !Z
                SWAP    R9, R9
                OR      R9, R3
                MOVE    M2M$RAMROM_DEV, R8      ; (the FAT32 routines use
                MOVE    R2, @R8                 ; devices of their own)
                MOVE    M2M$RAMROM_4KWIN, R8
                MOVE    R6, @R8
                MOVE    R3, @R5++
                CMP     R5, R4                  ; the window's end?
                RBRA    _MTF_RD, !Z
                MOVE    M2M$RAMROM_DATA, R5     ; yes: the next one
                ADD     1, R6
                SUB     1, R7
                RBRA    _MTF_RD, !Z

                DECRB
                AND     0xFFFB, SR              ; C=0
                RET
_MTF_ERR        DECRB
                OR      0x0004, SR              ; C=1
                RET

; MT32_FILES: the ROMs by Munt's and ScummVM's names, then by the short ones
MT32_PCM_L      .DW     MT32_PCM_A, 8, MT32_PCM, 8, CM32L_PCM_A, 16, 0
MT32_CTRL_L     .DW     MT32_CTRL_A, 1, MT32_CTRL, 1, 0
CM32L_PCM_L     .DW     CM32L_PCM_A, 16, CM32L_PCM, 16, 0
CM32L_CTRL_L    .DW     CM32L_CTRL_A, 1, CM32L_CTRL, 1, 0
MT32_PCM_A      .ASCII_W "/z486/MT32_PCM.ROM"
CM32L_PCM_A     .ASCII_W "/z486/CM32L_PCM.ROM"
MT32_CTRL_A     .ASCII_W "/z486/MT32_CONTROL.ROM"
CM32L_CTRL_A    .ASCII_W "/z486/CM32L_CONTROL.ROM"
MT32_CTRL       .ASCII_W "/z486/mt32ctrl.rom"
CM32L_CTRL      .ASCII_W "/z486/cm32lctrl.rom"
MT32_PCM        .ASCII_W "/z486/mt32pcm.rom"
CM32L_PCM       .ASCII_W "/z486/cm32lpcm.rom"

PC_BOOT1        .ASCII_W "/z486/boot1.rom"
PC_W32ROM       .ASCII_W "/z486/w32i.rom"
PC_BOOT0        .ASCII_W "/z486/boot0.rom"

ERR_PC_NOSD     .ASCII_P "z486 loads its BIOS from /z486 on\n"
                .ASCII_W "the SD card, but cannot mount one.\n"
ERR_PC_BOOT1    .ASCII_P "Cannot load the VGA BIOS\n"
                .ASCII_W "/z486/boot1.rom (at most 128 KB).\n"
ERR_PC_BOOT0    .ASCII_P "Cannot load the system BIOS\n"
                .ASCII_W "/z486/boot0.rom (at most 128 KB).\n"

; BPT_POKE (bios_patch.asm): writes the word R10 at word R9 of HyperRAM's 4K
; window R8
BPT_POKE        INCRB
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    M2M$HYPERRAM, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    R8, @R0
                MOVE    M2M$RAMROM_DATA, R0
                ADD     R9, R0
                MOVE    R10, @R0
                DECRB
                RET

#include "bios_patch.asm"
#include "sd_diag.asm"

; ----------------------------------------------------------------------------
; Core specific callback functions: OSM selections
;
; OSM_SEL_PRE / OSM_SEL_POST: R8 = the selected group, R9 = the selected item
; (single-select: 1 = selected), R10 = the key. Output R8/R9: 0 = OK.
;
; "Reset the PC" is momentary: OSM_SEL_POST resets the core through the CSR
; and unselects the item again (pc10-iii's way). "Reset mixer levels" is
; momentary too: mega65.vhd resets the SB16 mixer on the item's rising edge,
; OSM_SEL_POST only unselects it again.
; ----------------------------------------------------------------------------

OSM_SEL_PRE     XOR     R8, R8
                XOR     R9, R9
                RET

OSM_SEL_POST    INCRB
                CMP     PC_OPTM_G_SBMIXRST, R8  ; "Reset mixer levels": the core
                RBRA    _OSP_UNSEL, Z           ; acted on the edge: unselect it
                CMP     PC_OPTM_G_RESET, R8
                RBRA    _OSP_RET, !Z

                MOVE    M2M$CSR, R0             ; reset the core..
                OR      M2M$CSR_RESET, @R0
                MOVE    0x2000, R1              ; ..for about a millisecond
_OSP_WAIT       SUB     1, R1
                RBRA    _OSP_WAIT, !Z
                AND     M2M$CSR_UN_RESET, @R0

_OSP_UNSEL      MOVE    OPTM_CUR_SEL, R8        ; momentary: unselect again
                MOVE    @R8, R8
                XOR     R9, R9
                RSUB    M2M$FORCE_MENU, 1
                RSUB    OPTM_SHOW, 1
                MOVE    OPTM_CUR_SEL, R8
                MOVE    @R8, R8
                MOVE    OPTM_SEL_SEL, R9
                RSUB    OPTM_SELECT, 1

_OSP_RET        XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

; ----------------------------------------------------------------------------
; Core specific callback functions: Custom messages, background work, the
; settings file
; ----------------------------------------------------------------------------

; CUSTOM_MSG: R8 = 0 = no custom message
CUSTOM_MSG      XOR     R8, R8
                RET

; HANDLE_CORE_IO (M2M-UPSTREAM core-io-hook): the Shell's time slice for
; background work, in its main loop and in every wait loop (the menu, the file
; browser, the help screens). Must preserve all registers.
;
; The serial commands (the MEGA65's USB serial port, 115200 8N1; tools/qmon.py)
; give the debug registers without the debug mode, while the Shell and the PC
; run (as MegaMac's firmware does): a letter, then hex fields of four digits,
; no separators, each digit within ~10 ms of the one before:
;   R aaaa nnnn              read n words from QNICE address a
;   W aaaa vvvv              write v to QNICE address a
;   D dddd wwww aaaa nnnn    read n words at a (0x8000..0x8FFF) of device d,
;                            4K window w
;   P dddd wwww aaaa vvvv    write v at a of device d, window w
;   M uuuu <path> CR         mount the image <path> (from the SD card's root,
;                            up to 99 characters, each within ~10 ms) as
;                            unit u (0 A:, 1 B:, 2 the hard disk, 3 the
;                            CD-ROM), as the menu does; "?" if it is not
;                            there or not an image. The CD-ROM's image is
;                            opened from its folder (a cue sheet names its
;                            files relative to it), then the card is back
;                            in the folder it was in: the menu's file
;                            browser resumes there and opens the selected
;                            name from it (the root here made it FATAL
;                            "File selected in the browser not found")
;   E uuuu                   eject unit u
;   K vvvv                   menu keys v (M2M$KEY_* bits, high active) as if
;                            newly pressed: KEYB$GETKEY returns them (HELP
;                            opens the menu, the cursor keys, RETURN ...)
;   Z dddd wwww aaaa pppp    read p pixels of three bytes from a of device d,
;                            window w (a word's low byte first, on into the
;                            next windows), run-length coded: one line of
;                            eight hex digits per run, the pixel's three
;                            bytes and the run's length (01..FF), no
;                            separators (a screenshot off the scaler's
;                            buffer in a fraction of D's time)
; Reads answer as the monitor's M D does (lines "AAAA: WWWW ..." of eight
; words); every command ends with "QMON> ", a broken one after "?". Any other
; byte is ignored. The Shell's device and window are put back afterwards.
HANDLE_CORE_IO  SYSCALL(enter, 1)
                RSUB    DAN_FLUSH, 1            ; auto-mounted names into the menu
                RSUB    MT32_CHECK, 1           ; the MT-32's module switched
                MOVE    IO$UART_SRA, R0
                MOVE    @R0, R1
                AND     0x0001, R1              ; a byte from the serial port?
                RBRA    _HCIO_RET, Z
                MOVE    IO$UART_RHRA, R0
                MOVE    @R0, R6                 ; R6: the command
                MOVE    M2M$RAMROM_DEV, R0      ; R4, R5: the Shell's device
                MOVE    @R0, R4                 ; and window
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    @R0, R5
                CMP     0x0052, R6              ; 'R'
                RBRA    _HCIO_RD, Z
                CMP     0x0057, R6              ; 'W'
                RBRA    _HCIO_WR, Z
                CMP     0x0044, R6              ; 'D'
                RBRA    _HCIO_DEV, Z
                CMP     0x0050, R6              ; 'P'
                RBRA    _HCIO_DEV, Z
                CMP     0x005A, R6              ; 'Z'
                RBRA    _HCIO_DEV, Z
                CMP     0x004D, R6              ; 'M'
                RBRA    _HCIO_MNT, Z
                CMP     0x0045, R6              ; 'E'
                RBRA    _HCIO_EJ, Z
                CMP     0x004B, R6              ; 'K'
                RBRA    _HCIO_KEY, Z
                RBRA    _HCIO_RET, 1

_HCIO_KEY       RSUB    SER_HEX4, 1             ; the keys
                RBRA    _HCIO_ERR, !C
                MOVE    KEYB_NEWKEYS, R0
                OR      R8, @R0
                RBRA    _HCIO_OK, 1

_HCIO_EJ        RSUB    SER_HEX4, 1             ; the unit
                RBRA    _HCIO_ERR, !C
                CMP     R8, 3                   ; N: R8 > 3 (as HDD_REM_FILE's
                RBRA    _HCIO_ERR, N            ; length check): above 3
                MOVE    R8, R2                  ; R2: the unit
                MOVE    R8, R9
                RSUB    DISK_EJECT, 1
                MOVE    PC_DEV_DISK, R0         ; its menu line: not loaded
                ADD     R2, R0                  ; (DISK_AUTO_NAME set it
                MOVE    M2M$RAMROM_DEV, R1      ; loaded)
                MOVE    R0, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    CRTROM_CSR_4KWIN, @R1
                MOVE    CRTROM_CSR_STATUS, R1
                MOVE    CRTROM_CSR_ST_IDLE, @R1
                MOVE    DAN_PEND, R0            ; no name pending
                ADD     R2, R0
                MOVE    0, @R0
                CMP     2, R2                   ; the hard disk: remembered
                RBRA    _HCIO_OK, !Z            ; as none, as the menu does
                RSUB    HDD_REM_NONE, 1
                RBRA    _HCIO_OK, 1

_HCIO_MNT       RSUB    SER_HEX4, 1             ; the unit
                RBRA    _HCIO_ERR, !C
                CMP     R8, 3                   ; N: above 3
                RBRA    _HCIO_ERR, N
                MOVE    R8, R2                  ; R2: the unit
                MOVE    SER_PATH, R3            ; R3: the path so far
                MOVE    R3, R7
                ADD     SER_PATH_MAX, R7        ; R7: its end (the zero)
_HCIO_MCH       RSUB    SER_CHAR, 1
                RBRA    _HCIO_ERR, !C
                CMP     0x000D, R8              ; CR or LF: the end
                RBRA    _HCIO_MGO, Z
                CMP     0x000A, R8
                RBRA    _HCIO_MGO, Z
                CMP     R3, R7
                RBRA    _HCIO_ERR, Z            ; too long
                MOVE    R8, @R3++
                RBRA    _HCIO_MCH, 1
_HCIO_MGO       MOVE    0, @R3
                RSUB    SDC$HOMEDEV, 1          ; R8: the device handle
                CMP     0, R9
                RBRA    _HCIO_ERR, !Z           ; no card
                MOVE    R8, R7                  ; R7: the device handle
                MOVE    SER_PATH, R10           ; R10: what DISK_AUTO opens
                XOR     R6, R6                  ; R6: 1 = in the image's folder
                CMP     3, R2                   ; the CD-ROM: from the image's
                RBRA    _HCIO_MAU, !Z           ; folder, as PREP_START does
                MOVE    SER_PATH, R0            ; (cdimage.asm opens a cue
                XOR     R1, R1                  ; sheet's FILEs relative to the
_HCIO_MSL       CMP     0, @R0                  ; current folder)
                RBRA    _HCIO_MSE, Z            ; R1: the path's last '/'
                CMP     0x002F, @R0             ; (not R4/R5: they hold the
                RBRA    _HCIO_MSN, !Z           ; Shell's device and window,
                MOVE    R0, R1                  ; which _HCIO_OK puts back)
_HCIO_MSN       ADD     1, R0
                RBRA    _HCIO_MSL, 1
_HCIO_MSE       CMP     0, R1
                RBRA    _HCIO_MAU, Z            ; no folder in it: as it is
                MOVE    R7, R3                  ; R0, R3: the folder the card
                ADD     FAT32$DEV_AD_1STCLUS_LO, R3 ; is in (its first cluster,
                MOVE    @R3++, R0               ; low, then high: _HI follows
                MOVE    @R3, R3                 ; _LO), put back below
                MOVE    CD_AUTO_ROOT, R9        ; "/name": the root
                CMP     SER_PATH, R1
                RBRA    _HCIO_MCD, Z
                MOVE    0, @R1                  ; else the path up to the
                MOVE    SER_PATH, R9            ; '/', for the moment
_HCIO_MCD       XOR     R10, R10
                SYSCALL(f32_cd, 1)
                MOVE    0x002F, @R1             ; the path whole again
                CMP     0, R9
                RBRA    _HCIO_ERR, !Z           ; no such folder (a failed cd
                MOVE    1, R6                   ; leaves the card's folder)
                MOVE    R7, R8
                MOVE    R1, R10                 ; the name after the '/'
                ADD     1, R10
_HCIO_MAU       MOVE    R2, R9
                RSUB    DISK_AUTO, 1            ; as at the start: the menu
                MOVE    0, R1                   ; line shows its name
                RBRA    _HCIO_MRT, !C
                MOVE    1, R1                   ; R1: 1 = mounted
_HCIO_MRT       CMP     0, R6
                RBRA    _HCIO_MCK, Z
                MOVE    R7, R6                  ; back to the folder it was in,
                ADD     FAT32$DEV_AD_1STCLUS_LO, R6 ; mounted or not (it was the
                MOVE    R0, @R6++               ; root: the menu's browser,
                MOVE    R3, @R6                 ; resumed in its folder, then
                                                ; opened the selected name in
                                                ; the root: FATAL 0002)
_HCIO_MCK       CMP     0, R1
                RBRA    _HCIO_ERR, Z
                MOVE    SER_NTAB, R0            ; the name into the unit's own
                ADD     R2, R0                  ; buffer: DISK_AUTO_NAME keeps
                MOVE    @R0, R9                 ; a pointer, and SER_PATH is the
                MOVE    SER_PATH, R8            ; next command's
                SYSCALL(strcpy, 1)
                MOVE    R9, R8
                MOVE    R2, R9
                RSUB    DISK_AUTO_NAME, 1
                RSUB    DAN_FLUSH, 1            ; the name into its line now: the
                                                ; Shell polls the CSRs right after
                                                ; HANDLE_IO, whose DAN_FLUSH came
                                                ; before this command (an open menu
                                                ; drew "CD-ROM:  CD-ROM:  No...")
                CMP     2, R2                   ; the hard disk: remembered as
                RBRA    _HCIO_OK, !Z            ; the menu does (HDD_REM_FILE),
                MOVE    SER_PATH, R8            ; the next start mounts it
                MOVE    HDD_PATH, R9
                SYSCALL(strcpy, 1)
                MOVE    HDD_KEY, R8
                RSUB    CFGS_SET, 1
                RBRA    _HCIO_OK, 1

_HCIO_DEV       RSUB    SER_HEX4, 1             ; the device
                RBRA    _HCIO_ERR, !C
                MOVE    R8, R2
                RSUB    SER_HEX4, 1             ; the window
                RBRA    _HCIO_ERR, !C
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    R2, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    R8, @R0
                CMP     0x005A, R6
                RBRA    _HCIO_RLE, Z
                CMP     0x0044, R6
                RBRA    _HCIO_WR, !Z            ; 'P': on as 'W'

_HCIO_RD        RSUB    SER_HEX4, 1             ; the address
                RBRA    _HCIO_ERR, !C
                MOVE    R8, R2                  ; R2: the address
                RSUB    SER_HEX4, 1             ; the count
                RBRA    _HCIO_ERR, !C
                MOVE    R8, R3                  ; R3: words left
                XOR     R7, R7                  ; R7: words on the line
_HCIO_RD1       CMP     0, R3
                RBRA    _HCIO_OK, Z
                CMP     0, R7
                RBRA    _HCIO_RD2, !Z
                SYSCALL(crlf, 1)                ; a line: its address
                MOVE    R2, R8
                SYSCALL(puthex, 1)
                MOVE    SER_COLON, R8
                SYSCALL(puts, 1)
_HCIO_RD2       MOVE    @R2++, R8
                SYSCALL(puthex, 1)
                MOVE    SER_SPACE, R8
                SYSCALL(puts, 1)
                ADD     1, R7
                AND     0x0007, R7
                SUB     1, R3
                RBRA    _HCIO_RD1, 1

_HCIO_WR        RSUB    SER_HEX4, 1             ; the address
                RBRA    _HCIO_ERR, !C
                MOVE    R8, R2
                RSUB    SER_HEX4, 1             ; the value
                RBRA    _HCIO_ERR, !C
                MOVE    R8, @R2
                RBRA    _HCIO_OK, 1

_HCIO_RLE       RSUB    SER_HEX4, 1             ; the address
                RBRA    _HCIO_ERR, !C
                MOVE    R8, R2                  ; R2: the word's address
                RSUB    SER_HEX4, 1             ; the pixels
                RBRA    _HCIO_ERR, !C
                MOVE    R8, R3                  ; R3: pixels left
                CMP     0, R3
                RBRA    _HCIO_OK, Z
                XOR     R7, R7                  ; R7: 0 = the low byte is next
                SYSCALL(crlf, 1)
                RSUB    _HCIO_GETP, 1
_HCIO_RLE1      MOVE    R12, R9                 ; a run begins: R9, R10 its
                MOVE    R1, R10                 ; pixel, R11 its length
                XOR     R11, R11
_HCIO_RLE2      ADD     1, R11
                SUB     1, R3
                RBRA    _HCIO_RLE3, Z           ; the last pixel
                RSUB    _HCIO_GETP, 1
                CMP     R12, R9
                RBRA    _HCIO_RLE3, !Z
                CMP     R1, R10
                RBRA    _HCIO_RLE3, !Z
                CMP     255, R11
                RBRA    _HCIO_RLE2, !Z
_HCIO_RLE3      MOVE    R9, R8                  ; the run: bytes 0 and 1,
                SYSCALL(puthex, 1)
                MOVE    R10, R8                 ; byte 2 and the length
                SWAP    R8, R8
                OR      R11, R8
                SYSCALL(puthex, 1)
                CMP     0, R3
                RBRA    _HCIO_RLE1, !Z
                RBRA    _HCIO_OK, 1

; the next pixel -> R12 (bytes 0 and 1, byte 0 high), R1 (byte 2)
_HCIO_GETP      RSUB    _HCIO_GETB, 1
                MOVE    R0, R12
                SWAP    R12, R12
                RSUB    _HCIO_GETB, 1
                OR      R0, R12
                RSUB    _HCIO_GETB, 1
                MOVE    R0, R1
                RET

; the next byte -> R0; R2, R7 on, at the window's end into the next (R1 used)
_HCIO_GETB      MOVE    @R2, R0
                CMP     0, R7
                RBRA    _HCIO_GB_HI, !Z
                AND     0x00FF, R0
                MOVE    1, R7
                RET
_HCIO_GB_HI     SWAP    R0, R0
                AND     0x00FF, R0
                XOR     R7, R7
                ADD     1, R2
                CMP     0x9000, R2
                RBRA    _HCIO_GB_RET, !Z
                MOVE    0x8000, R2
                MOVE    M2M$RAMROM_4KWIN, R1
                ADD     1, @R1
_HCIO_GB_RET    RET

_HCIO_ERR       MOVE    SER_ERR, R8
                SYSCALL(puts, 1)
_HCIO_OK        SYSCALL(crlf, 1)
                MOVE    SER_PROMPT, R8
                SYSCALL(puts, 1)
                MOVE    M2M$RAMROM_DEV, R0      ; the Shell's device and window
                MOVE    R4, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    R5, @R0
_HCIO_RET       SYSCALL(leave, 1)
                RET

; SER_HEX4: four hex digits (0-9, A-F) from the serial port, each within about
; 10 ms -> R8. C = 1: OK; C = 0: a timeout or no hex digit. R9..R12 kept.
SER_HEX4        INCRB
                XOR     R8, R8
                MOVE    4, R0                   ; R0: digits left
_SH4_DIGIT      MOVE    0xFFFF, R1              ; R1: the timeout
_SH4_WAIT       MOVE    IO$UART_SRA, R2
                MOVE    @R2, R2
                AND     0x0001, R2
                RBRA    _SH4_GOT, !Z
                SUB     1, R1
                RBRA    _SH4_WAIT, !Z
                RBRA    _SH4_FAIL, 1
_SH4_GOT        MOVE    IO$UART_RHRA, R2
                MOVE    @R2, R2                 ; R2: the character
                MOVE    SER_HEXDIG, R3
                XOR     R4, R4                  ; R4: its value
_SH4_FIND       CMP     @R3++, R2
                RBRA    _SH4_FOUND, Z
                ADD     1, R4
                CMP     16, R4
                RBRA    _SH4_FIND, !Z
                RBRA    _SH4_FAIL, 1
_SH4_FOUND      AND     0xFFFD, SR              ; (SHL shifts X in)
                SHL     4, R8
                OR      R4, R8
                SUB     1, R0
                RBRA    _SH4_DIGIT, !Z
                DECRB
                OR      0x0004, SR              ; C = 1
                RET
_SH4_FAIL       DECRB
                AND     0xFFFB, SR              ; C = 0
                RET

; SER_CHAR: a character from the serial port within about 10 ms -> R8.
; C = 1: OK; C = 0: a timeout. R9..R12 kept.
SER_CHAR        INCRB
                MOVE    0xFFFF, R1              ; R1: the timeout
_SCH_WAIT       MOVE    IO$UART_SRA, R2
                MOVE    @R2, R2
                AND     0x0001, R2
                RBRA    _SCH_GOT, !Z
                SUB     1, R1
                RBRA    _SCH_WAIT, !Z
                DECRB
                AND     0xFFFB, SR              ; C = 0
                RET
_SCH_GOT        MOVE    IO$UART_RHRA, R2
                MOVE    @R2, R8
                DECRB
                OR      0x0004, SR              ; C = 1
                RET

SER_NTAB        .DW     SER_N0, SER_N1, SER_N2, SER_N3
SER_HEXDIG      .ASCII_W "0123456789ABCDEF"
SER_COLON       .ASCII_W ": "
SER_SPACE       .ASCII_W " "
SER_ERR         .ASCII_W "?"
SER_PROMPT      .ASCII_W "QMON> "

; FAR_CALL (M2M-UPSTREAM code-banks): call a routine in a code bank through
; its stub (two words: the bank, the address), for the FAT32 write layer's
; stubs below. FAR_CALL selects the bank, calls the routine and selects the
; caller's bank again; R8..R12 and the Carry pass through both ways (the other
; flags do not). Code in a bank may call the fixed ROM directly, never another
; bank except through a stub.
FAR_CALL        INCRB
                MOVE    @SP++, R0               ; R0: the two words of the stub
                MOVE    M2M$CODE_BANK, R3
                MOVE    @R3, R4                 ; R4: the bank of the caller
                MOVE    @R0++, @R3              ; select the bank
                MOVE    @R0, R0
                ASUB    R0, 1
                MOVE    R4, @R3                 ; the caller's bank again
                DECRB
                RET

; CFG_SIGCHECK (M2M-UPSTREAM cfg-strings): C=1 = the settings file R8 (open,
; its text loaded by CFGS_LOAD) belongs to this menu: its text has the line
; "menu=" CFG_SIG_VAL. For C=0 the Shell uses the defaults and calls
; CFG_SIGSET, and the next save writes the file in this layout. Bytes of a
; longer, older menu (0 or 1) in front of the text are dropped first.
; Registers preserved. (pc10-iii's routine, unchanged.)
CFG_SIGCHECK    SYSCALL(enter, 1)
                MOVE    CFGS_LEN, R3            ; R2: characters left
                MOVE    @R3, R2
                MOVE    CFGS_BUF, R0
                MOVE    R0, R1                  ; R1: the first character
_CFGSC_SK       CMP     0, R2                   ; that is not a menu byte
                RBRA    _CFGSC_MV, Z
                CMP     @R1, 1
                RBRA    _CFGSC_MV, N            ; (above 1)
                ADD     1, R1
                SUB     1, R2
                RBRA    _CFGSC_SK, 1
_CFGSC_MV       MOVE    R2, @R3                 ; the text to the front,
_CFGSC_M1       MOVE    @R1++, @R0++            ; with its zero
                SUB     1, R2
                RBRA    _CFGSC_M1, !N
                SUB     4, SP                   ; SP: the file's value
                MOVE    CFG_SIG_KEY, R8
                MOVE    SP, R9
                MOVE    4, R10
                RSUB    CFGS_GET, 1
                MOVE    SP, R8
                MOVE    CFG_SIG_VAL, R9
                SYSCALL(strcmp, 1)
                ADD     4, SP
                CMP     0, R10
                RBRA    _CFGSC_OK, Z
                SYSCALL(leave, 1)
                AND     0xFFFB, SR              ; C=0
                RET
_CFGSC_OK       SYSCALL(leave, 1)
                OR      0x0004, SR              ; C=1
                RET

; CFG_SIGSET: a new (or reset) settings file: its text gets this menu's
; signature (CFGS_DIRTY: the next save writes it). Registers preserved.
CFG_SIGSET      SYSCALL(enter, 1)
                MOVE    CFG_SIG_KEY, R8
                MOVE    CFG_SIG_VAL, R9
                RSUB    CFGS_SET, 1
                SYSCALL(leave, 1)
                RET

; The menu's layout version (config.vhd): change it with every change of the
; menu lines. At most 3 characters (CFG_SIGCHECK's buffer).
CFG_SIG_KEY     .ASCII_W "menu"
CFG_SIG_VAL     .ASCII_W "33"                   ; 33: the CRT menu's "Brightness"
                                                ; and "SVGA scanlines" (133 lines);
                                                ; 32: the "Mouse" submenu (122
                                                ; lines, no line before "Close
                                                ; Menu"); 31: 640x480 and 576p, no "MEGA65
                                                ; exact" (114 lines; "Reset mixer
                                                ; levels" moves to line 89);
                                                ; the CRT menu's MEGA65 modes (the
                                                ; same three lines) keep 30;
                                                ; "Reset mixer levels" on line 88 (a
                                                ; rule before) keeps 30: a file's 0
                                                ; there is the momentary item off;
                                                ; 30: "MT-32 output" (113 lines);
                                                ; 29: "MT-32 model" (108 lines);
                                                ; 28: "ET4000/W32i" (103 lines; the
                                                ; MT32 branch renamed the Sound
                                                ; submenu's GUS lines MT-32, same
                                                ; structure: same signature);
                                                ; 27: the joystick's "Axes" and
                                                ; "Snap to centre" (102 lines);
                                                ; 26: "Network card" (94 lines);
                                                ; 25: the joystick's "Timing" (93
                                                ; lines); 24: "GUS volume" in the "Sound"
                                                ; submenu (88 lines); 23: the "Sound" submenu: SB16,
                                                ; GUS or both (82 lines); 22: Gravis
                                                ; Ultrasound (75 lines);
                                                ; 21: HDMI 1280x960 (74 lines); 20:
                                                ; the CRT menu, three modes (73
                                                ; lines); 19: the CRT menu's presets,
                                                ; TV scanlines, Soft beam (95 lines);
                                                ; 18: Scanlines Light/Medium/Strong,
                                                ; "Mask", "Glow", "CRT gamma" (85
                                                ; lines); 17: the Filter menu's "CRT"
                                                ; (73 lines); 16: "Boot" under "Real
                                                ; floppy speed" (72 lines); 15:
                                                ; "Real floppy speed",
                                                ; "Internal drive" (64 lines)

; ----------------------------------------------------------------------------
; The FAT32 write layer (M2M/QNICE/monitor/fat32_write.asm, fat32_wfile.asm;
; the Shell creates and resizes the settings file with it). A release build
; has it in two 4K-word code banks as Megamiga and MegaMac do (M2M-UPSTREAM
; code-banks, QNICE_CODE_BANKS in globals.vhd): the core is code bank
; BANK_F32W, writing files is BANK_F32F, and these stubs are their entry
; points - the names fat32_wglue.asm gives them in a flat program - including
; the core routines that the file part calls. A develop build has it flat.
; ----------------------------------------------------------------------------

#ifdef RELEASE
BANK_F32W       .EQU    0                       ; FAT32 write layer: core
BANK_F32F       .EQU    1                       ; FAT32 write layer: files

FAT32$W_CREATE  RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_CREATE
FAT32$W_DELETE  RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_DELETE
FAT32$W_SETDE   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_SETDE
FAT32$W_MKDIR   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_MKDIR
FAT32$W_RENAME  RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_RENAME
FAT32$W_FDH     RSUB    FAR_CALL, 1
                .DW     BANK_F32F, _F32W_FDH
FAT32$W_PUT     RSUB    FAR_CALL, 1
                .DW     BANK_F32F, _F32W_PUT
FAT32$W_ADV     RSUB    FAR_CALL, 1
                .DW     BANK_F32F, _F32W_ADV
FAT32$W_SYNC    RSUB    FAR_CALL, 1
                .DW     BANK_F32F, _F32W_SYNC
FAT32$W_SETSIZE RSUB    FAR_CALL, 1
                .DW     BANK_F32F, _F32W_SETSIZE
_F32WX_BEGIN    RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_BEGIN
_F32WX_END      RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_END
_F32WX_SCAN     RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_SCAN
_F32WX_FATGET   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_FATGET
_F32WX_FATSET   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_FATSET
_F32WX_ISDATA   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_ISDATA
_F32WX_ALLOC    RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_ALLOC
_F32WX_FREE     RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_FREE
_F32WX_ZEROCL   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_ZEROCL
_F32WX_CLSEC    RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_CLSEC
_F32WX_SEC      RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_SEC
_F32WX_SETDE    RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_SETDE

; CD images (cdimage.asm: ISO, raw .bin, .cue + .bin/.wav) for DISK_PREP
BANK_CDI        .EQU    2
CD_PREP_X       RSUB    FAR_CALL, 1
                .DW     BANK_CDI, CD_PREP
#else
#include "../../M2M/QNICE/monitor/fat32_wglue.asm"
#include "../../M2M/QNICE/monitor/fat32_write.asm"
#include "../../M2M/QNICE/monitor/fat32_wfile.asm"
CD_PREP_X       RBRA    CD_PREP, 1
#include "cdimage.asm"
#include "cdimage_sel.asm"
#endif

; ----------------------------------------------------------------------------
; END_OF_ROM must stay the last ROM item (make_rom.sh checks it); the code
; banks follow it
; ----------------------------------------------------------------------------

END_OF_ROM      .DW 0

#ifdef RELEASE
                .ORG    0x9000                  ; the code window (.ORG takes no symbol)
                .DW     0x4B00                  ; bank 0: BANK_F32W
#include "../../M2M/QNICE/monitor/fat32_write.asm"

                .ORG    0x9000
                .DW     0x4B01                  ; bank 1: BANK_F32F
#include "../../M2M/QNICE/monitor/fat32_wfile.asm"

                .ORG    0x9000
                .DW     0x4B02                  ; bank 2: BANK_CDI
#include "cdimage.asm"
#include "cdimage_sel.asm"
#endif

; ----------------------------------------------------------------------------
; Variables: Need to be located in RAM
; ----------------------------------------------------------------------------

#ifdef RELEASE
                .ORG    0xA000                  ; RAM starts at 0xA000: the 4k device
                                                ; window takes 0x8000-0x8FFF (M2M-UPSTREAM
                                                ; rom-32k), the code window 0x9000-0x9FFF
                                                ; (code-banks)
#endif

#include "../../M2M/rom/shell_vars.asm"

; PREP_START's file handle for the BIOS ROMs
PC_ROM_FILE     .BLOCK  FAT32$FDH_STRUCT_SIZE
BPT_SUM         .BLOCK  2                       ; its sums (bios_patch.asm)

; DISK_AUTO_NAME's auto-mounted paths per unit (0: none), for DAN_FLUSH
DAN_PEND        .BLOCK  4
MT32_FAIL       .BLOCK  1                       ; MT32_CHECK: the choice whose load
                                                ; failed (0: none)
MT32_TDEV       .BLOCK  1                       ; MT32_FILE: the device it fills
MT32_SKIP       .BLOCK  1                       ; MT32_FILE: 64 KB units to skip
; HDD_REM_FILE's and PREP_START's: the hard disk's path (the settings file's
; "hdd=")
HDD_PATH_MAX    .EQU    160
HDD_PATH        .BLOCK  HDD_PATH_MAX
; HANDLE_CORE_IO's serial command M: the path to mount
SER_PATH_MAX    .EQU    99
SER_PATH        .BLOCK  100
SER_N0          .BLOCK  100                     ; the mounted names per unit
SER_N1          .BLOCK  100                     ; (DISK_AUTO_NAME's pointers)
SER_N2          .BLOCK  100
SER_N3          .BLOCK  100

; SD_DIAG's text and the disk line kept around "<SD card info>" (sd_diag.asm):
; taken off the heap (HEAP_SIZE)
SDD_BUF         .BLOCK  320
SDD_LINE        .BLOCK  64                      ; SDD_LINE_MAX
SDD_SV_UNIT     .BLOCK  1                       ; its unit (0xFFFF: none)
SDD_SV_W        .BLOCK  1                       ; its words
SDD_SV_LDF      .BLOCK  1                       ; its "loaded" flag
SDD_DEVSEL      .BLOCK  2                       ; SAVE_DEVSEL's

; CD_PREP's (cdimage.asm)
#include "cdimage_vars.asm"

; The menu heap (Megamiga hard rule 11): the menu structure plus OPTM_HEAP;
; for this 133-line menu: 20 + 1268 item characters (a "\n" counts one) + 1 +
; 5 x 133 (the line arrays and the dependency array) + 1 + (9 submenus + 4
; manual loads + 1) x 26 (SCR$OSM_O_DX) = 2319 words (the 128-line one before
; the CRT menu's "SVGA scanlines": 2261; the 122-line one before
; the CRT menu's "Brightness": 2195; the 114-line one before
; the "Mouse" submenu: 2067; the 113-line one before
; 640x480 and 576p: 2045; 2048 before the CRT menu's MEGA65 modes, the whole
; 2048 heap before it grew to 2112; 2029 before "Reset mixer levels" took the
; Sound submenu's line 88, a rule before; the 108-line one before
; "MT-32 output": 1970; the 103-line one before "MT-32 model":
; 1898; the 102-line one before "ET4000/W32i": 1874; the 94-line one before the joystick's
; "Axes": 1775; the 93-line one before "Network card":
; 1756; the 88-line one before the joystick's
; "Timing": 1707; the 82-line one before "GUS volume": 1642;
; the 75-line one with the Gravis
; Ultrasound switch: 1532; the 74-line one before it: 1508; the 73-line
; one before 1280x960: 1483; the
; 95-line one with Custom: 1863; the
; 85-line one before the CRT presets:
; 1675; the 73-line one before the CRT emulation:
; 1460; the 72-line one before "CRT": 1450; the
; 64-line one before "Boot": 1292; the
; 63-line "Internal drive" one: 1268; the
; 61-line "Drive sounds" one: 1230; the
; 54-line one before it: 1100; the 53-line one before the joystick's "Off":
; 1081). The Shell checks it when the menu first opens
; (ERR_FATAL_HEAP1/2; with 768, the 38-line menu was 13 short: "Heap
; corruption", error code 000D; with 832, the 46-line one 107: 006B; the
; 46-line one needed 939 of 960, before the "Refresh" submenu).
; The rest of the heap is the file browser's.
MENU_HEAP_SIZE  .EQU 2368

#ifndef RELEASE
HEAP_SIZE       .EQU 0
HEAP            .BLOCK 1
#else
; HEAP + MENU_HEAP_SIZE + HEAP_SIZE must stay below VAR$STACK_START -
; STACK_SIZE (check HEAP and VAR$STACK_START in m2m-rom.lis)
HEAP_SIZE       .EQU 17240                      ; (17304 before MENU_HEAP_SIZE
                                                ; grew by 64 to 2368: the same
                                                ; end; 17368 before MENU_HEAP_SIZE
                                                ; grew by 64 to 2304: the same
                                                ; end; 17496 before MENU_HEAP_SIZE
                                                ; grew by 128 to 2240: the same
                                                ; end; 17560 before MENU_HEAP_SIZE
                                                ; grew by 64 to 2112: the same
                                                ; end; 17624 before MENU_HEAP_SIZE
                                                ; grew by 64 to 2048: the same
                                                ; end; 17626 before MT32_TDEV and
                                                ; MT32_SKIP took two words: the same
                                                ; end; 17691 before MENU_HEAP_SIZE
                                                ; grew by 64 to 1984 and MT32_FAIL
                                                ; took a word: the same end;
                                                ; 17819 before MENU_HEAP_SIZE
                                                ; grew by 128 to 1920: the same end;
                                                ; 17883 before MENU_HEAP_SIZE
                                                ; grew by 64 to 1792: the same end;
                                                ; 17947 before MENU_HEAP_SIZE
                                                ; grew by 64 to 1728: the same end;
                                                ; 18075 before MENU_HEAP_SIZE
HEAP            .BLOCK 1                        ; grew by 128 to 1664: the same
                                                ; end; 18656 before it grew by
                                                ; 128: the same end;
                                                ; 18528 before sd_diag.asm's 389;
                                                ; 18139 before MENU_HEAP_SIZE grew
                                                ; by 224; 17915 before it grew by
                                                ; 192; 17723 before it shrank to
                                                ; 1504; 18107 before 1536)

                .ORG    0xFED0                  ; as Megamiga: the FAT32 write layer's
                                                ; larger device handle (main_vars.asm)
#endif

STACK_SIZE      .EQU    1536
B_STACK_SIZE    .EQU    768

#include "../../M2M/rom/main_vars.asm"

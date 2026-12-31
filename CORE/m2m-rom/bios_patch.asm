; ****************************************************************************
; z486 for MEGA65: a sync check for the system BIOS's mouse handler, a dated
; ID string, and a RAM clear at every normal POST
;
; z486_MiSTer's system BIOS (verilator/boot0.rom, the Bochs BIOS of 2017)
; files the mouse's bytes by position in its IRQ12 handler (F000:51B8): a byte
; goes to EBDA 28h + the position (EBDA 26h), and after the third the handler
; calls the driver and starts over. Nothing checks a packet's first byte (bit 3
; is set in it), so one lost byte puts every packet after it one position off
; for good: the pointer jumps between the screen edges until the driver
; initialises the mouse again (INT 15h C205). A byte gets lost when a program
; resets the mouse driver (INT 33h 0) while a packet is on its way: the
; driver's commands to the mouse (INT 15h C200, C202) drop the rest of it (I/O
; trace: Phantasmagoria and EDIT, 2026-11-03). A real mouse does the same.
;
; When /z486/boot0.rom is that file (64 KB, BPT_S1 and BPT_S2), BIOS_PATCH
; changes its copy in HyperRAM before the PC starts: at F000:5209 the handler
; calls F000:E000 (filler up to the POST entry at E05B), which does what the 8
; bytes there did (the position into [bp-2]) and then drops a byte at position
; 0 without bit 3, as other BIOSes and mouse drivers do. The packets fall back
; into step within a few. It also writes "(C)1991, Bochs BIOS for z486." at
; F000:D800 (filler too): SpeedSys 4.78 scans the BIOS for "198x"/"199x"
; followed by ',', '-' or ' ' to show its name, and when there is none it
; leaves its scan without its POP DS and later sorts its timing samples in ROM,
; forever (the Bochs BIOS has only "(c) 2001-2017"). And at every normal POST
; (shutdown status 0, 0Dh and up; the 05h/0Ah..0Ch returns jump away before it)
; it clears conventional memory, a z486 compatibility choice: the Bochs BIOS
; has no memory test, so every reset kept RAM as it was. OS/2's OS2BOOT reads
; with INT 13h AH=42h when it finds 'I13X' at 3000:0000, which an OS/2 that ran
; before leaves there, and the Bochs BIOS has no AH=42h on the boot CD's El
; Torito floppy: SYS02025, printed from DS=3000 as garbage. Warm boots are
; cleared too (real BIOSes often skip their test there): OS/2 Setup's own
; restarts must find it gone. At F000:E0BD, where the POST zeroes the BIOS data
; area, it calls F000:E020 (filler), which does that, then zeroes
; 0000:0500..FBFF (below the POST's stack at 0000:FFFE) and 1000:0000..9000:FFFF
; (the EBDA is built later); it leaves DS, SS, BX, DX and IF as they were, and
; ES = AX = 0, CX = 0, DI = 500h, DF = 0 as the code after it expects. Any
; other BIOS file stays as it is.
; tools/bios_patch.py makes BPT_S1, BPT_S2 and BPT_TAB from the file (--check
; compares, --dis shows the patched code); test/bios_run.sh runs this in the
; QNICE emulator.
;
; W32_PATCH does the same for the ET4000/W32i's BIOS (the menu's
; "ET4000/W32i": /z486/w32i.rom, 86Box's ET4KW32I.VBI, the AXIS card's, 32 KB at
; C000:0000, which is not ours to ship): it offers VESA 116h and 117h (1024x768
; at 32K and 64K colours), which the card's BIOS lists but turns down. Its
; 4F01h calls a stub for modes with 2048 bytes a line, C000:76EE "or al,1;
; ret", whose ZF=0 marks them unsupported: it becomes "cmp al,al" (ZF=1). Its
; hicolor call (INT 10h AX=10F0h, which 4F02h uses for 116h/117h with the Tseng
; mode 38h) takes only the modes 13h, 2Dh, 2Eh, 2Fh and 30h: at C000:7686 a
; jump to C000:7C00 (filler, FFh) adds 38h with 2 MB of video memory (memory
; code 4) and goes on as for 30h, whose code already treats modes above 30h
; (it doubles the CRTC's horizontal timings; with z486's 60 Hz retiming the PC
; side then runs at about 30 Hz, the HDMI picture at its own rate). The last
; byte keeps the sum at 0. It also makes the BIOS VESA 2.0 with a linear
; framebuffer at 64 MB, where z486's W32i decodes the window (CR30 = 10h):
; 4F00h says 2.0 and fills the 2.0 fields (C000:7C20), 4F01h gives packed-pixel
; and direct-colour modes the linear bit and PhysBasePtr 0400_0000h
; (C000:7C40), and 4F02h takes BX bit 14 and then turns the window on
; (C000:7C70: CR30 = 10h, CR36 bit 4). Its 4Fxxh dispatcher gets a new table
; (C000:7CA0) for 4F09h, the VESA 2.0 palette (C000:7CD0), and 4F07h's BL=80h
; (the display start at the vertical retrace, C000:7CC0), which the BIOS took
; as "get": Quake's page flips. 4F0Ah (C000:7D40) returns VESA 2.0's protected
; mode interface, a table and 32-bit code at C000:7D60 (tools/w32_pmi.asm):
; The Eleventh Hour calls it. 4F00h copies the mode list into the caller's
; block at offset 22h and points VideoModePtr there (C000:7E60), as VESA 2.0
; BIOSes may: OPENSTEP 4.2 Patch 4's booter reads the list at VideoModePtr as
; a flat address and said "VESA not available". tools/w32_bios_patch.py makes
; W32_S1, W32_S2 and W32_TAB from the file (--check compares, --dis shows the
; code).
;
; PC_ROM_LOAD calls BPT_CLR, then BPT_ADD with every word it loads; BIOS_PATCH
; and W32_PATCH write through BPT_POKE (the includer's: R8 = 4K window, R9 =
; the word in it, R10 = the new word). BPT_SUM (2 words) is the includer's RAM.
; ****************************************************************************

BPT_S1          .EQU    0x9D49
BPT_S2          .EQU    0x3527
W32_S1          .EQU    0x2BFD
W32_S2          .EQU    0xF764

; BPT_CLR: zeroes the sums
BPT_CLR         INCRB
                MOVE    BPT_SUM, R0
                MOVE    0, @R0++
                MOVE    0, @R0
                DECRB
                RET

; BPT_ADD: adds the word R8 to the sums: S1 += R8, S2 += S1
BPT_ADD         INCRB
                MOVE    BPT_SUM, R0
                ADD     R8, @R0
                MOVE    @R0++, R1
                ADD     R1, @R0
                DECRB
                RET

; BIOS_PATCH: R8 = the system BIOS's file handle, the file just loaded.
; W32_PATCH: R8 = the VGA BIOS's file handle, the file just loaded.
; Output: R8 = 1: patched, 0: another file. R9, R10 preserved.
BIOS_PATCH      INCRB
                MOVE    BPT_D_BOOT0, R6
                RBRA    _BPT_APPLY, 1
W32_PATCH       INCRB
                MOVE    BPT_D_W32I, R6
_BPT_APPLY      MOVE    R8, R0                  ; R6: size high, low, the two
                ADD     FAT32$FDH_SIZE_HI, R0   ; sums, then the table
                MOVE    R8, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                XOR     R8, R8
                CMP     @R6++, @R0
                RBRA    _BPT_RET, !Z
                CMP     @R6++, @R1
                RBRA    _BPT_RET, !Z
                MOVE    BPT_SUM, R0
                CMP     @R6++, @R0++
                RBRA    _BPT_RET, !Z
                CMP     @R6++, @R0
                RBRA    _BPT_RET, !Z

                MOVE    R9, R4
                MOVE    R10, R5
                MOVE    R6, R0
_BPT_NEXT       MOVE    @R0++, R8               ; the 4K window (0: the end)
                CMP     0, R8
                RBRA    _BPT_DONE, Z
                MOVE    @R0++, R9               ; the word in it
                MOVE    @R0++, R10              ; its new value
                RSUB    BPT_POKE, 1
                RBRA    _BPT_NEXT, 1
_BPT_DONE       MOVE    R4, R9
                MOVE    R5, R10
                MOVE    1, R8
_BPT_RET        DECRB
                RET

; (4K window, word in it, new word): F000:5208..5211 (the call, five NOPs),
; F000:D800..D81D (the ID string), F000:E000..E015 (the check), F000:E020..E049
; (the RAM clear) and F000:E0BC..E0C5 (its call, six NOPs), from
; tools/bios_patch.py; before it the file's size (64 KB) and sums
BPT_D_BOOT0     .DW     1, 0, BPT_S1, BPT_S2
BPT_TAB         .DW     0x01FA, 0x0904, 0xE8FD
                .DW     0x01FA, 0x0905, 0x8DF4
                .DW     0x01FA, 0x0906, 0x9090
                .DW     0x01FA, 0x0907, 0x9090
                .DW     0x01FA, 0x0908, 0x8A90
                .DW     0x01FE, 0x0C00, 0x4328
                .DW     0x01FE, 0x0C01, 0x3129
                .DW     0x01FE, 0x0C02, 0x3939
                .DW     0x01FE, 0x0C03, 0x2C31
                .DW     0x01FE, 0x0C04, 0x4220
                .DW     0x01FE, 0x0C05, 0x636F
                .DW     0x01FE, 0x0C06, 0x7368
                .DW     0x01FE, 0x0C07, 0x4220
                .DW     0x01FE, 0x0C08, 0x4F49
                .DW     0x01FE, 0x0C09, 0x2053
                .DW     0x01FE, 0x0C0A, 0x6F66
                .DW     0x01FE, 0x0C0B, 0x2072
                .DW     0x01FE, 0x0C0C, 0x347A
                .DW     0x01FE, 0x0C0D, 0x3638
                .DW     0x01FE, 0x0C0E, 0x002E
                .DW     0x01FF, 0x0000, 0x468A
                .DW     0x01FF, 0x0001, 0x24FC
                .DW     0x01FF, 0x0002, 0x8807
                .DW     0x01FF, 0x0003, 0xFE46
                .DW     0x01FF, 0x0004, 0x0A75
                .DW     0x01FF, 0x0005, 0x46F6
                .DW     0x01FF, 0x0006, 0x08FF
                .DW     0x01FF, 0x0007, 0x0475
                .DW     0x01FF, 0x0008, 0xEC89
                .DW     0x01FF, 0x0009, 0xC35D
                .DW     0x01FF, 0x000A, 0x00C3
                .DW     0x01FF, 0x0010, 0x80B9
                .DW     0x01FF, 0x0011, 0xBF00
                .DW     0x01FF, 0x0012, 0x0400
                .DW     0x01FF, 0x0013, 0xF3FC
                .DW     0x01FF, 0x0014, 0xB9AB
                .DW     0x01FF, 0x0015, 0x7B80
                .DW     0x01FF, 0x0016, 0xABF3
                .DW     0x01FF, 0x0017, 0xBA52
                .DW     0x01FF, 0x0018, 0x1000
                .DW     0x01FF, 0x0019, 0xC28E
                .DW     0x01FF, 0x001A, 0xFF31
                .DW     0x01FF, 0x001B, 0x00B9
                .DW     0x01FF, 0x001C, 0xF380
                .DW     0x01FF, 0x001D, 0x80AB
                .DW     0x01FF, 0x001E, 0x10C6
                .DW     0x01FF, 0x001F, 0xFE80
                .DW     0x01FF, 0x0020, 0x72A0
                .DW     0x01FF, 0x0021, 0x5AEF
                .DW     0x01FF, 0x0022, 0xC08E
                .DW     0x01FF, 0x0023, 0x00BF
                .DW     0x01FF, 0x0024, 0xC305
                .DW     0x01FF, 0x005E, 0xE8C0
                .DW     0x01FF, 0x005F, 0xFF60
                .DW     0x01FF, 0x0060, 0x9090
                .DW     0x01FF, 0x0061, 0x9090
                .DW     0x01FF, 0x0062, 0x9090
                .DW     0

; (4K window, word in it, new word) for the W32i's BIOS at C000:0000 (window
; 0x01E0): its VESA version (C000:5668), the jumps from 4F00h, 4F01h and 4F02h
; (C000:5688, 5B4E, 5BD8), 4F02h's mask (C000:5B9F), the 4Fxxh dispatcher's
; limit and table (C000:560F, 561B), the jump to 7C00 (two NOPs) at
; C000:7686..768B, C000:76EE (cmp al,al), C000:7C00..7C13 (mode 38h),
; C000:7C20..7E55 (VESA 2.0), C000:7E60..7E83 (4F00h's mode list) and the sum
; byte at C000:7FFF, from
; tools/w32_bios_patch.py; before it the file's size (32 KB) and sums
BPT_D_W32I      .DW     0, 0x8000, W32_S1, W32_S2
W32_TAB         .DW     0x01E2, 0x0B07, 0x0B3C
                .DW     0x01E2, 0x0B0D, 0xA0A4
                .DW     0x01E2, 0x0B0E, 0x3C7C
                .DW     0x01E2, 0x0B34, 0x0200
                .DW     0x01E2, 0x0B44, 0x95E9
                .DW     0x01E2, 0x0B45, 0xE925
                .DW     0x01E2, 0x0DA7, 0xEFE9
                .DW     0x01E2, 0x0DA8, 0xE920
                .DW     0x01E2, 0x0DCF, 0x3FE4
                .DW     0x01E2, 0x0DEC, 0x95E9
                .DW     0x01E2, 0x0DED, 0xE920
                .DW     0x01E3, 0x0B43, 0x77E9
                .DW     0x01E3, 0x0B44, 0x9005
                .DW     0x01E3, 0x0B45, 0xB190
                .DW     0x01E3, 0x0B77, 0xC03A
                .DW     0x01E3, 0x0E00, 0x383C
                .DW     0x01E3, 0x0E01, 0x0575
                .DW     0x01E3, 0x0E02, 0x04B1
                .DW     0x01E3, 0x0E03, 0x88E9
                .DW     0x01E3, 0x0E04, 0x80FA
                .DW     0x01E3, 0x0E05, 0x02FD
                .DW     0x01E3, 0x0E06, 0x0373
                .DW     0x01E3, 0x0E07, 0xD6E9
                .DW     0x01E3, 0x0E08, 0xE9FA
                .DW     0x01E3, 0x0E09, 0xFA77
                .DW     0x01E3, 0x0E10, 0x00B8
                .DW     0x01E3, 0x0E11, 0xAB01
                .DW     0x01E3, 0x0E12, 0x03B9
                .DW     0x01E3, 0x0E13, 0xB800
                .DW     0x01E3, 0x0E14, 0x55EA
                .DW     0x01E3, 0x0E15, 0x8CAB
                .DW     0x01E3, 0x0E16, 0xABC8
                .DW     0x01E3, 0x0E17, 0xF7E2
                .DW     0x01E3, 0x0E18, 0x2DE9
                .DW     0x01E3, 0x0E19, 0xFF02
                .DW     0x01E3, 0x0E20, 0xF626
                .DW     0x01E3, 0x0E21, 0x0105
                .DW     0x01E3, 0x0E22, 0x1C74
                .DW     0x01E3, 0x0E23, 0x8A26
                .DW     0x01E3, 0x0E24, 0x1B45
                .DW     0x01E3, 0x0E25, 0x043C
                .DW     0x01E3, 0x0E26, 0x0474
                .DW     0x01E3, 0x0E27, 0x063C
                .DW     0x01E3, 0x0E28, 0x1075
                .DW     0x01E3, 0x0E29, 0x8026
                .DW     0x01E3, 0x0E2A, 0x800D
                .DW     0x01E3, 0x0E2B, 0xC726
                .DW     0x01E3, 0x0E2C, 0x2845
                .DW     0x01E3, 0x0E2D, 0x0000
                .DW     0x01E3, 0x0E2E, 0xC726
                .DW     0x01E3, 0x0E2F, 0x2A45
                .DW     0x01E3, 0x0E30, 0x0400
                .DW     0x01E3, 0x0E31, 0x4FB8
                .DW     0x01E3, 0x0E32, 0xE900
                .DW     0x01E3, 0x0E33, 0x8DE3
                .DW     0x01E3, 0x0E38, 0xEC8B
                .DW     0x01E3, 0x0E39, 0x468B
                .DW     0x01E3, 0x0E3A, 0xF604
                .DW     0x01E3, 0x0E3B, 0x40C4
                .DW     0x01E3, 0x0E3C, 0x1874
                .DW     0x01E3, 0x0E3D, 0xC4F6
                .DW     0x01E3, 0x0E3E, 0x7401
                .DW     0x01E3, 0x0E3F, 0xBA13
                .DW     0x01E3, 0x0E40, 0x03D4
                .DW     0x01E3, 0x0E41, 0x30B0
                .DW     0x01E3, 0x0E42, 0x42EE
                .DW     0x01E3, 0x0E43, 0x10B0
                .DW     0x01E3, 0x0E44, 0x4AEE
                .DW     0x01E3, 0x0E45, 0x36B0
                .DW     0x01E3, 0x0E46, 0x42EE
                .DW     0x01E3, 0x0E47, 0x0CEC
                .DW     0x01E3, 0x0E48, 0xEE10
                .DW     0x01E3, 0x0E49, 0x4FB8
                .DW     0x01E3, 0x0E4A, 0xE900
                .DW     0x01E3, 0x0E4B, 0x8DB3
                .DW     0x01E3, 0x0E50, 0x5674
                .DW     0x01E3, 0x0E51, 0x5AC1
                .DW     0x01E3, 0x0E52, 0x5B99
                .DW     0x01E3, 0x0E53, 0x5BDE
                .DW     0x01E3, 0x0E54, 0x5C70
                .DW     0x01E3, 0x0E55, 0x5DD7
                .DW     0x01E3, 0x0E56, 0x5F2E
                .DW     0x01E3, 0x0E57, 0x7CC0
                .DW     0x01E3, 0x0E58, 0x620F
                .DW     0x01E3, 0x0E59, 0x7CD0
                .DW     0x01E3, 0x0E5A, 0x7D40
                .DW     0x01E3, 0x0E60, 0xFB80
                .DW     0x01E3, 0x0E61, 0x7580
                .DW     0x01E3, 0x0E62, 0x3202
                .DW     0x01E3, 0x0E63, 0xE9DB
                .DW     0x01E3, 0x0E64, 0xE37B
                .DW     0x01E3, 0x0E68, 0xFB80
                .DW     0x01E3, 0x0E69, 0x7580
                .DW     0x01E3, 0x0E6A, 0x5211
                .DW     0x01E3, 0x0E6B, 0xDABA
                .DW     0x01E3, 0x0E6C, 0xEC03
                .DW     0x01E3, 0x0E6D, 0x08A8
                .DW     0x01E3, 0x0E6E, 0xFB75
                .DW     0x01E3, 0x0E6F, 0xA8EC
                .DW     0x01E3, 0x0E70, 0x7408
                .DW     0x01E3, 0x0E71, 0x5AFB
                .DW     0x01E3, 0x0E72, 0x0FEB
                .DW     0x01E3, 0x0E73, 0xDB0A
                .DW     0x01E3, 0x0E74, 0x0B74
                .DW     0x01E3, 0x0E75, 0xFB80
                .DW     0x01E3, 0x0E76, 0x7401
                .DW     0x01E3, 0x0E77, 0xB828
                .DW     0x01E3, 0x0E78, 0x014F
                .DW     0x01E3, 0x0E79, 0x56E9
                .DW     0x01E3, 0x0E7A, 0x8A8D
                .DW     0x01E3, 0x0E7B, 0xBAC2
                .DW     0x01E3, 0x0E7C, 0x03C8
                .DW     0x01E3, 0x0E7D, 0x42EE
                .DW     0x01E3, 0x0E7E, 0x13E3
                .DW     0x01E3, 0x0E7F, 0x8A26
                .DW     0x01E3, 0x0E80, 0x0245
                .DW     0x01E3, 0x0E81, 0x26EE
                .DW     0x01E3, 0x0E82, 0x458A
                .DW     0x01E3, 0x0E83, 0xEE01
                .DW     0x01E3, 0x0E84, 0x8A26
                .DW     0x01E3, 0x0E85, 0xEE05
                .DW     0x01E3, 0x0E86, 0xC783
                .DW     0x01E3, 0x0E87, 0xE204
                .DW     0x01E3, 0x0E88, 0xB8ED
                .DW     0x01E3, 0x0E89, 0x004F
                .DW     0x01E3, 0x0E8A, 0x34E9
                .DW     0x01E3, 0x0E8B, 0x8A8D
                .DW     0x01E3, 0x0E8C, 0xBAC2
                .DW     0x01E3, 0x0E8D, 0x03C7
                .DW     0x01E3, 0x0E8E, 0x42EE
                .DW     0x01E3, 0x0E8F, 0xE342
                .DW     0x01E3, 0x0E90, 0xECF0
                .DW     0x01E3, 0x0E91, 0x8826
                .DW     0x01E3, 0x0E92, 0x0245
                .DW     0x01E3, 0x0E93, 0x26EC
                .DW     0x01E3, 0x0E94, 0x4588
                .DW     0x01E3, 0x0E95, 0xEC01
                .DW     0x01E3, 0x0E96, 0x8826
                .DW     0x01E3, 0x0E97, 0x2605
                .DW     0x01E3, 0x0E98, 0x45C6
                .DW     0x01E3, 0x0E99, 0x0003
                .DW     0x01E3, 0x0E9A, 0xC783
                .DW     0x01E3, 0x0E9B, 0xE204
                .DW     0x01E3, 0x0E9C, 0xEBE8
                .DW     0x01E3, 0x0E9D, 0xFFD6
                .DW     0x01E3, 0x0EA0, 0xDB0A
                .DW     0x01E3, 0x0EA1, 0x1575
                .DW     0x01E3, 0x0EA2, 0xEC8B
                .DW     0x01E3, 0x0EA3, 0x46C7
                .DW     0x01E3, 0x0EA4, 0xF602
                .DW     0x01E3, 0x0EA5, 0x8C00
                .DW     0x01E3, 0x0EA6, 0x084E
                .DW     0x01E3, 0x0EA7, 0x46C7
                .DW     0x01E3, 0x0EA8, 0x600A
                .DW     0x01E3, 0x0EA9, 0xB87D
                .DW     0x01E3, 0x0EAA, 0x004F
                .DW     0x01E3, 0x0EAB, 0xF2E9
                .DW     0x01E3, 0x0EAC, 0xB88C
                .DW     0x01E3, 0x0EAD, 0x014F
                .DW     0x01E3, 0x0EAE, 0xECE9
                .DW     0x01E3, 0x0EAF, 0xFF8C
                .DW     0x01E3, 0x0EB0, 0x001A
                .DW     0x01E3, 0x0EB1, 0x0067
                .DW     0x01E3, 0x0EB2, 0x00AA
                .DW     0x01E3, 0x0EB3, 0x0008
                .DW     0x01E3, 0x0EB4, 0x03CB
                .DW     0x01E3, 0x0EB5, 0x03CD
                .DW     0x01E3, 0x0EB6, 0x03C8
                .DW     0x01E3, 0x0EB7, 0x03C9
                .DW     0x01E3, 0x0EB8, 0x03D4
                .DW     0x01E3, 0x0EB9, 0x03D5
                .DW     0x01E3, 0x0EBA, 0x03DA
                .DW     0x01E3, 0x0EBD, 0xFF84
                .DW     0x01E3, 0x0EBE, 0x4475
                .DW     0x01E3, 0x0EBF, 0x5152
                .DW     0x01E3, 0x0EC0, 0xD188
                .DW     0x01E3, 0x0EC1, 0xCDBA
                .DW     0x01E3, 0x0EC2, 0x0003
                .DW     0x01E3, 0x0EC3, 0xEC00
                .DW     0x01E3, 0x0EC4, 0xC588
                .DW     0x01E3, 0x0EC5, 0xDB84
                .DW     0x01E3, 0x0EC6, 0x1775
                .DW     0x01E3, 0x0EC7, 0xE580
                .DW     0x01E3, 0x0EC8, 0x88F0
                .DW     0x01E3, 0x0EC9, 0x24C8
                .DW     0x01E3, 0x0ECA, 0x080F
                .DW     0x01E3, 0x0ECB, 0xEEE8
                .DW     0x01E3, 0x0ECC, 0xCBB2
                .DW     0x01E3, 0x0ECD, 0x24EC
                .DW     0x01E3, 0x0ECE, 0xC0F0
                .DW     0x01E3, 0x0ECF, 0x04E9
                .DW     0x01E3, 0x0ED0, 0xC808
                .DW     0x01E3, 0x0ED1, 0xEBEE
                .DW     0x01E3, 0x0ED2, 0x8016
                .DW     0x01E3, 0x0ED3, 0x0FE5
                .DW     0x01E3, 0x0ED4, 0xC888
                .DW     0x01E3, 0x0ED5, 0xE0C0
                .DW     0x01E3, 0x0ED6, 0x0804
                .DW     0x01E3, 0x0ED7, 0xEEE8
                .DW     0x01E3, 0x0ED8, 0xCBB2
                .DW     0x01E3, 0x0ED9, 0x24EC
                .DW     0x01E3, 0x0EDA, 0x800F
                .DW     0x01E3, 0x0EDB, 0xF0E1
                .DW     0x01E3, 0x0EDC, 0xC808
                .DW     0x01E3, 0x0EDD, 0x59EE
                .DW     0x01E3, 0x0EDE, 0x665A
                .DW     0x01E3, 0x0EDF, 0x4FB8
                .DW     0x01E3, 0x0EE0, 0xC300
                .DW     0x01E3, 0x0EE1, 0xB866
                .DW     0x01E3, 0x0EE2, 0x014F
                .DW     0x01E3, 0x0EE3, 0x52C3
                .DW     0x01E3, 0x0EE4, 0x5351
                .DW     0x01E3, 0x0EE5, 0xD788
                .DW     0x01E3, 0x0EE6, 0xC3F6
                .DW     0x01E3, 0x0EE7, 0x7480
                .DW     0x01E3, 0x0EE8, 0xBA0F
                .DW     0x01E3, 0x0EE9, 0x03DA
                .DW     0x01E3, 0x0EEA, 0x0000
                .DW     0x01E3, 0x0EEB, 0xA8EC
                .DW     0x01E3, 0x0EEC, 0x7508
                .DW     0x01E3, 0x0EED, 0xECFB
                .DW     0x01E3, 0x0EEE, 0x08A8
                .DW     0x01E3, 0x0EEF, 0xFB74
                .DW     0x01E3, 0x0EF0, 0xD4BA
                .DW     0x01E3, 0x0EF1, 0x0003
                .DW     0x01E3, 0x0EF2, 0xB000
                .DW     0x01E3, 0x0EF3, 0xEE0D
                .DW     0x01E3, 0x0EF4, 0x8842
                .DW     0x01E3, 0x0EF5, 0xEEC8
                .DW     0x01E3, 0x0EF6, 0xB04A
                .DW     0x01E3, 0x0EF7, 0xEE0C
                .DW     0x01E3, 0x0EF8, 0x8842
                .DW     0x01E3, 0x0EF9, 0xEEE8
                .DW     0x01E3, 0x0EFA, 0xB04A
                .DW     0x01E3, 0x0EFB, 0xEE33
                .DW     0x01E3, 0x0EFC, 0xEC42
                .DW     0x01E3, 0x0EFD, 0xF024
                .DW     0x01E3, 0x0EFE, 0xE780
                .DW     0x01E3, 0x0EFF, 0x080F
                .DW     0x01E3, 0x0F00, 0xEEF8
                .DW     0x01E3, 0x0F01, 0x595B
                .DW     0x01E3, 0x0F02, 0x665A
                .DW     0x01E3, 0x0F03, 0x4FB8
                .DW     0x01E3, 0x0F04, 0xC300
                .DW     0x01E3, 0x0F05, 0xC3F6
                .DW     0x01E3, 0x0F06, 0x757F
                .DW     0x01E3, 0x0F07, 0x5242
                .DW     0x01E3, 0x0F08, 0x5751
                .DW     0x01E3, 0x0F09, 0xC3F6
                .DW     0x01E3, 0x0F0A, 0x7480
                .DW     0x01E3, 0x0F0B, 0x5211
                .DW     0x01E3, 0x0F0C, 0xDABA
                .DW     0x01E3, 0x0F0D, 0x0003
                .DW     0x01E3, 0x0F0E, 0xEC00
                .DW     0x01E3, 0x0F0F, 0x08A8
                .DW     0x01E3, 0x0F10, 0xFB75
                .DW     0x01E3, 0x0F11, 0xA8EC
                .DW     0x01E3, 0x0F12, 0x7408
                .DW     0x01E3, 0x0F13, 0x5AFB
                .DW     0x01E3, 0x0F14, 0xD088
                .DW     0x01E3, 0x0F15, 0xC8BA
                .DW     0x01E3, 0x0F16, 0x0003
                .DW     0x01E3, 0x0F17, 0xEE00
                .DW     0x01E3, 0x0F18, 0x0F42
                .DW     0x01E3, 0x0F19, 0xC9B7
                .DW     0x01E3, 0x0F1A, 0x13E3
                .DW     0x01E3, 0x0F1B, 0x8A26
                .DW     0x01E3, 0x0F1C, 0x0247
                .DW     0x01E3, 0x0F1D, 0x26EE
                .DW     0x01E3, 0x0F1E, 0x478A
                .DW     0x01E3, 0x0F1F, 0xEE01
                .DW     0x01E3, 0x0F20, 0x8A26
                .DW     0x01E3, 0x0F21, 0xEE07
                .DW     0x01E3, 0x0F22, 0xC783
                .DW     0x01E3, 0x0F23, 0xE204
                .DW     0x01E3, 0x0F24, 0x5FED
                .DW     0x01E3, 0x0F25, 0x5A59
                .DW     0x01E3, 0x0F26, 0xB866
                .DW     0x01E3, 0x0F27, 0x004F
                .DW     0x01E3, 0x0F28, 0x66C3
                .DW     0x01E3, 0x0F29, 0x4FB8
                .DW     0x01E3, 0x0F2A, 0xC301
                .DW     0x01E3, 0x0F30, 0xC526
                .DW     0x01E3, 0x0F31, 0xEC75
                .DW     0x01E3, 0x0F32, 0x8926
                .DW     0x01E3, 0x0F33, 0xEC7D
                .DW     0x01E3, 0x0F34, 0x8C26
                .DW     0x01E3, 0x0F35, 0xEE45
                .DW     0x01E3, 0x0F36, 0x6EB9
                .DW     0x01E3, 0x0F37, 0xAD00
                .DW     0x01E3, 0x0F38, 0x3DAB
                .DW     0x01E3, 0x0F3A, 0x0874
                .DW     0x01E3, 0x0F3B, 0xF7E2
                .DW     0x01E3, 0x0F3C, 0xC726
                .DW     0x01E3, 0x0F3D, 0xFE45
                .DW     0x01E3, 0x0F3F, 0x4FB8
                .DW     0x01E3, 0x0F40, 0xE900
                .DW     0x01E3, 0x0F41, 0x8BC7
                .DW     0x01E3, 0x0FFF, 0x1FFF
                .DW     0

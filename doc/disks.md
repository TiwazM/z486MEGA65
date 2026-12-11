# Disks

Part of [z486MEGA65](../README.md). The floppy, IDE and CD-ROM drives in hardware, and the SD card path behind them.

The menu's "Floppy A:", "Floppy B:", "Hard disk:" and "CD-ROM:" lines mount an
image file from the card, under any name; writes go to the file.

- **Floppies:** raw images of 360K, 720K, 1.2M, 1.44M or 2.88M; the size gives
  the geometry and the drive type in the CMOS. A floppy mounted while the PC
  runs is a disk change, as on a real drive, so disks can be swapped during an
  installation. The PC boots from A: when it holds a floppy, else from the
  hard disk (z486's default boot order, as on MiSTer).
- **Hard disk:** a raw image of any whole number of 512-byte sectors, up to
  4 GB less 512 bytes, the largest file FAT32 holds. The BIOS looks for disks
  only when the PC starts: after mounting one from the menu, "Reset the PC".
  It reads the size from IDENTIFY (LBA) and translates for DOS.
- **CD-ROM:** a disc image, any time: the drive is always there, the master
  of the second IDE channel (ports 170h/376h, IRQ 15), with or without a
  disc, and a new disc is a media change for the driver. The BIOS lists it
  ("IDE1 master: CD-ROM z486 MEGA65 CD-ROM"); MS-DOS 6.22 reads it with
  `DEVICE=OAKCDROM.SYS /D:MSCD001` and `MSCDEX /D:MSCD001` (tested on the
  board; OAKCDROM.SYS comes with Windows 98's boot disk). The image can be
  - an ISO (whole 2048-byte sectors, one data track);
  - a raw `.bin` (whole 2352-byte sectors, one data track, MODE1 or MODE2);
  - a `.cue` sheet with its files in the same folder: data and CD audio
    tracks, one file for all or one per track (`FILE ... BINARY`, `MOTOROLA`
    for big-endian audio, `WAVE`: PCM, 16-bit stereo, 44.1 kHz; MP3 and other
    compressed audio are refused: convert those tracks to WAVE or BIN),
    `TRACK` (`AUDIO`, `MODE1/2048`, `MODE1/2352`, `MODE2/2352`, `MODE2/2336`),
    `INDEX 00/01`, `PREGAP`, `POSTGAP`; at most 99 tracks, one session, 16K
    characters of cue text and 511 fragments for all its files together.
  Mount the `.cue` (the firmware, `cdimage.asm`, reads it and maps its files).
  **CD audio**: PLAY AUDIO (10, 12, MSF, TRACK/INDEX), PAUSE/RESUME, STOP and
  READ SUB-CHANNEL, as MSCDEX and games use them; the music goes through the
  Sound Blaster mixer's CD volume (and its CD output switches) and the drive's
  own volume (MODE SELECT page 0Eh, what a game's music slider sets through
  MSCDEX). As on a real drive, a READ (or SEEK) stops the music: games load
  their data first, or stop the music to load. A track's pregap that is in no
  file (`PREGAP`) plays as silence. `qmon.py cd` shows the disc's tracks and
  how the music goes.
- **Eject:** every folder of the file browser starts with `<No Disk>` (right
  after `<..>`): choosing it empties the drive. A mount lasts until the
  MEGA65 is switched off; only `/z486/floppy.img`, `/z486/hdd.img` and
  `/z486/cdrom.cue` (or `/z486/cdrom.iso`) come back by themselves.

An empty hard disk, on macOS (or `truncate -s 2G hdd.img` on Linux):

```bash
mkfile -n 2g hdd.img
```

On Windows, in PowerShell (or `fsutil file createnew hdd.img 2147483648` in a
Command Prompt, which may need "Run as administrator"):

```powershell
$f = [System.IO.File]::Create("$PWD\hdd.img"); $f.SetLength(2GB); $f.Close()
```

Copy it to the card as `/z486/hdd.img`, boot FreeDOS's boot floppy from A:,
and let the installer partition and format C: (it restarts the PC in between)
and install, swapping the floppies through the menu's "Floppy A:" line. To
start from C: afterwards, choose `<No Disk>` for A: and "Reset the PC".

Reads come in runs: one multi-block SD read (CMD18) for the sectors the PC
will read next (what an IDE command still wants, a track on a floppy), within
the image's extent, into a ring of 32 sectors. The PC's sector is answered as
soon as it is in, and the next ones come out of the ring; the card waits (its
clock stopped) while the ring is full, so a 64-sector DOS cluster is one SD
command. A read elsewhere ends the run. Before, every sector was an SD
command of its own, about 440 µs: Dr. Hardware measured 997 KB/s with 64 KB
blocks; with the runs 2989 KB/s (10 KB blocks: 1036 -> 2624 KB/s), the
average sector 456 -> 146 µs. Its access time stayed 6.1-6.2 ms. A CD-ROM
READ is one run too: its 2048-byte sectors are four of the image's.

Writes come in runs as well (2026-11-07). Before, every sector was an SD
write of its own (CMD24), and the card programmed each one before taking the
next: about 6 ms a sector on the board, 83 KB/s, over ten minutes for a 50 MB
game install. Now an IDE write command is one multi-block SD write (CMD25) of
its sectors, within the image's extent: `pc_mgmt` says how many sectors the
command still writes, the write buffer has four slots, a sector is answered
as soon as the next one has a free slot, and the card waits between blocks
(its clock stopped) until the PC has the next one. The command's last sector
is answered only once the whole run is on the card, so the command ends with
its data written. Any other request first lets the run write every sector it
has. A floppy still writes one sector at a time. `tb_ide.sv` checks runs of
1 to 64 sectors with a slow and a fast card, across two extents, with QNICE
taking the card and with an SD error in the middle, and a write the PC
abandons after 3 of 8 sectors: every block reaches the card once. On the
board a write is answered in about 50 us on average instead of 6.1 ms, and
copies compare equal with `fc /b`.

A sector read's DRQ and interrupt come at least 14.1 µs after the PC asked
for it (its command, or its read of the sector before's last word; issue 7).
With the sector copy at two clocks a word (November 2026) they came after
8.5 µs, and OS/2 Warp 4.52's IDE driver (IBM1S506) took the next interrupt
before it had left the one before, a level deeper each sector of a long READ
SECTORS, until its interrupt stack ran out: TRAP 0008 at every start. The
reporter measured a crash at up to 9.2 µs and none from 9.7 µs; 14.1 µs keeps
a margin. The least time is C_DEV_PC_CTL 0x0053 in units of 32 clocks
(0x1D at 66 MHz; 0 turns it off); it can be changed while the PC runs, e.g.
`qmon.py P0100000080530014` for 9.7 µs.
`tb_ide.sv` checks it (`GAP=n`: `run_disks.sh` passes it on): 15.0 µs at the
default, 8.8 µs with 0.

`tools/qmon.py disks` shows the sector counts, the time per sector and the SD
transfers (`disks clear` zeroes them, `disks watch 10` counts sectors per
second over 10 seconds).

Checked on the board with MS-DOS 6.22 (`fc /b` of a file against itself and
against fresh copies, 25,151 sectors read and 2,325 written): no wrong data,
no failed or repeated transfers.

The ring lost bits in block RAM (the cause, found in December 2026, is
below). The 7th Guest's videos broke up, it hung
now and then, and DOS said "Invalid COMMAND.COM" on its exit: now and then a
bit of a sector read came out wrong, near the end of the sector, in the
data's lower bits, a 1 more often than a 0. PIOTEST (below) found 1 to 1500
wrong sectors per GB, by where Vivado had put the ring's block RAMs (much the
most with one on RAMB36_X5Y37, which `CORE-impl.xdc` now leaves empty); the
ring's write port on the QNICE clock or on the PC's, its slots split over
two block RAMs by parity, did not help. A checksum per sector, as the engine
writes it into the ring and as `pc_mgmt` or `pc_cdrom` copies it out, caught
every one: the bits were stored wrong (copying the slot again never helped),
and a sector read again from the card came out right (1,390 of 1,390 in
2 GB). With the ring in LUT RAM, none in 1.7 GB, at the same supply and
temperature (the XADC: VCCINT and VCCBRAM within 0.01 V of 1.0 V, 52-59
degrees C). So the ring and the write buffer are LUT RAM (`disk_sd`'s
`G_LUTRAM`), and the checksums stay: a copy that does not match is read again
fresh from the card, twice at most, for the hard disk, the CD-ROM (its
2048-byte block again, as `ide.v`'s buffer only rewinds to its start) and
the floppies (checked before `floppy.v`'s FIFO gets the sector).
`qmon.py disks` counts them: copies that matched, copies that did not,
sectors read again fresh and how many of those came right.

Since test core v041n (2026-12-10) the ring is in block RAM again, but
with the block RAM's own ECC (`G_LUTRAM` = 2): 2048 words of 64 bits, each
with 8 check bits. The engine's bytes of a word are gathered as they come
and the word is written once, with its eighth byte (before: one write per
byte). One wrong bit in a word is put right as it is read; two are flagged,
and the checksum then asks for the sector again fresh, as before. The write
buffer stays in LUT RAM (nothing checks a sector on its way to the card).
`disk_sd` went from 6,088 LUTs (3,520 of them LUT RAM) to 2,313 and 4 more
block RAMs (out of context). `qmon.py disks` also counts the words read with
a bit put right and those with two wrong: storage flips show up there, a
byte the block RAM took in wrong would only show as a copy that did not
match. In simulation (`run_disks.sh` with `LUTRAM=2 ECC=37`, `ECC2=1009`:
bits injected into every 37th word written, two bits into every 1009th) every
single bit was put right with no failed copy, and every two-bit word came out
right on a fresh read. `G_LUTRAM` = 1 is the LUT RAM ring of v0.1 to v0.4.1.

On the board v041n still read wrong words: PIOTEST gave about 110 copies
per GB that did not match (every one right when read fresh), and the ECC
put right about 1.1 words per MB and flagged 0.9. The cause was a clock
crossing, not the block RAM. `a_slot`, the slot `pc_mgmt` reads from, is
a QNICE-clock register of the engine, and it went straight into the ring's
read address on the PC's clock; `CORE.xdc` only bounds that path's delay.
While it waits for the next sector `pc_mgmt` leaves its address at the
sector's last word with the read enabled, so when the engine moved `a_slot`
the block RAM saw its address change at any moment around its clock. A
7-series block RAM wants its address steady around the clock while it is
enabled, reads included; otherwise the word read is garbage and what is
stored can be hurt. That explains it all: the bits stored wrong, near the
end of a sector, how often by where the block RAM sat (the length of
`a_slot`'s path to it), and none in LUT RAM, which reads without a clock.
`w_fill`, the write buffer's slot `pc_mgmt` fills, went into the LUT RAM's
write address the same way (stable whenever `pc_mgmt` writes, but nothing
checked it). Since test core v041p both reach the PC's side only through
copies taken on its clock when it sees the engine's answer: every change of
either is answered, and `pc_mgmt` only reads or fills after that clock.
Vivado's clock-crossing report (`report_cdc` on v041o) found no other RAM
whose address, enable or write pins are fed from another clock, apart from
the framework's HyperRAM receive FIFO, which is clocked by the HyperRAM's
own strobe on purpose. v041o had also stopped reading the word the engine
writes on the same clock (`qmon.py disks`: "reads left out", 160 at boot);
that did not help on the board but stays as a safeguard. v041p on the board
(2026-12-11): PIOTEST ran 1,370 passes, about 5.5 GB with each of its four
ways of reading (REP INSW 3,476 KB/s, an IN loop 3,222, REP INSD 4,150, IN
compared in registers 4,144; both cards native at 50 MHz), 21.9 GB in all,
without a wrong byte; `qmon.py disks` over 13.8 GB of it: no copy that did
not match, no fresh read and no word with a wrong bit. (v041n's PIOTEST had
two wrong bytes in 340 MB of the IN-in-registers way, at a sector's end,
past the checksum; none in 5.5 GB of it since.)

An SD card that was used in SPI mode before z486 started stays in SPI mode
until it loses power: the MEGA65's own start-up reads the back card in SPI
mode when the internal slot is empty, MEGAFLASH reads both, and some cores
(MegaMac) only use SPI. Loading z486 does not power the card: the SD host's
native 4-bit bus then fails and it falls back to SPI at 25 MHz, which works but
makes the disks about 40 % slower (PIOTEST's REP INSW 1,982 instead of 3,270
KB/s). `<SD card info>` in the file browser (under each card on the list of the
cards) and `qmon.py disks` show each slot's bus (native 4-bit at 50 MHz, or
SPI); take the card out and put it back in once (or switch off) to bring it
back to the native bus. That works with the PC running from the card too (at a
DOS prompt, not while it writes): the disks carry on without a remount.

`tools/dos/` has the test programs, on `tools/dos/build/z486test.iso` for
the CD-ROM drive (`tools/dos/build.sh`, GNU as in the build image):
- `PIOTEST.COM`: from C:, reads `PIOPAT.BIN` (4 MB, it writes it when it is
  missing) straight from the IDE ports, past the BIOS and DOS, with REP
  INSW, single INs, REP INSD and INs compared in registers (nothing stored),
  pass after pass until a key. Each sector's bytes are its own: a wrong byte
  says whether it belongs to another sector (and which) or has bits flipped.
- `VTEST.COM`: the SVGA video memory through VESA's bank window, conventional
  RAM, XMS and reads through DOS (`CDPAT.BIN` on the CD; `VTEST W` writes it),
  with the timer at 10 kHz and Sound Blaster DMA running, as during a game.
- `CPUSPEED.COM [MHz] [F]`: the CPU's clocks per instruction in real mode (about
  30 integer kinds and 41 of the FPU, the PIT's counter 2 as the clock), beside a
  486's, and the MHz a speed test that times each one would report (64 unless
  given). A row well under 64 is an instruction z486 takes longer for than a
  486. `F` shows only the FPU's rows; all of them are more than a screen
  (`CPUSPEED > SPEED.TXT`).

`tools/floppy-packer.html`, a page that runs in any browser without a server,
packs files into a FAT12 floppy image of any of the five sizes, with DOS's
8.3 file names checked.

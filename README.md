# z486MEGA65

A port of [z486_MiSTer](https://github.com/nand2mario/z486_MiSTer), nand2mario's
486DX2-class PC built around the [z486](https://github.com/nand2mario/z486) CPU,
to the MEGA65 R6.

It runs at 66 MHz, boots DOS, Windows 3.11 to 98, OS/2 Warp 4 and Linux, and
plays games from the CD era. The current version is **v0.5** (see
[Releases](https://github.com/TiwazM/z486MEGA65/releases)).

## Features

**PC**
- z486 486DX2-class CPU at 66 MHz, with 16 KB + 16 KB L1 caches (instructions
  and data) and an x87 FPU. There is no L2 cache (its block RAM holds the
  Gravis Ultrasound's samples): the larger L1 is faster than the 8 KB + 8 KB
  with a 256 KB L2 of earlier versions (Dr. Hardware: Hardstones +2 %, memory
  throughput up to +29 %; Quake 8.0 fps against 7.9)
- 64 MB RAM (the R6's SDRAM)
- Turbo switch: CAPS LOCK slows the CPU to 33 MHz for games that run too fast

**Video**
- Tseng ET4000 SVGA, up to 1024x768 in 256 colours (Windows 3.11 included);
  High Color (32K and 64K colours) up to 1024x768 and True Color up to 800x600,
  through a HiColor DAC as Tseng's BIOS expects it, so the VESA modes report
  correctly
- With its BIOS on the SD card, a Tseng ET4000/W32i (rev B, 2 MB, ICS5301
  GENDAC) instead of the ET4000AX: the same modes, plus its hardware cursor
  (no flickering mouse pointer), its accelerator and its linear window.
  Windows 95, Windows 98 and OS/2 drive it with their own W32 drivers (see
  [Getting started](#getting-started))
- HDMI out at 720p, 480p, 800x600, 1024x768, 1280x960 (4:3), 1280x1024 (5:4),
  or the PC's own native resolution (with "Refresh: Original (VGA)", DOS text and 320x200 at 70 Hz,
  as a VGA card sends them)
- Scaling filters (Sharp, Smooth, Pixels)
- CRT emulation after the scaler, at any HDMI resolution: "VGA monitor"
  (scanlines on the PC's own lines, wider on bright pixels, a soft beam, the
  Commodore 1084's shadow mask, a little glow), "TV (200 lines)" (one scanline
  per game row in 320x200 and 320x240 games) and "Trinitron" (crisp, an
  aperture grille, for Windows and SVGA)
- No tearing on HDMI (the scaler keeps three frames)
- VGA out: the HDMI picture, menu included, on the same steady clock, so LCDs
  sample it cleanly. For an analog monitor or a CRT, set HDMI to "Native" and
  "Refresh" to "Original (VGA)": DOS text then comes as 720x400 and 320x200 as
  640x400 at 70 Hz, SVGA at 60 Hz, as from a VGA card. "60 Hz (HDMI)", the
  default, retimes every mode to 60 Hz, which suits HDMI

**Sound**
- Sound Blaster 16 with OPL3 FM music
- CD audio, played in hardware and mixed through the Sound Blaster's CD volume
- Gravis Ultrasound with 512 KB at 240h, DMA 3, IRQ 11 (see
  [Gravis Ultrasound](#gravis-ultrasound))

**Network**
- NE2000 network card at 300h, IRQ 10, on the MEGA65's Ethernet port (see
  [Network](#network))

**Disks**
- IDE hard disk from an image file on the SD card (DOS reads it at about
  10 MB/s)
- Floppy drives A: and B: from image files, swapped from the menu
- ATAPI CD-ROM drive:
  - ISO images, raw BIN images, and BIN/CUE discs, including multiple files,
    WAVE audio, pregaps and mixed sector sizes
  - Up to 99 tracks, with CD audio
  - Works with DOS CD-ROM drivers and MSCDEX, Windows 3.11's Media Player, and
    Windows 95's own CD-ROM driver (AutoRun, CD Player, video from the CD)
- Disc and disk images mount automatically at start-up, or from the menu at any
  time

**Input**
- The MEGA65 keyboard as a PC keyboard, with symbols as on the keycaps. MEGA works
  as an Fn key for Page Up/Down, Home/End and Delete.
- PS/2 mouse on joystick port 1:
  - Commodore 1351, or a mouSTer in C64 mode: both buttons, detected
    automatically
  - mouSTer in Amiga mode with `activepotlines=true` (firmware 3.23.5313 or
    newer): all three buttons
  - Amiga mouse (or a mouSTer in Amiga mode without that): F13 is the right
    button
- Game port joystick on port 2 with up to three buttons. The second fire button
  can be on pin 9 (C64GS style) or pin 5, set in the menu. A ramp makes the
  digital stick's axes move gradually, for flight games.

**Core**
- Menu on HELP: floppies, internal drive, hard disk, CD-ROM, real floppy
  speed, boot order, HDMI mode, filter, CRT, refresh (HDMI or VGA),
  joystick, mouse speed, sound cards, network card, ET4000/W32i, reset; settings are saved
  to the SD card, the hard disk mounted last too
- `<SD card info>` in the file browser, under each card on the list of the
  cards: each card's bus (native 4-bit, or the slower SPI mode) and its errors
- Boot order: floppy then hard disk (the default), CD-ROM then hard disk (a
  bootable CD, El Torito), or the hard disk only; it counts from the next reset
- Real floppy speed (off by default): the floppy images run at a real drive's
  speed. Each sector waits for its place on a disk turning at 300 rpm (360 rpm
  for a 1.2 MB disk), and a read or write that moves the head waits for its
  steps. Off, images load as fast as the SD card allows. The internal drive as
  A: or B: is a real drive either way.
- The reset button and Ctrl+Alt+Del restart the PC cleanly, and set its clock
  from the MEGA65's again
- The drive LED shows the PC's disk accesses: amber for the hard disk and the
  CD-ROM, green for the floppies
- The MEGA65's own floppy drive ("Internal drive" in the menu):
  - Off (the default): the drive stays idle
  - Sounds: it hums and clicks with the PC's floppy drives
    (their images on the SD card). Its motor runs while the PC's does and its
    head steps to the cylinder the PC's is on. With a disk in it, only the head
    moves: the motor stays off, so the disk doesn't spin for nothing. It never
    writes. Only with "Real floppy speed": without it, Sounds is greyed out
    (and a Sounds setting becomes Off).
  - Drive A: or Drive B:: it is that PC drive, and reads and writes real PC
    disks: 720 KB and 1.44 MB (and other 512-byte-sector formats, such as
    Microsoft's 1.68 MB DMF). The drive finds the disk's rate and reads its
    write protect tab and disk change line by itself. The image mounted as that
    drive waits until the menu gives the drive back.

## Tested

On an R6: MS-DOS, FreeDOS, Windows 3.11 (SVGA up to 1024x768 in 256 colours
and 800x600 in 16, Media Player CD audio), Windows 95 (High Color, on the W32i
with its W32 driver, the hardware cursor and the accelerator; its own CD-ROM
driver: AutoRun, CD Player, AVIs from the CD), Windows 98 SE (installed from its
CD; on the W32i its W32 driver at 1024x768 in High Color, with the hardware
cursor and the accelerator; the network card), OS/2 Warp 4 (4.52, installed
from its CD, its desktop at 1024x768 in 256 colours with its W32 driver on the
W32i, hardware cursor and accelerator included, or with its ET4000 driver; in
65536 with the Generic VESA GRADD),
Linux (TinyCore with CorePlus, Damn Small Linux installed onto the hard disk),
DOOM, SimCity 2000, Wing Commander III, King's Quest VI, Phantasmagoria, The
7th Guest, Ultima Underworld 1 and 2, Day of the Tentacle (CD talkie), The
Secret of Monkey Island (CD, with its CD music), Gabriel Knight (CD), Jazz
Jackrabbit, TIE Fighter, The 11th Hour (on the W32i, see Known limits), and
Quake (slowly: 8.1 fps in
`timedemo demo1` and `demo2`, its CD music playing from a BIN/CUE while it
loads from the hard disk; 486Quake, a build tuned for 486s, 9 fps).
On the Gravis Ultrasound: Second Reality, DOOM, Wing Commander III, Gabriel
Knight (music and speech), TIE Fighter, XTC-Play and Open Cubic Player in DOS,
MOD4WIN in Windows 95.
Benchmarks: Chris's 3D Benchmark 43.3 (25.9 fps), SpeedSys 4.78 (CPU 24.10,
linear read 10.4 MB/s), Dr. Hardware's Softstones 10,070, PC Player Benchmark
13.7 fps, Superscape 49.5 fps.

Ultima Underworld 2 wants its Sound Blaster Pro option with a Pro in
`BLASTER` (`SET BLASTER=A220 I5 D1 T4` before it starts): with its Sound
Blaster option it hangs. Wing Commander III runs best without EMM386
(`HIMEM.SYS` only): with it, a video can hang the game on a black screen.
For music on the Gravis Ultrasound, start its install and the game with
`WC3GRAV.BAT` from the first CD (`WC3GRAV -I` for the install): it loads the
game's instruments into the card first (`WC3GPATS`, from `ULTRADIR`'s patches),
and without them the install says it "could not startup your music sound
card".
King's Quest VI's intro movie tears (the lower part of the picture an older
frame) and judders in the boat scene with the game's own VGA driver: the VGA
driver from a later Sierra game (the Gabriel Knight demo's), a known fix for
KQ6, cures both.
Gabriel Knight on the Gravis Ultrasound, with Gravis' Sierra patch installed:
its `RESOURCE.CFG` names the Gravis drivers, `soundDrv = GUSMIDI.DRV` and
`audioDrv = GUSDAC.DRV` (for a CD installation with the game folder's full
path, such as `C:\SIERRA\GKCD\GUSMIDI.DRV`), and `LOADPATS -IGK1.INI` runs in
the game folder before every start: it loads the music's instruments into the
card, and they're gone after a reset. A few speech lines end with a click.
DOS Quake (and 486Quake) calibrates the joystick on port 2 as it starts,
after "Playing registered version.", with its prompts on a console that isn't
on screen yet, so it seems to hang. Set "Joystick: Off" in the menu (HELP)
and Quake starts straight away: no `-nojoy` needed.
Windows 3.11 runs at up to 1024x768 in 256 colours with Microsoft's generic
"Super VGA 256 colors" driver (`SVGA.EXE` from the Windows Driver Library,
through the ET4000 BIOS's VESA calls); pick the mode in Windows Setup
(Options, Change System Settings, Display). Its own drivers stop at 800x600 in
16 colours.
TinyCore and its CorePlus image: add `rootfstype=ramfs` to the boot line. Its
default root filesystem may use only half of the 64 MB, and CorePlus's
extensions run out of memory in it.
Damn Small Linux installed onto the hard disk: pick the plain "DSL" entry in its
boot menu. Its "fb" entries need a linear framebuffer (see Known limits). Its X
(Xvesa) offers the VESA modes, up to 800x600 in True Color.

## Getting started

1. Flash `z486-R6-<version>.cor` from [Releases](https://github.com/TiwazM/z486MEGA65/releases)
   with MEGAFLASH. The `.bit` is the same core, for loading over JTAG.
2. Put the BIOS files, and any disk images, on the SD card:

```
/z486/boot0.rom    the system BIOS
/z486/boot1.rom    the VGA BIOS
/z486/w32i.rom     optional: the ET4000/W32i's VGA BIOS (see below)
/z486/floppy.img   optional: drive A: at start-up (a raw floppy image)
/z486/hdd.img      optional: the hard disk at start-up (a raw disk image), until
                   the menu mounts another one: the core remembers that one
/z486/cdrom.cue    optional: the CD-ROM's disc at start-up (a cue sheet, its files in /z486)
/z486/cdrom.iso    optional: the same as an ISO image (when there is no cdrom.cue)
```

Both come with z486_MiSTer, in
[`z486_MiSTer/verilator/`](https://github.com/nand2mario/z486_MiSTer/tree/main/verilator)
(the same files MiSTer users put in `/media/fat/games/Z486`). `boot0.rom` is
the Bochs BIOS (LGPL), as in ao486; `boot1.rom` is Tseng Labs' ET4000 VGA
BIOS, which matches the core's ET4000 and is Tseng's code: neither is part of
this repository. The firmware takes them from the card the settings file is on;
without one, from the external microSD slot if it has a card, else from the
internal SD card.

`w32i.rom` makes the VGA a Tseng ET4000/W32i. It is the W32i's BIOS (AXIS,
32 KB) as 86Box uses it: `video/et4000w32/ET4KW32I.VBI` from
[86Box's ROM set](https://github.com/86Box/roms), copied to the card as
`/z486/w32i.rom`. It is not part of this repository either. The menu's
"ET4000/W32i" (on by default) chooses the VGA BIOS when the core starts: on,
with the file on the card, the PC has the W32i; off, or without the file, the
ET4000AX with `boot1.rom`, as before (the menu line can stay on: it only
counts when the file is there). A change counts from the core's next start
(power the MEGA65 off and on, or load the core again). The firmware patches
the file as it loads it, so its 1024x768 High Color modes (VESA 116h and 117h)
work.

For an empty hard disk, make a 2 GB file of zeros and copy it to the card as
`/z486/hdd.img`. On Windows, in PowerShell:

```powershell
$f = [System.IO.File]::Create("$PWD\hdd.img"); $f.SetLength(2GB); $f.Close()
```

or in a Command Prompt (`fsutil` may need "Run as administrator"):

```bat
fsutil file createnew hdd.img 2147483648
```

On macOS:

```bash
mkfile -n 2g hdd.img
```

On Linux:

```bash
truncate -s 2G hdd.img
```

Then boot a DOS install floppy from A: (FreeDOS's, for example) and let it
partition and format C:. A FAT32 card can't hold a file of 4 GB or more, so
keep the image below that. More in [Disks](doc/disks.md).

Mounting an image walks its cluster chain on the card, so it takes longer the
smaller the card's clusters are. Since v0.4.1 the firmware reads the card's
FAT straight from the SD controller's buffer: a hard disk image mounts in 2-3
seconds and a CD image almost at once (v0.4: a 2 GB `hdd.img` took about 20
seconds on a card with 4 KB clusters and about 5 seconds with 16 KB). 16 or
32 KB clusters are still the quickest (`qmon.py disks` shows the card's as
"shift", the log2 of its sectors per cluster: 5 for 16 KB, 6 for 32 KB).

3. Press HELP for the menu, to mount images and pick the HDMI mode.

## Keyboard

The keys go by their labels: letters and digits as on a PC, the symbols as
printed on the MEGA65's keycaps:

| MEGA65 | PC |
|---|---|
| RUN/STOP, ESC | Esc |
| INST/DEL | Backspace; with Shift Insert, with MEGA Delete |
| CLR/HOME | Home; with Shift End |
| RESTORE | Delete |
| F1 F3 F5 F7 F9 F11 | the same; with MEGA F2 F4 F6 F8 F10 F12. Shift works as on a PC: SHIFT+F1 is Shift+F1, MEGA+SHIFT+F1 is Shift+F2 |
| cursor keys | arrows; with MEGA, up/down = Page Up/Down, left/right = Home/End |
| CTRL, ALT, TAB, both shifts | Ctrl, Alt, Tab, Shift |
| CAPS LOCK | the turbo switch: down (it latches) = the CPU at 33 MHz, up = full speed (66 MHz); z486's throttle, memory and devices keep full speed. The PC's Caps Lock is MEGA+TAB (SHIFT LOCK holds Shift: the MEGA65 wires it to the left Shift) |
| NO SCROLL | Scroll Lock |
| symbol keys and shifted digits | as on their keycaps: `:` (Shift `[`), `;` (Shift `]`), `@`, `*`, `+`, `-`, `=`, Shift+2 `"`, Shift+6 `&`, Shift+7 `'`, Shift+8 `(`, Shift+9 `)`, ... (the PC sees Shift pressed or released as each one needs) |
| PC symbols without a keycap | `£` `\` (Shift `|`), arrow-up `^` (Shift `~`), arrow-left `` ` ``, Shift+`-` `_`, Shift+`@` `{`, Shift+`*` `}` |
| MEGA | the Fn key above, nothing by itself |
| F13 | the mouse's right button (see [Mouse and joystick](#mouse-and-joystick)) |
| HELP | the menu |

## Mouse and joystick

- **Mouse on port 1.** A Commodore 1351, or a USB mouse behind a mouSTer set to
  C64 mode (`c1351` and `mode=mouse` in its INI), has both buttons. A mouSTer in
  Amiga mode with firmware 3.23.5313 or newer and `activepotlines=true` in its
  INI has all three (right and middle): it drives the button lines, which the
  MEGA65 can read. A plain Amiga mouse works too, but the MEGA65 can't read its
  right button (pin 9): F13 stands in for it. The core tells them all apart by
  itself. (Edit the INI the mouSTer writes, not one copied over with a new
  firmware: the update writes its defaults.) Load a PS/2 mouse driver (CuteMouse, or Windows' "Microsoft or IBM
  PS/2"). There is no scroll wheel. If the pointer is too slow, the menu's
  "Mouse" makes every step of the mouse count 1.5, 2 or 3 times (1x by
  default); it works in front of the PC, so in every system alike.
- **Joystick on port 2** is the PC's game port joystick. Fire is button 1. A C64
  two- or three-button stick's extra buttons are buttons 2 and 3: the second on
  pin 9 (POT X, as the C64GS), or on pin 5 if your stick has it there ("Joystick
  fire 2" in the menu). The Joystick menu's "Timing" chooses how the stick's
  position is measured: "Timed" (the default) answers as a real stick does, by
  time; "Count" answers by the number of reads, for games that count them in a
  loop and on this fast PC run out before the stick answers. Jazz Jackrabbit
  needs "Count" (set it before starting the game, then calibrate in Jazz's
  options): with "Timed" its calibration doesn't follow the stick. TIE
  Fighter finds the stick with "Count" too.
  A calibration made with "Timed" leaves Jazz reading the centred stick as
  pushed, so its menus ignore the keys: set the Joystick menu to "Off", answer
  Jazz's questions with the keys, set it back, and calibrate again with "Count".
- **Axes** (Joystick menu): a digital stick gives each axis only three positions,
  one end, centre and the other end, so steering in flight games (Wing
  Commander III, TIE Fighter) is all or nothing. With "Ramp 0.35 s" or "Ramp
  0.7 s" a held direction moves the axis towards its end over that time, and a
  released one goes back to centre in 0.1 s ("Snap to centre": at once): a tap
  steers a little, holding steers fully. The ends and centre stay where they
  were, so a game's calibration works the same. "Digital" (the default) is the
  stick as it is, for games that want quick moves. The DOS program `INPUT.COM`
  (`tools/dos`, on the test CD `z486test.iso`) shows the axes as a game reads them.

## Gravis Ultrasound

The core has a classic Gravis Ultrasound with 512 KB of sample memory, beside
the Sound Blaster. Its GF1 chip is nukeykt's model from LPC-GUS, built from a
die shot. Set it up in `AUTOEXEC.BAT`:

```
SET ULTRASND=240,3,3,11,11
```

That is port 240h, DMA 3 (DMA 1 is the Sound Blaster's), IRQ 11. Most games
and players set the card up themselves from that line. The card starts as if
Gravis' ULTRINIT had run with these settings, so ULTRINIT isn't needed; if you
run it (it comes on the Gravis install disks, not with the core), give it the
same settings. Only DMA 3 is wired; the IRQ follows what the software sets.
DMA works both ways (into the card and back to the PC). Recording records
silence, since the core has no audio input. There is no MIDI port. The card has its own level: the Sound Blaster's mixer
doesn't change it. Gravis' INSTALL (4.11) finds the card the way a classic
one is found, through the AdLib port 388h. In Windows 95, set the Gravis
driver's resources by hand to 240h, IRQ 11 and DMA 3, and set `ULTRADIR` to
the folder INSTALL made. In Gravis' Setup choose Custom Setup with 240h,
IRQ 11 for both lines and DMA 3 for playback and recording: its tests pass
there (DMA 6 and 7 fail, since only DMA 3 is wired). Its final "NMI test"
fails: the card has no NMI, which only Gravis' Sound Blaster emulation
(SBOS, MEGA-EM) uses; choose Ignore. The core's own SB16 does that job.
Gravis' installation can also leave a `BLASTER` line in `AUTOEXEC.BAT` that
points at the Ultrasound (such as `A240 I11 D1 T1`, for that emulation):
games that read it then look for a Sound Blaster on the Ultrasound's port
and fail to find their sound card or crash. Set it back to the SB16's,
`SET BLASTER=A220 I5 D1 H5 T6`.

The menu's "Sound" chooses the cards in the PC: "SB16", "GUS" or
"SB16 + GUS" (the default). With "GUS" alone nothing answers at 220h, so
software finds no Sound Blaster and uses the Ultrasound; AdLib's FM at 388h
and the CD audio stay. With "SB16" alone there is no card at 240h. Reset the
PC after a change, as after taking a card out.

Below it, "GUS volume" sets the Ultrasound's level in the output: "Full",
"-6 dB" (the default) or "-12 dB". A real card has its own line out; here
both cards share one, and the Ultrasound at full scale is much louder than
the Sound Blaster, whose mixer starts at -14 dB. If the GUS sounds harsh or
too loud even with the speakers turned down, lower it here. The change is
heard at once.

## Network

The menu's "Network card" (off by default) puts an NE2000 in the PC, at port
300h and IRQ 10, on the MEGA65's Ethernet jack (100 Mbit/s). Reset the PC
after switching it on. Its address comes from the FPGA's own ID: it starts
with 02 and stays the same on the same MEGA65.

- DOS: load a packet driver, such as Crynwr's `NE2000.COM`, then mTCP
  (`DHCP`, `PING`, `FTP`, `HTGET` and the rest):

  ```
  NE2000 0x60 10 0x300
  SET MTCPCFG=C:\NET\MTCP.CFG
  DHCP
  ```

  mTCP's configuration file needs at least `PACKETINT 0x60`; `DHCP` writes
  the address it gets into it, and `MTU 1500` there speeds up transfers.

- Files to and from the PC, from DOS: mTCP's `FTPSRV` makes the PC an FTP
  server. An FTP client on another computer (FileZilla, `curl` and the like)
  can then copy files onto the PC's drives, the hard disk image included, and
  back. Add two lines to mTCP's configuration file:

  ```
  FTPSRV_PASSWORD_FILE C:\NET\FTPPASS.TXT
  FTPSRV_LOG_FILE C:\NET\FTPSRV.LOG
  ```

  `FTPPASS.TXT` has one line per user: the name, the password, the folder the
  user is kept in (`[none]`: every drive), where uploads may go (`[any]`:
  anywhere) and what else the user may do (`all`: delete, rename, make and
  remove folders):

  ```
  pc secret [none] [any] all
  ```

  Then start `FTPSRV` after `DHCP` and connect to the address `DHCP` showed,
  with that name and password. The drives show as folders (`DRIVE_C`).
  Ctrl+C or Alt+X ends the server. It runs in DOS, not alongside Windows 95's
  own network driver. FTP sends passwords as plain text, so use it on your
  home network only. On the board a 2 MB file went to the PC at 594 KB/s and
  came back at 158 KB/s.

- Windows 95: Control Panel, Network, Add, Adapter: "Novell/Anthem",
  "NE2000 Compatible"; then Add, Protocol, Microsoft, "TCP/IP" (Windows 95
  doesn't add it by itself), with DHCP. Check the card in Device Manager,
  Resources: I/O 0300-031F and Interrupt Request 10. Windows may give it no
  interrupt at all; then "Set Configuration Manually" and set IRQ 10, or
  DHCP gets no address. Remove what Windows adds along with the card
  ("Client for Microsoft Networks", NetBEUI, IPX/SPX) and keep only the
  NE2000 and TCP/IP: with them, Internet Explorer 3 stopped with a fatal
  exception 0E in IFSMGR.

- Windows 98 SE: Add New Hardware, letting it search, finds the "NE2000
  Compatible" and installs TCP/IP with DHCP along with it. If it asks for
  files from its CD, they are in the CD's `WIN98` folder (`D:\WIN98`). As on
  Windows 95 the card gets I/O 0300-031F but no interrupt: in Device Manager,
  Resources, untick "Use automatic settings", change the Interrupt Request to
  10, answer No when Windows asks to shut down and turn off (the card needs no
  change), and restart. Internet Explorer 5 shows the MSN sign-up until the
  Internet Connection Wizard ("Connect to the Internet") has run once.

The card is georgemog's NE2000 for ao486 on MiSTer, a model of the RTL8019AS
from apolkosnik's Minimig Ethernet work. On MiSTer a Linux service passes
its frames to the network; here the core does that itself.

## Known limits

- A 486 at 66 MHz with a microcoded FPU: Pentium-era 3D games are slow.
- Some games don't detect the joystick with the default "Timing: Timed": set
  the Joystick menu's Timing to "Count" for them. TIE Fighter finds the stick
  with "Count"; with "Timed" only when the stick is held to the upper left
  while it starts (as on ao486 on MiSTer).
- The core fixes z486_MiSTer's `boot0.rom` as it loads it, so the mouse can't
  get stuck out of step. With another system BIOS, the pointer can start
  jumping between the screen edges when a program starts or quits while the
  mouse is moving: load the mouse driver again (`ctmouse`).
- The internal drive only reads and formats 512-byte sectors (no
  copy-protected disks).
- The Eleventh Hour (SciTech's UniVBE built in) gets no linear framebuffer
  from UniVBE, on the ET4000AX or the W32i, and then draws through UniVBE's
  virtual buffer. With the game's `hardwarebuffer YES` that ends in a black
  screen while the sound plays. On the W32i, set `hardwarebuffer NO` in its
  `GROOVIE2.INI` and the game runs; in 16-bit colour set `interlacedVideo YES`
  too, or the sound crackles while the CPU copies the frames.
- Linux's VESA framebuffer (`vga=791` and the like) stops with "undefined mode
  number" on the ET4000AX, whose BIOS offers no linear modes. Not tried with
  the W32i.
- OS/2's display drivers for the W32i: its "Tseng Laboratories ET4000/W32,
  /W32i, /W32p" driver runs the desktop with the W32i's hardware pointer and
  accelerator (640x480 and 1024x768 in 256 colours tried; the 65536 and 16.7
  million colour modes not yet). The ET4000AX answers on port 3CBh as only a
  W32 does, so OS/2 offers that driver for it too, where it cannot work: choose
  "Tseng Laboratories ET4000" (1024x768 in 256 colours) or the Generic VESA
  GRADD there.
  On the W32i the ET4000 driver also runs (answer No when the installer says the
  adapter does not support it). On the Warp 4.52 CD the ET4000 profile
  `C:\OS2\INSTALL\PSTSENG.DSC` names a `COMDFB` profile the CD does not have, so
  the installer stops: remove that entry (the `"COMDFB"` key and the four quoted
  values after it, with their `*` comment lines) and change the chain count
  above it from 8 to 7 first, and keep that file when the installer offers to
  overwrite it.
- On the ET4000AX, Windows draws the mouse pointer itself (the AX has no
  hardware cursor), so it can flicker when the picture under it changes. The
  W32i's drivers use its hardware cursor.
- Windows 95 and 98 don't find the W32i by themselves (an ISA card without
  Plug and Play), not even with Add New Hardware: pick Tseng Labs' ET4000/W32
  driver by hand in Display's settings (the adapter, Change, show all
  hardware).
- In the W32i's 1024x768 High Color modes its BIOS doubles the horizontal
  timing, so the PC's own frame rate is about 30 Hz there. HDMI keeps its rate.
- The Gravis Ultrasound has 512 KB of sample memory (a classic card takes up
  to 1 MB). Module players fit a song's samples into it: on the biggest songs
  they store some samples at lower quality (XTC-Play and Open Cubic Player mark
  those with ½), so those songs can sound duller than on a card with 1 MB.
- Quake's sound through the Gravis Ultrasound crackles: Quake's buffer holds
  53 ms, and at 8 fps it refills it in time only just. Clear `ULTRASND`
  (`SET ULTRASND=`) before starting Quake and it uses the Sound Blaster.
- The MPU-401 at 330h (UART mode, from z486_MiSTer) has no MIDI port to send
  to on the MEGA65: Windows 95 finds it as "MPU-401 Compatible", and music
  sent there is silent. Choose the Gravis or the Sound Blaster's FM synth for
  MIDI instead (in Windows 95: Control Panel, Multimedia, MIDI).
- The NE2000 receives frames to its own address and broadcasts: no multicast
  and no promiscuous mode (a network monitor sees only those). The link is
  100 Mbit/s.
- In native HDMI mode the picture is measured one line short: the top line
  can be missing.
- The MEGA65's own software can leave the SD cards in SPI mode before the core
  starts: the back card when the internal slot is empty, both cards after
  MEGAFLASH has read them. A card stays in SPI mode until it loses power, and
  the PC's hard disk then reads at about 2.7 MB/s instead of 10.4 (SpeedSys's
  linear read). `<SD card info>` shows it ("SPI
  25 MHz", "re-insert for native"). Take the card out and put it back in: it
  comes back native at once, also at a DOS prompt with the PC running from it
  (not while it writes).
- Remote control (`tools/qmon.py mount`): a path the firmware refuses leaves
  the card in its root folder. If the menu's file browser was last open in
  another folder, picking a file there then stops the menu with "File selected
  in the browser not found" (the PC keeps running; a long press on reset, or
  loading the core again, brings the menu back).

## Documentation

- [Design notes](doc/design.md): how the core is put together, part by part
- [Disks](doc/disks.md): the floppy, IDE and CD-ROM drives and the SD card path
- [SDRAM clock](doc/sdram-clock.md): how the SDRAM clock's phase was measured
- [x87](doc/x87.md): the FPU's clocks per instruction and its accuracy gaps
- [CPU](doc/cpu.md): where the integer core is slower than a 486, and what changed
- [Building](doc/building.md): the repository's layout and how to build the core
- [Results](doc/results.md): build and timing results
- [M2M provenance](doc/m2m-provenance.md): the framework's origin

## Credits

- z486 and z486_MiSTer by nand2mario. The z486 microcode image comes with the
  z486 submodule and is not covered by its licence; this repository does not
  contain a copy.
- MiSTer2MEGA65 by sy2002 and MJoergen; Megamiga's fork and pc10-iii by Johan
  Smolinski (the framework, the shell's starting point), with his QNICE FAT32
  fast seek and fast image mapping (from MegaX).
- PCXT-EGA-MEGA65 by silent-command, for the approaches to storage, keyboard
  and mouse on the MEGA65.
- The Gravis Ultrasound's GF1: LPC-GUS by nukeykt (`CORE/sv/gus/gf1.v`), a
  model of the chip built from John McMaster's die shot.
- The NE2000: georgemog's port for ao486 on MiSTer (`CORE/sv/ne2000/`) of
  apolkosnik's RTL8019AS model from the Minimig-AGA Ethernet work; the
  Ethernet MAC from Megamiga, its RMII sampling after the MEGA65 core's.
- The ET4000/W32i (`CORE/sv/w32/`): its behaviour after 86Box's
  `vid_et4000w32.c` and `vid_ramdac_sdac.c` (Sarah Walker, Miran Grca and the
  86Box team, GPL version 2 or later), reimplemented.
- Phoenix42: the function keys with MEGA and Shift, the scaler's read fix,
  remote control over the serial port (`tools/qmon.py`), the chain-4 banks that
  let OS/2 find 2 MB, and the OS/2 disk analysis behind the disk timing.

## Licence

z486MEGA65 is licensed under the GNU General Public License version 3, like
the MiSTer2MEGA65 framework it is built on: see [LICENSE](LICENSE). The
submodules keep their own licences:

- z486: the Apache License 2.0 for its SystemVerilog, Python and Markdown
  files (its `LICENSE-SCOPE.md`); its microcode image is not covered.
- QNICE-FPGA: BSD-3-Clause.
- z486_MiSTer: the notices in its files (the MiSTer framework's files are GPL
  version 2 or later).
- `CORE/sv/gus/gf1.v` (LPC-GUS): GPL version 2 or later.

The core built from this repository (the `.bit` and `.cor` files) contains
z486's microcode image, which none of these licences cover. The BIOS images
the core loads from the SD card are not part of it.

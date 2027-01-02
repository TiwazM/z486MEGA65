# Results so far (XC7A200T-2, Vivado 2022.2)

Part of [z486MEGA65](../README.md). Build and timing results.

## Summary

The whole core synthesizes, places and routes for the R6 (MiSTer2MEGA65, Megamiga's
fork) and meets timing with the PC at 66 MHz (twice CAPS LOCK's 33 MHz) with 0.56 ns to
spare (the PC's clock over-constrained by 0.3 ns in implementation); at 64 MHz it had
0.7 ns. Until 2026-11-10 it had 0.3 ns at 64 MHz, and 66.667 MHz, a DX2-66's clock,
missed by 0.25 ns (about 65.6 MHz), all inside the CPU.

2026-11-10 (fpu 4670ea5, z486 e60ec10): the three groups of paths that limited the
PC's clock in every build since v0.2 are shorter. The build takes z486's carry-chain
ALU (`alu_alt.sv`, as MiSTer), the dcache's VIPT tag compare starts from the TLB
entry's frame instead of the matched translation, and the x87 multiplier's lowest
partial product is registered for the round step. With the over-constraint raised
from 0.3 to 0.6 ns: **+0.738 ns** at 64 MHz (from +0.320; about 67.2 MHz), +0.138 ns
at the 0.6 ns target, hold met, 89.7K LUTs (66.6 %), 80.9 % slices (from 82.1 %),
257.5 block RAM tiles, 67 DSPs. The worst paths now start in the prefetch queue
(`k1q_r`, to the group ROM) and the address unit (`issue_ind_r`). The CPU and x87
tests and 186 single-step files pass as before; not on the board yet.

The next two (fpu 25c05b8, z486 36cbf92): the sidecar TLB is read at its three preread
candidates and the entry chosen after the RAM, and the decoder's entry/group ROM addresses
take their own two-byte early window (no longer on the 64-bit window's select, fanout 82).
**+0.827 ns** at 64 MHz (about 67.6 MHz), +0.227 ns at the 0.6 ns target, 88.5K LUTs
(65.8 %), 79.8 % slices. The group ROM path left the 50 worst; the TLB group went from 43
paths to 6 (the probe's own address, a five-way choice, still waits for issue). The worst
now: 44 paths from the decoder's window through the jump target's adders to the prefetch's
speculative line (`skel_window_raw_r` to `spec_line` CE, 23 levels, 10 CARRY4). Tests as
before; not on the board yet.

800x600 in True Color (fpu 059192c): **+0.607 ns** at 64 MHz, placement noise against
25c05b8 (the decoder's group-ROM path back on top). On the board (2026-11-10, in the
66 MHz trial core, `clk66` eb1d568, which carries it unchanged): VBEPROBE lists 115h
(800x600, 24 bit, R8@16 G8@8 B8@0, 2400 bytes a line) as available (`a1B`; v0.2: `a1A`)
and reads 101h, 103h and 110h-112h back after setting them; `HICOL 115` (800x600, 24
bit), `HICOL 117` (1024x768, 16 bit) and `HICOL 112` (640x480, 24 bit) each show the
three ramps, red, green, blue, each one ramp across the whole screen (117 in 565's 32
and 64 steps); `HICOL 116` (1024x768, 15 bit) too.

66 MHz (2026-11-10, branch `clk66`, eb1d568 on 059192c, merged into fpu): the PC at **66.0 MHz** (VCO 660
MHz, x33 / 5 / 10; twice CAPS LOCK's 33 MHz) meets timing with **+0.563 ns** (about 68.5
MHz), +0.263 ns at the 0.3 ns target, hold +0.062 ns, every clock met, 88.6K LUTs (65.9 %),
80.5 % slices. On the board (2026-11-10) it boots FreeDOS, shows the VESA modes right, and
Dr. Hardware's 16-bit System Performance gives 27,807 Hardstones and 8612 Softstones
(64 MHz, fpu7b: 26,987 and 8347), +3.0 % and +3.2 % for a 3.1 % faster clock; RAM
average 32.4 MB/s (64 MHz with the L2: 31.4), maximum 42.5, minimum 22.8; it names the
clock 57.7 MHz. PC Player Benchmark (VGA 320x200): 13.7 fps (hicol at 64 MHz: 13.2;
DX2-80s 13.4, DX4-100s 14.7); the Superscape benchmark from Virtual Reality Playhouse
49.5 fps (Superscape's 3DBench 1.0 at 64 MHz: 47.9); Quake 8.0 fps (64 MHz: 7.8). Wing Commander III (setup: CPU speed
12, "Very Fast") plays a mission with its conversations fine; its boot disk maker formats a 1.44 MB disk
in the internal drive (FORMAT /S, no bad sectors) and the PC boots from it. (The stray
last line of that disk's AUTOEXEC.BAT, two bytes, comes from the installer: the same on
an image.) No crash so far. The SDRAM clock phase (`qmon.py sweep`, a reset at each step,
27.06 ps steps, 560 a period of 15.15 ns, from 292.5 degrees): the BIOS boots from -116 to
+108 steps and hangs from -120 and +116 on, a window of about 6.1 ns (40 % of the period)
with 292.5 degrees 3 steps from its middle, about 3 ns of margin either way. Not checked
yet: sound pitch, the PIT, CAPS LOCK's 33 MHz.

v0.2.2 test core (`z486-R6-v022a.cor`, fpu f4fd85b: the x87 store hold, z486 aac6a40), `impl strong
incr` from the 66 MHz layout (99.97 % of cells, 99.95 % of nets reused, 28 minutes): **+0.618 ns** on
main_clk at 66 MHz (+0.318 ns at the target), hold +0.054 ns, every clock met, 88.7K LUTs. Not on
the board yet.

v0.2.2 test core b (`z486-R6-v022b.cor`, fpu bfc146b: the x87 store hold and the INTR error-code
fix for OS/2's TRAP 000D, z486 593bc26), `impl strong incr` from the same 66 MHz layout (99.97 % of
cells, 99.85 % of nets reused, 31 minutes): **+0.482 ns** on main_clk at 66 MHz (+0.182 ns at the
target), hold +0.054 ns, every clock met, 88.7K LUTs. Not on the board yet.

v0.2.2 test core c (`z486-R6-v022c.cor`, fpu 85418f3: v022b, plus z486 a3dbae9, setting PE keeps
the CS selector, for SpeedSys after its header, and the BIOS's "(C)1991" ID string from the
firmware, for SpeedSys's system box), `impl strong incr` from the same 66 MHz layout (96.87 % of
cells, 95.82 % of nets reused, 48 minutes, next to another build): **+0.304 ns** on main_clk at
66 MHz (+0.004 ns at the target), hold +0.008 ns, every clock met, 88.7K LUTs. On the board
(2026-11-11): Chris's 3D Benchmark runs to its end, **Chris's Bench Score 43.3, 25.9 frames per
second** (before: "Floating Point exception at eip=00003df5"). SpeedSys 4.78 runs through (before: it sat
after its header, or in its system box on older cores), MS-DOS 6.22: 80486DX 69 MHz (its own
measure), NPU yes, processor benchmark **23.26**, memory bandwidth 93.14 MB/s, L1 41.90 / L2 34.92
MB/s, memory throughput 30.32 MB/s, VESA ET4000 20728 KB/s; hard disk (fast test, 520C 128H 63S,
2.00 GB): random access 0.42 ms, buffered read 9440 KB/s, linear read 8721 KB/s, hard drive speed
**1684.85**; BIOS shown as "Bochs BIOS for z486. (06/02/26)". Windows 98 SE (OEM CD, booted from
the CD-ROM drive) installs onto a fresh 2 GB image to its desktop,
with no "Disk Write Error" (reported from v0.2.1 by Mike351 after the product key): file copy at
about 200 sectors/s read and 330 written, no failed or repeated SD transfers.

v0.2.2 test core d (`z486-R6-v022d.cor`, fpu ccb919d: v022c, plus z486 d84ee22, a gate CALL's own
#TS has EXT clear, for OS/2's DOSCALL1 c0000005), `impl strong incr` from the same 66 MHz layout
(97.21 % of cells, 97.52 % of nets reused, 40 minutes with synthesis): **+0.324 ns** on main_clk
at 66 MHz (+0.024 ns at the target), hold +0.042 ns, every clock met, 88.8K LUTs. Not on the
board yet.

v0.2.2 test core e (`z486-R6-v022e.cor`, fpu 506edfa: v022d, plus z486 6df2334, a queue flush
keeps a microcode read miss, for Tiny Core CorePlus's NULL-pointer oops while unpacking the
initramfs), `impl strong incr` from the same 66 MHz layout (96.38 % of cells, 96.87 % of nets
reused, 38 minutes with synthesis): **+0.356 ns** on main_clk at 66 MHz (+0.056 ns at the
target), hold +0.047 ns, every clock met, 88.7K LUTs. On the board (2026-11-12): OS/2 Warp 4.52's
boot CD reaches Setup ("Insert the OS/2 Warp CD-ROM"), and with the install CD in, TRAP 000E in
an FNSAVE (fixed in v022f). CorePlus no longer oopses; it stops at "No working init found" (the
initramfs's tmpfs is capped at half of the 64 MB), and with `rootfstype=ramfs` its init runs up to
"Setting Language to C Done.", then the kernel waits forever on the FWAIT after an FNSAVE.

v0.2.2 test core f (`z486-R6-v022f.cor`, fpu 6594826: v022e, plus z486 7bbeb1c, IN+D wraps by
the stack's size only on SS, for OS/2's FNSAVE #PF on its 16-bit ring-0 stack), `impl strong incr`
from the same 66 MHz layout (96.88 % of cells, 95.96 % of nets reused, 40 minutes with synthesis):
**+0.335 ns** on main_clk at 66 MHz (+0.035 ns at the target), hold +0.054 ns, every clock met,
88.7K LUTs. On the board (2026-11-12): OS/2's install CD swap works, Setup reaches LVM.

v0.2.2 test core g (`z486-R6-v022g.cor`, fpu 60a9229: v022f, plus the BIOS patch clearing
conventional RAM at every normal POST, for OS/2's boot CD stopping with SYS02025 after a restart:
'I13X' left at 3000:0000), `build_r6.sh patch` of v022f's routed layout (the firmware's block RAMs
only, 2 minutes): timing as v022f. On the board (2026-11-12): with OS/2 Setup running, "Reset
the PC" boots the OS/2 CD again, into Setup (v022f: the garbage line and a halt every time).

v0.2.2 test core h (`z486-R6-v022h.cor`, fpu e196df6: v022g, plus z486 4cdcb65, a repeat
microcode word runs only while an instruction does, for OS/2's freeze at 0148:7E92 on its first
boot from the hard disk), `impl strong incr` from v022f's layout (96.56 % of cells, 96.60 % of nets
reused, 50 minutes with synthesis, beside another build): **+0.300 ns** on main_clk at 66 MHz
(0.000 ns at the target), hold +0.052 ns, every clock met, 88.8K LUTs. On the board (2026-11-14):
OS/2 boots from the hard disk past the old freeze to its graphical screen (640x480), idling with its
interrupts served.

v0.2.2 test core i (`z486-R6-v022i.cor`, fpu c282725: v022h, plus z486 dcf9b3a, a TLB hit that
denies an access walks the tables again, and an x87 state transfer left open by a fault is
dropped, for CorePlus's crawl in the FNSAVE of a signal frame), `impl strong incr` from v022h's
layout (91.35 % of cells, 92.58 % of nets reused, 66 minutes with synthesis): **+0.050 ns** on
main_clk at 66 MHz (-0.250 ns at the target, 106 endpoints), hold +0.052 ns, every clock met,
90.0K LUTs. On the board (2026-11-14): past the crawl, CorePlus's tc-config waits for `/dev/rtc0`
for ever (rtc_cmos: "only 24-hr supported"); with `nortc` it boots to its login, the OOM killer
taking tc-config and tce-load at 60 MB (`free`: 1.9 MB available, 32 MB in buff/cache, mostly the ramfs root). Its
TinyCore entry reaches the desktop at 1024x768, without a pointer: dmesg lists the i8042 KBD port
only.

v0.2.2 test core j (`z486-R6-v022j.cor`, fpu 02665f7: v022i, plus the CMOS's registers A = 26h
and B = 02h at power-up), `tb_floppy` first (registers A and B read back), `impl strong incr`
from v022i's layout (99.63 % of cells, 98.67 % of nets reused, 52 minutes with synthesis):
**+0.442 ns** on main_clk at 66 MHz (+0.142 ns at the target), hold +0.052 ns, every clock met,
90.1K LUTs. On the board (2026-11-14): TinyCore boots without `nortc`; with `i8042.noloop` the
mouse works in X.

v0.2.2 test core k (`z486-R6-v022k.cor`, fpu 251290e: v022j, plus the 8042 sending a D3 byte at
once, also with the mouse port off, for Linux's mouse port probe), `impl strong incr` from v022j's
layout (99.94 % of cells, 99.97 % of nets reused, 35 minutes with synthesis): **+0.443 ns** on
main_clk at 66 MHz (+0.143 ns at the target), hold +0.048 ns, every clock met, 90.1K LUTs. On the
board (2026-11-14): TinyCore boots to its desktop with the mouse working, with only
`rootfstype=ramfs` on the boot line.

v0.2.2 test core l (`z486-R6-v022l.cor`, fpu ff2e34d: v022k, plus the hard disk's IDENTIFY
geometry as 16 heads x 63 sectors, for Linux 2.4's divide error with 256 sectors a track, and
the task file's CHS addressing to match), `tb_ide` first, `impl strong incr` from v022k's layout
(99.41 % of cells, 98.39 % of nets reused, 27 minutes with synthesis): **+0.450 ns** on main_clk
at 66 MHz (+0.150 ns at the target), hold +0.048 ns, every clock met, 90.2K LUTs. On the board
(2026-11-14): Damn Small Linux 4.4.10 (Linux 2.4) boots from its CD to the desktop. Its hard disk
install then reports I/O errors and both drives stop: a CD read waiting on a hard disk write
(fixed in v022m).

v0.2.2 test core m (`z486-R6-v022m.cor`, fpu 12b1743: v022l, plus `disk_sd` waiting for a read's
block only while the read run is its own, so a CD read during a hard disk write no longer blocks
both drives), `tb_cdrom` first (a held hard disk write across a CD read), `impl strong incr` from
v022l's layout (99.61 % of cells, 99.60 % of nets reused, 48 minutes with synthesis): **+0.415 ns**
on main_clk at 66 MHz (+0.115 ns at the target), hold +0.052 ns, every clock met, 90.2K LUTs. On
the board (2026-11-14): a full OS/2 Warp 4 install from CD to the hard disk runs through, and OS/2
boots to its desktop. Windows 98's hard disk boots. Windows 95's `hdd.img` hangs in IO.SYS: its
start-up files were left swapped by the boot menu's "Previous version of MS-DOS" (DOS 6.22's
IO.SYS in place), not the core.

v0.2.2 test core n (`z486-R6-v022n.cor`, fpu 1cc7764: v022m, plus the SD host following what SD
cards do on hardware (MEGA65's `890-sdcard-native` notes): CMD12 before a native start, native and
SPI start tried twice, a busy that starts up to 48 clocks late, 1.5 s busy limits, DAT0 high before
a native transfer, a data block only with all four DAT lines low, and in SPI mode four FF bytes
before a command and to end a busy, the write's data response searched bit by bit),
`run_sdhost.sh` first (8 cases against a card model; the old SD host fails 6), `impl strong incr`
from v022m's layout (98.14 % of cells, 98.08 % of nets reused, 29 minutes with synthesis):
**+0.363 ns** on main_clk at 66 MHz (+0.063 ns at the target), hold +0.052 ns, every clock met,
90.6K LUTs. On the board (2026-11-14, loaded by JTAG): both SD cards run native 4-bit at 50 MHz,
the bottom one too. 37,159 sectors read and 24,678 written with none failed or retried, and
46,427 ring checksums matched. FreeDOS boots from floppy A: with a second image as B:. A program
from it puts Windows 95's start-up files back, and `hdd.img` boots again. OS/2 boots. The ET4000's
memory-size registers read as the VGA BIOS leaves them for 2 MB (CR32 = A8h, CR37 = 0Bh) in
FreeDOS, in Windows 95 and in an OS/2 DOS session. OS/2's SVGA tool still finds 256 KB by its own
means. In Windows 95's DOS: Chris's 3D Benchmark 43.3 (25.9 fps), the Superscape benchmark 49.5 fps
and PC Player Benchmark 13.7 fps, each the same as v0.2.1 and v022c, so the CPU fixes since then cost
no speed. SpeedSys 4.78 (MS-DOS 7.10; v022c's run was MS-DOS 6.22): processor benchmark 23.19
(23.26), memory figures unchanged (93.14 MB/s, L1 41.90, L2 34.92, 30.32), VESA 20520 KB/s
(20728); hard disk 520C 128H 63S as before, random access 0.36 ms (0.42), buffered read 9549 KB/s
(9440), linear read 8917 KB/s (8721), hard drive speed **1902.18** (1684.85): the SD host's new
waits cost nothing. Quake 1.06 from C: with its CD as a BIN/CUE (11 tracks): 16-bit Sound Blaster
on DMA 5, CD audio, the DOS mouse driver and the joystick found; `timedemo demo2` 8.0 fps (969
frames, 120.8 s), as v0.2.1. Its music played from the CD into track 5 while the game loaded from
the hard disk: 39 samples missing in all (under 1 ms, the moments after a PLAY before the first
sectors arrive), no disk errors, 48,431 ring checksums matched. PIOTEST: 24 MB in 6 passes without
a wrong byte, REP INSW 3,270 KB/s, IN loop 3,020, REP INSD 3,856, IN check 3,811 (wrun: 3,040,
1,918, 3,655, 2,226). QBASIC.EXE copied 5 times on C: and compared with FC: no differences. After a
JTAG reload with the PC idle, both cards start native 4-bit at 50 MHz again. A menu setting changed
(the joystick's fire 2 pin), the menu closed, the core reloaded: the setting is back from
`/z486/z486cfg` (the firmware writes it through the new SD host). DSL 4.4.10's hard disk install
(`dsl-hdinstall`, ext2 on hda1, the CD read while the hard disk writes: v022l's failure) runs
through twice: 27,872 sectors read and 14,814 written after the first, none failed or retried, the
slowest read 46 ms. The second installs GRUB 0.91 (636K lower / 64512K upper), and DSL boots from
the hard disk. Its framebuffer entries (`vga=791` etc.) stop with "undefined mode number": vesafb
needs a linear framebuffer, which z486's ET4000 lacks. Its X (Xvesa, the VESA BIOS's banked modes)
switches between its modes, 800x600 at 24 bits too. The internal slot empty (a power cycle, then a
JTAG load): slot 0 "no card", the settings file and the hard disk from the back card, the PC boots,
no failed sector. The back card runs SPI at 25 MHz: with the internal slot empty, the MEGA65's own
start-up reads the back card in SPI mode, and a card stays in SPI until it loses power; the core
falls back to SPI after its native tries, as designed. In SPI mode (the first time on hardware for
v022n's SPI rules): PIOTEST 24 MB in 6 passes without a wrong byte, REP INSW 1,982 KB/s, IN loop
1,981, REP INSD 1,985, IN check 2,792 (native: 3,270 to 3,856); QBASIC.EXE copied 5 times and
compared: no differences; no failed sector, no retry, no checksum mismatch, the slowest write
7.2 ms. Not tried yet: a start from flash or the SD card.

v0.2.2 test core sdi (`z486-R6-v022sdi.cor`, fpu 798f04c: v022n's hardware with new firmware,
`tools/build_r6.sh patch` in 1.5 minutes): the file browser's list of the cards has "<SD card info>"
under each card. It shows each slot's card type and bus (native 4-bit at 25 or 50 MHz, SPI at 25 or
12.5 MHz, and "re-insert for native" when the card was already in SPI mode), the controller's last
error, CSR and mode register, the FAT32 result, and the settings file's card; the same text follows
a fatal start-up message. On the second MEGA65 (2026-11-15, flashed with MEGAFLASH, both cards in):
both cards SPI at 25 MHz, no errors (mode 0004). The MEGA65's own software read them in SPI mode
before z486 started, although the internal slot was full. The back card taken out and put back at a
DOS prompt, with the PC running from `hdd.img` on it: native 4-bit at 50 MHz at once (mode 0035),
and C: kept working without a remount. Not tried yet: a plain start from flash, without MEGAFLASH
first.

CRT emulation test cores (2026-11-15), each `impl strong incr` from the one before, every clock met:
v022crt (591143a, ascal's polyphase filter with MiSTer's Scan_Br_110_80 as a "CRT" filter; hdmi_clk
+0.528 ns at 90 MHz, ascal without its adaptive part 700 LUTs smaller): on the board mild, and an
ultrawide (ASUS ProArt PA348CGV, 4:3 setting) scaling 1024x768 by 1.875 blurred it further. v022post
(9dbfd5a, `crt_post.vhd` after the scaler: scanlines on ascal's line position, mask, glow, gamma;
+0.549 ns, 909 LUTs): works, but the scanlines too even, the characters too sharp, the mask too
strong, the colours too saturated. v022tv (aefc292: scanlines wider on bright pixels, TV scanlines
on pairs of lines, soft beam, half-strength masks, CRT colours; +0.415 ns, 1,227 LUTs): Normal and
Strong (TV) look right on DOS text, Destruction Derby and Duke Nukem 3D, but the 25-line main menu
needed 27 rows of the menu's 40x25 cells and its bottom wrapped to the top. v022trin (bc975c2: the
CRT menu with three modes, the main menu back to 20 lines; +0.429 ns): Trinitron keeps Windows 3.11
crisp. v022v960 (831bc72: HDMI 1280x960, TV pairs only lines the VGA doubles; +0.536 ns, main_clk
+0.449 ns, 91.1K LUTs): fine on the board; released as v0.2.2.5.

Seen with every core since v0.2.2.1 or earlier, CRT off too: now and then stray pixels at the right
end of DOS text lines in 1024x768 on the ASUS, just below bright characters. tb_ascal (720x400 into
1024x768 with a real line length, slow memory against fast) gives the same lines, so not the
scaler's line fetch as far as its memory model goes; not found yet.

Gravis Ultrasound test cores (2026-11-16 to 11-19), each incremental from the one before unless
noted, every clock met, every net routed: v022gus (256 KB of sample RAM beside the 256 KB L2;
main_clk +0.391 ns, block RAM 328/364, the GUS 66.5 tiles, 1,281 LUTs, 2,087 registers), v022snd
(the Sound menu; +0.409), v022dma (the card found through 388h, the DMA's terminal count taken a
clock later; +0.324: XTC-Play plays, CONSCAN finds the card), v022rec (DMA from the card to the PC,
sampling as silence; +0.358: Gravis Setup's Custom Setup passes IRQ 11 and DMA 3 both ways),
v022gtr (the I/O trace's GUS mode; +0.463), v022g512n (512 KB, no L2; +0.445, block RAM 323),
v022g16 (512 KB, 16-bit samples in the right byte order, the sample RAM as 16-bit words, the 2xF
register and the IRQ latch's combine bit; +0.388: ULTRINIT leaves IRQ 11 and DMA 3, Windows 3.11
exits, Quake plays through the card), v022vol (the GUS volume menu; +0.388), v022l1 (16 KB + 16 KB
L1, incremental: +0.083, -0.217 at the implementation target), v022l1v (the same placed fresh:
+0.471, +0.171 at the target, hold +0.057, 92.1K LUTs, 83.35 % slices, block RAM 325), v022joy
(the joystick's Timing; +0.426), v022deb (port 2 debounced; +0.433), v022gk (the GF1's 8Fh IRQ
clear on the voice that asked; +0.433, +0.133 at the target, hold +0.059, 83.57 % slices): released
as v0.3. A 512 KB GUS beside a 64 KB L2 did not route (12 and 13 nets unrouted in two layouts,
congested around the CPU).

The caches on the board (Dr. Hardware after its start-up test, without EMM386; Quake's
`timedemo demo1`); Softstones 8,612 in each:

| Caches | Hardstones | RAM min | RAM Std | Memory Performance | Quake |
|---|---|---|---|---|---|
| 8 KB + 8 KB L1, 256 KB L2 (v0.2.1; Quake: v022rec) | 27,832 | 22.8 | 32.4 | - | 7.9 fps |
| 8 KB + 8 KB L1, no L2 (v022g512n) | 27,273 | 19.4 | 25.3 | 80.6 | 7.8 fps |
| 16 KB + 16 KB L1, no L2 (v022l1v) | 28,426 | 27.2 | 41.8 | 113.3 | 8.0 fps |

On the board with v022l1v to v022gk (2026-11-18 and 11-19): Second Reality (it requires 512 KB),
DOOM and module players (XTC-Play, Open Cubic Player) through the GUS; Windows 3.11 exits after
Gravis' Windows driver plays its sounds; Windows 95's Add New Hardware finds the SB16, the Gravis
Ultrasound Classic, the MPU-401 and the game port without a conflict, and MOD4WIN plays a 20-channel
XM; Gravis' PLAYMIDI plays General MIDI with its patches; Wing Commander III with GUS music and
effects (started through `WC3GRAV.BAT`); Jazz Jackrabbit's joystick with "Count" after a new
calibration, and with port 2 debounced (v022deb, v022gk) its menus step one entry a tap (before, a
tap down could skip an entry). TIE Fighter (v0.3) finds the Gravis, plays its sound tests through
it, and finds the joystick with "Count". Gabriel Knight's speech (Gravis' GUSDAC.DRV) stopped within
a word until v022gk: the driver reads only 8Fh for its looping speech voice, and gf1.v cleared the
IRQ of the voice two slots below, so the speech voice's IRQ came back every 75 us and the refills
stopped. With v022gk, speech, effects and GUSMIDI music play together; a few speech lines end with a
click. Quake's sound through the GUS crackles: its ring holds 53 ms, and at 8 fps Quake refills it
in time only just.

The NE2000 network card, v04ne (2026-11-23, synthesized and placed fresh): the first placement
stopped on Place 30-575 (the board's 100 MHz pin already feeds three MMCMs and the QNICE PLL, as
many as its dedicated route reaches); with the Ethernet MMCM fed through a BUFG, every clock met and
every net routed: main_clk +0.392 ns (+0.092 at the implementation target), eth_clk50 +2.829 ns,
eth_clk200 +2.689 ns, hdmi_clk +0.407 ns, qnice_clk +0.801 ns, hold +0.024 ns; 96.6K LUTs (72.2 %),
88.24 % slices (v0.3: 83.57 %), block RAM 335/364, 16 of 32 BUFGs. The card with its hardware
mailbox (`ne2000_z486`, `ne2k_host`) takes 3,679 LUTs and 10 block RAM tiles, the MAC and PHY
setup (`eth_port`) 276 LUTs. Released as v0.4.

On the board with v04ne (2026-11-23): in FreeDOS, Crynwr's `NE2000.COM` (`0x60 10 0x300`) finds the
card with its DNA address; mTCP's DHCP gets an address at the first attempt; PING reaches the router
in 3.7-7.5 ms and google.com in 16-19 ms, nothing lost; HTGET fetches a web page, and with an MTU of
1500 a 702,100-byte file arrives at exactly its size. Windows 95 with its own "NE2000 Compatible"
and TCP/IP: DHCP works once the card's IRQ 10 is set by hand (Windows listed only its I/O range);
mIRC joins EFnet and takes its 3,462-channel list; Internet Explorer 3 and RetroZilla 2.3 (https)
load web pages, and IE 3 downloads files from a plain-http server on the LAN. With Client for
Microsoft Networks, NetBEUI and IPX/SPX installed, IE 3 stopped with a fatal exception 0E in
IFSMGR; with only the NE2000 and TCP/IP it runs.

v0.4.1 (2026-11-29 and 11-30, each build incremental from the one before): v041r added the
joystick ramp (88.0 % slices; on the board the ramp works with `INPUT.COM` and in Wing Commander
III), v041f the QNICE FAT32 fast image mapping (firmware only, through `build_r6.sh patch`: a 2 GB
hard disk image mounts in 2-3 s, a CD image almost at once; v0.4 took about 20 s on 4 KB clusters),
and v041d pc_mgmt's sector copy into ide.v at 2 clocks a word instead of 5 (19.3 -> 7.7 us a
sector at 66 MHz, which the PC waits for between sectors): main_clk +0.488 ns (+0.188 at the
implementation target), hdmi_clk +0.132 ns, qnice_clk +0.260 ns, hold +0.024 ns, routing complete;
97.5K LUTs (72.5 %), 88.17 % slices, block RAM 335/364. Released as v0.4.1.

On the board with v041d (2026-11-30): SpeedSys 4.78 under MS-DOS 6.22 reads linear at 11,168 KB/s
(v022n: 8,917) and buffered at 11,722 KB/s (9,549), random access 0.45 ms (v022n under MS-DOS
7.10: 0.36; v022c under 6.22: 0.42), hard drive speed 1564.64 (v022n: 1902.18; v022c: 1684.85);
PIOTEST 24 MB in 6 passes with nothing wrong, REP INSD 4,149 KB/s (3,856 before the
change), REP INSW 3,477 (3,270): PIOTEST mostly times its own verify. Five copies of a file match
with `fc /b`; DSL 4.4.10's hard disk install (CD reads while the hard disk writes) runs through
and DSL boots from the hard disk; in Windows 95 a Wing Commander III CD copies to the hard disk in
4-5 minutes and `fc /b` finds a ~400 MB file identical; many remounts and soft resets.

The v0.4.1 `.cor` flashed with MEGAFLASH starts from flash (2026-11-30). MEGAFLASH leaves the back
card in SPI mode (`<SD card info>`: "SPI 25 MHz, re-insert for native"), and SpeedSys under
Windows 95's MS-DOS 7.10 then reads linear at 2,749 KB/s (buffered 10,055, random access 0.53 ms,
hard drive speed 1433.28). The card re-inserted (native 4-bit, 50 MHz), the same run (fast test,
read at track 56 of 520): linear 11,488 KB/s, buffered 11,999 KB/s, random access 0.39 ms, hard
drive speed **2059.31**, against v022n's 8,917, 9,549, 0.36 ms and 1902.18 under the same DOS.
Under MS-DOS 6.22 the reads were about the same, so its slower random access (0.45 ms) is the likely
reason for that run's lower index (1564.64).

v0.5 (2026-12-14) is v042w10, a fresh `impl strong` of fpu 7b5495b's hardware: the ET4000/W32i
(hardware cursor, accelerator, linear window, ICS5301 GENDAC), the x87 and divide changes, the
timed CPU reset release and the chain-4 banks that let OS/2 find 2 MB. main_clk +0.300 ns
(0.000 at the implementation target), hdmi_clk +0.453 ns, qnice_clk +0.235 ns, hold +0.059 ns;
94.6K LUTs (70.7 %), 89.66 % slices, block RAM 340.5/364; reset release (`tools/reset_check.tcl`)
recovery +5.42 ns, removal +1.77 ns. The `.cor` flashed with MEGAFLASH starts from flash; with
`/z486/w32i.rom` renamed on the card and the menu's "ET4000/W32i" still on, the PC comes up with
the ET4000AX and boots DOS. Released as v0.5.

v0.6 (2026-12-21) is v06ms, a fresh `impl strong` of main b19f9b5: the Roland MT-32 and CM-32L
in place of the Gravis Ultrasound, the MEGA65 core's CRT look, HDMI 640x480 and 576p, the hard
disk's block mode (pull requests 10 and 11), the instruction fetch fix behind the Ultima
Underworld II freeze, "Reset mixer levels", the NE2000's interrupt mask and CONFIG1, and the
mouse speed (pull request 12). main_clk +0.321 ns (+0.021 at the implementation target),
hdmi_clk +0.362 ns, qnice_clk +0.305 ns, mt32_clk +1.918 ns, hold +0.053 ns; 105.1K LUTs
(78.5 %), 94.85 % slices, block RAM 359/364, 87 DSPs; reset release (`tools/reset_check.tcl`)
recovery +2.94 ns, removal +2.38 ns. Released as v0.6.

v0.6.1 (2026-12-30) is v06ide, a fresh `impl strong` of main 7909b4d: the W32i BIOS as VESA 2.0
(linear framebuffer, palette call, page flips at the retrace, protected mode interface), write
combining and a read buffer for the SVGA framebuffer (W32SPD, off -> on: STOSD 25.7 -> 46.8
MB/s, RAM to video 25.6 -> 46.2, video to RAM MOVSD 6.6 -> 17.0, MOVSB 1.67 -> 5.1), and the
IDE fix for a missing slave (NetBSD's 68 MB disk, issue 13). main_clk +0.302 ns (+0.002 at the
implementation target), hdmi_clk +0.644 ns, qnice_clk +0.033 ns, mt32_clk +2.855 ns, hold
+0.036 ns; 106.1K LUTs (79.3 %), 95.34 % slices, block RAM 359/364, 87 DSPs; reset release
(`tools/reset_check.tcl`) recovery +2.15 ns, removal +3.35 ns. On the board: DOS, Windows 95
and 98 SE, OS/2 Warp 4, Damn Small Linux (hda and hdc only, vesafb at 1024x768) and NetBSD
11.1 (LEGACY kernel: wd0 only, ne1 with DHCP); Quake `timedemo demo1` 8.2 fps.

v0.6.2 (2026-12-31) is v0.6.1's layout (v06ide, the same routed design) with main 5cd2fde's
firmware (`build_r6.sh patch`, all 24 QNICE block RAMs checked against v0.6.1's before
patching): the W32i BIOS's 4F00h copies its mode list into the caller's block (OPENSTEP 4.2
Patch 4's boot loader). Timing, size and reset release as v0.6.1. On the board: OPENSTEP 4.2
with Patch 4's VESA driver at 1024x768x256 from a cold start, 4F00h in DEBUG (the list at
ES:0222, 28 modes), Quake at 640x480 (VESA), The Eleventh Hour, Damn Small Linux's vesafb at
1024x768x16 and Windows 95 at 1024x768 High Color.

v0.6.3 (2027-01-02) is v063mw, a fresh `impl strong` of the CRT menu's Brightness and SVGA
scanlines "Pairs" (bc9aed6) and the memory window for `qmon.py mem` (e305fcf; the build's
source differs from it in one comment). main_clk +0.341 ns (+0.041 at the implementation
target), hdmi_clk +0.301 ns, qnice_clk +0.269 ns, mt32_clk +2.381 ns, hold +0.056 ns; 106.3K
LUTs (79.0 %), 31,892 slices (94.78 %: this report counts no prohibited slices, the earlier
ones 200; 95.34 % on their basis), block RAM 359/364, 93 DSPs; reset release
(`tools/reset_check.tcl`) recovery +2.62 ns, removal +3.22 ns. The window is 201 LUTs and 372
FFs; its paths have 1.9 ns or more at the target (the port-1 mux +2.46, the snoop +3.19, the
DMA's ready +6.03). The same changes without the window (v063br): +0.308 ns (+0.008 at the
target), 106.2K LUTs. On the board: Brightness +25 % and +50 %, "Pairs" at 576p and
1280x1024, Quake `timedemo demo1` 8.2 fps (as v0.6.1), PIOTEST 105 rounds (1,668 MB, 0 wrong;
REP INSW 3332 KB/s, IN loop 3106, REP INSD 3951, IN check 3953), Windows 95 with its startup
sound (16-bit Sound Blaster DMA); `qmon.py mem`: F0000-FFFFF equal to the ROM copy in HyperRAM, MEMTEST 2000 rounds
each with the CPU alone, Sound Blaster DMA reads and floppy DMA writes on the same line,
"Reset the PC" during pokes (the pending one cancelled).

## Builds

The whole core at **64 MHz** with the disks (floppies A: and B:, the IDE hard
disk, the keyboard, the SDRAM clock at 292.5 degrees, debug registers;
incremental from the previous build, CPU pblock, `main_clk` over-constrained
by 0.3 ns during implementation, 18 minutes with synthesis): **all timing
constraints met** with **+0.377 ns** on the PC's clock, no failing endpoint
out of 105,449, hold +0.012 ns, routing complete. 73.1K LUTs (54%), 36.8K
registers, 150.5 block RAM tiles, 86 DSPs.

| Clock | Period | Disks build | First booting build | BIOS loader build | Without the over-constraint |
|---|---|---|---|---|---|
| `main_clk` (the PC) | 15.625 ns | **+0.377 ns** (~65.6 MHz) | +0.327 ns | +0.303 ns | +0.016 ns |
| `hr_clk` (HyperRAM) | 10.000 ns | +0.284 ns | +0.179 ns | +0.194 ns | +0.182 ns |
| `hdmi_clk` | 13.468 ns | +1.707 ns | +2.032 ns | +1.599 ns | +1.854 ns |
| `qnice_clk` | 20.000 ns | +0.561 ns | +0.635 ns | +1.198 ns | +0.999 ns |
| `pc_audio_clk` | 40.723 ns | +3.308 ns | +7.496 ns | +8.900 ns | +7.557 ns |

A build can meet every constraint and still not start the PC: the first CD-ROM
build (2026-10-31) hung before the BIOS's POST 77, z486's watchdog reporting
`Z386 STALL R=1 C=F000 E=0000FFF0` (the first fetch never answered), at every
SDRAM clock phase and after a power cycle. The same sources with the drive
switched off booted, and so did the next full build with it on (a different
placement): something outside the timing analysis was marginal in that one
placement. If a new build shows no POST 77, build again before suspecting the
change.

Found 2026-12-13: the CPU's reset release was never timed. `CORE.xdc` cut every
path from `system.sv`'s `cpu_reset_n` and `boot_done` (copied from
`z486_mister.sdc`, "asynchronous by design"), but both are main-clock registers
driving z486's synchronous reset, some asynchronous clears and ~21,000 other
endpoints. Measured on saved layouts (`tools/reset_skew.tcl`), the release took
31-49 ns, ~7,500 of ~12,400 CPU endpoints past one 15.15 ns clock, in good and
bad layouts alike: the CPU left reset over two to three clocks, differently in
each layout. v042w8 (fresh `impl strong`) never started the PC; v042w8d, the same
sources placed again, ran DOS and the benchmarks but stopped every Windows 95
start with a #GP that the whole-PC simulation of the same sources does not show.
Now `cpu_reset_n` is timed and replicated (recovery and removal at the clears
included) and releases the CPU 8 clocks after `boot_done` rose; `boot_done` is
bounded to two clocks only into the CPU, which is held in reset while it
changes, and single-clock elsewhere. v042w9 (the same sources plus this): main
clock +0.324 ns, reset recovery +3.86 ns and removal +2.49 ns at all 1,291 clear
pins, release setup +2.16 / hold +0.30 ns (`tools/reset_check.tcl`); on the
board 10 of 10 PC resets to DOS and 7 of 7 Windows 95 starts.

The first booting build (the SDRAM clock at 292.5 degrees) had +0.327 ns, out of
97,745 endpoints, with 67.1K LUTs (50%), 33.8K registers and 141.5 block RAM
tiles. The debug build before it (a full `impl strong` with the phase still at 180
degrees) ended at +0.134 ns, short of the 0.3 ns target; the incremental run
(`impl incr`, 99.97 % of cells and nets reused, 38 minutes with synthesis)
reached it.

Vivado stops optimizing a clock once it meets timing, so without help the
64 MHz build ended at +0.016 ns, where the next build's variation could tip it
over. `CORE/CORE-impl.xdc` (implementation only) adds 0.3 ns of setup
uncertainty to `main_clk`: place, route and phys_opt aim for 15.325 ns
(65.25 MHz) and reach it (+0.002 and +0.003 ns there in the two builds so
far). `build_impl.tcl` takes the extra uncertainty out before the final
checkpoint and the reports, so they judge against the real 64 MHz;
`summary.txt` lists `main_clk` against both. The other clocks' slack moves
with placement and stays clean.

The slowest paths are still the CPU's, within a few ps of each other at the
target: the prefetch pointer into the decoder's group ROM (18-22 logic
levels), the address unit into the TLB (18) and into the data unit's
registers (21-23), the data unit's write-back (30).

The x87's direct loads and stores (`fpu` branch, z486 026ae5b, 2026-11-04;
[x87](x87.md)), against v0.1-preview:

| Build | `main_clk` | LUTs | Registers | Block RAM | DSPs |
|---|---|---|---|---|---|
| v0.1-preview (`impl incr`) | +0.436 ns | 83,232 | 44,162 | 258.5 tiles | 70 |
| Direct loads, `impl incr` from v0.1-preview | -0.533 ns (607 failing) | 83,704 | 44,315 | 258.5 | 70 |
| Direct loads and stores, `impl strong` | **+0.318 ns** (+0.018 at the target) | 82,904 | 44,399 | 258 | 70 |
| Plus overlap and the shorter retire (z486 74acd11), `impl strong` | **+0.544 ns** (+0.244 at the target) | 84,951 | 44,695 | 258 | 70 |
| Plus exp/log on the polynomial engine (z486 2d424f5), `impl strong` | **+0.326 ns** (+0.026 at the target) | 84,744 | 44,262 | 255 | 67 |
| Plus fast FRNDINT, FSCALE and WAIT (z486 dc48781), `impl strong`: never booted | +0.528 ns (+0.228 at the target) | 86,285 | 44,238 | 255 | 67 |
| The same, `impl strong incr` from the exp/log build (99.3 % of nets reused): boots | +0.305 ns (+0.005 at the target) | 86,195 | 44,260 | 255 | 67 |
| The same, `impl` (the strategy's Explore placer): boots | **+0.607 ns** (+0.307 at the target) | 85,661 | 44,207 | 255 | 67 |
| Plus faster stores (z486 fe56218), `impl strong`: boots | **+0.379 ns** (+0.079 at the target) | 86,048 | 44,383 | 255 | 67 |
| The same, `impl strong incr` from fpu3c (89 % of cells reused) | +0.317 ns (+0.017 at the target) | 85,957 | 44,329 | 255 | 67 |

The microcode ROM's 3072 words fit the block RAMs its 2560 had. The
incremental run reused 96.5 % of v0.1-preview's cells and squeezed the new
logic in around them: the paths that failed were old ones, routing 71-79 % of
their delay (the prefetch pointer into the group ROM, the x87 multiplier, the
TLB into OPR_R, the segment limit). A fresh `impl strong` placed it all with
room; its slowest paths are the load forwarding into the data unit's
registers, the x87 multiplier (+0.332 ns) and the TLB into the address unit.
With the overlap (2,000 more LUTs, in x87_control) the build came out
better still: no x87 path among the slowest, which are the data unit's
write-back, the prefetch pointer into the group ROM and the microcode ROM's
address. Exp/log on the engine freed the log/exp table's 3 block RAM tiles
and 3 DSPs (its interpolation); its slowest paths are the TLB into the data
cache's PLRU bits and the load forwarding, none in the x87
(`z486-R6-fpu2.cor`).

Fast FRNDINT, FSCALE and WAIT added about 1,500 LUTs. Their first build met
every constraint and did not start the PC, like the first CD-ROM build: the
CPU left the BIOS before POST 77 and ran leftover code in low memory (CS 0392,
0082, 0006...), in 10 of 11 boots at the usual SDRAM clock phase, with the L2
cache on or off (the one that got past POST 77 came during a phase sweep,
where -160..+160 all did; the next boot at 0 failed again). The same sources
boot FreeDOS in z486_MiSTer's whole-PC Verilator model, and placed again from
scratch with the Explore directive they boot on the board
(`z486-R6-fpu3c.cor`, the most slack of these builds; its slowest paths are
the load forwarding into the data unit's registers, the TLB into the address
unit and the prefetch pointer into the group ROM, none in the x87). The
incremental build from the exp/log placement (`z486-R6-fpu3b.cor`) boots
too. So a build that shows no POST 77 gets another placement before
anyone suspects the change. fpu3's layout fails the same way on a second
MEGA65, where fpu3c boots: a flaw of the layout that the timing analysis does
not see, not a weak spot of the first board. Both layouts that failed
(`z486-R6-cdrom.bit`, `z486-R6-fpu3.bit`) are kept to look for it.

The faster stores (`z486-R6-fpu4.cor`) closed with 0.38 ns to spare, their
slowest paths the CPU's (the load forwarding into ECX, the TLB into the
segment descriptor cache), and boot on the board; `z486-R6-fpu4b.cor` is the
same sources placed from fpu3c's layout, a spare.

The one-step add (`z486-R6-fpu5.cor`, z486 dbc5fe1; its barrel shift and
leading-zero count are about 330 more LUTs) closed with 0.30 ns to spare on
main_clk, its slowest paths the TLB into the TLB's own registers and into
the address unit, none in the x87. It boots on the board (8347 Softstones in
Dr. Hardware, from fpu4's 7950).

16-bit CALL and RET on the hardwired paths (`z486-R6-fpu6.cor`, z486 7e189be,
about 575 more LUTs) closed with 0.35 ns to spare on main_clk, its slowest
paths the microcode ROM's output into the address unit and the segment
registers, none of the RET's. It boots on the board (Hardstones 26,985,
from fpu5's 26,912).

CMP r,m as a direct ALU load (`z486-R6-fpu7.cor`, z486 533b8a1, on top of
fpu6; about 625 more LUTs) closed with 0.30 ns to spare on main_clk (0.002 ns
at the implementation target), its slowest paths a memory-load commit into
the general registers (whose write now skips a CMP), then the x87
multiplier (+0.517 ns). It never started the PC: POST 00, the CPU stuck in
the BIOS's copy helpers (F000:004C and 0068) with the SDRAM busy, no frames
out, while fpu6 booted on the same board right after. Another flawed layout,
as fpu3's: `z486-R6-fpu7.bit` is kept with the other two.

The same sources placed from fpu6's layout (`z486-R6-fpu7b.cor`, `impl strong
incr`, 99.97 % of cells reused; 87,750 LUTs, 44,435 registers, 255 block RAM
tiles, 67 DSPs) close with 0.136 ns to spare at the real 64 MHz, 0.164 ns
short of the implementation target (12 endpoints), hold +0.036 ns, every
other clock met. Its slowest paths are the data unit's shift into the TLB and
the prefetch pointer into the group ROM. It boots on the board: Hardstones
26,987 (fpu6 26,985), Softstones 8347 and Quake 7.8 fps (both as fpu5).

The VGA connector's sync polarity, the "Refresh" menu line and the SD slot fix
(c0ccc59, on top of fpu7b) missed by 0.100 ns at the real 64 MHz placed from
fpu7b's layout (`impl strong incr`, 99.97 % reused; 11 CPU endpoints, none of
the new logic's). Placed fresh (`z486-R6-vgasdb.cor`, `impl`, Explore; 87,218
LUTs, 44,459 registers, 255 block RAM tiles, 67 DSPs) they close with 0.482 ns
to spare at 64 MHz and 0.182 ns at the implementation target, hold +0.051 ns,
every other clock met: the most margin since the pblock. Its slowest path is
the TLB into the segment limit. Not on the board yet; a fresh layout, so the
first test is that the PC starts at all.

70 Hz native HDMI, the VGA connector fed from the HDMI picture and the menu's
"Joystick: Off" (`z486-R6-vga70b.cor`, on top of vgasdb): placed from vgasdb's
layout (`impl strong incr`) only 96 % of the nets could be kept (the VGA pins'
signals now come from the HDMI side), the router stuck on one congested node
and went from +0.1 to -2.4 ns in its rip-up iterations; stopped after 2 h 13 min.
Placed fresh (`impl`, Explore; 85,848 LUTs, 43,350 registers, 253 block RAM
tiles, 66 DSPs: the analog pipeline's VGA path is gone) it closes with 0.447
ns to spare at 64 MHz and 0.147 ns at the implementation target, hdmi_clk
+0.744 ns at 90 MHz, hold +0.036 ns, every clock met. Its slowest path is the
prefetch pointer into the decoder's group ROM. On the board it boots; VGA on a
Dell P1917S is 720x400 at 70 Hz with clean text (no shimmer, the first column
whole), HDMI 70 Hz in DOS too, and "Joystick: Off" lets DOS Quake start without
its calibration.

The RTC read check, the PC's clock on every restart, the drive LED and the
DSP's output stage (`z486-R6-rtcsnd.cor`, 1e699d1, on top of vga70b): placed
from vga70b's layout (`impl strong incr`, 98.4 % of cells and 94 % of nets
kept, 42 minutes; 86,272 LUTs, 43,554 registers, 253 block RAM tiles, 66 DSPs)
it closes with 0.473 ns to spare at 64 MHz and 0.173 ns at the implementation
target, hold +0.036 ns, every clock met. qnice_clk is down to +0.128 ns (from
+0.649), on QNICE's device reads into its CPU (one more register source).
On the board it boots and reads the clock right after the load; its drive LED
stays amber (it took the SD request toggle for a level; fixed in the source,
for the next build).

The drive LED fix, the 25-row menu canvas, the smaller menu (75 % in the
640/720-pixel modes) and the I/O trace's quiet mode (`z486-R6-osmled.cor`, on
top of rtcsnd): placed from rtcsnd's layout (`impl strong incr`, 99.3 % of
cells and 97 % of nets kept, 40 minutes; 86,338 LUTs, 43,568 registers) it
closes with 0.379 ns to spare at 64 MHz and 0.079 ns at the implementation
target, qnice_clk +0.130 ns, hold +0.036 ns, every clock met. On the board the
drive LED follows the disk accesses in Windows 95, and the file browser fits at
70 Hz; the 75 % menu, though, sat in from the corner and looked soft (fixed for
the next build: half size, anchored in the corner).

The Amiga mouse's right and middle buttons on a mouSTer's active POT lines
(`z486-R6-amouse.cor`, d0da0e9, on top of osmled): placed from osmled's layout
(98.8 % of nets kept, 25 minutes; 86,391 LUTs, 43,622 registers) it closes with
0.361 ns to spare at 64 MHz and 0.061 ns at the implementation target, hold
+0.036 ns, every clock met. Not on the board yet.

The menu at half size in the 640/720 modes, kept in the top right corner
(`z486-R6-osm50.cor`, 39ad0f7, on top of amouse, so with its mouse buttons):
placed from amouse's layout (97.8 % of nets kept, 25 minutes; 86,463 LUTs,
43,665 registers) it closes with 0.393 ns to spare at 64 MHz and 0.093 ns at
the implementation target, hold +0.036 ns, every clock met. On the board
(2026-11-07) it starts the PC, and the menu is right: half size, crisp, in the
top-right corner. A mouSTer in Amiga mode with `activepotlines=true` is seen
as an Amiga mouse with both lines driven (SID 0), and its right button works in
Windows 95. The middle button is not tested (Windows 95 ignores it). A soft
reset keeps the time (the RTC is copied into the CMOS again on the reset).
Switching the mouSTer between Amiga and 1351 mode while Windows 3.11 runs
works both ways (pointer and buttons).

The keyboard fix (`z486-R6-kbd.cor`, 516273d, on top of osm50: no release lost when
the event FIFO is full, the sweep, the translator reset with the PC, its state in
`qmon.py status`): placed from osm50's layout (97.8 % of nets kept, 41 minutes;
86,106 LUTs, 43,737 registers) it closes with 0.400 ns to spare at 64 MHz and
0.100 ns at the implementation target, qnice_clk +0.138 ns, hold +0.036 ns, every
clock met. On the board (2026-11-07) it starts the PC, and `qmon.py status` shows
the keyboard line (no Shift held back, no sweep releases). Shift+F7 (F8) at
Windows 95's start brings up its startup menu, and afterwards Shift, `:` and
the other added Shifts still work (no Shift held back, the sweep sent nothing:
the FIFO lost no release). PIOTEST on the card reformatted with 16 KB clusters:
REP INSW 3,040 KB/s, IN loop 1,918, REP INSD 3,655, IN check 2,226, 16 MB without
a wrong byte, as before.

Disk writes in runs (`z486-R6-wrun.cor`, dc297d1, on top of kbd: one CMD25 per IDE
write command, a four-slot write buffer): placed from kbd's layout (97.7 % of nets
kept, 25 minutes; 86,700 LUTs, 43,883 registers) it closes with 0.365 ns to spare at
64 MHz and 0.065 ns at the implementation target, qnice_clk +0.236 ns, hold
+0.036 ns, every clock met. On the board (2026-11-07) it starts the PC; 4,168
sectors written with nothing failed, a write answered in 51 us on average (the
slowest 2.8 ms: a command's last sector, which waits for its run to be on the
card), from 6,135 us with one CMD24 per sector on kbd; five copies of QBASIC.EXE
compare equal with `fc /b`; PIOTEST's reads as before (REP INSW 3,031 KB/s, REP
INSD 3,637, 20 MB without a wrong byte).
Crusader: No Remorse's 55 MB install from the CD: 62,151 sectors written in
its first 30 MB at 144 us a sector on average (the slowest 35 ms, the card's
own housekeeping), nothing failed: about 9 seconds of writing where one CMD24
per sector took about 6 minutes; the install now waits on the CD and the CPU.

HiColor and TrueColor in a PC's pixel order (`z486-R6-hicol.cor`, 5fc2e68, on top of
wrun: the framebuffer format BGR, 1555): placed from wrun's layout (99.98 % of nets
kept, 23 minutes; 86,710 LUTs, 43,884 registers) it closes with 0.365 ns to spare at
64 MHz and 0.065 ns at the implementation target, qnice_clk +0.154 ns, hold
+0.036 ns, every clock met. On the board (2026-11-07) Windows 95 at High Color
(16 bit), 800x600, has its colours right: the teal desktop, navy title bars, yellow
folders, the palette's rainbow; True Color (24 bit), 640x480, too. Display
Properties' sample bar shows the same stepped two rainbows at 16 and 24 bit (coarser
at 256 colours): Windows' picture, not the colour depth.
Benchmarks on hicol (2026-11-07): 3DBench 1.0 47.9 fps, where Phil's Computer Lab
lists 48.1 for a 486DX2-66 (its [benchmark sheet](https://docs.google.com/spreadsheets/d/1lvF9nOAMKLeCpHR_SaA48M7sUXItwIi72gHRcw0wpNU/)'s 29 DX2-66s: median 43.4, 20.9 to
51.7; Quake 6.7, at most 7.5, where z486 has 7.8; DX2-80s 56.1 and 8.1, DX4-100s
60.6 and 9.1); PC Player Benchmark (VGA 320x200) 13.2 fps (DX2-66s: median 10.9, at
most 12.5; DX2-80s 13.4; DX4-100s 14.7); Landmark System Speed Test 6.00: an
80486DX at 65.775 MHz with an 80487, CPU 322.32 MHz AT, FPU 293.33 MHz 80287,
video 25,869 chr/ms; Norton SI 8.0 CPU index 121.7; SpeedSys's VESA memory 20,786 KB/s (its own sample of a
Pentium MMX 200 with an S3 ViRGE: 11,289); SpeedSys itself stops after its system
box, in a loop reading port 61h (the I/O trace's timer option is for that).

Debug readouts (`z486-R6-natdbg.cor`, d255437 and 46be0ff, on top of hicol: native mode's
measurement in `qmon.py status`, the I/O trace's timer option): placed from hicol's layout
(98.5 % of nets kept, 30 minutes; 86,785 LUTs, 43,943 registers) it closes with 0.532 ns
to spare at 64 MHz and 0.232 ns at the implementation target, qnice_clk +0.741 ns,
hr_rwds +0.066 ns, hold +0.036 ns, every clock met. Not on the board yet.

Super VGA 16 colours (`z486-R6-svga16.cor`, 418ab4c and dd5cfab on top of natdbg: the
scaler at 16 bit for pictures wider than 720 pixels and ascal's 16-bit line fix; with
e85c57f, an ISO that starts with text is no cue sheet): placed from natdbg's
checkpoint, its only failures were `scaler_16bpp`'s crossing into hdmi_clk (-2.343 ns,
timed as synchronous with 0.347 ns). With `CORE.xdc`'s cut on the same layout it has
0.580 ns to spare at 64 MHz and 0.280 ns at the implementation target, hdmi_clk
+0.731 ns, hr_rwds +0.217 ns, hold +0.036 ns, every clock met (86,915 LUTs, 44,011
registers). On the board (2026-11-08) PAT.COM's 800x600 and 640x480 16-colour
pictures are right and steady, and Windows 3.11 at "Super VGA (800x600, 16 colors)"
no longer flickers, jumps or draws stray lines. Native mode leaves out PAT's top
frame line: the line it measures short. The Eleventh Hour's ISO, whose first sector
starts with text and which the firmware refused as a cue sheet over 16K, now mounts
and its installer runs.

Windows 95's CD-ROM driver (`z486-R6-cdsvc.cor`, b3413b4 on top of svga16: status
bit 4, SERVICE on a packet device, no longer set): placed from svga16's layout (99.8 %
of nets kept) it closes with 0.307 ns to spare at 64 MHz and 0.007 ns at the
implementation target, hdmi_clk +0.439 ns, hold +0.025 ns, every clock met (86,701
LUTs, 44,111 registers). On the board (2026-11-08) Windows 95 with its second IDE
controller back finds the CD-ROM drive and uses its own driver: AutoRun starts
Phantasmagoria's installer, Media Player plays Gabriel Knight 2's AVI from the CD, CD
Player plays King's Quest VI's audio tracks.

The HiColor DAC (`z486-R6-hdac.cor`, b87655c on top of cdsvc): placed from cdsvc's
layout (98.5 % of nets kept). Post-route phys_opt left two nets of the x87's command
ROM partially routed (DRC RTSTAT-2: no bitstream); `route_design` on the same
checkpoint finished them, and it closes with 0.131 ns to spare at 64 MHz, hdmi_clk
+0.519 ns, hr_rwds +0.209 ns, hold +0.025 ns, every clock met (86,759 LUTs, 44,193
registers). On the board (2026-11-08) VBEPROBE reads 4F03h as 0110h and 0111h after
setting them (cdsvc: 0101h for both), HICOL's 16-bit ramps are one ramp each (cdsvc:
red and green twice), 15- and 24-bit ramps right; Windows 95 at High Color shows
GRAD.BMP's ramps smooth. But the BIOS now offered 800x600 at 24 bit (115h), whose
picture came out as stripes: the next build's 8-bit register index takes that back.

v0.2 (`z486-R6-v0.2.cor`, built as `z486-R6-v02`: fcac637, the DAC's 8-bit register
index, on top of hdac): placed from hdac's finished layout (99.8 % of nets kept, 25
minutes) it closes with 0.411 ns to spare at 64 MHz and 0.111 ns at the implementation
target, hdmi_clk +0.519 ns, hr_rwds +0.216 ns, qnice_clk +0.844 ns, hold +0.025 ns,
every clock met, every net routed (86,795 LUTs, 44,199 registers). In the full-system
simulation the BIOS marks 115h unavailable again and still reads 110h/111h back. On the
board (2026-11-08, loaded over JTAG, then flashed with MEGAFLASH and started cold):
VBEPROBE reads 110h/111h back and lists 115h as unavailable (`a1A`), `HICOL 115` is
refused; The 7th Guest, Windows 3.11 at 800x600 in 16 colours, Phantasmagoria and King's
Quest VI as before, Quake's `timedemo demo1` as before (7.8 fps); SBMIX after a cold start shows every mixer volume at its reset value
(29 of 31). Once speech sounded quiet against the music (The 7th Guest, Phantasmagoria,
KQ6); it did not come back, on JTAG or flashed, and the Sound Blaster's path has not
changed since v0.1 apart from the output stage, which passes a playing sound as it is.

The road there, at 66.667 MHz (CORE-R6.xpr, Performance_ExplorePostRoutePhysOpt),
with and without the CPU's pblock (`pblock_z486_cpu` in CORE.xdc: clock regions
X0Y1..X1Y2, rows 50..149):

| `main_clk` (15.000 ns) | Without pblock | With pblock | Pblock, `impl strong` |
|---|---|---|---|
| Setup slack | -1.202 ns | -0.392 ns | **-0.249 ns** |
| Est. Fmax | ~61.7 MHz | ~65.0 MHz | **~65.6 MHz** |
| Failing endpoints | 1,848 | 508 | 317 |
| Total negative slack | -826 ns | -83 ns | -28.6 ns |

`impl strong` places with `-directive ExtraTimingOpt` (worse after placement,
-2.27 against -1.26 ns, better after routing, -1.16 against -1.56 ns) and adds a
post-route `phys_opt_design -directive AggressiveExplore` after the strategy's
`Explore` pass (-0.475 -> -0.249 ns).

| | Used | Of the FPGA |
|---|---|---|
| LUTs | 66.4K | 50% |
| Registers | 32.7K | 12% |
| Block RAM | 140.5 tiles | 38% |
| DSPs | 86 | 12% |

In all of these runs every other clock, hold, routing and every clock
crossing are clean.

Without the pblock the CPU spread over six clock regions across the full chip
width. With it, what still fails is a flat wall of CPU paths between -0.29 and
-0.39 ns: the data-cache address into the decoder's PLA ROM (18-19 logic
levels), the segment unit into the TLB and into itself (19-26), the data
unit's write-back (23-28). Routing is still 76-84 % of their delay; the x87
multiplier no longer fails.

From the 66.667 MHz `impl strong` result, 65 MHz would have had about
+0.14 ns and 64 MHz about +0.38 ns; 64 MHz then met timing as above.

Out of context, placed and routed:

| Build | Target | Setup slack | Est. Fmax | LUTs | Block RAM | DSPs |
|---|---|---|---|---|---|---|
| CPU + x87 | 66 MHz | +0.228 ns | ~67 MHz | 39.8K (30%) | 26 tiles | 25 |
| CPU + x87 | 85 MHz | -2.692 ns | ~69 MHz | 41.0K (31%) | 26 tiles | 25 |
| `system.sv` | 66 MHz | +0.005 ns | ~66 MHz | 48.8K (36%) | 101 tiles (28%) | 26 |

`system.sv` by block: CPU 40.2K LUTs, sound (OPL3/SB) 1.9K, VGA/ET4000 1.2K
with 64 RAMB36 for the 256 KB of plane memory, floppy 1.1K; the rest is small.
Hold failures in the out-of-context runs all start at input ports and exist
only out of context.

The slowest paths go through the CPU's address and segmentation logic (TLB,
segment descriptor cache, data-cache hit). +0.005 ns at 66 MHz is within the
build-to-build variation, so the real build needs margin: shorten those paths,
over-constrain, or both.

#!/usr/bin/env python3
# Reads z486's debug registers (C_DEV_PC_CTL, CORE/vhdl/mega65.vhd) and the disks' (C_DEV_PC_DISK,
# disk_sd.vhd) over the MEGA65 JTAG adapter's UART, 115200 8N1, while the Shell and the PC run:
# through the firmware's serial commands (m2m-rom.asm, HANDLE_CORE_IO: R/W QNICE memory, D/P a
# device's registers), no debug mode needed. QMON_MONITOR=1 talks to the QNICE monitor of the M2M
# debug mode instead (hold Run/Stop + Cursor Up, then press Help). QMON_PORT overrides the serial
# port.
#
#   qmon.py CMD...            each CMD is sent as is (a firmware command such as "R80008",
#                             or a monitor command in debug mode); the replies are printed
#   qmon.py status            z486's debug snapshot (C_DEV_PC_CTL 0x10..0x17) and the log
#   qmon.py boot PHASE [SECS] reset the PC with the SDRAM clock at PHASE fine steps (13.95 ps at
#                             64 MHz, 27.06 ps on the 66 MHz build: 560 steps a period)
#                             from 292.5 degrees, wait SECS (default 3), print the status
#   qmon.py sweep FROM TO STEP [SECS]   boot at each phase, one summary line each
#   qmon.py disks             the disks (disk_sd.vhd, C_DEV_PC_DISK): mounts, statistics, times
#   qmon.py l2 [on|off]       the L2 cache: line fills from it and from the SDRAM (rates over
#                             2 s); on/off switches it (on empties it first)
#   qmon.py l1 on|off         z486's L1 caches (every access uncached while off; after on,
#                             reset the PC: their lines may be stale)
#   qmon.py wc [on|off]       the framebuffer's write combining (main_memory.sv, z486_sources.py;
#                             C_DEV_PC_CTL 0x0059 bit 8; on after the core loads): off sends
#                             every store to HyperRAM on its own again, for comparing
#   qmon.py rb [on|off]       the framebuffer's read buffer (main_memory.sv, z486_sources.py;
#                             C_DEV_PC_CTL 0x0059 bit 9; on after the core loads): off reads
#                             every dword from HyperRAM on its own again, for comparing
#   qmon.py vram [secs]       the CPU's reads of the framebuffer per second over secs seconds
#                             (default 2), how many the read buffer answered, its bursts
#                             (C_DEV_PC_CTL 0x005A..5D, a 16 ms snapshot)
#   qmon.py fast [MASK|all|none]  z486's fast paths off one by one (debug, z486.sv
#                             fast_off_sel, C_DEV_PC_CTL 0x0059): MASK in hex, a set bit turns
#                             that path off (taken at the CPU's next pipeline flush); no
#                             argument prints the mask with the paths' names
#   qmon.py disks clear       zero the disks' statistics
#   qmon.py disks watch [s]   sectors per second over s seconds (default 10)
#   qmon.py xadc              the FPGA's temperature, VCCINT, VCCAUX, VCCBRAM: now, and the
#                             lowest and highest since the core was loaded (xadc_mon.vhd)
#   qmon.py iotrace           the I/O trace (mega65.vhd p_main_iot): the last 1024 accesses to
#                             the DMA controllers, PICs, 8042 and Sound Blaster, its IRQs, its
#                             DMA requests' long waits and the DMA commands its DSP held back,
#                             with microseconds, and its samples' big jumps; stops it first
#                             ("peek": reads it running)
#   qmon.py iotrace start [freeze] [once] [quiet] [timer] [mpu]
#                             start it again (empty); "freeze": stop at the card's first 1 ms
#                             wait; "once": stop when full (the first 1024 entries); "quiet":
#                             leave out DMA flip-flop clears and status reads (a driver polling
#                             its position fills the trace with them in a tenth of a second);
#                             "timer": the PIT (40-43h) and port 61h too, writes and reads that
#                             change (what a program waits on there); "mpu": the MPU-401's
#                             ports (330h data, 331h status/command: the MT-32's MIDI),
#                             the DMA controllers, the PICs without the timer's, keyboard's and
#                             mouse's interrupts, and IRQ 3/5/7/9/10/11 rising and falling
#   qmon.py iotrace jump [N]  the smallest sample jump it logs, N/256 of the full range
#                             (default 64)
#   qmon.py sbfix [on|off]    the Sound Blaster's stalled-transfer fix (sound_dsp.v's
#                             dma_take_starved, z486_sources.py; on after the core loads)
#   qmon.py sbsoft [on|off]   the Sound Blaster DSP's output stage (z486_mega65.sv's sb_soft:
#                             its output glides to 0 when it stops or mutes; on after the
#                             core loads), for listening both ways
#   qmon.py joy [secs]        port 2's joystick (the game port) over secs seconds (default
#                             30): every change of its directions and buttons; fire 2 and 3
#                             are its paddle lines (pins 9 and 5, or as the menu says)
#   qmon.py intahold [on|off] the PIC holds its vector from the CPU's first INTA to its
#                             acknowledge (pic_inta_bridge.sv's vector_hold, z486_sources.py;
#                             on after the core loads; off, an IRQ that rises in between can be
#                             acknowledged in place of the one the CPU took, and is lost)
#   qmon.py pic               the PICs' IRR, ISR and masks, the IRQ lines, the 8042's state, the
#                             INTAs acknowledged with another vector, the mouse (also in status)
#   qmon.py bios              whether the system BIOS's copy has the mouse handler's sync check
#                             (m2m-rom.asm's bios_patch.asm: z486_MiSTer's boot0.rom only)
#   qmon.py c1351 [normal|flipx|flipy|flipxy] [swap|noswap]
#                             the mouse on port 1: an Amiga mouse or a 1351 (pc_mouse.vhd), the
#                             paddle values, and a 1351's axes reversed or swapped (default
#                             normal, noswap: x on POT X, pin 9)
#   qmon.py w32               the ET4000/W32i (the menu's "ET4000/W32i", w32_top.sv): CRTC 30h/36h,
#                             the linear window, the GENDAC's depth, the sprite on, the MMU
#                             region, the accelerator's status and its blocks (w32_acl.sv)
#   qmon.py cd                the CD-ROM's disc (its track table, C_DEV_PC_CDTOC, written by
#                             m2m-rom.asm's cdimage.asm) and its audio (pc_cdrom.vhd): the
#                             status, the LBA heard, the FIFO's underruns and lowest fill
#   qmon.py fdd               the internal floppy drive as a PC drive (fdd_phys.vhd): requests,
#                             errors, ID and data fields read, sectors written, the track buffer, the head, the
#                             data separator's cell and the disk's speed
#   qmon.py ide [N]           the IDE trace (mega65.vhd, pc_mgmt.vhd): the last N events
#                             (default 40, at most 512) of both IDE channels and the floppies,
#                             with milliseconds before the newest
#
# Remote control (the firmware's M, E, K, Z and C_DEV_PC_CTL 0x0050..0x0052):
#   qmon.py type TEXT         TEXT as key presses, US layout (the PC without KEYB): "\n" is
#                             Enter, {NAME} a key (ESC ENTER TAB BS SPACE UP DOWN LEFT RIGHT
#                             PGUP PGDN HOME END INS DEL F1..F12 CTRL ALT SHIFT ALTGR),
#                             {CTRL+ALT+DEL} keys held together
#   qmon.py mouse DX DY       move the PC's PS/2 mouse by DX, DY counts (DY up is positive, as
#                             PS/2 counts it; the PC's driver may still accelerate)
#   qmon.py mouse click [left|right|middle] [double]
#   qmon.py mouse hold left|right|middle|none   hold buttons until the next change
#   qmon.py mount UNIT PATH   mount the image PATH (from the card's root) as the menu does;
#                             UNIT a, b, hdd or cd (0..3); the hard disk is remembered
#   qmon.py eject UNIT
#   qmon.py keys KEY...       the menu keys, one after the other: HELP UP DOWN LEFT RIGHT
#                             RETURN SPACE RUNSTOP F1 F3 (HELP opens the menu)
#   qmon.py menu              the on-screen menu's text, read from its VRAM
#   qmon.py shot FILE [BUF]   a screenshot of the PC's picture as a PNG: the scaler's input
#                             buffer BUF (0..2, default 0) at the picture's size, about 15 s
#                             for a text screen; a mode the scaler shows straight from the
#                             PC's memory (its frame buffer mode) is not in it
#
# The PC's memory while it runs (the memory window: C_DEV_PC_MEM / C_DEV_PC_MEMB, pc_memwin.vhd,
# pcmem_port.sv; about 3.5 KB/s). ADDR: a physical address in hex (9F000) or SEG:OFF in hex
# (0040:006C); LEN: bytes, decimal or 0x hex (default 256). 0F800000 and up (the fixed linear
# window) is the SVGA framebuffer, read from HyperRAM. A0000-BFFFF is the SDRAM under the VGA's
# window, not the VGA's planes.
#   qmon.py mem ADDR [LEN]    hex and ASCII
#   qmon.py mem save ADDR LEN FILE    the bytes into FILE
#   qmon.py mem find PATTERN [FROM [TO]]   where PATTERN is (hex bytes E803, t:text, w:N for
#                             a 16-bit value, d:N for a 32-bit one; default 0-9FFFF)
#   qmon.py mem diff FILE1 FILE2 [ADDR]   offline: the bytes that differ between two saves
#                             (ADDR: where the saves start)
#   qmon.py mem poke ADDR BYTE...   write bytes (hex), each with its own byte enable, in order,
#                             then read them back; a timeout is waited out and reported (the
#                             write ran late, was cancelled, or the PC's reset left it unknown)
#                             and the bytes after it are not sent
#   qmon.py mem test ADDR [N] MEMTEST.COM's test line (the address it shows): N rounds
#                             (default 200) of a poke into the line the PC's CPU is using,
#                             checked through the CPU's echo, its counter and its error count
import os, re, sys, termios, time

PORT = os.environ.get("QMON_PORT", "/dev/cu.usbserial-101")

fd = os.open(PORT, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
a = termios.tcgetattr(fd)
a[0] = 0                                   # iflag
a[1] = 0                                   # oflag
a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
a[3] = 0                                   # lflag
a[4] = a[5] = termios.B115200
termios.tcsetattr(fd, termios.TCSANOW, a)
termios.tcflush(fd, termios.TCIOFLUSH)


def read_for(secs, until=b"QMON> "):
    # Up to and including the first `until`: the Shell may log right after a command's prompt
    # (the memory report when the menu first opens, "Changing directory to: ..." in the file
    # browser), in the same read or later; cmd() drops what is left before the next command.
    buf = b""
    end = time.time() + secs
    while time.time() < end:
        try:
            d = os.read(fd, 4096)
            if d:
                buf += d
                if until and until in buf:
                    buf = buf[:buf.index(until) + len(until)]
                    break
                continue
        except BlockingIOError:
            pass
        time.sleep(0.005)
    return buf.replace(b"\r", b"").decode("latin-1")


MONITOR = os.environ.get("QMON_MONITOR") == "1"
cur_dev, cur_win = 0, 0                    # the device window the next D/P command selects


def cmd(c, secs=5.0):
    termios.tcflush(fd, termios.TCIFLUSH)  # the Shell's log after the last prompt, if any
    if MONITOR:                            # the monitor reads keys one at a time
        for ch in c.encode():
            os.write(fd, bytes([ch]))
            time.sleep(0.004)
    else:                                  # the firmware's UART has a 32-byte FIFO
        os.write(fd, c.encode())
    return read_for(secs)


def poke(addr, val):
    global cur_dev, cur_win
    if MONITOR:
        cmd("MC%04X%04X" % (addr, val & 0xFFFF))
    elif addr == 0xFFF4:                   # M2M$RAMROM_DEV / _4KWIN: for the next D/P
        cur_dev = val
    elif addr == 0xFFF5:
        cur_win = val
    elif 0x8000 <= addr <= 0x8FFF:
        cmd("P%04X%04X%04X%04X" % (cur_dev, cur_win, addr, val & 0xFFFF))
    else:
        cmd("W%04X%04X" % (addr, val & 0xFFFF))


def dump(start, end):
    # Three tries: the firmware may not poll the serial port for a moment (the core starting,
    # the menu closing), and a reply then comes in late or not at all.
    n = end - start + 1
    for _ in range(3):
        if MONITOR:
            out = cmd("MD%04X%04X" % (start, end))
        elif 0x8000 <= start <= 0x8FFF:
            out = cmd("D%04X%04X%04X%04X" % (cur_dev, cur_win, start, n), 5.0 + n / 1500)
        else:
            out = cmd("R%04X%04X" % (start, n), 5.0 + n / 1500)
        words = {}
        for m in re.finditer(r"^([0-9A-F]{4}): ((?:[0-9A-F]{4} ?)+)", out, re.M):
            base = int(m.group(1), 16)
            for i, w in enumerate(m.group(2).split()):
                words[base + i] = int(w, 16)
        got = [words.get(a) for a in range(start, end + 1)]
        if None not in got:
            break
    return got


def pc_dev():
    poke(0xFFF4, 0x0100)                   # M2M$RAMROM_DEV = C_DEV_PC_CTL
    poke(0xFFF5, 0x0000)                   # window 0


def status():
    pc_dev()
    w = dump(0x8010, 0x8017)
    ps = dump(0x8001, 0x8002)
    st = w[0]
    s = {
        "stage": st & 7, "copied": st >> 3 & 1, "vga_chk": st >> 4 & 1, "vga_bad": st >> 5 & 1,
        "first": st >> 6 & 1, "pe": st >> 7 & 1, "sdram_busy": st >> 8 & 1, "reset": st >> 9 & 1,
        "post": w[1] & 0xFF, "posts": w[1] >> 8, "cs": w[2], "eip": w[4] << 16 | w[3],
        "logs": w[5], "vsyncs": w[6], "snap": w[7], "ps_target": ps[0], "ps_pos": ps[1],
    }
    joy = dump(0x801C, 0x801C)[0]          # bits 9..2: the game port's joystick
    if joy is not None:
        s["joy"] = joy >> 2 & 0xFF
        s["sb_req"] = joy >> 10 & 3        # the Sound Blaster's DMA requests: 8-bit, 16-bit
    io = dump(0x801D, 0x801F)              # the last I/O read and write, 48 bits
    if None not in io:
        v = io[2] << 32 | io[1] << 16 | io[0]
        s["io_rd"], s["io_wr"] = v & 0xFFFFFF, v >> 24
    return s


def log(n):
    if n == 0:
        return ""
    pc_dev()
    poke(0xFFF5, 0x0001)                   # the log: device addresses 0x1000.., window 1
    if n <= 4096:
        ent = dump(0x8000, 0x8000 + n - 1)
    else:                                  # wrapped: the oldest entry is at n mod 4096
        ent = dump(0x8000, 0x8FFF)
        ent = ent[n % 4096:] + ent[:n % 4096]
    out = ""
    for e in ent:
        if e is None:
            continue
        kind, c = e >> 8 & 3, e & 0xFF
        dev = "mou" if e & 0x400 else "kbd"   # bit 10: the mouse
        if kind == 1:
            out += "[POST %02X]" % c
        elif kind == 2:
            out += "[>%s %02X]" % (dev, c)    # the 8042 to the device
        elif kind == 3:
            out += "[<%s %02X]" % (dev, c)    # the device to the 8042
        else:
            out += chr(c) if (c >= 32 and c < 127) or c == 10 else "\\x%02X" % c
    return out


def boot(phase, secs):
    pc_dev()
    poke(0x8000, 0)                        # PC (and its SDRAM controller) into reset
    poke(0x8001, phase)                    # SDRAM clock phase
    time.sleep(0.05)
    poke(0x8000, 1)                        # ROMs are still in HyperRAM: boot again
    time.sleep(secs)
    return status()


def line(s):
    return ("phase %5d (pos %5d)  stage %d copied %d first %d pe %d  POST %02X x%-3d  "
            "CS:EIP %04X:%08X  log %4d  vsyncs %5d" %
            (s["ps_target"] - (0x10000 if s["ps_target"] & 0x8000 else 0),
             s["ps_pos"] - (0x10000 if s["ps_pos"] & 0x8000 else 0),
             s["stage"], s["copied"], s["first"], s["pe"], s["post"], s["posts"],
             s["cs"], s["eip"], s["logs"], s["vsyncs"]))


def sd_modes():
    # each slot's SD host (sdhost.vhd: 0xFF25 the CSR, 0xFF26 the bus mode) through
    # M2M$SD_SLOT (0xFF27), put back afterwards. A card that an SPI-only controller has used
    # (MegaMac) stays in SPI mode until it loses power: the native bus fails, ~8x slower.
    old = dump(0xFF27, 0xFF27)[0]
    for slot, where in ((0, "bottom"), (1, "back")):
        poke(0xFF27, slot)
        csr, mode = dump(0xFF25, 0xFF26)
        ctype = ["no card / unknown", "SD V1", "SD V2", "SDHC"][csr >> 12 & 3]
        if not mode & 4:
            bus = "not ready"
        elif mode & 1:
            bus = "native 4-bit, " + ("50 MHz (high speed)" if mode & 0x10 else "25 MHz")
        else:
            bus = "SPI, %s MHz%s" % ("12.5" if mode & 2 else "25",
                                     " (SPI only)" if mode & 8 else " (the native bus failed)")
        print("SD slot %d (%s): %s, %s, %d transfers retried" % (slot, where, ctype, bus, mode >> 8))
    poke(0xFF27, old)


def disks():
    sd_modes()
    poke(0xFFF4, 0x0101)                   # M2M$RAMROM_DEV = C_DEV_PC_DISK
    poke(0xFFF5, 0x0000)
    for u, name in enumerate(["A:", "B:", "hard disk", "CD-ROM"]):
        r = dump(0x8000 + 0x20 * u, 0x8008 + 0x20 * u)
        geo = "  geometry %d/%d/%d" % (r[6], r[8], r[7]) if u < 2 else ""
        print("%-9s mode %d (%s%s%s)  sectors %d  base %d  shift %d%s" %
              (name, r[0], "mounted" if r[0] & 1 else "empty", ", slot 1" if r[0] & 2 else "",
               ", write protected" if r[0] & 4 else "", r[2] << 16 | r[1], r[4] << 16 | r[3], r[5], geo))
    st = dump(0x8010, 0x801F)
    print("sectors read %d  written %d  failed %d  last request: %s %s LBA %d, %d us" %
          (st[0], st[1], st[2], "write" if st[3] & 0x8000 else "read",
           ["A:", "B:", "hard disk", "CD-ROM"][st[3] >> 13 & 3], st[5] << 16 | st[4], st[12]))
    rd_t, wr_t = st[7] << 16 | st[6], st[10] << 16 | st[9]
    print("read  average %s us, slowest %d us" % ("%d" % (rd_t // st[0]) if st[0] else "-", st[8]))
    print("write average %s us, slowest %d us" % ("%d" % (wr_t // st[1]) if st[1] else "-", st[11]))
    print("tried again after an error %d, after QNICE's own SD access %d" % (st[13], st[14]))
    print("SD transfers started %d (runs of sectors read ahead, and writes): %s sectors per transfer"
          % (st[15], "%.1f" % ((st[0] + st[1]) / st[15]) if st[15] else "-"))
    ck = dump(0x8009, 0x800F)
    print("ring checksums (since the core started, 16 bits): %d copies matched, %d did not, "
          "%d sectors read fresh from the card, %d of them right then" % (ck[0], ck[1], ck[6], ck[2]))
    if ck[1]:
        print("  the last that did not: slot %d, checksum %04X wanted, %04X read" % (ck[3], ck[4], ck[5]))
    ecc = dump(0x8080, 0x8083)             # (0 on cores before the ECC ring)
    if ecc[2] == 1:
        print("ring in LUT RAM")
    elif ecc[2] == 2:
        print("ring in block RAM with ECC (since the core started, 16 bits): %d words read with "
              "one bit put right, %d with two or more wrong; %d reads left out (the word "
              "written on that clock)" % (ecc[0], ecc[1], ecc[3]))


def cd():
    pc_dev()
    st = dump(0x8008, 0x800B)
    if None in st:
        print("no answer")
        return
    ast = st[0] >> 8
    print("audio: %s, LBA heard %d, samples the FIFO did not have %d, fewest words in it %s" %
          ({0x11: "playing", 0x12: "paused", 0x13: "done", 0x14: "stopped by an error",
            0x15: "none"}.get(ast, "%02X" % ast), (st[0] & 0xFF) << 16 | st[1], st[2],
           "-" if st[3] == 0x3FFF else "%d of 8192" % st[3]))
    poke(0xFFF4, 0x0105)                   # M2M$RAMROM_DEV = C_DEV_PC_CDTOC
    poke(0xFFF5, 0x0000)
    h = dump(0x8000, 0x8006)
    n = h[0]
    if not n or n > 99:
        print("no disc (%s tracks in the table)" % n)
        return
    msf = lambda l: "%02d:%02d:%02d" % ((l + 150) // 4500, (l + 150) // 75 % 60, (l + 150) % 75)
    print("%d tracks (%d..%d), %s, lead-out at LBA %d (%s)" %
          (n, h[1] & 0xFF, h[1] >> 8, {1: "data", 2: "audio", 3: "data and audio"}.get(h[4], "?"),
           h[3] << 16 | h[2], msf(h[3] << 16 | h[2])))
    print("track  type          INDEX 00  INDEX 01 (MSF)     in its file  end    sector  byte in the image")
    e = dump(0x8800, 0x8800 + 16 * n - 1)
    for k in range(n):
        w = e[16 * k:16 * k + 16]
        l32 = lambda i: w[i + 1] << 16 | w[i]
        kind = "audio" if w[3] & 1 else "data"
        if w[3] & 2:
            kind += " (BE)"
        print("%5d  %-12s %9d %9d (%s) %6d-%-6d %6d  %4d+%-2d %d" %
              (w[0] & 0xFF, kind, l32(4), l32(6), msf(l32(6)), l32(8), l32(10) - 1, l32(12),
               w[1], w[2], l32(14)))


def bios():
    import bios_patch
    want = bios_patch.asm_values(bios_patch.ASM)[1]
    poke(0xFFF4, 0x0004)                   # M2M$HYPERRAM: the ROM window (0xF0000 = 0x01F8)
    got = []
    for win in sorted({w for w, _, _ in want}):
        offs = [o for w, o, _ in want if w == win]
        poke(0xFFF5, win)
        got += dump(0x8000 + min(offs), 0x8000 + max(offs))
    pc_dev()
    new = sum(g == w for g, (_, _, w) in zip(got, want))
    if None in got:
        print("no answer")
    elif new == len(want):
        print("system BIOS: the mouse handler's sync check is in (F000:5209 -> F000:E000)")
    elif new == 0:
        print("system BIOS: as loaded, no sync check (not z486_MiSTer's boot0.rom?)")
    else:
        print("system BIOS: %d of %d patched words as expected" % (new, len(want)))


def xadc():
    pc_dev()
    v = dump(0x8020, 0x802B)
    deg = lambda c: (c >> 4) * 503.975 / 4096 - 273.15
    volt = lambda c: (c >> 4) * 3.0 / 4096
    print("              now      lowest   highest")
    print("temperature  %5.1f C  %5.1f C  %5.1f C" % (deg(v[0]), deg(v[8]), deg(v[4])))
    for i, name in ((1, "VCCINT "), (2, "VCCAUX "), (3, "VCCBRAM")):
        print("%s      %5.3f V  %5.3f V  %5.3f V" % (name, volt(v[i]), volt(v[i + 8]), volt(v[i + 4])))


def caches_set(bit, on):
    pc_dev()
    v = dump(0x8003, 0x8003)[0] & 3                 # bit 0 the L2, bit 1 the L1
    poke(0x8003, (v | bit) if on else (v & ~bit & 3))
    time.sleep(0.1)
    return dump(0x8003, 0x8003)[0] & 3


FAST_PATHS = ("hardwired recipes and x87 direct (takes 3 with it)", "port B's dead-slot issue",
              "branch-target lines and RET prediction", "VIPT direct loads", "VIPT fast RMW",
              "microcode reads through the cache probe", "direct stores (sidecar)",
              "paging's prefetch translation")


def fast(arg):
    pc_dev()
    if arg:
        m = {"all": 0xFF, "none": 0}.get(arg.lower())
        keep = (dump(0x8059, 0x8059)[0] or 0) & 0x300          # bits 8, 9: wc, rb
        poke(0x8059, ((int(arg, 16) if m is None else m) & 0xFF) | keep)
        time.sleep(0.05)
    v = dump(0x8059, 0x8059)[0]
    if v is None:
        print("no answer")
        return
    print("fast paths off: %02X" % (v & 0xFF))
    for b, name in enumerate(FAST_PATHS):
        print("  %d %s  %s" % (b, "OFF" if v >> b & 1 else "on ", name))


def l2(arg):
    pc_dev()
    if arg in ("on", "off"):
        caches_set(1, arg == "on")
    a, t0 = dump(0x8018, 0x801C), time.time()
    time.sleep(2)
    b, t1 = dump(0x8018, 0x801C), time.time()
    h0, m0 = a[1] << 16 | a[0], a[3] << 16 | a[2]
    h1, m1 = b[1] << 16 | b[0], b[3] << 16 | b[2]
    dt = t1 - t0
    dh, dm = (h1 - h0) & 0xFFFFFFFF, (m1 - m0) & 0xFFFFFFFF
    print("L2 cache %s; line fills since the PC's reset: %d from the cache, %d from the SDRAM" %
          ("on" if b[4] & 1 else "off", h1, m1))
    print("over %.1f s: %.0f fills/s from the cache, %.0f/s from the SDRAM (%s hits)" %
          (dt, dh / dt, dm / dt, "%.1f%%" % (100.0 * dh / (dh + dm)) if dh + dm else "-"))


def disks_clear():
    poke(0xFFF4, 0x0101)
    poke(0xFFF5, 0x0000)
    poke(0x8010, 0)


def disks_watch(secs):
    poke(0xFFF4, 0x0101)
    poke(0xFFF5, 0x0000)
    a, t0 = dump(0x8010, 0x8011), time.time()
    time.sleep(secs)
    b, t1 = dump(0x8010, 0x8011), time.time()
    dt = t1 - t0
    rd, wr = (b[0] - a[0]) & 0xFFFF, (b[1] - a[1]) & 0xFFFF
    print("in %.1f s: %d sectors read (%.0f/s, %.0f KB/s), %d written (%.0f/s, %.0f KB/s)" %
          (dt, rd, rd / dt, rd / dt / 2, wr, wr / dt, wr / dt / 2))


ST_BITS = [(0x80, "BSY"), (0x40, "DRDY"), (0x10, "DSC"), (0x08, "DRQ"), (0x04, "IRQ"),
           (0x02, "LAST"), (0x01, "ERR")]


def st_text(st):
    return "+".join(n for b, n in ST_BITS if st & b) or "0"


FDD_ERR = {0x0000: "done", 0x0001: "no ID field (MA)", 0x0101: "ID but no data field (MA, MD)",
           0x2020: "data CRC error (DE, DD)", 0x0004: "sector not found (ND)",
           0x1004: "sector not found, wrong cylinder (ND, WC)", 0x0002: "write protected (NW)"}


def fdd_err(e):
    return FDD_ERR.get(e, "ST2:ST1 %04X" % e)


def fdd():
    """The internal floppy drive as a PC drive (fdd_phys.vhd's stat_o, C_DEV_PC_CTL 0x40..4F)"""
    pc_dev()
    w = dump(0x8040, 0x804F)
    if None in w:
        sys.exit("no answer")
    st = ["idle", "setup", "positioning", "reading", "deciding", "recalibrating", "done",
          "write: finding the ID", "write: gap 2", "writing", "format: positioning",
          "format: waiting for the index", "formatting the track"]
    w9, w10 = w[9], w[10]
    print("requests %d  errors %d  last status: %s" % (w[0], w[1], fdd_err(w[2])))
    print("ID fields %d  data fields %d  CRC errors %d  sectors written (formatted too) %d" % (w[3], w[4], w[5], w[6]))
    print("last ID: C %d H %d R %d N %d" % (w[7] >> 8, w[7] & 0xFF, w[8] >> 8, w[8] & 0xFF))
    print("track buffer: %s C %d H %d, rate %s, side %d, write protected %d" % (
        "holds" if w9 & 0x10 else "empty,", w9 >> 8, w9 >> 2 & 1,
        "500 kbit/s (HD)" if w9 & 0x08 else "250 kbit/s (DD)", w9 >> 1 & 1, w9 & 1))
    slots = w[13] << 16 | w[14]
    print("  sectors in it: %s" % (" ".join(str(i) for i in range(32) if slots >> i & 1) or "none"))
    print("head on cylinder %d, %s; motor %s, selected %s, head ready %s, disk change line %s" % (
        w10 >> 8 & 0x7F, st[w10 >> 4 & 0xF] if (w10 >> 4 & 0xF) < len(st) else "?",
        "on" if w10 & 8 else "off", "yes" if w10 & 4 else "no", "yes" if w10 & 2 else "no",
        "active" if w10 & 1 else "inactive"))
    print("PLL cell %.2f clocks (%.3f us)  index period %.1f ms (%d rpm)" % (
        w[11] / 16.0, w[11] / 16.0 / 66, w[12] / 10.0, 600000 // w[12] if w[12] else 0))
    print("last request: C %d R %d" % (w[15] & 0xFF, w[15] >> 8 & 0x7F))


def ide_event(t, a, b, c, d):
    unit = ["A:", "B:", "HDD", "CD"]
    if t == 1:
        lba = (b & 0xF) << 24 | d
        where = "LBA %d" % lba if b & 0x40 else "CHS cyl %d sec %d" % (d >> 8, d & 0xFF)
        return "IDE0 command %02X  %s  count %d%s" % (a, where, c or 256, "  (slave)" if b & 0x10 else "")
    if t == 2:
        return "IDE0 status %s  error %02X  count %d  cyl/sec %06X" % (st_text(a), b, c, d)
    if t == 3:
        return "IDE0 block done  %s%s  left %d  LBA %d" % ("write" if a & 2 else "read",
                                                         "" if a & 1 else " (none going on)", c, d)
    if t == 4:
        return "IDE0 reset  drive/head %02X" % a
    if t == 5:
        return "floppy %s %s LBA %d" % ("write" if a & 1 else "read", "B:" if d & 0x8000 else "A:",
                                        d & 0x7FFF)
    if t == 6:
        return "SD %s %s LBA %d  ahead %d%s" % (unit[b & 3], "write" if a & 2 else "read", d, c,
                                                "  FAILED" if a & 1 else "")
    if t == 7:
        return "internal drive %s %s C %d H %d R %d: %s" % (
            "write" if a & 1 else "read", "B:" if d & 0x80000000 else "A:", d >> 16 & 0xFF,
            d >> 8 & 1, d & 0x7F, fdd_err(b << 8 | c))
    if t == 8:
        return "IDE1 command %02X  drive/head %02X  features %02X  limit %d" % (a, b, c, d >> 16)
    if t == 9:
        return "IDE1 status %s  error %02X  reason %02X  bytes %d  words %d" % (
            st_text(a), b, c, d >> 16, d & 0xFFFF)
    if t == 10:
        return "IDE1 packet %02X %02X  LBA %d  byte 8 %02X" % (a, b, d, c)
    if t == 11:
        return "IDE1 block done  phase %s  position %d" % (
            ["none", "packet", "data in", "data out"][a & 3], d)
    if t == 12:
        return "IDE1 reset  drive/head %02X" % a
    return "? %X %02X %02X %02X %08X" % (t, a, b, c, d)


# The I/O trace (mega65.vhd p_main_iot): DMA, PIC, 8042 and Sound Blaster accesses
IOT_DMA = ["ch%d address", "ch%d count"] * 4
IOT_DMA_REG = {8: "command", 9: "request", 10: "single mask", 11: "mode", 12: "clear flip-flop",
               13: "master clear", 14: "clear masks", 15: "write masks"}
IOT_PAGE = {0x87: 0, 0x83: 1, 0x81: 2, 0x82: 3, 0x8F: 4, 0x8B: 5, 0x89: 6, 0x8A: 7}
IOT_PORT = {0x20: "PIC1 command", 0x21: "PIC1 mask", 0xA0: "PIC2 command", 0xA1: "PIC2 mask",
            0x60: "8042 data", 0x64: "8042 status/command", 0x224: "mixer index",
            0x225: "mixer data", 0x226: "DSP reset", 0x22A: "DSP read data",
            0x22C: "DSP write", 0x22E: "DSP status (8-bit IRQ ack)", 0x22F: "16-bit IRQ ack",
            0x3F2: "FDC DOR", 0x3F4: "FDC DSR", 0x3F5: "FDC FIFO", 0x3F7: "FDC CCR/DIR"}
# DSP commands: name, parameter bytes
DSP_CMD = {0x10: ("direct 8-bit sample", 1), 0x14: ("8-bit single-cycle DMA", 2),
           0x1C: ("8-bit auto-init DMA", 0), 0x40: ("time constant", 1),
           0x41: ("output rate", 2), 0x42: ("input rate", 2), 0x48: ("block size", 2),
           0x80: ("pause DAC (silence)", 2), 0x90: ("high-speed 8-bit auto-init", 0),
           0x91: ("high-speed 8-bit single", 0), 0xD0: ("pause 8-bit DMA", 0),
           0xD1: ("speaker on", 0), 0xD3: ("speaker off", 0), 0xD4: ("continue 8-bit DMA", 0),
           0xD5: ("pause 16-bit DMA", 0), 0xD6: ("continue 16-bit DMA", 0),
           0xD8: ("speaker status", 0), 0xD9: ("exit 16-bit auto-init", 0),
           0xDA: ("exit 8-bit auto-init", 0), 0xE1: ("version", 0), 0xE0: ("invert", 1),
           0xE2: ("DMA identification", 1), 0xE4: ("write test", 1), 0xE8: ("read test", 0),
           0xF2: ("IRQ 8-bit", 0), 0xF3: ("IRQ 16-bit", 0)}


# The MPU-401 at 330h (z486_MiSTer's, UART mode): the MT-32's MIDI
MIDI_STATUS = {0x8: "note off", 0x9: "note on", 0xA: "key pressure", 0xB: "control",
               0xC: "program", 0xD: "channel pressure", 0xE: "pitch bend"}


def mpu_port(port, val, wr):
    if port == 0x330:
        if not wr:
            return "MPU data (read)"
        if val >= 0xF0:
            return "MPU MIDI %02Xh %s" % (val, {0xF0: "SysEx", 0xF7: "end of SysEx",
                                               0xFF: "reset"}.get(val, "system"))
        if val >= 0x80:
            return "MPU MIDI %02Xh %s, channel %d" % (val, MIDI_STATUS[val >> 4], (val & 15) + 1)
        return "MPU MIDI %02Xh" % val
    if wr:
        return "MPU command %02Xh%s" % (val, {0xFF: " (reset)", 0x3F: " (UART mode)"}.get(val, ""))
    return "MPU status"


def iot_port(port, val, wr, dsp):
    """A name for the port, and for the byte where it says more."""
    if port in (0x330, 0x331):
        return mpu_port(port, val, wr)
    if port < 0x10 or 0xC0 <= port <= 0xDF:
        hi = port >= 0xC0
        reg = (port - 0xC0) >> 1 if hi else port
        base = 4 if hi else 0
        if reg < 8:
            return "DMA%d %s" % (2 if hi else 1, IOT_DMA[reg] % (base + reg // 2))
        name = "DMA%d %s" % (2 if hi else 1, IOT_DMA_REG[reg])
        if wr and reg == 10:
            name += ": ch%d %s" % (base + (val & 3), "masked" if val & 4 else "unmasked")
        elif wr and reg == 11:
            name += ": ch%d %s%s%s" % (base + (val & 3),
                                      {0: "verify", 1: "write (to memory)", 2: "read (from memory)",
                                       3: "?"}[val >> 2 & 3], ", auto-init" if val & 0x10 else "",
                                      {0: ", demand", 1: ", single", 2: ", block",
                                       3: ", cascade"}[val >> 6])
        elif wr and reg == 15:
            name += ": %s" % ", ".join("ch%d %s" % (base + i, "m" if val >> i & 1 else "u")
                                       for i in range(4))
        elif not wr and reg == 8:
            tc = [base + i for i in range(4) if val >> i & 1]
            rq = [base + i for i in range(4) if val >> (4 + i) & 1]
            name += ": terminal count %s, request %s" % (tc or "-", rq or "-")
        return name
    if port in IOT_PAGE:
        return "DMA page ch%d" % IOT_PAGE[port]
    if port == 0x61:
        if wr:
            return "port 61h: speaker %s, timer 2 gate %s" % ("on" if val & 2 else "off",
                                                              "on" if val & 1 else "off")
        return "port 61h: timer 2 output %d, refresh %d, speaker %s, gate %s" % (
            val >> 5 & 1, val >> 4 & 1, "on" if val & 2 else "off", "on" if val & 1 else "off")
    if 0x40 <= port <= 0x43:
        if port == 0x43 and wr:
            if val >> 6 == 3:
                return "PIT read-back: %s%s, counters %s" % (
                    "" if val & 0x20 else "count ", "" if val & 0x10 else "status",
                    ",".join(str(i) for i in range(3) if val >> (1 + i) & 1))
            if val >> 4 & 3 == 0:
                return "PIT counter %d latched" % (val >> 6)
            return "PIT counter %d: mode %d, %s%s" % (
                val >> 6, (val >> 1) & 7, {1: "LSB", 2: "MSB", 3: "LSB+MSB"}[val >> 4 & 3],
                ", BCD" if val & 1 else "")
        return "PIT counter %d %s" % (port - 0x40, "<-" if wr else "->")
    name = IOT_PORT.get(port, "port %03X" % port)
    if wr and port == 0x22C:
        if dsp["left"]:
            dsp["left"] -= 1
            name += "  (%s parameter)" % dsp["cmd"]
        elif 0xB0 <= val <= 0xCF:
            dsp["cmd"], dsp["left"] = "%d-bit %s %s DMA" % (
                16 if val < 0xC0 else 8, "input" if val & 8 else "output",
                "auto-init" if val & 4 else "single-cycle"), 3
            name += "  %s (mode, length lo, hi follow)" % dsp["cmd"]
        elif val in DSP_CMD:
            dsp["cmd"], dsp["left"] = DSP_CMD[val]
            name += "  " + dsp["cmd"]
    elif wr and port == 0x226:
        dsp["left"] = 0
    elif port in (0x21, 0xA1):
        base = 0 if port == 0x21 else 8
        name += ": " + ("masked %s" % [base + i for i in range(8) if val >> i & 1])
    return name


def mt32_state():
    # mt32_z486.sv's status (mega65.vhd C_DEV_PC_CTL 0x000F; 0x0056 bit 0: the ROMs are in,
    # bit 1: they are the CM-32L's)
    v = dump(0x800F, 0x800F)[0]
    ok = dump(0x8056, 0x8056)[0]
    if v is None or v == 0xEEEE or ok == 0xEEEE:
        return "MT-32: no state in this core"
    name = "CM-32L" if ok >> 1 & 1 else "MT-32"
    if not ok & 1:
        return ("MT-32: its ROMs are not loaded (the menu's Sound, or /z486/MT32_CONTROL.ROM or "
                "CM32L_CONTROL.ROM, MT32_PCM.ROM)")
    flags = [n for b, n in ((14, "booted"), (13, "turbo boot"), (12, "HALTED"),
                            (11, "UNIMPLEMENTED OPCODE"), (10, "WATCHDOG RESET"),
                            (9, "MIDI byte lost"), (8, "has made a sound")) if v >> b & 1]
    line = "%s: CPU %s; %s; %d MIDI bytes received (mod 256)" % (
        name, "running" if v >> 15 & 1 else "in reset", ", ".join(flags) or "-", v & 0xFF)
    if ok >> 1 & 1:
        line += "; sound effects %s" % ("in HyperRAM" if ok >> 2 & 1 else "NOT loaded (silent)")
    rep, drop = dump(0x8057, 0x8058)
    if rep is not None and rep != 0xEEEE:
        line += "; engine: %d frames repeated, %d ticks dropped" % (rep, drop)
    return line


def iotrace(opts):
    pc_dev()
    if opts[:1] == ["jump"]:
        if len(opts) > 1:
            poke(0x8007, int(opts[1], 0) & 0xFF)
        v = dump(0x8007, 0x8007)[0]
        print("I/O trace: logs sample jumps of %s/256 of the full range or more" %
              ("?" if v is None else v & 0xFF))
        return
    if opts[:1] in (["start"], ["freeze"]):
        freeze, once, quiet = "freeze" in opts, "once" in opts, "quiet" in opts
        timer, mpu = "timer" in opts, "mpu" in opts
        poke(0x8004, (1 if freeze else 0) | (2 if once else 0) | (4 if quiet else 0) |
             (8 if timer else 0) | (16 if mpu else 0))
        print("I/O trace started%s%s%s%s%s" % (
            ", stops at the Sound Blaster's first 1 ms DMA wait" if freeze else "",
            ", stops when full" if once else "",
            ", without DMA polling" if quiet else "",
            ", with the timer and port 61h" if timer else "",
            ", the MPU mode" if mpu else ""))
        return
    if opts[:1] != ["peek"]:
        poke(0x8005, 0)                    # stop it: a running trace changes while it is read
        time.sleep(0.05)
    st = dump(0x8004, 0x8005)
    if None in st:
        print("no answer")
        return
    n, run, full = st[0], st[1] >> 1 & 1, st[1] & 1
    poke(0xFFF5, 0x0003)                   # the trace: device addresses 0x3000.., window 3
    raw = dump(0x8000, 0x8FFF)
    pc_dev()
    first = n % 1024 if full else 0
    count = 1024 if full else n % 1024 if n else 0
    print("I/O trace: %d entries%s, %s" % (n, " (the last 1024 shown)" if full else "",
                                          "running" if run else "stopped"))
    dsp = {"cmd": "", "left": 0}
    t0 = tp = None
    for i in range(count):
        j = (first + i) % 1024
        w = raw[4 * j:4 * j + 4]
        if None in w:
            continue
        t = w[0] << 16 | w[1]
        t0 = t if t0 is None else t0
        dt = 0 if tp is None else (t - tp) & 0xFFFFFFFF
        tp = t
        kind, val, port = w[3] >> 13, w[3] & 0xFF, w[2]
        head = "%10.3f ms %+9d us  " % (((t - t0) & 0xFFFFFFFF) / 1000.0, dt)
        if kind == 0:
            print(head + "W %03X <- %02X  %s" % (port, val, iot_port(port, val, True, dsp)))
        elif kind == 1:
            print(head + "R %03X -> %02X  %s" % (port, val, iot_port(port, val, False, dsp)))
        elif kind == 2 and w[3] >> 12 & 1:
            print(head + "--- IRQ %d %s" % (val & 0xF, "rises" if val & 0x80 else "falls"))
        elif kind == 2:
            print(head + "--- Sound Blaster IRQ")
        elif kind == 3:
            print(head + "--- the %s DMA request waited %d us" %
                  ({1: "8-bit", 2: "16-bit"}.get(val, "?"), port))
        elif kind == 4:
            print(head + "--- the DMA request has waited 1 ms: the card has nothing to play")
        elif kind == 5:
            print(head + "--- the DSP started a new DMA command it held back for %d us" % port)
        elif kind == 6:
            print(head + "--- the DSP has held a new DMA command back for 1 ms")
        elif kind == 7 and w[3] >> 12 & 1:
            print(head + "--- DSP output jump of %3d/256: %s" %
                  (val, ("a DMA sample", "held at 0 (speaker off in SB Pro mode, or 80h)",
                         "a direct output or ADPCM", "?")[w[3] >> 8 & 3]))
        elif kind == 7:
            print(head + "--- sample jump of %3d/256 at sample %d of the block" % (val, port))


def sbsoft(arg):
    pc_dev()
    if arg in ("on", "off"):
        poke(0x800E, 1 if arg == "on" else 0)
    v = dump(0x800E, 0x800E)[0]
    print("Sound Blaster DSP output stage: %s" % ("?" if v is None else "on" if v & 1 else "off"))


def sbfix(arg):
    pc_dev()
    if arg in ("on", "off"):
        poke(0x8006, 1 if arg == "on" else 0)
    v = dump(0x8006, 0x8006)[0]
    print("Sound Blaster stalled-transfer fix: %s" % ("?" if v is None else "on" if v & 1 else "off"))


# the game port's joystick (main_joy_dig, snapshot word 0x001C bits 9..2)
JOY_NAMES = ("right", "left", "down", "up", "fire", "fire 2", "fire 3", "button 4")


def joy_watch(secs):
    # every change of port 2 over secs seconds: fire 2 and 3 are its paddle lines, pin 9 and
    # pin 5 unless the menu says pin 5 for fire 2 (mega65.vhd p_main_joy)
    pc_dev()
    last, t0 = None, time.time()
    while time.time() - t0 < secs:
        v = dump(0x801C, 0x801C)[0]
        if v is None:
            continue
        j = v >> 2 & 0xFF
        if j != last:
            held = [n for i, n in enumerate(JOY_NAMES) if j >> i & 1]
            print("%6.1f s  %s" % (time.time() - t0, ", ".join(held) or "centred, no button"),
                  flush=True)
            last = j


# the MEGA65's keys by M2M's numbers (pc_keyboard.vhd), for kbd_line
KEY_NAMES = {0: "INST/DEL", 1: "RETURN", 2: "cursor right", 3: "F7", 4: "F1", 5: "F3", 6: "F5",
             7: "cursor down", 15: "left Shift", 40: "+", 43: "-", 45: ":", 46: "@", 48: "GBP",
             49: "*", 50: ";", 51: "CLR/HOME", 52: "right Shift", 53: "=", 54: "arrow up",
             57: "arrow left", 58: "CTRL", 60: "SPACE", 61: "MEGA", 63: "RUN/STOP",
             64: "NO SCROLL", 65: "TAB", 66: "ALT", 67: "HELP", 68: "F9", 69: "F11", 70: "F13",
             71: "ESC", 72: "CAPS LOCK", 73: "cursor up", 74: "cursor left", 75: "RESTORE"}


def key_name(n):
    return KEY_NAMES.get(n, "key %d" % n)


def native_mode(w, h, f70):
    # mega65.vhd p_qnice_native: the HDMI mode native picks for an accepted size
    tw = 2 * w if w <= 400 else w
    th = 2 * h if h <= 300 else h
    if w < 256 or h < 160:
        return "640x480 60 Hz, the picture scaled (nothing sensible measured)"
    for cond, name in ((tw <= 640 and th <= 400 and f70, "640x400 70 Hz"),
                       (tw <= 720 and th <= 400 and f70, "720x400 70 Hz"),
                       (tw <= 640 and th <= 480, "640x480 60 Hz"),
                       (tw <= 720 and th <= 480, "720x480 59.94 Hz"),
                       (tw <= 800 and th <= 600, "800x600 60 Hz"),
                       (tw <= 1024 and th <= 768, "1024x768 60 Hz")):
        if cond:
            return "%s, a %dx%d window 1:1" % (name, tw, th)
    return "1280x1024 60 Hz, the picture scaled (larger than 1024x768)"


def native_line():
    # native's measurement (mega65.vhd p_main_native, snapshot words 0x803F..0x803D, 0x803A):
    # the size it accepted (eight frames alike), the last frame's, the framebuffer
    w = dump(0x803A, 0x803A) + dump(0x803D, 0x803F)
    if None in w:
        return "native: ?"
    acc_h, (acc_w16, last_h16, last_w16) = w[0] >> 4, w[1:]
    if (acc_w16 | last_h16 | last_w16) == 0 and acc_h == 0:
        return "native: this core has no readout"
    acc_w, acc_70 = acc_w16 >> 4, acc_w16 >> 3 & 1
    last_h, alike = last_h16 >> 4, last_h16 >> 1 & 7
    last_w, last_70, fb = last_w16 >> 4, last_w16 >> 3 & 1, last_w16 >> 2 & 1
    return ("native: accepted %dx%d%s -> %s; last frame %dx%d%s, %d frames alike%s" %
            (acc_w, acc_h, " (70 Hz)" if acc_70 else "", native_mode(acc_w, acc_h, acc_70),
             last_w, last_h, " (70 Hz)" if last_70 else "", alike,
             "; the SVGA framebuffer is shown (its size counts)" if fb else ""))


def kbd_line():
    # the keyboard translator (pc_keyboard.vhd dbg_o, snapshot words 0x803C:0x803B): the key that
    # holds the PC's Shift back (a key whose release went missing held it for good, 2026-11-07),
    # and the releases its sweep had to send itself
    w = dump(0x803B, 0x803C)
    if None in w:
        return "keyboard: ?"
    lo, hi = w
    if not lo & 0x8000:
        return "keyboard: this core has no translator readout"
    supp = lo & 0x7F
    held = ("Shift held back while %s is down (%s)" %
            (key_name(supp), "the keyboard has it down" if lo & 0x80 else
             "the keyboard has it UP: stuck") if supp != 80 else "no Shift held back")
    shifts = "Shift: keys %s%s, the PC has %s%s" % (
        "L" if lo & 0x100 else "-", "R" if lo & 0x200 else "-",
        "L" if lo & 0x400 else "-", "R" if lo & 0x800 else "-")
    heals = hi & 0xFF
    return ("keyboard: %s; %s%s%s%s; releases the sweep sent: %d%s" %
            (held, shifts, ", MEGA down" if lo & 0x1000 else "",
             "" if lo & 0x2000 else ", scanning off (F5)", ", events waiting" if lo & 0x4000 else "",
             heals, " (the last: %s)" % key_name(hi >> 8 & 0x7F) if heals else ""))


def mouse_line():
    # port 1's mouse (pc_mouse.vhd): Amiga or 1351, and both ports' paddle lines as SID values
    # (the framework hands them over inverted: an open line reads 255 here). POT X is pin 9: a
    # 1351's x, the game port's fire 2 (unless the menu says pin 5)
    w = dump(0x8038, 0x803A)
    f = dump(0x800D, 0x800D)[0]
    if None in w or f is None:
        return "mouse: ?"
    if f == 0xEEEE:                        # nothing there: a core from before the 1351
        return "mouse: this core has no 1351 readout"
    p1x, p1y, p2x, p2y = (255 - (w[0] & 0xFF), 255 - (w[0] >> 8), 255 - (w[1] & 0xFF),
                          255 - (w[1] >> 8))
    flips = [a for a, b in (("x", 1), ("y", 2)) if f & b]
    return ("mouse (port 1): %s; 1351 axes reversed: %s%s\n"
            "paddles (SID values): port 1 POT X (pin 9) %3d (position %2d), POT Y (pin 5) %3d "
            "(position %2d); port 2 POT X %3d, POT Y %3d" %
            ("a 1351 (both buttons)" if w[2] & 1 else "Amiga (F13 = right button)",
             ", ".join(flips) or "none", "; x and y swapped" if f & 4 else "",
             p1x, p1x >> 1 & 63, p1y, p1y >> 1 & 63, p2x, p2y))


def c1351(args):
    # a 1351's axes: normal, flipx, flipy, flipxy reverse them; swap, noswap
    pc_dev()
    flips = {"normal": 0, "flipx": 1, "flipy": 2, "flipxy": 3}
    f = dump(0x800D, 0x800D)[0]
    if f is not None and f != 0xEEEE and args:
        v = f & 7
        for a in args:
            if a in flips:
                v = (v & 4) | flips[a]
            elif a in ("swap", "noswap"):
                v = (v & 3) | (4 if a == "swap" else 0)
        poke(0x800D, v)
    print(mouse_line())


def intahold(arg):
    pc_dev()
    if arg in ("on", "off"):
        poke(0x800C, 1 if arg == "on" else 0)
    v = dump(0x800C, 0x800C)[0]
    print("PIC vector held from the first INTA: %s" % ("?" if v is None else "on" if v & 1 else "off"))


def irqs(mask, base=0):
    return ",".join(str(base + i) for i in range(8) if mask >> i & 1) or "-"


def pic_8042():
    # the second snapshot (mega65.vhd p_main_dbg, 0x0030..37): the PICs, the IRQ lines, the 8042
    w = dump(0x8030, 0x8037)
    if None in w:
        return "PICs: ?"
    m_irr, m_isr, s_irr, s_isr = w[0] & 0xFF, w[0] >> 8, w[1] & 0xFF, w[1] >> 8
    m_imr, s_imr, lines = w[2] & 0xFF, w[2] >> 8, w[3]
    k, f = w[4], w[5]
    out = ["PIC master: IRR %s  ISR %s  masked %s   slave: IRR %s  ISR %s  masked %s" %
           (irqs(m_irr), irqs(m_isr), irqs(m_imr), irqs(s_irr, 8), irqs(s_isr, 8), irqs(s_imr, 8)),
           "IRQ lines up: %s" % (",".join(str(i) for i in range(16) if lines >> i & 1) or "-")]
    buf = "empty" if not k & 4 else "a mouse byte" if k & 8 else "a key"
    out.append("8042: output buffer %s, IRQ1 %d IRQ12 %d; keyboard %s (IRQ %s), mouse %s (IRQ %s); "
               "FIFOs: keyboard %d, mouse %d bytes; line states kbd %d mouse %d" %
               (buf, k & 1, k >> 1 & 1, "off" if k & 16 else "on", "on" if k & 64 else "off",
                "off" if k & 32 else "on", "on" if k & 128 else "off", f & 0x7F, f >> 8 & 0x7F,
                k >> 8 & 15, k >> 12 & 15))
    for irq, pic_irr, pic_isr, bit in ((1, m_irr, m_isr, 1), (12, s_irr, s_isr, 4)):
        if lines >> irq & 1 and not pic_irr >> bit & 1 and not pic_isr >> bit & 1:
            out.append("  IRQ%d is up but neither requested nor in service: its edge is gone" % irq)
    out.append("INTAs the PIC acknowledged with another vector than the CPU took: %d%s" %
               (w[6], "  (the last: CPU %02Xh, PIC %02Xh)" % (w[7] >> 8, w[7] & 0xFF) if w[6] else ""))
    out.append(mouse_line())
    out.append(kbd_line())
    out.append(native_line())
    return "\n".join(out)


def ide(n):
    pc_dev()
    poke(0xFFF5, 0x0002)                   # the IDE trace: device addresses 0x2000.., window 2
    raw = dump(0x8000, 0x8FFF)
    ev = []
    for i in range(512):
        w = raw[8 * i:8 * i + 6]
        if None in w or w[2] >> 12 == 0:
            continue
        ev.append(w)
    if not ev:
        print("no IDE events yet")
        return
    # the ring holds the last 512 sequence numbers: the newest is the one without a successor
    # (the numbers wrap at 65536)
    seqs = {w[0] for w in ev}
    ends = [q for q in seqs if (q + 1) & 0xFFFF not in seqs]
    newest = ends[0] if len(ends) == 1 else max(seqs)
    ev = [w for w in ev if (newest - w[0]) & 0xFFFF < 512]
    ev.sort(key=lambda w: (newest - w[0]) & 0xFFFF, reverse=True)
    t_new = ev[-1][1]
    for w in ev[-n:]:
        t, a = w[2] >> 12, w[2] & 0xFF
        b, c = w[3] >> 8, w[3] & 0xFF
        d = w[4] << 16 | w[5]
        print("%5d  -%6d ms  %s" % (w[0], (t_new - w[1]) & 0xFFFF, ide_event(t, a, b, c, d)))


# ---- remote control: typing, mouse, mounting, menu keys, screenshots ---------------------------

def fw_cmd(c, secs=5.0):
    """A firmware command; its reply without the prompt. "?" (refused) raises."""
    out = cmd(c, secs)
    if not out.endswith("QMON> "):
        sys.exit("no answer to %r (an older firmware, or the debug mode?)" % c[:1])
    out = out[:-len("QMON> ")]
    if out.rstrip().endswith("?"):
        sys.exit("the firmware refused %r" % c.rstrip())
    return out


def pc_ctl_read(addr):
    pc_dev()
    return dump(0x8000 + addr, 0x8000 + addr)[0]



# ---------------------------------------------------------------------------------------------
# The PC memory window (qmon.py mem)
# ---------------------------------------------------------------------------------------------
PC_MEM, PC_MEMB = 0x0107, 0x0108             # C_DEV_PC_MEM (words), C_DEV_PC_MEMB (bytes)
MEMWIN_CTL = 0x005E                          # C_DEV_PC_CTL: bit 0 writes on; flags 12..8
FB_BASE, FB_SIZE = 0x0F800000, 0x400000      # the linear window -> HyperRAM 0x400000
MEMWIN_FLAGS = ["timeout", "late", "cancelled", "refused", "unknown"]


def parse_addr(a):
    if ":" in a:
        seg, off = a.split(":")
        return int(seg, 16) * 16 + int(off, 16)
    return int(a, 16)


def memwin_state():
    v = pc_ctl_read(MEMWIN_CTL)
    if v is None:
        sys.exit("no answer from C_DEV_PC_CTL 0x005E (a core without the memory window?)")
    return v


def memwin_flags(v):
    return [n for i, n in enumerate(MEMWIN_FLAGS) if v >> (8 + i) & 1]


def mem_read(addr, n):
    """n bytes from addr: the SDRAM through C_DEV_PC_MEM, or the framebuffer from HyperRAM."""
    out = bytearray()
    fb = FB_BASE <= addr < FB_BASE + FB_SIZE
    if not fb and addr + n > 64 << 20:
        sys.exit("beyond the PC's 64 MB")
    a = addr & ~1
    end = addr + n
    while a < end:
        if fb:
            word = 0x200000 + (a - FB_BASE) // 2          # HyperRAM's word address
            poke(0xFFF4, 0x0004)                          # M2M$HYPERRAM
        else:
            word = a // 2                                 # C_DEV_PC_MEM: 8 KB windows
            poke(0xFFF4, PC_MEM)
        win, off = word >> 12, word & 0xFFF
        cnt = min(0x1000 - off, (end - a + 1) // 2)
        poke(0xFFF5, win)
        words = dump(0x8000 + off, 0x8000 + off + cnt - 1)
        if None in words:
            sys.exit("no answer reading %08X" % a)
        for w in words:
            out += bytes((w & 0xFF, w >> 8))
        a += 2 * cnt
    pc_dev()
    if not fb:
        f = memwin_flags(memwin_state())
        if f:
            print("(memory window: %s: EEEE words may be no data)" % ", ".join(f), file=sys.stderr)
    skip = addr - (addr & ~1)
    return bytes(out[skip:skip + n])


def mem_write_on(on):
    pc_dev()
    poke(0x8000 + MEMWIN_CTL, 1 if on else 0)             # also clears the flags


def mem_poke(addr, data):
    """Bytes through C_DEV_PC_MEMB (one byte enable each), in order; stops at the first byte
    with a flag (a timeout, say while the PC is in reset), so no later byte lands in a PC that
    has been reset meanwhile. Returns (flags, n): the bytes before n were written; the byte at
    n has the outcome the flags give (cancelled or refused: not written, late: written,
    unknown: either); the bytes after it were not sent."""
    if not (0 <= addr and addr + len(data) <= 64 << 20):
        sys.exit("the memory window writes the PC's 64 MB only")
    mem_write_on(True)
    flags = set()
    n = len(data)
    for i, b in enumerate(data):
        a = addr + i
        poke(0xFFF4, PC_MEMB)
        poke(0xFFF5, a >> 12)
        poke(0x8000 + (a & 0xFFF), b)
        pc_dev()
        v = memwin_state()
        if v >> 8 & 0x1F:
            flags |= set(memwin_flags(v))
            t = time.time()
            while memwin_state() >> 4 & 1 and time.time() - t < 5:
                time.sleep(0.05)                          # the recovery: the outcome follows
            flags |= set(memwin_flags(memwin_state()))
            n = i
            break
    mem_write_on(False)                                   # also clears the flags
    return flags, n


def mem_poke_report(addr, data, flags, n):
    if flags:
        print("memory window: %s at byte %d (%08X)%s" % (
            ", ".join(sorted(flags)), n, addr + n,
            "; the %d byte(s) after it not sent" % (len(data) - n - 1) if n < len(data) - 1 else ""))


def hexdump(addr, data):
    for i in range(0, len(data), 16):
        row = data[i:i + 16]
        print("%08X: %-48s %s" % (addr + i, " ".join("%02X" % b for b in row),
                                  "".join(chr(b) if 32 <= b < 127 else "." for b in row)))


def mem_pattern(p):
    if p.startswith("t:"):
        return p[2:].encode("latin-1")
    if p.startswith("w:"):
        return (int(p[2:], 0) & 0xFFFF).to_bytes(2, "little")
    if p.startswith("d:"):
        return (int(p[2:], 0) & 0xFFFFFFFF).to_bytes(4, "little")
    return bytes.fromhex(p[2:] if p.startswith("x:") else p)


def mem_cmd(a):
    if a[:1] == ["save"] and len(a) == 4:
        data = mem_read(parse_addr(a[1]), int(a[2], 0))
        open(a[3], "wb").write(data)
        print("%d bytes from %08X into %s" % (len(data), parse_addr(a[1]), a[3]))
    elif a[:1] == ["find"] and 2 <= len(a) <= 4:
        pat = mem_pattern(a[1])
        lo = parse_addr(a[2]) if len(a) > 2 else 0
        hi = parse_addr(a[3]) if len(a) > 3 else 0xA0000
        found = []
        step = 0x8000
        tail = b""
        for base in range(lo, hi, step):
            chunk = mem_read(base, min(step, hi - base))
            buf = tail + chunk
            start = base - len(tail)
            i = buf.find(pat)
            while i >= 0:
                found.append(start + i)
                i = buf.find(pat, i + 1)
            tail = buf[-(len(pat) - 1):] if len(pat) > 1 else b""
            print("\r%08X" % (base + len(chunk)), end="", file=sys.stderr, flush=True)
        print(file=sys.stderr)
        for f in sorted(set(found)):
            print("%08X  %04X:%04X" % (f, f >> 4, f & 15))
        print("%d found" % len(set(found)))
    elif a[:1] == ["diff"] and len(a) in (3, 4):
        x, y = open(a[1], "rb").read(), open(a[2], "rb").read()
        base = parse_addr(a[3]) if len(a) > 3 else 0
        n = 0
        for i in range(min(len(x), len(y))):
            if x[i] != y[i]:
                n += 1
                if n <= 200:
                    print("%08X: %02X -> %02X" % (base + i, x[i], y[i]))
        print("%d bytes differ%s" % (n, " (the first 200 shown)" if n > 200 else ""))
    elif a[:1] == ["poke"] and len(a) >= 3:
        addr = parse_addr(a[1])
        data = bytes(int(b, 16) for b in a[2:])
        flags, n = mem_poke(addr, data)
        back = mem_read(addr, len(data))
        hexdump(addr, back)
        mem_poke_report(addr, data, flags, n)
        print("written" if back == data and not flags else "CHECK: read back differs or flags set")
    elif a[:1] == ["test"] and len(a) in (2, 3):
        mem_test(parse_addr(a[1]), int(a[2], 0) if len(a) > 2 else 200)
    elif 1 <= len(a) <= 2:
        addr = parse_addr(a[0])
        data = mem_read(addr, int(a[1], 0) if len(a) > 1 else 256)
        hexdump(addr, data)
    else:
        sys.exit("qmon.py mem ADDR [LEN] | save ADDR LEN FILE | find PATTERN [FROM [TO]] | "
                 "diff F1 F2 [ADDR] | poke ADDR BYTE... | test ADDR [N]")


def mem_test(line, rounds):
    """MEMTEST.COM's line: +8 the CPU's counter, +12 the target we poke, +16 the CPU's echo of
    the target, +20 its counter errors, +24 its DMA (floppy) errors, +28 "MTST", +32 its DMA
    reads, +36 its sound IRQs."""
    import random
    def d32(b, o):
        return int.from_bytes(b[o:o + 4], "little")
    head = mem_read(line, 48)
    if head[28:32] != b"MTST":
        sys.exit("no MEMTEST line at %08X (the address MEMTEST.COM shows)" % line)
    c0, dma0, irq0 = d32(head, 8), d32(head, 32), d32(head, 36)
    polls_max = fails = 0
    flags = set()
    t0 = time.time()
    done = 0
    for r in range(rounds):
        v = random.getrandbits(32) | 0x01000000
        f, n = mem_poke(line + 12, v.to_bytes(4, "little"))
        if f:
            print(file=sys.stderr)
            mem_poke_report(line + 12, v.to_bytes(4, "little"), f, n)
            print("round %d: stopped (no more pokes after a flag)" % r)
            flags |= f
            break
        for polls in range(1, 60):
            echo = d32(mem_read(line + 16, 4), 0)
            if echo == v:
                break
        else:
            fails += 1
            print("round %d: the CPU's echo %08X, poked %08X" % (r, echo, v))
        polls_max = max(polls_max, polls)
        done += 1
        print("\r%d/%d" % (r + 1, rounds), end="", file=sys.stderr, flush=True)
    print(file=sys.stderr)
    tail = mem_read(line, 48)
    c1, errs, ferr, dma1, irq1 = (d32(tail, o) for o in (8, 20, 24, 32, 36))
    print("%d pokes in %.0f s: %d not seen by the CPU (at most %d reads to see one)" %
          (done, time.time() - t0, fails, polls_max))
    print("CPU counter %d -> %d, its counter errors %d, DMA reads %d -> %d (errors %d), "
          "sound IRQs %d -> %d" % (c0, c1, errs, dma0, dma1, ferr, irq0, irq1))
    if flags:
        print("memory window: %s" % ", ".join(sorted(flags)))
    ok = fails == 0 and errs == 0 and ferr == 0 and c1 != c0 and not flags
    print("PASS" if ok else "FAIL")


# Text as key presses: US layout (the PC without KEYB); the line into the 8042 carries
# scan code set 2 (make = code, break = F0 code), the 8042 translates to set 1.
KEYS2 = dict(zip("1234567890-=", b"\x16\x1e\x26\x25\x2e\x36\x3d\x3e\x46\x45\x4e\x55"))
KEYS2.update(zip("qwertyuiop[]", b"\x15\x1d\x24\x2d\x2c\x35\x3c\x43\x44\x4d\x54\x5b"))
KEYS2.update(zip("asdfghjkl;'`", b"\x1c\x1b\x23\x2b\x34\x33\x3b\x42\x4b\x4c\x52\x0e"))
KEYS2.update(zip("zxcvbnm,./", b"\x1a\x22\x21\x2a\x32\x31\x3a\x41\x49\x4a"))
KEYS2.update({"\\": 0x5D, " ": 0x29, "\n": 0x5A, "\t": 0x0D, "\b": 0x66, "\x1b": 0x76})
SHIFTED = dict(zip('!@#$%^&*()_+QWERTYUIOP{}ASDFGHJKL:"~ZXCVBNM<>?|',
                   "1234567890-=qwertyuiop[]asdfghjkl;'`zxcvbnm,./\\"))
NAMED = {
    "ESC": b"\x76", "ENTER": b"\x5a", "TAB": b"\x0d", "BS": b"\x66", "SPACE": b"\x29",
    "UP": b"\xe0\x75", "DOWN": b"\xe0\x72", "LEFT": b"\xe0\x6b", "RIGHT": b"\xe0\x74",
    "PGUP": b"\xe0\x7d", "PGDN": b"\xe0\x7a", "HOME": b"\xe0\x6c", "END": b"\xe0\x69",
    "INS": b"\xe0\x70", "DEL": b"\xe0\x71",
    "F1": b"\x05", "F2": b"\x06", "F3": b"\x04", "F4": b"\x0c", "F5": b"\x03", "F6": b"\x0b",
    "F7": b"\x83", "F8": b"\x0a", "F9": b"\x01", "F10": b"\x09", "F11": b"\x78", "F12": b"\x07",
    "CTRL": b"\x14", "ALT": b"\x11", "SHIFT": b"\x12", "ALTGR": b"\xe0\x11",
}


def key_up(code):
    return code[:-1] + b"\xf0" + code[-1:]     # an E0 stays in front of the F0


def scancodes(text):
    out = bytearray()
    i = 0
    while i < len(text):
        z = text[i]
        end = text.find("}", i) if z == "{" else -1
        names = text[i + 1:end].split("+") if end > i else []
        if names and all(n in NAMED or (len(n) == 1 and n.lower() in KEYS2) for n in names):
            # {F3}, {CTRL+ALT+DEL}, {ALT+A} (a letter or digit as its key, no Shift)
            codes = [NAMED[n] if n in NAMED else bytes((KEYS2[n.lower()],)) for n in names]
            out += b"".join(codes) + b"".join(key_up(c) for c in reversed(codes))
            i = end + 1
            continue
        shift = z in SHIFTED
        k = KEYS2.get(SHIFTED.get(z, z))
        if k is None:
            sys.exit("no key for %r" % z)
        out += (b"\x12" if shift else b"") + bytes((k, 0xF0, k)) + (b"\xf0\x12" if shift else b"")
        i += 1
    return bytes(out)


def type_text(text):
    pc_dev()
    for b in scancodes(text):
        end = time.time() + 10
        while pc_ctl_read(0x0050) >= 15:       # the core's FIFO holds 16
            if time.time() > end:
                sys.exit("the keyboard FIFO does not drain (a core without 0x0050?)")
            time.sleep(0.01)
        poke(0x8050, b)


MOUSE_BUTTONS = {"none": 0, "left": 1, "right": 2, "middle": 4}


def mouse_put(addr, val):
    end = time.time() + 10
    while pc_ctl_read(0x0051) >= 14:           # the FIFO's fill level
        if time.time() > end:
            sys.exit("the mouse FIFO does not drain (the PC has not enabled its mouse?)")
        time.sleep(0.01)
    poke(0x8000 + addr, val)


def mouse_move(dx, dy):
    while dx or dy:
        sx, sy = max(-100, min(100, dx)), max(-100, min(100, dy))
        mouse_put(0x0051, (sy & 0xFF) << 8 | sx & 0xFF)
        dx, dy = dx - sx, dy - sy


def mouse_click(button, double):
    for _ in range(2 if double else 1):
        mouse_put(0x0052, MOUSE_BUTTONS[button])
        time.sleep(0.08)
        mouse_put(0x0052, 0)
        time.sleep(0.12)


UNITS = {"a": 0, "b": 1, "hdd": 2, "cd": 3, "0": 0, "1": 1, "2": 2, "3": 3}
MENU_KEYS = {"UP": 0x0001, "DOWN": 0x0002, "LEFT": 0x0004, "RIGHT": 0x0008, "RETURN": 0x0010,
             "SPACE": 0x0020, "RUNSTOP": 0x0040, "HELP": 0x0080, "F1": 0x0100, "F3": 0x0200}


def unit(name):
    if name.lower() not in UNITS:
        sys.exit("unit: a, b, hdd, cd or 0..3")
    return UNITS[name.lower()]


def mount(u, path):
    if not path or len(path) > 99 or any(not 32 <= ord(c) < 127 for c in path):
        sys.exit("the path: 1..99 ASCII characters, from the card's root")
    fw_cmd("M%04X%s\r" % (u, path), 60.0)


def menu_keys(names):
    for n in names:
        if n.upper() not in MENU_KEYS:
            sys.exit("menu keys: " + " ".join(MENU_KEYS))
        fw_cmd("K%04X" % MENU_KEYS[n.upper()])
        time.sleep(0.15)                       # one at a time for the menu


def menu_text():
    poke(0xFFF4, 0x00FF)                       # SYS_INFO, window 0x0010: the OSM's size
    poke(0xFFF5, 0x0010)
    dxdy = dump(0x8000, 0x8000)[0]
    dx, dy = dxdy >> 8, dxdy & 0xFF
    poke(0xFFF4, 0x0000)                       # the OSM's VRAM: one word a character
    words = []
    for w in range(0, dx * dy, 0x1000):
        poke(0xFFF5, w >> 12)
        words += dump(0x8000, 0x8000 + min(0x1000, dx * dy - w) - 1)
    lines = ["".join(chr(c & 0xFF) if c is not None and 32 <= (c & 0xFF) < 127 else " "
                     for c in words[y * dx:(y + 1) * dx]).rstrip() for y in range(dy)]
    shown = dump(0xFFE0, 0xFFE0)[0] & 0x0004   # M2M$CSR's OSM bit: the menu is shown
    return ("(open)" if shown else "(closed: as last drawn)") + "\n" + \
        "\n".join(lines).rstrip("\n")


def write_png(name, width, height, rgb):
    import struct, zlib

    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data +
                struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))
    rows = b"".join(b"\x00" + rgb[y * width * 3:(y + 1) * width * 3] for y in range(height))
    with open(name, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" +
                chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) +
                chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def shot(name, buf):
    # ascal keeps each input frame in the HyperRAM (QNICE device 0x0004, 16-bit words, a
    # word's low byte first): three buffers of 1 MB from byte 0 (digital_pipeline.vhd:
    # RAMBASE 0, RAMSIZE), 3 bytes a pixel in the order R, G, B, a line's start every
    # 128 bytes (N_BURST). The frame's size as the framework measures it: SYS_INFO
    # (device 0x00FF), window 0x0030, words 2 and 3 (CORE_H_PIXELS, CORE_V_PIXELS).
    poke(0xFFF4, 0x00FF)
    poke(0xFFF5, 0x0030)
    w, h = dump(0x8002, 0x8003)
    if not (w and h and w <= 1024 and h <= 1024):
        sys.exit("no picture size (%r x %r)" % (w, h))
    stride = (w * 3 + 127) // 128 * 128
    rgb = bytearray()
    for y in range(h):
        word = (buf << 20 | y * stride) >> 1
        out = fw_cmd("Z0004%04X%04X%04X" % (word >> 12, 0x8000 + (word & 0xFFF), w))
        runs = bytes.fromhex(re.sub(r"[^0-9A-F]", "", out))  # per run: R G B, the length
        line = b"".join(runs[i:i + 3] * runs[i + 3] for i in range(0, len(runs) - 3, 4))
        if len(line) != 3 * w:
            sys.exit("line %d: %d pixels, not %d" % (y, len(line) // 3, w))
        rgb += line
        print("\r%3d %%" % ((y + 1) * 100 // h), end="", file=sys.stderr, flush=True)
    print(file=sys.stderr)
    write_png(name, w, h, bytes(rgb))
    print("%s: %d x %d" % (name, w, h))


args = sys.argv[1:]
if args and args[0] == "l2":
    l2(args[1] if len(args) > 1 else "")
elif args and args[0] == "l1" and len(args) > 1 and args[1] in ("on", "off"):
    v = caches_set(2, args[1] == "on")
    print("L1 caches %s, L2 cache %s" % ("on" if v & 2 else "off", "on" if v & 1 else "off"))
elif args and args[0] == "fast":
    fast(args[1] if len(args) > 1 else "")
elif args and args[0] == "wc":
    pc_dev()
    if len(args) > 1 and args[1] in ("on", "off"):
        v = dump(0x8059, 0x8059)[0] or 0
        poke(0x8059, (v & 0x2FF) | (0x100 if args[1] == "off" else 0))
        time.sleep(0.05)
    v = dump(0x8059, 0x8059)[0]
    print("no answer" if v is None else "framebuffer write combining: %s" %
          ("off (every store on its own)" if v & 0x100 else "on"))
elif args and args[0] == "rb":
    pc_dev()
    if len(args) > 1 and args[1] in ("on", "off"):
        v = dump(0x8059, 0x8059)[0] or 0
        poke(0x8059, (v & 0x1FF) | (0x200 if args[1] == "off" else 0))
        time.sleep(0.05)
    v = dump(0x8059, 0x8059)[0]
    print("no answer" if v is None else "framebuffer read buffer: %s" %
          ("off (every read on its own)" if v & 0x200 else "on"))
elif args and args[0] == "vram":
    pc_dev()
    secs = float(args[1]) if len(args) > 1 else 2.0
    def vram_cnt():
        w = dump(0x805A, 0x805D)
        if w is None or None in w:
            sys.exit("no answer from the firmware")
        return (w[1] << 16 | w[0], w[3] << 16 | w[2], time.time())
    r0, f0, t0 = vram_cnt()
    time.sleep(secs)
    r1, f1, t1 = vram_cnt()
    dt = t1 - t0
    rd, fl = (r1 - r0) % (1 << 32), (f1 - f0) % (1 << 32)
    v = dump(0x8059, 0x8059)[0] or 0
    print("framebuffer reads by the CPU: %.0f a second (%d in %.1f s); read buffer %s: "
          "%.0f bursts a second, %s" %
          (rd / dt, rd, dt, "off" if v & 0x200 else "on", fl / dt,
           "%.0f %% of the reads from the buffer" % (100.0 * (rd - fl) / rd)
           if rd and not v & 0x200 else "no reads" if not rd else "each read on its own"))
elif args[:2] == ["disks", "clear"]:
    disks_clear()
elif args[:2] == ["disks", "watch"]:
    disks_watch(float(args[2]) if len(args) > 2 else 10)
elif args and args[0] == "disks":
    disks()
elif args and args[0] == "fdd":
    fdd()
elif args and args[0] == "xadc":
    xadc()
elif args and args[0] == "bios":
    bios()
elif args and args[0] == "iotrace":
    iotrace(args[1:])
elif args and args[0] == "sbfix":
    sbfix(args[1] if len(args) > 1 else "")
elif args and args[0] == "sbsoft":
    sbsoft(args[1] if len(args) > 1 else "")
elif args and args[0] == "joy":
    joy_watch(float(args[1]) if len(args) > 1 else 30)
elif args and args[0] == "c1351":
    c1351(args[1:])
elif args and args[0] == "intahold":
    intahold(args[1] if len(args) > 1 else "")
elif args and args[0] == "pic":
    pc_dev()
    print(pic_8042())
elif args and args[0] == "w32":
    roms = pc_ctl_read(0x0000)
    print("VGA: %s" % ("unknown (no answer: the firmware stopped?)" if roms is None else
                       "the ET4000/W32i (its BIOS /z486/w32i.rom loaded at the core's start)"
                       if roms & 2 else "the ET4000AX (the menu's ET4000/W32i off, or no "
                       "/z486/w32i.rom at the core's start), or a core from before "
                       "2026-12-12, which does not say" if roms & 1 else
                       "the BIOS ROMs not loaded yet"))
    lo, hi = pc_ctl_read(0x0054), pc_ctl_read(0x0055)
    if lo is None or hi is None:
        sys.exit("no answer from the firmware")
    cr30, cr36 = hi >> 8, hi & 0xFF
    depth = {0: "8 bit", 1: "15 bit", 2: "24 bit", 3: "16 bit", 4: "15 bit", 5: "15 bit",
             6: "16 bit", 7: "24 bit"}[lo >> 3 & 7]
    print("CRTC 30h %02X (window at %d MB), 36h %02X (linear %s, MMU buffers %s, MMIO %s)" %
          (cr30, cr30 * 4, cr36, "on" if cr36 & 0x10 else "off", "on" if cr36 & 0x08 else "off",
           "on" if cr36 & 0x20 else "off"))
    print("CR30 window: %s; GENDAC: %s; sprite %s" %
          ("decodes" if lo & 1 else "below 64 MB, not decoded" if lo & 2 else "off",
           depth, "on" if lo & 4 else "off"))
    acl = lo >> 6 & 15
    print("MMU region: %s; ACL: %s%s%s; blocks started (mod 16): %d" %
          ({0: "off", 1: "A8000h", 2: "B8000h"}.get(lo >> 10 & 3, "?"),
           "busy" if acl & 2 else "idle", ", XY block open" if acl & 4 else "",
           ", SSO" if acl & 8 else "", lo >> 12 & 15))
elif args and args[0] == "cd":
    cd()
elif args and args[0] == "ide":
    ide(int(args[1]) if len(args) > 1 else 40)
elif args and args[0] == "status":
    s = status()
    print(line(s), " vga_chk %d vga_bad %d sdram_busy %d reset %d snap %d" %
          (s["vga_chk"], s["vga_bad"], s["sdram_busy"], s["reset"], s["snap"]))
    if "io_rd" in s:
        print("last I/O read: port %04X -> %02X   last I/O write: port %04X <- %02X" %
              (s["io_rd"] >> 8, s["io_rd"] & 0xFF, s["io_wr"] >> 8, s["io_wr"] & 0xFF))
    if "joy" in s:
        held = [n for i, n in enumerate(JOY_NAMES) if s["joy"] >> i & 1]
        print("joystick (port 2): %s   Sound Blaster DMA request: %s" %
              (", ".join(held) or "centred, no button",
               {0: "none", 1: "8-bit up", 2: "16-bit up", 3: "both up"}[s["sb_req"]]))
    print(pic_8042())
    print(mt32_state())
    print(log(s["logs"]))
elif args and args[0] == "boot":
    s = boot(int(args[1], 0), float(args[2]) if len(args) > 2 else 3.0)
    print(line(s))
    print(log(s["logs"]))
elif args and args[0] == "sweep":
    lo, hi, step = int(args[1], 0), int(args[2], 0), int(args[3], 0)
    secs = float(args[4]) if len(args) > 4 else 3.0
    for ph in range(lo, hi + 1, step):
        print(line(boot(ph, secs)), flush=True)
elif args and args[0] == "type" and len(args) == 2:
    type_text(args[1].encode().decode("unicode_escape"))
elif args[:2] == ["mouse", "click"]:
    mouse_click(args[2] if len(args) > 2 and args[2] != "double" else "left", "double" in args)
elif args[:2] == ["mouse", "hold"] and len(args) == 3 and args[2] in MOUSE_BUTTONS:
    pc_dev()
    mouse_put(0x0052, MOUSE_BUTTONS[args[2]])
elif args and args[0] == "mouse" and len(args) == 3:
    mouse_move(int(args[1]), int(args[2]))
elif args and args[0] == "mount" and len(args) == 3:
    mount(unit(args[1]), args[2])
elif args and args[0] == "eject" and len(args) == 2:
    fw_cmd("E%04X" % unit(args[1]))
elif args and args[0] == "keys":
    menu_keys(args[1:])
elif args and args[0] == "menu":
    print(menu_text())
elif args and args[0] == "mem":
    mem_cmd(args[1:])
elif args and args[0] == "shot" and len(args) in (2, 3):
    shot(args[1], int(args[2]) if len(args) > 2 else 0)
else:
    for c in args:
        sys.stdout.write(cmd(c))
os.close(fd)

#!/usr/bin/env python3
"""The firmware's patch to the ET4000/W32i's BIOS (CORE/m2m-rom/bios_patch.asm, W32_PATCH).

The menu's "ET4000/W32i" loads /z486/w32i.rom at C000:0000: 86Box's ET4KW32I.VBI, the AXIS
card's BIOS (32 KB, "ET4000/W32I ISA BIOS 06/17/1995"), which is not ours to ship. It lists
VESA 116h and 117h (1024x768 at 32K and 64K colours) and turns both down:

  - 4F01h calls C000:76EE for modes with 2048 bytes a line, "or al,1; ret": ZF=0 clears the
    mode attributes' bit 0 (not supported). It becomes "cmp al,al" (ZF=1).
  - 4F02h sets them as the Tseng mode 38h plus the hicolor call (INT 10h AX=10F0h, BL=38h),
    which takes only 13h, 2Dh, 2Eh, 2Fh and 30h. At C000:7686 (the check for 13h's DAC) a
    jump to C000:7C00 (filler, FFh to 7FFE) adds 38h with memory code 4 (2 MB) and goes on as
    for 30h; that code already treats modes above 30h (it keeps the clock and doubles the
    CRTC's horizontal timings, CR3F's 9th bits included). With z486's 60 Hz retiming the PC
    side then runs at about 30 Hz (twice the pixels a line at the main clock's limit).
VESA 2.0 with a linear framebuffer: the BIOS is VESA 1.2 (4F01h leaves the mode attributes'
bit 7 and PhysBasePtr at 0, 4F02h takes BX bit 14 as part of the mode number and fails), so
Linux's VESA framebuffer and VESA 2.0 programs find no linear mode. z486's W32i decodes the
linear window at CR30 << 22 from 64 MB (w32_top.sv LIN_MIN, the R6's RAM ends there):

  - 4F00h reports version 2.0 ("VESA" 00 02 at C000:5668) and, from C000:5688, fills the
    VESA 2.0 fields after the total memory (OEM software revision 1.0, the vendor, product
    and revision pointers all at its "Tseng Labs ET4000" string): code at C000:7C20.
  - 4F01h's exit (C000:5B4E) goes through C000:7C40: a supported mode of memory model 4
    (packed pixel) or 6 (direct colour) gets bit 7 (a linear framebuffer) and PhysBasePtr
    0400_0000h (64 MB, where UniVBE put the window on the W32i).
  - 4F02h masks BX with 3FFFh instead of 7FFFh (C000:5B9F), so bit 14 asks for a mode it
    knows; after a mode set (C000:5BD8) the code at C000:7C70 looks at the caller's BX (in the
    INT 10h frame: dx, cx, bx on top) and, for a VESA mode (100h-1FFh) with bit 14, sets CR30
    = 10h (64 MB) and CR36 bit 4 (the linear window on). Every mode set writes CR36 without
    bit 4 (6Bh), so a mode without bit 14 runs without it.
  - The 4Fxxh dispatcher (C000:560E) takes 4F00h-4F09h from a new table at C000:7CA0 (its own
    at C000:55FC ends at 4F08h): 4F07h goes through C000:7CC0, which takes BL=80h (set the
    display start at the vertical retrace, VESA 2.0; Quake's page flips) as 00h, whose set
    already waits for the retrace (the BIOS took 80h as "get"); 4F09h (the palette, VESA 2.0)
    is new at C000:7CD0: BL=00h/80h set and 01h get CX entries from DX (blue, green, red, 0
    each) through the DAC's ports, 02h/03h (a secondary palette) fail. Quake: "Unable to load
    VESA palette" without it.
  - 4F0Ah (VESA 2.0's protected mode interface) is new at C000:7D40: ES:DI = C000:7D60, the
    table (offsets of the 32-bit code for 4F05h, 4F07h and 4F09h, and the ports it uses) and
    its code, CX bytes, which programs copy and call; tools/w32_pmi.asm is its source (nasm -f
    bin). The bank switch follows the BIOS's 4F05h (C000:5DEA), the display start takes the
    CRTC address (bytes / 4) in DX:CX as VESA 2.0 says. The Eleventh Hour jumped to address 0
    without it.
  - 4F00h copies the mode list (C000:562A, 28 modes) into the caller's block at offset 22h
    (the reserved area, within 256 bytes) and points VideoModePtr there (ES:DI+22h), as VESA
    2.0 BIOSes may: code at C000:7E60, from the end of the code at C000:7C20. OPENSTEP 4.2
    Patch 4's booter reads the list at VideoModePtr taken as a flat address (its buffer has
    ES = 0), so a list in the ROM gave it "VESA not available."

  - The last byte keeps the byte sum at 0.

  tools/w32_bios_patch.py ROM            the sums and W32_TAB for bios_patch.asm
  tools/w32_bios_patch.py ROM --check    compare with bios_patch.asm
  tools/w32_bios_patch.py ROM --dis      disassemble the patched code (capstone)
  tools/w32_bios_patch.py ROM --out F    write the patched image to F

The firmware loads the file two bytes per word (the first in the low byte) from 4K-word
window PC_ROM_WIN (0x01E0 = 0xC0000) and sums the words as it loads them: S1 += word,
S2 += S1 (16 bits each); W32_PATCH patches only a 32 KB file with these sums.
"""
import os
import re
import struct
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
ASM = os.path.join(ROOT, "CORE", "m2m-rom", "bios_patch.asm")

PC_ROM_WIN = 0x01E0
SIZE = 0x8000
STUB_AT = 0x76EE
STUB_OLD = bytes.fromhex("0C01")        # or al,1
STUB_NEW = bytes.fromhex("3AC0")        # cmp al,al
JUMP_AT = 0x7686
JUMP_OLD = bytes.fromhex("80FD02 725C")  # cmp ch,2; jc 76E7 (fail)
CAVE_AT = 0x7C00
FAIL = 0x76E7                           # mov ah,1: the call fails
MODE13 = 0x768B                         # mov cl,1; cmp al,13h; jnz fail
SET = 0x7691                            # the memory check, the mode set


def rel16(at, length, target):
    return struct.pack("<h", target - (at + length))


def cave():
    c = bytearray()
    c += bytes.fromhex("3C38")                          # cmp al,38h
    c += bytes.fromhex("7505")                          # jnz +5 (the old check)
    c += bytes.fromhex("B104")                          # mov cl,4 (2 MB)
    c += b"\xE9" + rel16(CAVE_AT + 6, 3, SET)           # jmp 7691
    c += bytes.fromhex("80FD02")                        # cmp ch,2
    c += bytes.fromhex("7303")                          # jnc +3
    c += b"\xE9" + rel16(CAVE_AT + 0x0E, 3, FAIL)       # jmp 76E7
    c += b"\xE9" + rel16(CAVE_AT + 0x11, 3, MODE13)     # jmp 768B
    return bytes(c)


EXIT = 0x0A4B                           # the INT 10h exit: pop dx, cx, bx, bp, es, di, si, ds
OEM_STR = 0x55EA                        # "Tseng Labs ET4000", 0
VER_AT = 0x5668                         # the VESA version in 4F00h's block
INFO_AT = 0x5688                        # 4F00h: mov ax,4Fh; jmp 0A4B (after the total memory)
MODE_AT = 0x5B4E                        # 4F01h: the same, its exit
MASK_AT = 0x5B9D                        # 4F02h: and ah,7Fh
SETOK_AT = 0x5BD8                       # 4F02h: the same, after a mode set
EXIT_OLD = {INFO_AT: "B84F00 E9BDB3", MODE_AT: "B84F00 E9F7AE", SETOK_AT: "B84F00 E96DAE"}
VBE_INFO = 0x7C20
VBE_MODE = 0x7C40
VBE_SET = 0x7C70
DISP_AT = 0x560E                        # the 4Fxxh dispatcher: cmp al,9; jae; ... jmp cs:[si+55FCh]
DISP_OLD = "3C09730B32E48BF003F62EFFA4FC55"
TAB_OLD = 0x55FC                        # its table: 4F00h-4F08h
VBE_TAB = 0x7CA0                        # the new table: 4F00h-4F09h
VBE_DISP = 0x7CC0                       # 4F07h with BL=80h
VBE_PAL = 0x7CD0                        # 4F09h
VBE_PMI = 0x7D40                        # 4F0Ah: ES:DI and CX into the INT 10h frame
VBE_LIST = 0x7E60                       # 4F00h: the mode list into the caller's block
PMI_TAB = 0x7D60                        # its table and 32-bit code (tools/w32_pmi.asm, nasm)
PMI = bytes.fromhex(
    "1A006700AA000800CB03CD03C803C903D403D503DA03FFFFFFFF84FF75445251"
    "88D1BACD030000EC88C584DB751780E5F088C8240F08E8EEB2CBEC24F0C0E904"
    "08C8EEEB1680E50F88C8C0E00408E8EEB2CBEC240F80E1F008C8EE595A66B84F"
    "00C366B84F01C352515388D7F6C380740FBADA030000ECA80875FBECA80874FB"
    "BAD4030000B00DEE4288C8EE4AB00CEE4288E8EE4AB033EE42EC24F080E70F08"
    "F8EE5B595A66B84F00C3F6C37F7542525157F6C380741152BADA030000ECA808"
    "75FBECA80874FB5A88D0BAC8030000EE420FB7C9E313268A4702EE268A4701EE"
    "268A07EE83C704E2ED5F595A66B84F00C366B84F01C3")


class Code:
    """a little x86 assembler: bytes, labels, short jumps and near jumps"""
    def __init__(self, at):
        self.at, self.b, self.lab, self.fix = at, bytearray(), {}, []

    def __call__(self, hexbytes):
        self.b += bytes.fromhex(hexbytes)
        return self

    def label(self, name):
        self.lab[name] = len(self.b)
        return self

    def jcc(self, op, name):                            # op = the one-byte opcode
        self.b += bytes([op, 0])
        self.fix.append((len(self.b) - 1, name))
        return self

    def jmp(self, target):                              # E9 to an absolute offset
        self.b += b"\xE9" + rel16(self.at + len(self.b), 3, target)
        return self

    def done(self):
        for pos, name in self.fix:
            d = self.lab[name] - (pos + 1)
            assert -128 <= d <= 127
            self.b[pos] = d & 0xFF
        return bytes(self.b)


def vbe_info():
    c = Code(VBE_INFO)                                  # ES:DI = the block's offset 14h
    c("B80001")("AB")                                   # OemSoftwareRev 1.0
    c("B90300").label("p")                              # three pointers:
    c.b += b"\xB8" + struct.pack("<H", OEM_STR)         # mov ax,55EAh
    c("AB")("8CC8")("AB")                               # stosw; mov ax,cs; stosw
    c.jcc(0xE2, "p")                                    # loop
    return c.jmp(VBE_LIST).done()                       # ES:DI = offset 22h


def vbe_list():
    c = Code(VBE_LIST)                                  # ES:DI = the block's offset 22h
    c("26C575EC")                                       # lds si,es:[di-14h] (VideoModePtr)
    c("26897DEC")                                       # mov es:[di-14h],di
    c("268C45EE")                                       # mov es:[di-12h],es
    c("B96E00").label("m")                              # mov cx,110 (to offset FEh)
    c("AD")("AB")                                       # lodsw; stosw
    c("3DFFFF").jcc(0x74, "x")                          # cmp ax,0FFFFh; jz (copied the end)
    c.jcc(0xE2, "m")                                    # loop
    c("26C745FEFFFF")                                   # mov word es:[di-2],0FFFFh (cut)
    c.label("x")
    c("B84F00").jmp(EXIT)                               # (the frame's pops restore DS, SI)
    return c.done()


def vbe_mode():
    c = Code(VBE_MODE)                                  # ES:DI = the ModeInfoBlock
    c("26F60501").jcc(0x74, "x")                        # test byte es:[di],1; jz (not supported)
    c("268A451B")                                       # mov al,es:[di+1Bh] (memory model)
    c("3C04").jcc(0x74, "lfb")                          # packed pixel
    c("3C06").jcc(0x75, "x")                            # direct colour
    c.label("lfb")
    c("26800D80")                                       # or byte es:[di],80h
    c("26C745280000")                                   # PhysBasePtr low word 0
    c("26C7452A0004")                                   # high word 0400h (64 MB)
    c.label("x")
    c("B84F00").jmp(EXIT)
    return c.done()


def vbe_set():
    c = Code(VBE_SET)
    c("8BEC")("8B4604")                                 # mov bp,sp; mov ax,[bp+4] (the BX)
    c("F6C440").jcc(0x74, "x")                          # bit 14: linear
    c("F6C401").jcc(0x74, "x")                          # a VESA mode, 100h-1FFh
    c("BAD403")                                         # mov dx,3D4h
    c("B030")("EE")("42")("B010")("EE")("4A")           # CR30 = 10h (64 MB)
    c("B036")("EE")("42")("EC")("0C10")("EE")           # CR36 |= 10h
    c.label("x")
    c("B84F00").jmp(EXIT)
    return c.done()


def vbe_table(rom):
    old = struct.unpack_from("<9H", rom, TAB_OLD)
    assert old[7] == 0x6045                             # 4F07h
    return struct.pack("<11H", *old[:7], VBE_DISP, old[8], VBE_PAL, VBE_PMI)


def vbe_disp():
    c = Code(VBE_DISP)                                  # 4F07h: BL=80h = 00h (its set waits
    c("80FB80").jcc(0x75, "x")                          # for the retrace already)
    c("32DB")                                           # xor bl,bl (the frame keeps the BX)
    c.label("x")
    return c.jmp(0x6045).done()


def vbe_pal():
    c = Code(VBE_PAL)                                   # 4F09h: CX entries from DX, ES:DI
    c("80FB80").jcc(0x75, "n")                          # BL=80h: at the vertical retrace
    c("52")("BADA03")                                   # push dx; mov dx,3DAh
    c.label("w1")("EC")("A808").jcc(0x75, "w1")         # wait while in the retrace
    c.label("w2")("EC")("A808").jcc(0x74, "w2")         # wait for the next one
    c("5A").jcc(0xEB, "set")                            # pop dx
    c.label("n")("0ADB").jcc(0x74, "set")               # BL=00h: set
    c("80FB01").jcc(0x74, "get")                        # BL=01h: get
    c("B84F01").jmp(EXIT)                               # 02h/03h (secondary palette): failed
    c.label("set")
    c("8AC2")("BAC803")("EE")("42")                     # DAC write index = DL, DX = 3C9h
    c.jcc(0xE3, "ok")                                   # jcxz
    c.label("s")
    c("268A4502")("EE")                                 # red   (entries: blue, green, red, 0)
    c("268A4501")("EE")                                 # green
    c("268A05")("EE")                                   # blue
    c("83C704").jcc(0xE2, "s")                          # add di,4; loop
    c.label("ok")("B84F00").jmp(EXIT)
    c.label("get")
    c("8AC2")("BAC703")("EE")("42")("42")               # DAC read index = DL, DX = 3C9h
    c.jcc(0xE3, "ok")
    c.label("g")
    c("EC")("26884502")                                 # red
    c("EC")("26884501")                                 # green
    c("EC")("268805")                                   # blue
    c("26C6450300")                                     # alignment 0
    c("83C704").jcc(0xE2, "g")
    c.jcc(0xEB, "ok")
    return c.done()


def vbe_pmi():
    c = Code(VBE_PMI)                                   # 4F0Ah, BL=00h: the table
    c("0ADB").jcc(0x75, "f")                            # or bl,bl; jnz
    c("8BEC")                                           # mov bp,sp (the frame: dx cx bx bp es di)
    c.b += b"\xC7\x46\x02" + struct.pack("<H", len(PMI))   # [bp+2] = CX: its length
    c("8C4E08")                                         # [bp+8] = ES: cs
    c.b += b"\xC7\x46\x0A" + struct.pack("<H", PMI_TAB)   # [bp+10] = DI
    c("B84F00").jmp(EXIT)
    c.label("f")("B84F01").jmp(EXIT)
    return c.done()


def parts(rom):
    """(offset, old bytes or None for filler, new bytes) for everything W32_PATCH writes"""
    p = [(STUB_AT, STUB_OLD, STUB_NEW),
         (JUMP_AT, JUMP_OLD, b"\xE9" + rel16(JUMP_AT, 3, CAVE_AT) + b"\x90\x90"),
         (CAVE_AT, None, cave()),
         (VER_AT, bytes.fromhex("0201"), bytes.fromhex("0002")),
         (MASK_AT, bytes.fromhex("80E47F"), bytes.fromhex("80E43F"))]
    for at, cave_at in ((INFO_AT, VBE_INFO), (MODE_AT, VBE_MODE), (SETOK_AT, VBE_SET)):
        p.append((at, bytes.fromhex(EXIT_OLD[at])[:3], b"\xE9" + rel16(at, 3, cave_at)))
    p += [(VBE_INFO, None, vbe_info()), (VBE_MODE, None, vbe_mode()), (VBE_SET, None, vbe_set())]
    new_disp = bytearray.fromhex(DISP_OLD)
    new_disp[1] = 0x0B                                  # cmp al,0Bh
    new_disp[-2:] = struct.pack("<H", VBE_TAB)          # jmp cs:[si+7CA0h]
    p += [(DISP_AT, bytes.fromhex(DISP_OLD), bytes(new_disp)),
          (VBE_TAB, None, vbe_table(rom)), (VBE_DISP, None, vbe_disp()), (VBE_PAL, None, vbe_pal()),
          (VBE_PMI, None, vbe_pmi()), (PMI_TAB, None, PMI), (VBE_LIST, None, vbe_list())]
    return p


def patched(rom):
    if len(rom) != SIZE or rom[:2] != b"\x55\xAA" or sum(rom) & 0xFF:
        raise SystemExit("not a 32 KB option ROM with a zero sum")
    for at, old in EXIT_OLD.items():
        if rom[at:at + 6] != bytes.fromhex(old):
            raise SystemExit("not the AXIS W32i BIOS this patch is for (C000:%04X)" % at)
    new = bytearray(rom)
    ends = []
    for at, old, b in parts(rom):
        if old is None:
            if any(x != 0xFF for x in rom[at:at + len(b)]):
                raise SystemExit("C000:%04X is not filler" % at)
        elif rom[at:at + len(old)] != old:
            raise SystemExit("not the AXIS W32i BIOS this patch is for (C000:%04X)" % at)
        new[at:at + len(b)] = b
        ends.append((at, at + len(b)))
    ends.sort()
    for (a0, a1), (b0, b1) in zip(ends, ends[1:]):
        assert a1 <= b0, "patches overlap at C000:%04X" % b0
    new[-1] = (new[-1] - sum(new)) & 0xFF
    return bytes(new)


def sums(rom):
    s1 = s2 = 0
    for (w,) in struct.iter_unpack("<H", rom):
        s1 = (s1 + w) & 0xFFFF
        s2 = (s2 + s1) & 0xFFFF
    return s1, s2


def table(rom, new):
    """(4K window, word in it, new word) for every word that changes"""
    t = []
    for a in range(0, len(rom), 2):
        if rom[a:a + 2] != new[a:a + 2]:
            w = a // 2
            t.append((PC_ROM_WIN + (w >> 12), w & 0xFFF, struct.unpack_from("<H", new, a)[0]))
    return t


def asm_values(path):
    src = open(path).read()
    s1 = int(re.search(r"^W32_S1\s+\.EQU\s+0x([0-9A-Fa-f]+)", src, re.M).group(1), 16)
    s2 = int(re.search(r"^W32_S2\s+\.EQU\s+0x([0-9A-Fa-f]+)", src, re.M).group(1), 16)
    body = src[re.search(r"^W32_TAB\b", src, re.M).start():]
    words = [int(x, 16) for x in re.findall(r"0x([0-9A-Fa-f]+)", body.split(".DW     0\n")[0])]
    return (s1, s2), [tuple(words[i:i + 3]) for i in range(0, len(words), 3)]


def main():
    args = sys.argv[1:]
    if not args or args[0].startswith("--"):
        print(__doc__.strip().split("\n\n")[2])
        return 2
    path = args.pop(0)
    rom = open(path, "rb").read()
    new = patched(rom)
    s, t = sums(rom), table(rom, new)
    if "--out" in args:
        open(args[args.index("--out") + 1], "wb").write(new)
    if "--check" in args:
        if asm_values(ASM) != (s, t):
            print("bios_patch.asm does not match %s" % path)
            return 1
        print("bios_patch.asm matches %s" % path)
        return 0
    if "--dis" in args:
        import capstone
        md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_16)
        print("C000:5664  \"VESA\", version %02X%02Xh\n" % (new[VER_AT + 1], new[VER_AT]))
        spans = [(0x7635, 0x7698)]
        spans += [(at, at + len(b)) for at, old, b in parts(rom)
                  if at not in (JUMP_AT, VER_AT, VBE_TAB, PMI_TAB)]
        for a, b in spans:
            for i in md.disasm(new[a:b], a):
                print("C000:%04X  %-6s %s" % (i.address, i.mnemonic, i.op_str))
            print()
        print("C000:%04X  4F0Ah's table: %s, ports %s" % (PMI_TAB, ", ".join(
            "%04Xh" % x for x in struct.unpack_from("<4H", PMI)), ", ".join(
            "%Xh" % x for x in struct.unpack_from("<8H", PMI, 8))))
        md32 = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_32)
        for i in md32.disasm(PMI[0x1A:], 0x1A):
            print("  +%04X  %-6s %s" % (i.address, i.mnemonic, i.op_str))
        return 0
    print("W32_S1          .EQU    0x%04X" % s[0])
    print("W32_S2          .EQU    0x%04X" % s[1])
    for i, (win, off, w) in enumerate(t):
        print("%s.DW     0x%04X, 0x%04X, 0x%04X" % ("W32_TAB         " if i == 0 else " " * 16,
                                                   win, off, w))
    print(" " * 16 + ".DW     0")
    return 0


if __name__ == "__main__":
    sys.exit(main())

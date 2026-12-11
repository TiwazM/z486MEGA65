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


def patched(rom):
    if len(rom) != SIZE or rom[:2] != b"\x55\xAA" or sum(rom) & 0xFF:
        raise SystemExit("not a 32 KB option ROM with a zero sum")
    if rom[STUB_AT:STUB_AT + 2] != STUB_OLD or rom[JUMP_AT:JUMP_AT + 5] != JUMP_OLD:
        raise SystemExit("not the AXIS W32i BIOS this patch is for")
    c = cave()
    if any(b != 0xFF for b in rom[CAVE_AT:CAVE_AT + len(c)]):
        raise SystemExit("C000:%04X is not filler" % CAVE_AT)
    new = bytearray(rom)
    new[STUB_AT:STUB_AT + 2] = STUB_NEW
    new[JUMP_AT:JUMP_AT + 5] = b"\xE9" + rel16(JUMP_AT, 3, CAVE_AT) + b"\x90\x90"
    new[CAVE_AT:CAVE_AT + len(c)] = c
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
        for a, b in ((0x7635, 0x7698), (CAVE_AT, CAVE_AT + len(cave()))):
            for i in md.disasm(new[a:b], a):
                print("C000:%04X  %-6s %s" % (i.address, i.mnemonic, i.op_str))
            print()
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

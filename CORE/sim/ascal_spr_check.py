#!/usr/bin/env python3
# z486 for MEGA65: checks tb_ascal_spr.vhd's output (run_ascal_spr.sh). The run with the sprite
# must be the run without it with the sprite drawn over it by 86Box's rules for the W32i
# (et4000w32p_hwcursor_draw): a pixel at framebuffer byte p x bytes shows the sprite's pixel
# k = p x bytes - x when 0 <= k < size - xoff, in the row (line, x 2 when doubled) - y when
# 0 <= that < size - yoff, at column xoff + k and row yoff + that; code 00 black, 01 white,
# 10 the picture, 11 the picture inverted. At 8 bits the run without it must also show the
# framebuffer through the palette (tb_ascal_spr.vhd's f(a) and palette).
# Licensed under GPL v3
import sys

def load(path):
    return [line.split() for line in open(path) if line.strip()]

def main():
    (base_p, spr_p, w, h, bpp, fb_base, x, y, xoff, yoff, s128, dbl) = sys.argv[1:13]
    w, h, bpp, fb_base = int(w), int(h), int(bpp), int(fb_base, 0)
    x, y, xoff, yoff, s128, dbl = map(int, (x, y, xoff, yoff, s128, dbl))
    nb = bpp // 8
    size = 128 if s128 else 64
    base = load(base_p)
    spr = load(spr_p)
    top = 16
    errors = 0
    counts = [0, 0, 0, 0]

    def f(a):
        return (7 * a + 13 * (a // 256) + 5 * (a // 4096)) % 256

    def img(b):
        return (37 * b + 11 * (b // 16) + 5) % 256

    if len(base) != h + 32 or len(spr) != h + 32:
        print(f"FAIL: {len(base)} / {len(spr)} lines, expected {h + 32}")
        return 1
    for row in range(h + 32):
        for px in range(w):
            b = int(base[row][px], 16)
            s = int(spr[row][px], 16)
            exp = b
            if top <= row < top + h:
                line = row - top
                if bpp == 8:
                    i = f(fb_base + line * w * nb + px)
                    want = (i << 16) | ((255 - i) << 8) | ((3 * i) % 256)
                    if b != want:
                        errors += 1
                        if errors < 10:
                            print(f"base {line},{px}: {b:06X}, palette says {want:06X}")
                r = (2 * line if dbl else line) - y
                k = px * nb - x
                if 0 <= r < size - yoff and 0 <= k < size - xoff:
                    pi = (yoff + r) * size + xoff + k
                    code = (img(pi >> 2) >> (2 * (pi & 3))) & 3
                    counts[code] += 1
                    if code == 0:
                        exp = 0
                    elif code == 1:
                        exp = 0xFFFFFF
                    elif code == 3:
                        exp = b ^ 0xFFFFFF
            if s != exp:
                errors += 1
                if errors < 10:
                    print(f"pixel {row - top},{px}: {s:06X}, expected {exp:06X} (picture {b:06X})")
    print(f"sprite pixels black {counts[0]} white {counts[1]} clear {counts[2]} "
          f"inverted {counts[3]}: {'PASS' if errors == 0 else f'FAIL ({errors})'}")
    return 0 if errors == 0 else 1

if __name__ == "__main__":
    sys.exit(main())

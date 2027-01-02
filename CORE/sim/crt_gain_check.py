# crt_gain_check.py BASE NAME GAIN W H: crt_post's Brightness (gain_i) against the same run at
# x1. BASE_out.txt and NAME_out.txt ("r g b" a pixel) come from tb_crt_post with the same
# settings but G_GAIN 0 and GAIN (1: x1.25, 2: x1.5). At x1 a pixel is prod / 256 (prod the
# 16-bit product of the scanlines and the mask); with the gain it is (prod + prod / 4) / 256 or
# (prod + prod / 2) / 256, at most 255. From the x1 value v, prod lies in [256 v, 256 v + 255],
# so the brightened pixel must lie between what those two ends give. Every line of the runs
# has scanlines (the 720p picture with TV pairs), so every pixel must be in its range.
import sys
base, name, gain, w, h = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5])
shift = 2 if gain == 1 else 1


def load(fn):
    px = [tuple(int(v) for v in l.split()) for l in open(fn) if l.strip()]
    assert len(px) == w * h, (fn, len(px), w * h)
    return px


def lit(prod):
    v = prod + (prod >> shift)
    return 255 if v > 65535 else v >> 8


b, g = load(base + "_out.txt"), load(name + "_out.txt")
bad = brighter = 0
for p0, p1 in zip(b, g):
    for v, x in zip(p0, p1):
        if not lit(256 * v) <= x <= lit(256 * v + 255):
            bad += 1
        brighter += x > v
print("%s: %d of %d values outside x%s of %s, %d brighter" %
      (name, bad, 3 * w * h, "1.25" if gain == 1 else "1.5", base, brighter))
sys.exit(1 if bad else 0)

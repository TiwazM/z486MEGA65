#!/usr/bin/env python3
"""la32_share.py: mt32-hdl's la32_chip with its ALOG and LSIN table lookups shared where the
sharing is exact by construction, so it saves table read ports (each one is a 512 x 13 LUT ROM)
without changing a single value in any clock.

  * LSIN's mirror pairs: `c ? LSIN[~x] : LSIN[x]` is `LSIN[c ? ~x : x]`, one lookup instead of
    two (sy_a and sy_win read the same pair, so they share one lookup, sy_sin; sy_b; t_cos);
  * flin(t_m1, t_s1) and flin(t_m2, t_s2) are written in two states with the same arguments:
    each is computed once (fl_a, fl_b), and each copy of flin is a copy of falog12 = two ALOG
    lookups;
  * fdph(pitch) and fstep(pitch) take the same slot's pitch and share their antilog
    (falog12(~pitch[11:0]) << pitch[15:12], pit_t); they differ only in the bits they keep.

LSIN: 7 read ports -> 4, falog12: 8 copies -> 5 (16 ALOG ports -> 10). Applied before
la32_lutram.py (z486_sources.py TRANSFORMS) and works on its output too (the `A__cur` reads).

  python3 la32_share.py IN OUT    (or: import la32_share; la32_share.transform(text))
"""
import re
import sys


def transform(s):
    def one(old, new):
        nonlocal s
        if s.count(old) != 1:
            raise SystemExit("la32_share: %d of %r" % (s.count(old), old[:70]))
        s = s.replace(old, new)

    # ---- LSIN: the mirror pairs as one lookup each ------------------------------------------
    one("    logic [12:0] sy_a, sy_b;\n",
        "    logic [12:0] sy_a, sy_b;\n"
        "    logic [12:0] sy_sin;            // la32_share.py: LSIN of the square word, mirrored or not\n")
    one("        sy_a     = (seg[cur] == 3'd0 || seg[cur] == 3'd3) ? LSIN[sy_isq] :\n"
        "                   (seg[cur] == 3'd2 || seg[cur] == 3'd5) ? LSIN[~sy_isq] : 13'd0;\n",
        "        sy_sin   = LSIN[(seg[cur] == 3'd2 || seg[cur] == 3'd5) ? ~sy_isq : sy_isq];\n"
        "        sy_a     = (seg[cur] == 3'd0 || seg[cur] == 3'd3) ? sy_sin :\n"
        "                   (seg[cur] == 3'd2 || seg[cur] == 3'd5) ? sy_sin : 13'd0;\n")
    one("        sy_b     = (rq[cur] == 2'd1 || rq[cur] == 2'd3) ? LSIN[~sy_ib] : LSIN[sy_ib];\n",
        "        sy_b     = LSIN[(rq[cur] == 2'd1 || rq[cur] == 2'd3) ? ~sy_ib : sy_ib];\n")
    one("        sy_win   = (seg[cur] == 3'd0 || seg[cur] == 3'd3) ? 32'({LSIN[sy_isq], 2'b00}) :\n"
        "                   (seg[cur] == 3'd2 || seg[cur] == 3'd5) ? 32'({LSIN[~sy_isq], 3'b000}) :\n",
        "        sy_win   = (seg[cur] == 3'd0 || seg[cur] == 3'd3) ? 32'({sy_sin, 2'b00}) :\n"
        "                   (seg[cur] == 3'd2 || seg[cur] == 3'd5) ? 32'({sy_sin, 3'b000}) :\n")
    one("t_cos   <= sy_z[18] ? LSIN[~sy_z[17:9]] : LSIN[sy_z[17:9]];",
        "t_cos   <= LSIN[sy_z[18] ? ~sy_z[17:9] : sy_z[17:9]];")

    # ---- falog12: flin's two words and the pitch's antilog, each computed once ---------------
    m = re.findall(r"fdph\((\{r_pith(?:__cur|\[cur\]), r_pitl(?:__cur|\[cur\])\})\)", s)
    n = re.findall(r"fstep\((\{r_pith(?:__cur|\[cur\]), r_pitl(?:__cur|\[cur\])\})\)", s)
    if len(m) != 1 or len(n) != 1 or m[0] != n[0]:
        raise SystemExit("la32_share: fdph/fstep pitch arguments %r %r" % (m, n))
    pitch = m[0]
    one("fdph(%s)" % pitch, "(pit_t[27:8] & 20'hFFFFE)")
    one("fstep(%s)" % pitch, "pit_t[27:9]")
    for old, new in (("flin(t_m1, t_s1)", "fl_a"), ("flin(t_m2, t_s2)", "fl_b")):
        if s.count(old) != 2:
            raise SystemExit("la32_share: %d of %r" % (s.count(old), old))
        s = s.replace(old, new)
    one("    // ---- ST_SY1's step: the square word and the resonance sum's parts --------\n",
        "    // ---- shared lookups (la32_share.py): each computed once, read in every state that\n"
        "    // ---- needed it (the values are the same in every clock) -------------------------\n"
        "    logic signed [15:0] fl_a, fl_b;   // flin(t_m1, t_s1), flin(t_m2, t_s2): ST_SY2, the PCM step\n"
        "    logic [15:0]        pit_w;        // the slot's pitch word\n"
        "    logic [27:0]        pit_t;        // its antilog, shifted: fdph's and fstep's common part\n"
        "    always_comb begin\n"
        "        fl_a  = flin(t_m1, t_s1);\n"
        "        fl_b  = flin(t_m2, t_s2);\n"
        "        pit_w = %s;\n"
        "        pit_t = 28'(falog12(~pit_w[11:0])) << pit_w[15:12];\n"
        "    end\n\n"
        "    // ---- ST_SY1's step: the square word and the resonance sum's parts --------\n" % pitch)
    return s


if __name__ == "__main__":
    text = transform(open(sys.argv[1]).read())
    open(sys.argv[2], "w").write(text)
    print("la32_share: LSIN 7 -> 4 read ports, falog12 8 -> 5 copies")

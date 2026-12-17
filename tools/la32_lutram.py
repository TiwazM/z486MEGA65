#!/usr/bin/env python3
"""la32_lutram.py: mt32-hdl's LA32 (rtl/la32_chip.sv or la32_body.sv) with its wide per-slot state
in LUT-RAM. tools/z486_sources.py applies it to the copy in CORE/gen; `la32_lutram.py IN OUT`
writes one by hand (into an mt32-hdl checkout's rtl/la32_body.sv, its tools/test.sh checks it:
376/376 cases at both memory latencies and the adversarial benches, 2026-12-14).

The chip keeps 32 slots' registers, phases, ramps, stamps and samples in flip-flop arrays,
written at [cur] by the tick, at [wslot] by the register port and all at once by the reset, and
read at a handful of single indices (cur, wslot, the issue walker's icur, the pair partners, the
mixer's slot, the sweep's slot). Here each such array becomes a 32-entry RAM with ONE write
port and asynchronous reads (LUT-RAM), cycle for cycle the same machine:

  * every write `A[i] <= v;` is registered as the write in flight (A_pw, A_pa, A_pd) and lands
    in the RAM on the next edge; every read is the RAM merged with that write in flight (a
    one-entry bypass), so each read sees exactly the value the flip-flop array held;
  * the tick writes only between register writes (mt32_la32 sends writes with the chip idle and
    starts a tick with no access in flight; the mid-tick status reads touch none of these
    arrays), so the two never write one array in the same clock: checked in simulation;
  * the reset's all-slot clear is a 32-clock sweep from the start of a reset (power-up too),
    during which the chip reports busy and the register port waits: with a reset of 32 clocks
    or more nothing is different at all.

The 1-3-bit state (live, pcm, seg, rq, the ramp flags), `live` (read whole by live_o) and the
arrays only the state read-back reads (m1, m2, sg1, sg2, bf) stay as they are.
"""
import re
import sys


# name: (width declaration, reset value)
CONV = {
    "r_mode": ("[7:0]", "8'h00"), "r_conf": ("[7:0]", "8'h00"), "r_shape": ("[7:0]", "8'h00"),
    "r_aux": ("[7:0]", "8'h00"), "r_pitl": ("[7:0]", "8'hFF"), "r_pith": ("[7:0]", "8'hFF"),
    "hold0": ("[7:0]", "8'h00"), "hold2": ("[7:0]", "8'h00"), "hold3": ("[7:0]", "8'h00"),
    "hold4": ("[7:0]", "8'h00"),
    "pha": ("[26:0]", "27'd0"), "segp": ("[26:0]", "27'd0"), "resp": ("[26:0]", "27'd0"),
    "rc0": ("[25:0]", "26'd0"), "rt0": ("[25:0]", "26'd0"), "ri0": ("[18:0]", "19'd0"),
    "rc1": ("[25:0]", "26'd0"), "rt1": ("[25:0]", "26'd0"), "ri1": ("[18:0]", "19'd0"),
    "st_amp": ("[31:0]", "32'd0"), "st_cut": ("[31:0]", "32'd0"), "st_end": ("[31:0]", "32'd0"),
    "ps": ("signed [15:0]", "16'sd0"), "rao": ("[15:0]", "16'd0"), "rds": ("[7:0]", "8'd0"),
    "fol_first": ("signed [15:0]", "16'sd0"),
}
# the read indices and the module-level signal each one is
IDX = {"cur": "cur", "wslot": "wslot", "pr_lead": "pr_lead", "pr_fol": "pr_fol",
       "mx_s": "mx_s", "sw_s": "sw_s", "hd_s": "hd_s", "icur": "icur[4:0]"}


def transform(text):
    """la32_chip.sv's (or la32_body.sv's) text with its wide slot state in LUT-RAM."""
    s = text

    def one(pat, rep, count=1):
        nonlocal s
        n = len(re.findall(pat, s, re.S))
        if n != count:
            sys.exit("expected %d of %r, found %d" % (count, pat, n))
        s = re.sub(pat, rep, s, flags=re.S)


    # ---- 1. the declarations: rename each array to A_m ---------------------------------------
    one(r"logic \[31:0\] st_amp \[0:31\], st_cut \[0:31\], st_end \[0:31\];",
        "logic [31:0] st_amp [0:31];  logic [31:0] st_cut [0:31];  logic [31:0] st_end [0:31];")
    for a, (w, _) in CONV.items():
        one(r"(logic\s+(?:signed\s+)?\[[0-9:]+\]\s+)" + a + r"(\s*\[0:31\]\s*;)", r"\1" + a + r"_m\2")

    # ---- 2. the reset: drop the arrays from the all-slot clear --------------------------------
    rst_a = s.index("        if (!rst_n) begin")
    rst_b = s.index("        end else begin\n            s_valid <= 1'b0;", rst_a)
    block = s[rst_a:rst_b]
    # fol_first has a reset loop of its own: the whole line goes (the loop header must not stay)
    block, n = re.subn(r"\n[ ]*for \(int i = 0; i < 32; i\+\+\) fol_first\[i\] <= 16'sd0;", "", block)
    if n != 1:
        sys.exit("reset of fol_first: %d" % n)
    for a in CONV:
        if a == "fol_first":
            continue
        block, n = re.subn(r"\b" + a + r"\[s\]\s*<=\s*[^;]+;[ ]*", "", block)
        if n != 1:
            sys.exit("reset of %s: %d" % (a, n))
    block = block.replace("        if (!rst_n) begin\n",
                          "        if (!rst_n) begin\n" +
                          "".join("            %s_pw <= 1'b0; %s_wt <= 1'b0; %s_wr <= 1'b0;\n" % (a, a, a) for a in CONV), 1)
    s = s[:rst_a] + block + s[rst_b:]

    # the write defaults at the head of the running branch (the last NBA wins)
    one(r"(        end else begin\n            s_valid <= 1'b0;\n)",
        r"\1" + "".join("            %s_pw <= 1'b0; %s_wt <= 1'b0; %s_wr <= 1'b0;\n" % (a, a, a) for a in CONV))

    # ---- 3. the writes: A[i] <= v;  ->  the write in flight ------------------------------------
    writes = []
    def wsub(m):
        a, i, v = m.group(1), m.group(2), m.group(3)
        writes.append((a, i))
        # one statement as the original was: a bare `if (c) A[i] <= v;` must stay one statement
        side = "wt" if i == "cur" else "wr"
        return "begin %s_pw <= 1'b1; %s_pa <= %s; %s_pd <= %s; %s_%s <= 1'b1; end" % (a, a, i, a, v, a, side)
    names = "|".join(CONV)
    s = re.sub(r"(?<![\w.])(" + names + r")\[(cur|wslot)\]\s*<=\s*([^;]+);", wsub, s)

    # ---- 4. the reads ---------------------------------------------------------------------------
    # the issue engine's walker reads A[s] with s = icur[4:0]
    iw_a = s.index("        s        = icur[4:0];")
    iw_b = s.index("    end", iw_a)
    blk = s[iw_a:iw_b]
    blk = re.sub(r"\b(" + names + r")\[s\]", r"\1__icur", blk)
    s = s[:iw_a] + blk + s[iw_b:]
    # the state read-back (simulation only): a combinational shadow of each array
    s = re.sub(r"\b(" + names + r")\[sl\]", r"\1__sh[sl]", s)
    used = {}
    def rsub(m):
        a, i = m.group(1), m.group(2)
        used.setdefault(a, set()).add(i)
        return "%s__%s" % (a, i)
    s = re.sub(r"(?<![\w.])(" + names + r")\[(" + "|".join(IDX) + r")\]", rsub, s)
    for a in CONV:
        if "__icur" in s and (a + "__icur") in s:
            used.setdefault(a, set()).add("icur")
    left = re.findall(r"(?<![\w.])(?:" + names + r")\[[^\]]+\]", re.sub(r"//[^\n]*", "", s))
    left = [x for x in left if not re.match(r"\w+_(m|sh)\[", x)]
    if left:
        sys.exit("reads not converted: %s" % sorted(set(left)))

    # ---- 5. busy and the init sweep's gates ----------------------------------------------------
    one(r"(\n\s*)busy(\s*)<= 1'b0; s_valid <= 1'b0;", r"\1busy_r\2<= 1'b0; s_valid <= 1'b0;")
    one(r"if \(tick && !busy\) begin\n(\s*)busy    <= 1'b1;",
        r"if (tick && !busy_r && !ini_on) begin\n\1busy_r  <= 1'b1;")
    one(r"(\n\s*s_valid <= 1'b1;\n\s*)busy    <= 1'b0;", r"\1busy_r  <= 1'b0;")
    one(r"RP_IDLE: if \(r_req\) rp <= RP_APPLY;", "RP_IDLE: if (r_req && !ini_on) rp <= RP_APPLY;")

    # ---- 6. the new declarations (after the architectural state) and logic (at the end) -------
    decl = ["", "    // ---- LUT-RAM state (la32_lutram.py): the write in flight and the merged reads ----",
            "    logic       busy_r;                  // the slot engine is mid-tick",
            "    logic [5:0] ini_n = 6'd0;            // slots cleared since the last reset began",
            "    logic       ini_rst_d = 1'b1;",
            "    wire        ini_on = !ini_n[5];      // the reset's clear is still sweeping"]
    logic = ["", "    // =========================================================================",
             "    // LUT-RAM state (la32_lutram.py): one write port per array (the write in",
             "    // flight, or the reset's clear sweep), reads merged with the write in flight",
             "    // =========================================================================",
             "    assign busy = busy_r | ini_on;",
             "    always_ff @(posedge clk) begin",
             "        ini_rst_d <= rst_n;",
             "        if (!rst_n && ini_rst_d) ini_n <= 6'd0;",
             "        else if (ini_on)         ini_n <= ini_n + 6'd1;",
             "    end"]
    for a, (w, r) in CONV.items():
        decl.append("    logic %s %s_pd;  logic %s_pw;  logic [4:0] %s_pa;  logic %s_wt, %s_wr;" % (w, a, a, a, a, a))
        for i in sorted(used.get(a, ())):
            decl.append("    logic %s %s__%s;" % (w, a, i))
        logic.append("    always_ff @(posedge clk)")
        logic.append("        if (ini_on)        %s_m[ini_n[4:0]] <= %s;" % (a, r))
        logic.append("        else if (%s_pw) %s_m[%s_pa] <= %s_pd;" % (a, a, a, a))
        for i in sorted(used.get(a, ())):
            logic.append("    always_comb %s__%s = (%s_pw && %s_pa == %s) ? %s_pd : %s_m[%s];"
                         % (a, i, a, a, IDX[i], a, a, IDX[i]))
    logic += ["`ifndef SYNTHESIS",
              "    // the state read-back's view: every slot, merged with the write in flight"]
    for a, (w, _) in CONV.items():
        logic.append("    logic %s %s__sh [0:31];" % (w, a))
        logic.append("    always_comb for (int k = 0; k < 32; k++) %s__sh[k] = (%s_pw && %s_pa == 5'(k)) ? %s_pd : %s_m[k];"
                     % (a, a, a, a, a))
    logic += ["    // the one case the single write port cannot hold: the tick ([cur]) and the register",
              "    // port ([wslot]) writing one array in the same clock (mt32_la32 never writes a",
              "    // register inside a tick; tb_irqrace's mid-tick ramp writes touch arrays the tick",
              "    // only reads)"]
    for a in CONV:
        logic.append("    always @(posedge clk) if (%s_wt && %s_wr) $error(\"la32_lutram: %s written by the tick and the register port in one clock\");" % (a, a, a))
    logic += ["`endif", ""]

    anchor = "    assign irq = (|p_amp) | (|p_cut) | (|p_end);\n"
    assert s.count(anchor) == 1
    s = s.replace(anchor, anchor + "\n".join(decl) + "\n", 1)
    end = s.rindex("endmodule")
    s = s[:end] + "\n".join(logic) + "\n" + s[end:]


    return s


if __name__ == "__main__":
    text = transform(open(sys.argv[1]).read())   # read first: IN and OUT may be one file
    open(sys.argv[2], "w").write(text)

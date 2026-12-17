#!/usr/bin/env python3
"""mt32_cm.py: Rollin' Llama's MCS-96 (mcs96_top/core/sfr) with the CM-32L's CPU settings as a
run-time choice: an input `cm_mode` and a second parameter set (BUS16_CM, CCB_RESET_READ_CM,
RESET_STATES_CM, AD_STATES_CM, P0_MASK_CM, each defaulting to its first-set twin, so a CPU
without cm_mode set behaves exactly as before). mt32cm_board.sv drives it.

  transform_top(text), transform_core(text), transform_sfr(text)
  python3 mt32_cm.py DIR_IN DIR_OUT   (the three files)
"""
import os
import re
import sys


def _one(s, old, new, n=1):
    if s.count(old) != n:
        raise SystemExit("mt32_cm: %d of %r (want %d)" % (s.count(old), old[:70], n))
    return s.replace(old, new)


CM_PORT = ("    input  logic        cm_mode,       // mt32_cm.py: the CM-32L's settings (the *_CM set);"
           " change only in reset\n")


def transform_top(s):
    s = _one(s, "    parameter int          RESET_STATES   = 0\n) (\n"
                "    input  logic        clk,\n    input  logic        rst_n,\n",
             "    parameter int          RESET_STATES   = 0,\n"
             "    // mt32_cm.py: the second parameter set, taken while cm_mode is 1\n"
             "    parameter bit          BUS16_CM          = BUS16,\n"
             "    parameter int          AD_STATES_CM      = AD_STATES,\n"
             "    parameter logic [7:0]  P0_MASK_CM        = P0_MASK,\n"
             "    parameter bit          CCB_RESET_READ_CM = CCB_RESET_READ,\n"
             "    parameter int          RESET_STATES_CM   = RESET_STATES\n) (\n"
             "    input  logic        clk,\n    input  logic        rst_n,\n" + CM_PORT)
    s = _one(s, "        .CCB_RESET_READ (CCB_RESET_READ),\n        .RESET_STATES   (RESET_STATES)\n"
                "    ) u_core (\n        .clk            (clk),\n        .rst_n          (rst_n),\n",
             "        .CCB_RESET_READ (CCB_RESET_READ),\n        .RESET_STATES   (RESET_STATES),\n"
             "        .BUS16_CM          (BUS16_CM),\n"
             "        .CCB_RESET_READ_CM (CCB_RESET_READ_CM),\n"
             "        .RESET_STATES_CM   (RESET_STATES_CM)\n"
             "    ) u_core (\n        .clk            (clk),\n        .rst_n          (rst_n),\n"
             "        .cm_mode        (cm_mode),\n")
    s = _one(s, "        .P0_MASK       (P0_MASK),\n        .SER_TESTIF    (SER_TESTIF)\n"
                "    ) u_sfr (\n        .clk            (clk),\n        .rst_n          (rst_n),\n",
             "        .P0_MASK       (P0_MASK),\n        .SER_TESTIF    (SER_TESTIF),\n"
             "        .AD_STATES_CM  (AD_STATES_CM),\n"
             "        .P0_MASK_CM    (P0_MASK_CM)\n"
             "    ) u_sfr (\n        .clk            (clk),\n        .rst_n          (rst_n),\n"
             "        .cm_mode        (cm_mode),\n")
    return s


def transform_core(s):
    s = _one(s, "    parameter int RESET_STATES = 0\n) (\n"
                "    input  logic        clk,\n    input  logic        rst_n,\n",
             "    parameter int RESET_STATES = 0,\n"
             "    // mt32_cm.py: the second parameter set, taken while cm_mode is 1\n"
             "    parameter bit BUS16_CM = BUS16,\n"
             "    parameter bit CCB_RESET_READ_CM = CCB_RESET_READ,\n"
             "    parameter int RESET_STATES_CM = RESET_STATES\n) (\n"
             "    input  logic        clk,\n    input  logic        rst_n,\n" + CM_PORT)
    s = _one(s, "wire [7:0] st_chg    = BUS16 ? st_now : st_now8;",
             "wire [7:0] st_chg    = (cm_mode ? BUS16_CM : BUS16) ? st_now : st_now8;")
    s = _one(s, "if (!BUS16) q_occ <=", "if (!(cm_mode ? BUS16_CM : BUS16)) q_occ <=", 3)
    s = _one(s, "(BUS16 ? 32'd0 : 32'(irq_b8))", "((cm_mode ? BUS16_CM : BUS16) ? 32'd0 : 32'(irq_b8))")
    s = _one(s, "cs         <= CCB_RESET_READ ? S_CCB : S_FETCH0;",
             "cs         <= (cm_mode ? CCB_RESET_READ_CM : CCB_RESET_READ) ? S_CCB : S_FETCH0;")
    s = _one(s, "st_acc     <= 32'(RESET_STATES);",
             "st_acc     <= cm_mode ? 32'(RESET_STATES_CM) : 32'(RESET_STATES);")
    # every use of the first set is now behind cm_mode: what may remain is the three parameter
    # declarations and the three _CM defaults
    code = re.sub(r"//[^\n]*", "", s)
    for pat in (r"\(cm_mode \? BUS16_CM : BUS16\)", r"cm_mode \? CCB_RESET_READ_CM : CCB_RESET_READ",
                r"cm_mode \? 32'\(RESET_STATES_CM\) : 32'\(RESET_STATES\)"):
        code = re.sub(pat, "", code)
    left = re.findall(r"\b(?:BUS16|CCB_RESET_READ|RESET_STATES)\b(?!_CM)", code)
    if len(left) != 6:
        raise SystemExit("mt32_cm: core has %d uses left of the first set (want 6)" % len(left))
    return s


def transform_sfr(s):
    s = _one(s, "    parameter bit SER_TESTIF = 1'b1\n)(\n",
             "    parameter bit SER_TESTIF = 1'b1,\n"
             "    // mt32_cm.py: the second parameter set, taken while cm_mode is 1\n"
             "    parameter int AD_STATES_CM = AD_STATES,\n"
             "    parameter logic [7:0] P0_MASK_CM = P0_MASK\n)(\n")
    s = _one(s, "    input  logic        rst_n,\n", "    input  logic        rst_n,\n" + CM_PORT)
    s = _one(s, "ad_cnt    <= 9'(AD_STATES);",
             "ad_cnt    <= cm_mode ? 9'(AD_STATES_CM) : 9'(AD_STATES);")
    s = _one(s, "rd8 = p0_in & P0_MASK;", "rd8 = p0_in & (cm_mode ? P0_MASK_CM : P0_MASK);")
    return s


def transform_la32(s):
    """mt32_la32.sv: GEN2 and CM32L also by an input `cm_mode` (1 = both)."""
    s = _one(s, "    input  wire        ctrl_rst,\n",
             "    input  wire        ctrl_rst,\n"
             "    input  wire        cm_mode,   // mt32_cm.py: the CM-32L (GEN2 and CM32L); change only in reset\n")
    s = _one(s, "    wire [11:0] w_off  = cw_addr[11:0] - 12'hC00;\n",
             "    // mt32_cm.py: the board generation and the reverb's table set, by parameter or cm_mode\n"
             "    wire        gen2_e  = GEN2  | cm_mode;\n"
             "    wire        cm32l_e = CM32L | cm_mode;\n"
             "    wire [11:0] w_off  = cw_addr[11:0] - 12'hC00;\n")
    s = _one(s, "wire [8:0]  w_reg  = GEN2 ? w_off[8:0] : w_off[9:1];",
             "wire [8:0]  w_reg  = gen2_e ? w_off[8:0] : w_off[9:1];")
    s = _one(s, "rv_time_c     <= aux_wdata[SH+2 -: 3];",
             "rv_time_c     <= gen2_e ? aux_wdata[2 -: 3] : aux_wdata[3 -: 3];   // [SH+2 -: 3]")
    s = _one(s, "rv_level_c[0] <= aux_wdata[SH+3];",
             "rv_level_c[0] <= gen2_e ? aux_wdata[3] : aux_wdata[4];           // [SH+3]")
    s = _one(s, ".gen2    (GEN2),", ".gen2    (gen2_e),")
    s = _one(s, ".cm32l (CM32L),", ".cm32l (cm32l_e),")
    code = re.sub(r"//[^\n]*", "", s)
    if len(re.findall(r"\bSH\b", code)) != 1:   # the localparam alone
        raise SystemExit("mt32_cm: SH still used in mt32_la32")
    return s


if __name__ == "__main__":
    src, dst = sys.argv[1], sys.argv[2]
    for f, t in (("mcs96_top.sv", transform_top), ("mcs96_core.sv", transform_core),
                 ("mcs96_sfr.sv", transform_sfr)):
        text = t(open(os.path.join(src, f)).read())
        open(os.path.join(dst, f), "w").write(text)
    print("mt32_cm: mcs96_top/core/sfr with cm_mode")

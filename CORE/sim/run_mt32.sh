#!/bin/zsh
# Runs CORE/sim/tb_mt32.sv (CORE/sv/mt32_z486.sv's control ROM fill and MIDI receiver around
# Rollin' Llama's MT-32: submodules rollin-llama and mt32-hdl) in Verilator.
set -e
root=${0:A:h:h:h}
build=${TMPDIR:-/tmp}/z486_tb_mt32
rm -rf "$build"
files=(rollin-llama/hdl/mcs96/mcs96_decode_pkg.sv CORE/gen/rollin-llama/hdl/mcs96/mcs96_core.sv
       CORE/gen/rollin-llama/hdl/mcs96/mcs96_sfr.sv CORE/gen/rollin-llama/hdl/mcs96/mcs96_top.sv
       rollin-llama/hdl/mcs96/mcs96_pacer.sv CORE/sv/mt32cm_board.sv
       rollin-llama/hdl/card/rl_afifo.sv rollin-llama/hdl/mt32/mt32_xing.sv
       mt32-hdl/rtl/breverb_chip.sv CORE/gen/mt32-hdl/rtl/la32_chip.sv
       CORE/gen/rollin-llama/hdl/mt32/mt32_la32.sv CORE/sv/mt32_z486.sv CORE/sim/tb_mt32.sv)
cd "$root"
python3 tools/z486_sources.py > /dev/null   # CORE/gen: the LA32 (la32_lutram/share.py), cm_mode (mt32_cm.py)
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    --top-module tb_mt32 -Mdir "$build" -j 0 -o tb_mt32 "${files[@]}" > "$build.log" 2>&1 ||
    { tail -30 "$build.log"; exit 1; }
"$build/tb_mt32" | grep -E "^(ok|FAIL|PASS|FAILED)"

#!/bin/zsh
# Runs CORE/sim/tb_hr_wc.vhd (z486's framebuffer stores through mt32_hrarb, avm_fifo,
# avm_decrease, the framework's arbiter and M2M's HyperRAM controller) in nvc: 256 KB of
# REP MOVSD one store a transaction (as before) and in 4-word bursts (the write combining),
# without and with the scaler's reads, the burst case at 2 and 4 clocks a store; then 256 KB of
# reads, a word each (as before) and 4-word bursts (the read buffer), 6 CPU clocks between.
# Checks every byte; prints the rates. CORE/sim/axi_fifo_sim.vhd stands in for M2M's axi_fifo
# (xpm).
set -e
root=${0:A:h:h:h}
work=${TMPDIR:-/tmp}/z486_tb_hr_wc
rm -rf "$work"; mkdir -p "$work"; cd "$work"
m=$root/M2M/vhdl
nvc --std=2008 -a --relaxed "$root/CORE/sim/axi_fifo_sim.vhd" "$m/memory/avm_fifo.vhd" \
    "$m/memory/avm_decrease.vhd" "$m/memory/avm_arbit.vhd" "$m/memory/avm_arbit_general.vhd" \
    "$m/controllers/hyperram/hyperram_errata.vhd" "$m/controllers/hyperram/hyperram_config.vhd" \
    "$m/controllers/hyperram/hyperram_ctrl.vhd" "$root/CORE/vhdl/mt32_hrarb.vhd" "$root/CORE/sim/tb_hr_wc.vhd"
fail=0
for args in "0 2 0" "1 2 0" "0 2 347" "1 2 347" "1 4 347" "2 6 347" "3 6 347" "2 6 0" "3 6 0"; do
    set -- ${=args}
    out=$(nvc --std=2008 -e -gG_MODE=$1 -gG_STORE=$2 -gG_SCALER=$3 tb_hr_wc -r 2>&1 | grep -E "PASS|FAIL|mode|reads:|rror" | sed 's/.*Report Note: //;s/.*Note: //')
    print -r -- "$out"
    [[ $out == *PASS* && $out != *FAIL* ]] || fail=1
done
(( fail == 0 )) && print PASS || { print FAILED; exit 1 }

#!/bin/zsh
# Runs CORE/sim/tb_mt32_hrarb.vhd (CORE/vhdl/mt32_hrarb.vhd: the MT-32's HyperRAM reads among
# z486's) in nvc with three seeds. Mutants that let the MT-32 cut into a write burst, or send its
# read while the PC's data is outstanding, fail it.
set -e
root=${0:A:h:h:h}
work=${TMPDIR:-/tmp}/z486_tb_mt32_hrarb
rm -rf "$work"; mkdir -p "$work"; cd "$work"
nvc --std=2008 -a --relaxed "$root/CORE/vhdl/mt32_hrarb.vhd" "$root/CORE/sim/tb_mt32_hrarb.vhd"
fail=0
for s in 1 2 3; do
    out=$(nvc --std=2008 -e -gG_SEED=$s tb_mt32_hrarb -r 2>&1 | grep -E "PASS|FAIL|MT-32 reads")
    print -r -- "seed $s: ${(j: | :)${(f)out}}"
    [[ $out == *PASS* && $out != *FAIL* ]] || fail=1
done
(( fail == 0 )) && print PASS || { print FAILED; exit 1 }

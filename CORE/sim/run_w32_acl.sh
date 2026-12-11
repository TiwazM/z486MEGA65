#!/bin/zsh
# Runs CORE/sim/tb_w32_acl.sv (the W32i's MMU region and accelerator, CORE/sv/w32/w32_acl.sv)
# with iverilog (Homebrew) against tools/w32ref (86Box's model): for each seed, w32ref writes
# N random tests, the bench applies them and compares every read and all 2 MB of video memory.
#
#   CORE/sim/run_w32_acl.sh [N [SEED...]]     default 150 tests, seeds 1 2 3
set -e
root=${0:A:h:h:h}
build=$root/CORE/sim/build
mkdir -p "$build"
n=${1:-150}
shift || true
seeds=(${@:-1 2 3})
cc -O2 -o "$build/w32ref" "$root/tools/w32ref/w32ref.c"
iverilog -g2012 -o "$build/tb_w32_acl" "$root/CORE/sv/w32/w32_acl.sv" "$root/CORE/sim/tb_w32_acl.sv"
fail=0
for s in $seeds; do
    "$build/w32ref" $s $n "$build/w32acl_ops_$s.txt" "$build/w32acl_exp_$s.hex"
    out=$(vvp "$build/tb_w32_acl" +ops="$build/w32acl_ops_$s.txt" +exp="$build/w32acl_exp_$s.hex" +seed=$s |
          grep -E "^(FAIL|PASS|FAILED|[0-9]+ operations)")
    echo "seed $s: $out"
    echo "$out" | grep -q "^PASS" || fail=1
done
[[ $fail == 0 ]] && echo "ALL PASS" || { echo "SOME FAILED"; exit 1; }

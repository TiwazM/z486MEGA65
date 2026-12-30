#!/bin/zsh
# Runs CORE/sim/tb_main_memory_wc.sv (the framebuffer's write combining in main_memory.sv as
# tools/z486_sources.py patches it, CORE/gen/, behind CORE/sv/w32/w32_arb.sv) with iverilog
# (Homebrew), for each seed: random traffic checked byte for byte, then the rate with combining
# off and on. main_memory.sv uses names before it declares them, which iverilog rejects:
# CORE/sim/hoist_decls.py makes the copy it compiles.
#
#   CORE/sim/run_main_memory_wc.sh [NOPS [SEED...]]     default 40000 operations, seeds 1 2 3
set -e
root=${0:A:h:h:h}
build=$root/CORE/sim/build
mkdir -p "$build"
nops=${1:-40000}
shift || true
seeds=(${@:-1 2 3})
python3 "$root/tools/z486_sources.py" > /dev/null
python3 "$root/CORE/sim/hoist_decls.py" "$root/CORE/gen/z486_MiSTer/src/memory/main_memory.sv" \
    "$build/main_memory_wc.sv" \
    "iverilog -g2012 -o $build/tb_main_memory_wc {f} $root/CORE/sv/w32/w32_arb.sv $root/CORE/sim/tb_main_memory_wc.sv"
fail=0
for s in $seeds; do
    iverilog -g2012 -P tb_main_memory_wc.SEED=$s -P tb_main_memory_wc.NOPS=$nops \
        -o "$build/tb_main_memory_wc_$s" "$build/main_memory_wc.sv" \
        "$root/CORE/sv/w32/w32_arb.sv" "$root/CORE/sim/tb_main_memory_wc.sv"
    out=$(vvp -n "$build/tb_main_memory_wc_$s" | grep -E "^(FAIL|PASS|random|REP|4096)")
    print -r -- "$out"
    [[ $out == *PASS* && $out != *FAIL* ]] || fail=1
done
(( fail == 0 )) && print PASS || { print FAILED; exit 1 }

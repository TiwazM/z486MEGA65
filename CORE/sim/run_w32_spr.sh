#!/bin/zsh
# Runs CORE/sim/tb_w32_spr.sv (the W32i sprite's fetch, CORE/sv/w32/w32_sprite.sv, and the DDR3
# port's arbiter, w32_arb.sv) with iverilog (Homebrew). Prints each frame and PASS or FAILED.
set -e
root=${0:A:h:h:h}
build=$root/CORE/sim/build
mkdir -p "$build"
iverilog -g2012 -o "$build/tb_w32_spr" "$root/CORE/sv/w32/w32_sprite.sv" \
    "$root/CORE/sv/w32/w32_arb.sv" "$root/CORE/sim/tb_w32_spr.sv"
vvp "$build/tb_w32_spr" | grep -E "^(ok|FAIL|PASS|FAILED|[0-9]+ CPU)"

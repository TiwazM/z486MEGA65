#!/bin/zsh
# Runs CORE/sim/tb_main_memory_svga.sv (z486_MiSTer's main_memory.sv as the MEGA65 patches it,
# CORE/gen/: run tools/z486_sources.py first) with Vivado 2022.2's xsim in the vivado-on-mac
# container, twice: without and with the shared mailbox. Output in CORE/sim/build/.
set -e
root=${0:A:h:h:h}
vom=${VIVADO_ON_MAC:-$HOME/Documents/vivado-on-mac}
image=${M65_IMAGE:-m65build}
mkdir -p "$root/CORE/sim/build"

for mb in 0 1; do
docker run --init --rm --platform linux/amd64 --user 1000:1000 -e HOME=/home/user \
    --mount type=bind,source="$vom",target=/home/user \
    --mount type=bind,source="$root",target=/core \
    $image bash -c "
        source /home/user/Xilinx/Vivado/2022.2/settings64.sh &&
        cd /core/CORE/sim/build &&
        xvlog -sv /core/CORE/gen/z486_MiSTer/src/memory/main_memory.sv /core/CORE/sim/tb_main_memory_svga.sv &&
        xelab -debug off -timescale 1ns/1ps -generic_top ENABLE_SHARED_MAILBOX=$mb tb_main_memory_svga -s tb_mm_svga_$mb &&
        xsim tb_mm_svga_$mb -R" | grep -E "PASS|Fatal|ERROR"
done

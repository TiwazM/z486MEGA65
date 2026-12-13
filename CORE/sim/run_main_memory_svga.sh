#!/bin/zsh
# Runs CORE/sim/tb_main_memory_svga.sv (z486_MiSTer's main_memory.sv as the MEGA65 patches it,
# CORE/gen/: run tools/z486_sources.py first) with Vivado 2022.2's xsim in the vivado-on-mac
# container, four times: without and with the shared mailbox, as the ET4000AX and as the W32i
# (W32_ON: 2 MB, bank bit 5 ignored in the SVGA modes too). Output in CORE/sim/build/.
# xvlog --relax: main_memory.sv uses vga_rgn and IDLE before it declares them, which Vivado's
# synthesis accepts and xvlog only in relaxed mode.
set -e
root=${0:A:h:h:h}
vom=${VIVADO_ON_MAC:-$HOME/Documents/vivado-on-mac}
image=${M65_IMAGE:-m65build}
mkdir -p "$root/CORE/sim/build"

for w32 in 0 1; do
for mb in 0 1; do
docker run --init --rm --platform linux/amd64 --user 1000:1000 -e HOME=/home/user \
    --mount type=bind,source="$vom",target=/home/user \
    --mount type=bind,source="$root",target=/core \
    $image bash -c "
        source /home/user/Xilinx/Vivado/2022.2/settings64.sh &&
        cd /core/CORE/sim/build &&
        xvlog -sv --relax /core/CORE/gen/z486_MiSTer/src/memory/main_memory.sv /core/CORE/sim/tb_main_memory_svga.sv &&
        xelab -debug off -timescale 1ns/1ps -generic_top ENABLE_SHARED_MAILBOX=$mb -generic_top W32_ON=$w32 tb_main_memory_svga -s tb_mm_svga_${mb}_$w32 &&
        xsim tb_mm_svga_${mb}_$w32 -R" | grep -E "PASS|Fatal|ERROR"
done
done

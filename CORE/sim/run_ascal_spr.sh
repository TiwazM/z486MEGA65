#!/bin/zsh
# Runs CORE/sim/tb_ascal_spr.vhd (ascal's hardware cursor, M2M-UPSTREAM w32-sprite) with Vivado
# 2022.2's xsim in the vivado-on-mac container: each case without the sprite and with it, then
# ascal_spr_check.py compares them by 86Box's rules. Cases: 8 bit 64x64 (also the palette),
# 16 bit with an odd x (the byte clock), 24 bit 128x128 with the framebuffer starting 12 bytes
# into a burst (ascal's start offset), 8 bit doubled lines near the bottom right corner.
# Output in CORE/sim/build/ (ascal_spr_<run>.txt).
set -e
root=${0:A:h:h:h}
vom=${VIVADO_ON_MAC:-$HOME/Documents/vivado-on-mac}
image=${M65_IMAGE:-m65build}
build=$root/CORE/sim/build
mkdir -p "$build"

# run: bpp base sprite s128 x y xoff yoff dbl
cases=(
    "10 8  0x40000 0 0 37  11 5 3 0"
    "11 8  0x40000 1 0 37  11 5 3 0"
    "20 16 0x40000 0 0 75  40 0 9 0"
    "21 16 0x40000 1 0 75  40 0 9 0"
    "30 24 0x4000C 0 1 100 0  0 70 0"
    "31 24 0x4000C 1 1 100 0  0 70 0"
    "40 8  0x40000 0 0 130 60 0 0 1"
    "41 8  0x40000 1 0 130 60 0 0 1"
)
elab=""
runs=""
for c in $cases; do
    set -- ${=c}
    elab+="chk xelab -debug off pat.tb_ascal_spr -generic_top G_RUN=$1 -generic_top G_BPP=$2 \
        -generic_top G_BASE=$(( $3 )) -generic_top G_SPR=$4 -generic_top G_S128=$5 \
        -generic_top G_X=$6 -generic_top G_Y=$7 -generic_top G_XOFF=$8 -generic_top G_YOFF=$9 \
        -generic_top G_DBL=${10} -s spr_s$1 && "
    runs+=" $1"
done

docker run --init --rm --platform linux/amd64 --user 1000:1000 -e HOME=/home/user \
    --mount type=bind,source="$vom",target=/home/user \
    --mount type=bind,source="$root",target=/core \
    $image bash -c "
        source /home/user/Xilinx/Vivado/2022.2/settings64.sh &&
        cd /core/CORE/sim/build &&
        chk() { \"\$@\" > ascal_spr_build.log 2>&1 || { grep -E \"ERROR|error\" ascal_spr_build.log; exit 1; }; } &&
        chk xvhdl -2008 -work pat /core/M2M/vhdl/av_pipeline/ascal.vhd /core/CORE/sim/tb_ascal_spr.vhd &&
        $elab
        for r in $runs; do
            xsim spr_s\$r -R -log xsim_ascal_spr_\$r.log > /dev/null &
        done; wait"

cd "$build"
fail=0
for c in $cases; do
    set -- ${=c}
    (( $4 == 1 )) || continue
    print -n "run $1 (${2} bit, x $6 y $7, xoff $8 yoff $9, 128 $5, doubled ${10}): "
    python3 -I $root/CORE/sim/ascal_spr_check.py ascal_spr_$(( $1 - 1 )).txt ascal_spr_$1.txt \
        160 100 $2 $3 $6 $7 $8 $9 $5 ${10} || fail=1
done
exit $fail

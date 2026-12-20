#!/bin/zsh
# Runs CORE/sim/tb_crt_post.vhd (M2M/vhdl/av_pipeline/crt_post.vhd, M2M-UPSTREAM crt-post, the
# MEGA65 core's look) with nvc: a 320x200 picture as the VGA sends it (640x400) scaled to
# 960x720 like ascal (the 720p mode's 1.8x), through the CRT stage. Everything off must pass the
# picture through unchanged; then the menu's three modes (200 scanlines: the 720p mode has fewer
# than two HDMI lines per VGA line, so only the pairs get scanlines), as pictures
# (crt_post_png.py: NAME_out.png, and NAME_zoom.png at 4x) in CORE/sim/build/crt_post/.
set -e
root=${0:A:h:h:h}
build=$root/CORE/sim/build/crt_post
mkdir -p "$build"
cd "$build"
nvc --std=2008 -a "$root/M2M/vhdl/av_pipeline/crt_post.vhd" "$root/CORE/sim/tb_crt_post.vhd"
run() {   # name, scanlines, mask, filter, pairs
    nvc --std=2008 -e tb_crt_post -gG_SL=$2 -gG_MASK=$3 -gG_SOFT=$4 -gG_TV=$5 -gG_NAME=$1 \
        -r --ieee-warnings=off > /dev/null 2>&1
}
run off 0 0 0 0
python3 -I "$root/CORE/sim/crt_post_png.py" off 960 720 --cmp | head -1
for cfg in "mega65 1 0 1 1" "exact 2 0 1 1" "mask 1 1 1 1"; do
    run ${=cfg}
    python3 -I "$root/CORE/sim/crt_post_png.py" ${${=cfg}[1]} 960 720 > /dev/null
done
print "pictures in $build"

#!/bin/zsh
# Runs the joystick ramp's testbench (CORE/sim/tb_joy_ramp.sv: CORE/vhdl/joy_ramp.vhd on
# z486_MiSTer's joystick.v as patched by tools/z486_sources.py) with Vivado 2022.2's xsim in the
# vivado-on-mac container. Output in CORE/sim/build/.
set -e
root=${0:A:h:h:h}
vom=${VIVADO_ON_MAC:-$HOME/Documents/vivado-on-mac}
image=${M65_IMAGE:-m65build}
mkdir -p "$root/CORE/sim/build"
python3 "$root/tools/z486_sources.py" > /dev/null

docker run --init --rm --platform linux/amd64 --user 1000:1000 -e HOME=/home/user \
    --mount type=bind,source="$vom",target=/home/user \
    --mount type=bind,source="$root",target=/core \
    $image bash -c "
        source /home/user/Xilinx/Vivado/2022.2/settings64.sh &&
        cd /core/CORE/sim/build &&
        xvlog --relax /core/CORE/gen/z486_MiSTer/src/soc/joystick.v &&
        xvhdl -2008 /core/CORE/vhdl/joy_ramp.vhd &&
        xvlog --relax -sv /core/CORE/sim/tb_joy_ramp.sv &&
        xelab --relax -debug off tb_joy_ramp -s tb_joy_ramp_snap &&
        xsim tb_joy_ramp_snap -R"

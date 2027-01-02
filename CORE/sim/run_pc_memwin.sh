#!/bin/zsh
# CORE/sim/tb_pc_memwin.vhd: the PC memory window's QNICE side (CORE/vhdl/pc_memwin.vhd) with
# a model of pcmem_port.sv's rules (nvc). Arguments: nvc generics, e.g. -gG_SEED=5
root=${0:A:h:h:h}
work=${TMPDIR:-/tmp}/tb_pc_memwin
mkdir -p $work && cd $work || exit 1
nvc --std=2008 -a --relaxed "$root/M2M/vhdl/cdc_stable.vhd" "$root/CORE/vhdl/pc_memwin.vhd" \
    "$root/CORE/sim/tb_pc_memwin.vhd" || exit 1
nvc --std=2008 -e tb_pc_memwin "$@" -r 2>&1 | tee $work/log.txt | grep -E "FAIL|PASS|accesses:|rror"
grep -q "tb_pc_memwin PASS" $work/log.txt

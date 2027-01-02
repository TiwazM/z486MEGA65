#!/bin/zsh
# CORE/sim/tb_pcmem_port.sv: the PC memory window's PC side (CORE/sv/pcmem_port.sv) with the
# ISA DMA on the SDRAM's port 1 (iverilog)
root=${0:A:h:h:h}
out=${TMPDIR:-/tmp}/tb_pcmem_port.vvp
iverilog -g2012 -o $out "$root/CORE/sv/pcmem_port.sv" "$root/CORE/sim/tb_pcmem_port.sv" || exit 1
vvp -n $out "$@" | tee ${TMPDIR:-/tmp}/tb_pcmem_port.log | grep -vE "^VCD"
grep -q "tb_pcmem_port PASS" ${TMPDIR:-/tmp}/tb_pcmem_port.log

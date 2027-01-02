#!/usr/bin/env python3
"""Generate CORE/CORE-R6.xpr from Megamiga's CORE-R6.xpr (the framework's file list).

Keeps the project settings, the run strategies, the synth_pre.tcl hook, the constraint set and
every source under M2M/ (the vendored framework), drops Megamiga's own sources and adds the
z486 core: CORE/vhdl, the SystemVerilog wrapper and z486 / z486_MiSTer (tools/z486_sources.py,
with the Vivado 2022.2 copies in CORE/gen), and CORE/CORE-impl.xdc to the constraints, for
implementation only. Megamiga hard rule 2: SFType only VHDL2008, SVerilog or none.

  tools/gen_xpr.py [tools/megamiga-CORE-R6.xpr] [CORE/CORE-R6.xpr]

After pc10-iii's tools/gen_xpr.py (Johan Smolinski); licensed under GPL v3.
"""
import os
import re
import sys

import z486_sources

ROOT = z486_sources.ROOT

# CORE/ files, relative to CORE/ (= $PPRDIR)
CORE_VHDL = ["vhdl/globals.vhd", "vhdl/config.vhd", "vhdl/clk.vhd", "vhdl/ps2_device.vhd",
             "vhdl/pc_keyboard.vhd", "vhdl/pc_mouse.vhd", "vhdl/joy_ramp.vhd", "vhdl/cd_audio.vhd",
             "vhdl/pc_cdrom.vhd",
             "vhdl/pc_mgmt.vhd",
             "vhdl/disk_sd.vhd", "vhdl/xadc_mon.vhd", "vhdl/fdd_sound.vhd",
             "vhdl/fdd_mfm_rx.vhd", "vhdl/fdd_mfm_tx.vhd", "vhdl/fdd_phys.vhd",
             "vhdl/eth_clk.vhd", "vhdl/eth_dna.vhd", "vhdl/eth_mac.vhd", "vhdl/eth_port.vhd",
             "vhdl/mt32_hrarb.vhd", "vhdl/pc_memwin.vhd", "vhdl/mega65.vhd"]
CORE_SV = ["sv/guest_l2.sv", "sv/sb_soft.sv", "sv/mt32cm_board.sv", "sv/mt32_z486.sv",
           "sv/ne2000/ne2000_packet_ram.v", "sv/ne2000/ne2000_core.v", "sv/ne2000/ne2000_isa.v",
           "sv/ne2k_host.sv", "sv/ne2000_z486.sv", "sv/w32/w32_top.sv", "sv/w32/w32_sprite.sv",
           "sv/w32/w32_arb.sv", "sv/w32/w32_acl.sv", "sv/pcmem_port.sv", "sv/z486_mega65.sv"]

# Verilog include directories, relative to CORE/
INCLUDE_DIRS = ["../z486", "../z486/x87", "../z486_MiSTer/src"]
# Z486_ALTERA_ALU: z486's alu_alt.sv (+ and - in the ALU, which Vivado maps to carry chains,
# as Quartus does on MiSTer and the whole-PC Verilator model uses) in place of alu.sv, whose
# per-bit slices ripple the carry through LUTs (~5.5 ns from bit 2 to 31 on main_clk's paths)
# Z486_DEVICE_FROM_64MB: z486_pkg.sv's device (uncached) pages from 64 MB up (the R6 has 64 MB
# of RAM; the W32i's linear window can sit right above it)
DEFINES = [("Z486_XILINX", "1"), ("Z486_ALTERA_ALU", "1"), ("Z486_DEVICE_FROM_64MB", "1")]

# The implementation-only constraints (the over-constraint of main_clk), relative to CORE/
IMPL_XDC = ('      <File Path="$PPRDIR/CORE-impl.xdc">\n        <FileInfo>\n'
            '          <Attr Name="UsedIn" Val="implementation"/>\n'
            '        </FileInfo>\n      </File>\n')


def sftype(path):
    # z486_MiSTer's .v files use SystemVerilog too (Quartus reads them that way): every
    # Verilog source of the core is SVerilog
    if path.endswith(".vhd"):
        return "VHDL2008"
    if path.endswith(".sv") or path.endswith(".v"):
        return "SVerilog"
    return None


def entry(path):
    t = sftype(path)
    return ('      <File Path="$PPRDIR/%s">\n        <FileInfo%s>\n'
            '          <Attr Name="UsedIn" Val="synthesis"/>\n'
            '          <Attr Name="UsedIn" Val="simulation"/>\n'
            '        </FileInfo>\n      </File>\n' % (path, ' SFType="%s"' % t if t else ""))


def main():
    args = sys.argv[1:]
    src = args[0] if len(args) > 0 else os.path.join(ROOT, "tools", "megamiga-CORE-R6.xpr")
    dst = args[1] if len(args) > 1 else os.path.join(ROOT, "CORE", "CORE-R6.xpr")

    z486_sources.write_patched()
    core = CORE_VHDL + CORE_SV
    core += [os.path.relpath(os.path.join(ROOT, z486_sources.project_path(f)),
                             os.path.join(ROOT, "CORE")) for f in z486_sources.sources()]
    for path in core:
        assert os.path.exists(os.path.join(ROOT, "CORE", path)), path

    x = open(src).read()
    m = re.search(r'(<FileSet Name="sources_1".*?<Filter Type="Srcs"/>\n)(.*?)(      <Config>.*?</FileSet>)',
                  x, re.S)
    head, body, tail = m.group(1), m.group(2), m.group(3)
    entries = re.findall(r'      <File Path=".*?</File>\n', body, re.S)
    keep = [e for e in entries if '$PPRDIR/../M2M/' in e]
    keep += [entry(p) for p in core]

    tail = re.sub(r'\s*<Option Name="VerilogDir"[^>]*/>', '', tail)
    tail = re.sub(r'\s*<Define Name[^>]*/>', '', tail)
    opts = "".join('\n        <Option Name="VerilogDir" Val="$PPRDIR/%s"/>' % d for d in INCLUDE_DIRS)
    opts += "".join('\n        <Define Name="%s" Val="%s"/>' % d for d in DEFINES)
    tail = tail.replace("      <Config>", "      <Config>" + opts, 1)

    x = x[:m.start()] + head + "".join(keep) + tail + x[m.end():]

    # CORE-impl.xdc after CORE.xdc, for implementation only
    constrs_end = '      <Config>\n        <Option Name="ConstrsType" Val="XDC"/>'
    assert x.count(constrs_end) == 1
    x = x.replace(constrs_end, IMPL_XDC + constrs_end)
    open(dst, "w").write(x)
    print("%s: %d framework sources, %d core sources" % (os.path.relpath(dst, ROOT),
                                                         len(keep) - len(core), len(core)))


if __name__ == "__main__":
    main()

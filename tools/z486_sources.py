#!/usr/bin/env python3
"""The z486 sources of the MEGA65 core, and their Vivado 2022.2 copies.

z486 and z486_MiSTer set `default_nettype none and declare ports without a net type, which
Vivado 2022.2 (the M2M toolchain) rejects (Synth 8-6735, not downgradable). Every source that
sets `default_nettype none is read from a copy in CORE/gen/ (same relative path) with
`default_nettype wire instead; that only drops the lint check. PATCHES changes a few more
sources the same way (the copies are what Vivado reads).

  tools/z486_sources.py      writes the copies (run before a build; synth_pre.tcl does it too)
"""
import os
import re
import sys

import la32_lutram
import la32_share
import mt32_cm

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
GEN = os.path.join(ROOT, "CORE", "gen")

# z486_MiSTer files outside system.sv's tree that the wrapper (CORE/sv/z486_mega65.sv) uses
EXTRA = ["z486_MiSTer/sys/video_cleaner.sv"]

# memory images the CPU reads with $readmemh by bare file name (synth_pre.tcl copies them into
# the synthesis run's directory)
DATA = ["z486/ucode.hex", "z486/pla_entry_rom.hex", "z486/pla_group_entry.hex",
        "z486/x87/x87_ucode.mem"]

# The Roland MT-32 (CORE/sv/mt32_z486.sv): Rollin' Llama's machine (Eivind Bøhler, submodule
# rollin-llama, GPL-2.0-or-later): its MCS-96 CPU, Roland's board around it, the LA32 wrapper with
# the PCM fetch and the clock crossings; and mt32-hdl's LA32 and Boss reverb chips (submodule
# mt32-hdl, GPL-2.0-or-later, the commit rollin-llama pins). Read in place, or from CORE/gen like
# the z486 sources where a file sets `default_nettype none (its ports all have a net type: the
# copy only keeps `none from reaching the files read after it). The card's mt32_fetch.sv (PCM
# from its PSRAM) is not used: the PCM ROM is block RAM in mt32_z486.sv. Nor are its two boards
# (mt32_board.sv, cm32l_board.sv): CORE/sv/mt32cm_board.sv is both, chosen at run time (the
# MT-32 or the CM-32L), with the CPU's and the LA32 wrapper's second-generation settings as a
# run-time input too (tools/mt32_cm.py, in TRANSFORMS below)
MT32 = ["rollin-llama/hdl/mcs96/mcs96_decode_pkg.sv", "rollin-llama/hdl/mcs96/mcs96_core.sv",
        "rollin-llama/hdl/mcs96/mcs96_sfr.sv", "rollin-llama/hdl/mcs96/mcs96_top.sv",
        "rollin-llama/hdl/mcs96/mcs96_pacer.sv",
        "rollin-llama/hdl/card/rl_afifo.sv", "rollin-llama/hdl/mt32/mt32_xing.sv",
        "mt32-hdl/rtl/breverb_chip.sv", "mt32-hdl/rtl/la32_chip.sv",
        "rollin-llama/hdl/mt32/mt32_la32.sv"]

NETTYPE_NONE = re.compile(r"`default_nettype\s+none")

# Whole-file transforms, applied to the copy in CORE/gen before PATCHES: mt32-hdl's LA32 with its
# wide per-slot state (registers, phases, ramps, stamps, samples: ~14.5K bits) in LUT-RAM instead
# of flip-flops, cycle for cycle the same chip (tools/la32_lutram.py; 2026-12-14, out of context:
# the LA32 14,808 -> 7,925 LUTs and 13,718 -> 2,321 flip-flops, mt32-hdl's tools/test.sh 376/376
# at both latencies with its adversarial and timing benches); before it, its ALOG/LSIN table
# lookups shared where that is exact by construction (tools/la32_share.py: LSIN's mirror pairs as
# one lookup, flin's and the pitch's antilog computed once; LSIN 7 -> 4 read ports, falog12 8 -> 5
# copies; the whole MT-32 15,107 -> 14,804 LUTs out of context; mt32-hdl's tools/test.sh with both
# PCM ROMs 402/402, Rollin' Llama's mt32top and cm32ltop at their recorded hashes)
TRANSFORMS = {"mt32-hdl/rtl/la32_chip.sv":
              lambda text: la32_lutram.transform(la32_share.transform(text)),
              # the MT-32 or the CM-32L at run time (cm_mode): the CPU's settings, the LA32
              # wrapper's board generation and reverb tables (tools/mt32_cm.py; Rollin' Llama's
              # mt32top and cm32ltop at their recorded hashes with mt32cm_board.sv, 2026-12-14)
              "rollin-llama/hdl/mcs96/mcs96_top.sv": mt32_cm.transform_top,
              "rollin-llama/hdl/mcs96/mcs96_core.sv": mt32_cm.transform_core,
              "rollin-llama/hdl/mcs96/mcs96_sfr.sv": mt32_cm.transform_sfr,
              "rollin-llama/hdl/mt32/mt32_la32.sv": mt32_cm.transform_la32}

# Source changes for the MEGA65, (old, new) pairs that must each occur once.
# sdram.v: at or below FREQ66 it takes one cycle for tRP and tRCD, which is 15.6 ns at the
# PC's 64 MHz, under the R6's IS42S16320F-6 (18 ns). Without the shortcut every value comes from
# its nanoseconds: tRP and tRCD 2 cycles, tWR 1, tRC 4.
# pic.v: the Bochs BIOS sets up the keyboard (POST 77) before the PICs (ICW1). A key released
# in between (Ctrl+Alt+Del, Enter at a "reboot" prompt) raises IRQ1 before ICW1 clears IRR, and
# an 8259 then waits for a new rising edge, which never comes while nobody reads port 60h: the
# keyboard stays dead until a full reset (and IRQ12 the same for the mouse). After ICW1 the edge
# detector takes an input that is high as a new edge, so a pending request is served once.
PATCHES = {
    "z486_MiSTer/src/memory/sdram.v": [
        ("localparam integer FREQ66 = 75_000_000;   // pushing the edge",
         "localparam integer FREQ66 = 0;            // MEGA65: timing from FAST_GRADE's ns"),
    ],
    # cpu_throttle.sv: speed 3 (the OSD's "56") is 33: 56 of the R6's 64 MHz is no slow-down;
    # CAPS LOCK down selects it (mega65.vhd, z486_mega65.sv)
    "z486/cpu_throttle.sv": [
        ("        3'd3: target_mhz = 7'd56;",
         "        3'd3: target_mhz = 7'd33;     // MEGA65: CAPS LOCK's speed (was 56)"),
    ],
    # joystick.v: its analog input is the core's joystick ramp (mega65.vhd, joy_ramp.vhd), not a
    # stick with a noisy centre: the axes come from it whenever it is off centre, and from the
    # directions (none, in Ramp mode: centre) when it is at 0. MiSTer's switch took the analog
    # input only after a deflection past 60 of 128 and kept the d-pad's centre until then.
    "z486_MiSTer/src/soc/joystick.v": [
        ("      if(ana_1_activity)  use_dpad1 <= 1'b0;\n      else if(dig_1[3:0]) use_dpad1 <= 1'b1;\n",
         "      use_dpad1 <= ~|ana_1;               // MEGA65: the ramp, whenever off centre\n"),
    ],
    # system.sv: the last I/O read (port, the byte it returned) and the last write, for the debug
    # snapshot (mega65.vhd, qmon.py status): a polling loop shows the port it waits on. The byte
    # is taken the clock after io_read, when the peripheral has registered it (iobus_adapter.sv).
    # Also the Sound Blaster's DMA requests (one that stays up is waiting on the DMA controller),
    # its IRQ, and a strobe the clock each of the two registers holds a new access (the I/O
    # trace in mega65.vhd logs some of them), and each sample the DSP takes by DMA: how far it
    # jumps from the one before, and where in the block it is (the trace's jump log). And the
    # PICs' registers, the IRQ lines, the 8042's state and the INTAs the PIC acknowledged with
    # another vector than the CPU's (pic.v, pic_inta_bridge.sv, ps2.v below); inta_hold is the
    # switch for the bridge's vector_hold
    "z486_MiSTer/src/system.sv": [
        ("    output     [31:0] cpu_cs_base,",
         "    output     [31:0] cpu_cs_base,\n"
         "    output reg [23:0] dbg_io_rd,        // MEGA65: the last I/O read: port, byte\n"
         "    output reg [23:0] dbg_io_wr,        // MEGA65: the last I/O write: port, byte\n"
         "    output      [1:0] dbg_sb_req,       // MEGA65: the Sound Blaster's DMA requests, 16/8-bit\n"
         "    output            dbg_sb_irq,       // MEGA65: the Sound Blaster's IRQ (5)\n"
         "    output reg        dbg_io_rd_stb,    // MEGA65: dbg_io_rd holds a new read\n"
         "    output reg        dbg_io_wr_stb,    // MEGA65: dbg_io_wr holds a new write\n"
         "    output            dbg_sb_cmd_wait,  // MEGA65: the Sound Blaster holds a DMA command back\n"
         "    input             sb_take_starved,  // MEGA65: sound_dsp.v's dma_take_starved\n"
         "    input             sb_mixer_reset,   // MEGA65: the mixer to its reset levels (the menu)\n"
         "    output            dbg_sb_smp_stb,   // MEGA65: the Sound Blaster took a DMA output sample\n"
         "    output     [15:0] dbg_sb_smp_dif,   // MEGA65: its distance from the one before (left)\n"
         "    output     [15:0] dbg_sb_smp_pos,   // MEGA65: its index in the DSP's block\n"
         "    output            dbg_sb_out_stb,   // MEGA65: the DSP's output (left) changed\n"
         "    output     [15:0] dbg_sb_out_dif,   // MEGA65: by how much\n"
         "    output      [1:0] dbg_sb_out_why,   // MEGA65: 0 a DMA sample, 1 held at 0, 2 direct/ADPCM\n"
         "    output            sample_sb_new,    // MEGA65: toggles with each DSP output sample (clk_audio)\n"
         "    output            sample_sb_mute,   // MEGA65: the DSP holds its output at 0 (clk_audio)\n"
         "    input             inta_hold,        // MEGA65: the PIC holds its vector from the first INTA\n"
         "    output     [47:0] dbg_pic,          // MEGA65: IRR, ISR, IMR of the master, then the slave\n"
         "    output     [15:0] dbg_irq,          // MEGA65: the IRQ lines into the PICs\n"
         "    output     [15:0] dbg_ps2,          // MEGA65: the 8042's IRQs, output buffer, enables, states\n"
         "    output     [15:0] dbg_ps2_fifo,     // MEGA65: the bytes in its mouse and keyboard FIFOs\n"
         "    output     [15:0] dbg_inta_bad,     // MEGA65: INTAs the PIC acknowledged with another vector\n"
         "    output     [15:0] dbg_inta_last,    // MEGA65: the last one: the CPU's vector, the PIC's\n"
         "    output      [1:0] fdd_motor,        // MEGA65: floppy.v's motor bits (drive sounds)\n"
         "    output            fdd_sel,          // MEGA65: the selected floppy drive\n"
         "    output     [15:0] fdd_cyl,          // MEGA65: B:'s and A:'s head cylinders\n"
         "    input       [1:0] fdd_chg_en,       // MEGA65: B:'s, A:'s DIR bit 7 from fdd_chg (the internal drive)\n"
         "    input       [1:0] fdd_chg,          // MEGA65: its disk change line\n"
         "    input             fdd_real_speed,   // MEGA65: the images at a real drive's speed"),
        ("pic_inta_bridge inta_bridge (",
         "wire pic_vector_hold;  // MEGA65 (z486_sources.py)\n"
         "pic_inta_bridge inta_bridge ("),
        ("    .cpu_inta_ready     (inta_ready)\n);",
         "    .cpu_inta_ready     (inta_ready),\n"
         "    .vector_hold_en     (inta_hold),         // MEGA65 (z486_sources.py)\n"
         "    .vector_hold        (pic_vector_hold),\n"
         "    .dbg_mismatches     (dbg_inta_bad),\n"
         "    .dbg_mismatch_last  (dbg_inta_last)\n);"),
        ("\t.irq_mouse         (irq_12)\n);",
         "\t.irq_mouse         (irq_12),\n\n"
         "\t.dbg_state         (dbg_ps2),           // MEGA65 (z486_sources.py)\n"
         "\t.dbg_fifo          (dbg_ps2_fifo)\n);"),
        ("\t.interrupt_input   (interrupt)\n);",
         "\t.interrupt_input   (interrupt),\n\n"
         "\t.vector_hold       (pic_vector_hold),   // MEGA65 (z486_sources.py)\n"
         "\t.dbg_regs          (dbg_pic)\n);\n"
         "assign dbg_irq = interrupt;"),
        ("\t.request           (fdd_request),\n\t.irq               (irq_6)\n);",
         "\t.request           (fdd_request),\n\t.irq               (irq_6),\n\n"
         "\t.drv_motor         (fdd_motor),         // MEGA65 (z486_sources.py): drive sounds\n"
         "\t.drv_sel           (fdd_sel),\n"
         "\t.drv_cyl           (fdd_cyl),\n"
         "\t.ext_chg_en        (fdd_chg_en),\n"
         "\t.ext_chg           (fdd_chg),\n"
         "\t.real_speed        (fdd_real_speed)\n);"),
        ("\t.sbp               (sbp),",
         "\t.sbp               (sbp),\n\n"
         "\t.dma_take_starved  (sb_take_starved),  // MEGA65 (z486_sources.py)\n"
         "\t.mixer_reset       (sb_mixer_reset),\n"
         "\t.dbg_cmd_wait      (dbg_sb_cmd_wait),\n"
         "\t.dbg_smp_stb       (dbg_sb_smp_stb),\n"
         "\t.dbg_smp_dif       (dbg_sb_smp_dif),\n"
         "\t.dbg_smp_pos       (dbg_sb_smp_pos),\n"
         "\t.dbg_out_stb       (dbg_sb_out_stb),\n"
         "\t.dbg_out_dif       (dbg_sb_out_dif),\n"
         "\t.dbg_out_why       (dbg_sb_out_why),\n"
         "\t.sample_sb_new     (sample_sb_new),\n"
         "\t.sample_sb_mute    (sample_sb_mute),"),
        ("// IO Bus Adapter (z486 IO cycles to byte-sequential peripheral bus)",
         "// MEGA65: the last I/O read and write (z486_sources.py)\n"
         "reg dbg_io_rd_d;\n"
         "always @(posedge clk_sys) begin\n"
         "    dbg_io_rd_d <= iobus_read;\n"
         "    if (iobus_read)  dbg_io_rd[23:8] <= iobus_address;\n"
         "    if (dbg_io_rd_d) dbg_io_rd[7:0]  <= iobus_readdata8;\n"
         "    if (iobus_write) dbg_io_wr       <= {iobus_address, iobus_writedata_byte};\n"
         "    dbg_io_rd_stb <= dbg_io_rd_d;\n"
         "    dbg_io_wr_stb <= iobus_write;\n"
         "end\n"
         "assign dbg_sb_req = {dma_sb_req_16, dma_sb_req_8};\n"
         "assign dbg_sb_irq = irq_5;\n\n"
         "// IO Bus Adapter (z486 IO cycles to byte-sequential peripheral bus)"),
        # vga.v's HiColor DAC (below): its 565 flag out to the wrapper's framebuffer format
        ("\toutput wire        video_off,",
         "\toutput wire        video_off,\n"
         "\toutput wire        video_565,         // MEGA65: the HiColor DAC is in 16-bit 565 (z486_sources.py)\n"
         "\toutput wire        video_dac24,       // MEGA65: the HiColor DAC is in 24-bit mode (z486_sources.py)"),
        ("\t.vga_off           (video_off),",
         "\t.vga_off           (video_off),\n"
         "\t.vga_565           (video_565),       // MEGA65 (z486_sources.py)\n"
         "\t.vga_dac24         (video_dac24),     // MEGA65 (z486_sources.py)"),
        # vga.v's line doubling (below) out to the wrapper: crt_post.vhd's TV scanlines pair the
        # PC's lines only when the VGA repeats each row
        ("\toutput wire        video_dac24,       // MEGA65: the HiColor DAC is in 24-bit mode (z486_sources.py)",
         "\toutput wire        video_dac24,       // MEGA65: the HiColor DAC is in 24-bit mode (z486_sources.py)\n"
         "\toutput wire        video_dblscan,     // MEGA65: the VGA repeats each row (z486_sources.py)"),
        ("\t.vga_dac24         (video_dac24),     // MEGA65 (z486_sources.py)",
         "\t.vga_dac24         (video_dac24),     // MEGA65 (z486_sources.py)\n"
         "\t.vga_dblscan       (video_dblscan),   // MEGA65 (z486_sources.py)"),
        # The menu's Sound Blaster switch (sb_enable): off, nothing answers at 220-22F, so its
        # DSP never starts; AdLib's OPL3 at 388 stays (fm_cs). (The Gravis Ultrasound that sat
        # here until the MT32 branch is gone: the Roland MT-32 behind the MPU-401 replaces it.)
        ("    input             fdd_real_speed,   // MEGA65: the images at a real drive's speed",
         "    input             fdd_real_speed,   // MEGA65: the images at a real drive's speed\n"
         "    input             sb_enable,        // MEGA65: the Sound Blaster 16 is there at 220h"),
        ("\t\tsb_cs         <= ({iobus_address_next[15:4], 4'd0} == 16'h0220);",
         "\t\tsb_cs         <= sb_enable && ({iobus_address_next[15:4], 4'd0} == 16'h0220);  // MEGA65"),
        # The NE2000 (CORE/sv/ne2000_z486.sv: georgemog's ao486 port of apolkosnik's Minimig
        # model, its network side in hardware) at 300-31F, IRQ 10: its ports in the read mux,
        # its accesses hold the adapter, the adapter's byte enables tell it a word from a byte
        # at its data port, and the MAC's streams (eth_port.vhd, clk50) pass through; the menu
        # switches it (ne2k_enable)
        ("    input             sb_enable,        // MEGA65: the Sound Blaster 16 is there at 220h",
         "    input             sb_enable,        // MEGA65: the Sound Blaster 16 is there at 220h\n"
         "    input             ne2k_enable,      // MEGA65: the NE2000 is there (ne2000_z486.sv)\n"
         "    input      [47:0] ne2k_mac,         // MEGA65: its station address (eth_port.vhd)\n"
         "    input             eth_clk50,        // MEGA65: eth_port.vhd's MAC streams (clk50)\n"
         "    input             eth_rst50,\n"
         "    input             eth_rx_start,\n"
         "    input             eth_rx_valid,\n"
         "    input       [7:0] eth_rx_byte,\n"
         "    input             eth_rx_end,\n"
         "    input             eth_rx_ok,\n"
         "    output            eth_tx_start,\n"
         "    output     [10:0] eth_tx_len,\n"
         "    input      [10:0] eth_tx_addr,\n"
         "    output      [7:0] eth_tx_data,\n"
         "    input             eth_tx_busy,"),
        ("wire [7:0] iobus_readdata8 =",
         "// MEGA65: the NE2000 (ne2000_z486.sv; z486_sources.py)\n"
         "reg         ne2k_cs;\n"
         "wire  [7:0] ne2k_readdata;\n"
         "wire        ne2k_hold;\n"
         "wire        ne2k_irq;\n"
         "wire  [3:0] iobus_cpu_be;\n\n"
         "ne2000_z486 #(.CLK_HZ(SYS_FREQ)) ne2k (\n"
         "    .clk               (clk_sys),\n"
         "    .reset             (rst[15]),\n"
         "    .enable            (ne2k_enable),\n"
         "    .io_cs             (ne2k_cs),\n"
         "    .io_address        (iobus_address),\n"
         "    .io_read           (iobus_read),\n"
         "    .io_write          (iobus_write),\n"
         "    .io_writedata      (iobus_writedata_byte),\n"
         "    .io_cpu_be         (iobus_cpu_be),\n"
         "    .io_readdata       (ne2k_readdata),\n"
         "    .io_hold           (ne2k_hold),\n"
         "    .irq               (ne2k_irq),\n"
         "    .mac               (ne2k_mac),\n"
         "    .clk50             (eth_clk50),\n"
         "    .rst50             (eth_rst50),\n"
         "    .rx_start          (eth_rx_start),\n"
         "    .rx_valid          (eth_rx_valid),\n"
         "    .rx_byte           (eth_rx_byte),\n"
         "    .rx_end            (eth_rx_end),\n"
         "    .rx_ok             (eth_rx_ok),\n"
         "    .tx_start          (eth_tx_start),\n"
         "    .tx_len            (eth_tx_len),\n"
         "    .tx_addr           (eth_tx_addr),\n"
         "    .tx_data           (eth_tx_data),\n"
         "    .tx_busy           (eth_tx_busy)\n"
         ");\n\n"
         "wire [7:0] iobus_readdata8 ="),
        ("\t( sb_cs|fm_cs                            ) ? sound_readdata    :",
         "\t( ne2k_cs                                ) ? ne2k_readdata     :  // MEGA65\n"
         "\t( sb_cs|fm_cs                            ) ? sound_readdata    :"),
        ("\t\tsb_cs         <= sb_enable && ({iobus_address_next[15:4], 4'd0} == 16'h0220);  // MEGA65",
         "\t\tsb_cs         <= sb_enable && ({iobus_address_next[15:4], 4'd0} == 16'h0220);  // MEGA65\n"
         "\t\tne2k_cs       <= ne2k_enable && ({iobus_address_next[15:5], 5'd0} == 16'h0300);  // MEGA65"),
        ("    .direct_handled    (1'b0)\n);",
         "    .direct_handled    (1'b0),\n"
         "    .io_hold           (ne2k_hold),        // MEGA65 (z486_sources.py): the NE2000's accesses\n"
         "    .io_cpu_be         (iobus_cpu_be)      // MEGA65: the NE2000's word or byte\n"
         ");"),
        ("\tinterrupt[15] = irq_15;\nend",
         "\tinterrupt[15] = irq_15;\n"
         "\tinterrupt[10] = interrupt[10] | ne2k_irq;  // MEGA65 (z486_sources.py): the NE2000\n"
         "end"),
    ],
    # iobus_adapter.sv: a byte cycle waits in S_WAITn while io_hold is high (the NE2000's
    # accesses, ne2000_z486.sv); nothing else holds it
    "z486_MiSTer/src/iobus_adapter.sv": [
        ("    input              ide_hold,          // fast-read data port: word not yet from the HPS",
         "    input              ide_hold,          // fast-read data port: word not yet from the HPS\n"
         "    input              io_hold,           // MEGA65 (z486_sources.py): a byte cycle waits"),
        ("            S_WAIT0: state <= is_read ? S_CAP0 : S_ISSUE1;",
         "            S_WAIT0: if (!io_hold) state <= is_read ? S_CAP0 : S_ISSUE1;"),
        ("            S_WAIT1: state <= is_read ? S_CAP1 : S_ISSUE2;",
         "            S_WAIT1: if (!io_hold) state <= is_read ? S_CAP1 : S_ISSUE2;"),
        ("            S_WAIT2: state <= is_read ? S_CAP2 : S_ISSUE3;",
         "            S_WAIT2: if (!io_hold) state <= is_read ? S_CAP2 : S_ISSUE3;"),
        ("            S_WAIT3: state <= is_read ? S_CAP3 : S_DONE;",
         "            S_WAIT3: if (!io_hold) state <= is_read ? S_CAP3 : S_DONE;"),
        # ... and the CPU access's byte enables go out with its byte cycles: the NE2000's data
        # port (ne2000_z486.sv) makes a word of a 16-bit IN/OUT's two bytes
        ("    input              io_hold,           // MEGA65 (z486_sources.py): a byte cycle waits",
         "    input              io_hold,           // MEGA65 (z486_sources.py): a byte cycle waits\n"
         "    output      [3:0]  io_cpu_be,         // MEGA65 (z486_sources.py): the access's byte enables"),
        ("always @(posedge clk) if (io_address_load) io_address <= io_address_next;",
         "always @(posedge clk) if (io_address_load) io_address <= io_address_next;\n\n"
         "assign io_cpu_be = active_be;   // MEGA65 (z486_sources.py): set with the access (S_IDLE)"),
    ],
    # floppy.v: the drives' state for the drive sounds (mega65.vhd's fdd_sound.vhd: the MEGA65's
    # internal drive follows them): the DOR's motor bits, the selected drive and each drive's
    # head cylinder (its present cylinder number: SEEK, RECALIBRATE, a read's or write's implied seek).
    # For the internal drive as a PC drive (fdd_phys.vhd through pc_mgmt.vhd): register 1 reads
    # the sector waiting by cylinder (15..8), head (7) and sector (6..0); register 6 written while
    # a sector waits ends the command with that error (ST2 in bits 15..8, ST1 in 7..0: an 82077's
    # status for a sector that could not be read or written), as a real controller ends it; and
    # DIR bit 7 is the drive's own disk change line (ext_chg) instead of the image's; for that drive
    # (ext_chg_en) a written sector waits for register 7 (on the disk) before the command goes on.
    # FORMAT on that drive: any sector count (the drive is mounted with 36 so that any disk reads),
    # each sector's ID handed over (registers 8-12: the FORMAT's state, its ID, the track's numbers,
    # the head's cylinder) and answered by register 7 (or 6), no filler bytes popped: fdd_phys
    # writes the whole track with the last ID
    "z486_MiSTer/src/soc/floppy.v": [
        ("\toutput      [1:0] request\n);",
         "\toutput      [1:0] request,\n\n"
         "\toutput      [1:0] drv_motor,  // MEGA65 (z486_sources.py): the DOR's motor bits, B: A:\n"
         "\toutput            drv_sel,    // MEGA65: the selected drive\n"
         "\toutput     [15:0] drv_cyl,    // MEGA65: B:'s and A:'s head cylinders\n"
         "\tinput       [1:0] ext_chg_en, // MEGA65: B:'s, A:'s DIR bit 7 from ext_chg (the internal drive)\n"
         "\tinput       [1:0] ext_chg,    // MEGA65: its disk change line\n"
         "\tinput             real_speed  // MEGA65: the images at a real drive's speed (rs_go)\n"
         ");"),
        ("assign mgmt_readdata = (!mgmt_address) ? {selected_drive[0], sd_sector[14:0]} : (&mgmt_address) ? fifo_readdata : 16'd1;",
         "wire [15:0] fmt_rd;  // MEGA65: registers 8-12, a FORMAT on the internal drive (see the end)\n"
         "assign mgmt_readdata = (!mgmt_address) ? {selected_drive[0], sd_sector[14:0]} :\n"
         "                       (mgmt_address == 4'd1) ? {cylinder[selected_drive[0]], head[selected_drive[0]], sector[selected_drive[0]][6:0]} :  // MEGA65\n"
         "                       (mgmt_address >= 4'd8 && mgmt_address <= 4'd12) ? fmt_rd :  // MEGA65\n"
         "                       (&mgmt_address) ? fifo_readdata : 16'd1;"),
        ("wire fifo_write = mgmt_write && &mgmt_address;",
         "wire fifo_write = mgmt_write && &mgmt_address;\n\n"
         "// MEGA65 (z486_sources.py): register 6 written while a sector waits: the command ends with\n"
         "// that error, ST2 in bits 15..8, ST1 in 7..0 (the internal drive could not read or write it)\n"
         "wire media_error;\n"
         "// MEGA65: register 7 written: the internal drive (ext_chg_en) has written the sector; until\n"
         "// then its write waits with the FIFO empty (the PC's command goes on only once it is on the\n"
         "// disk, and an error still ends this command)\n"
         "wire write_ack = mgmt_write && mgmt_address == 4'd7;\n"
         "// MEGA65: real_speed: a sector of an image waits in S_PREPARE for rs_go (see the end)\n"
         "wire rs_go;"),
        ("\telse if(state == S_PREPARE)                                                   state <= S_SD_CONTROL;",
         "\telse if(state == S_PREPARE && rs_go)                                         state <= S_SD_CONTROL;  // MEGA65"),
        ("\telse if(state == S_SD_WRITE_WAIT_FOR_EMPTY_FIFO && fifo_empty)                state <= S_UPDATE_SECTOR;",
         "\telse if(state == S_SD_WRITE_WAIT_FOR_EMPTY_FIFO && fifo_empty &&  // MEGA65: write_ack\n"
         "\t        (~ext_chg_en[selected_drive[0]] || write_ack))                       state <= S_UPDATE_SECTOR;"),
        ("    (io_address == 3'd7) ? { change[selected_drive[0]], 7'h7F } :",
         "    (io_address == 3'd7) ? { ext_chg_en[selected_drive[0]] ? ext_chg[selected_drive[0]] : change[selected_drive[0]], 7'h7F } :  // MEGA65"),
        ("\tcmd_read_id_finished;\n",
         "\tcmd_read_id_finished ||\n\tmedia_error;  // MEGA65\n"),
        ("\tcmd_read_id_finished\n);",
         "\tcmd_read_id_finished ||\n\tmedia_error  // MEGA65\n);"),
        ("\telse if(cmd_invalid_start)                                                   reply_left <= 4'd1;",
         "\telse if(media_error)                                                         reply_left <= 4'd7;  // MEGA65\n"
         "\telse if(cmd_invalid_start)                                                   reply_left <= 4'd1;"),
        ("\telse if(cmd_invalid_start)                                                reply <= { reply[79:8], 8'h80 };",
         "\telse if(media_error)                                                      reply <= { 24'd0, 8'd2, sector[selected_drive[0]], 7'b0,head[selected_drive[0]], cylinder[selected_drive[0]], mgmt_writedata[15:8], mgmt_writedata[7:0], (8'h40 | { 5'd0, head[selected_drive[0]], selected_drive }) };  // MEGA65\n"
         "\telse if(cmd_invalid_start)                                                reply <= { reply[79:8], 8'h80 };"),
        ("reg [3:0] state;\n",
         "reg [3:0] state;\n"
         "assign media_error = mgmt_write && mgmt_address == 4'd6 &&  // MEGA65 (z486_sources.py)\n"
         "\t(state == S_SD_READ_WAIT_FOR_DATA || state == S_SD_WRITE_WAIT_FOR_EMPTY_FIFO || state == S_SD_FORMAT_WAIT_FOR_FILL);\n"),
        ("\tif(~rst_n)                                                                    state <= S_IDLE;",
         "\tif(~rst_n)                                                                    state <= S_IDLE;\n"
         "\telse if(media_error)                                                         state <= S_IDLE;  // MEGA65"),
        ("\tcommand[15:8] != media_sectors_per_track[selected_drive[0]]; //invalid secotr count",
         "\t(command[15:8] != media_sectors_per_track[selected_drive[0]] && ~ext_chg_en[selected_drive[0]]); //invalid secotr count (MEGA65: the internal drive, any)"),
        ("reg [7:0] format_filler_byte;\n",
         "reg [7:0] format_gap, format_sc;  // MEGA65: the FORMAT's gap 3 and sectors (register 9)\n"
         "always @(posedge clk) begin\n"
         "\tif(~rst_n)                      begin format_gap <= 8'd0; format_sc <= 8'd0; end\n"
         "\telse if(cmd_format_ok_at_start) begin format_gap <= command[7:0]; format_sc <= command[15:8]; end\n"
         "end\n\n"
         "reg [7:0] format_filler_byte;\n"),
        ("\telse if(state == S_SD_FORMAT_WAIT_FOR_FILL && &format_counter && fifo_read) format_sector_count <= format_sector_count - 8'd1;",
         "\telse if(state == S_SD_FORMAT_WAIT_FOR_FILL && (ext_chg_en[selected_drive[0]] ? write_ack : (&format_counter && fifo_read))) format_sector_count <= format_sector_count - 8'd1;  // MEGA65"),
        ("\telse if(state == S_SD_FORMAT_WAIT_FOR_FILL && &format_counter && fifo_read)   state <= S_WAIT;",
         "\telse if(state == S_SD_FORMAT_WAIT_FOR_FILL &&  // MEGA65: the internal drive's track, register 7\n"
         "\t        (ext_chg_en[selected_drive[0]] ? write_ack : (&format_counter && fifo_read))) state <= S_WAIT;"),
        ("\nendmodule",
         "\n// MEGA65: the drives' state for the drive sounds (z486_sources.py)\n"
         "assign drv_motor = {motor_enable[1], motor_enable[0]};\n"
         "assign drv_sel   = selected_drive_r;\n\n"
         "// MEGA65: each drive's head, its present cylinder number: RECALIBRATE, SEEK and a read's or\n"
         "// write's implied seek move it. Not cylinder[], which also takes the C+1 an 82077 reports\n"
         "// after a (multi-track) read or write ends at the end of the track on head 1, and a\n"
         "// FORMAT's ID fields: a real controller's head stays where it is. But the internal drive's\n"
         "// FORMAT seeks to its IDs' cylinder: the Bochs BIOS never sends SEEK (its FORMAT relies on an\n"
         "// emulated controller taking the cylinder from the IDs, as Bochs's does).\n"
         "(* ramstyle = \"logic\" *) reg [7:0] head_pcn[2];\n"
         "always @(posedge clk) begin\n"
         "\tif(~rst_n | sw_reset)                                                                                                begin head_pcn[0] <= 8'd0; head_pcn[1] <= 8'd0; end\n"
         "\telse if(cmd_read_write_start && (cmd_read_write_incorrect_sector_at_start || cmd_write_and_writeprotected_at_start)) head_pcn[selected_drive[0]] <= command[47:40];\n"
         "\telse if(cmd_read_write_ok_at_start)                                                                                  head_pcn[selected_drive[0]] <= command[47:40];\n"
         "\telse if(cmd_recalibrate_start)                                                                                       head_pcn[selected_drive[0]] <= 8'd0;\n"
         "\telse if(cmd_seek_start)                                                                                              head_pcn[selected_drive[0]] <= io_writedata;\n"
         "\telse if(state == S_WAIT_FOR_FORMAT_INPUT && format_data_count == 3'd4 && ext_chg_en[selected_drive[0]])             head_pcn[selected_drive[0]] <= format_data[31:24];\n"
         "end\n"
         "assign drv_cyl   = {head_pcn[1], head_pcn[0]};\n\n"
         "// MEGA65: a FORMAT's sector for the internal drive (pc_mgmt.vhd, fdd_phys.vhd): register 8\n"
         "// FORMAT running (15), the data rate (13..12), the head's cylinder (7..0); 9 the sectors per\n"
         "// track and gap 3; 10 and 11 the sector's ID field (C H, R N); 12 the IDs left with this one\n"
         "// and the filler byte\n"
         "assign fmt_rd = (mgmt_address == 4'd8)  ? {cmd_format_in_progress, 1'b0, data_rate, 4'd0, head_pcn[selected_drive[0]]} :\n"
         "                (mgmt_address == 4'd9)  ? {format_sc, format_gap} :\n"
         "                (mgmt_address == 4'd10) ? format_data[31:16] :\n"
         "                (mgmt_address == 4'd11) ? format_data[15:0] :\n"
         "                                          {format_sector_count, format_filler_byte};\n\n"
         "// MEGA65: real_speed, the images at a real drive's speed (not the internal drive's, ext_chg_en:\n"
         "// a real one). The disk turns at 300 rpm (360 rpm with 15 sectors per track: a 1.2 MB 5.25\"\n"
         "// disk); sector R is in slot R-1 of a turn. A read's, write's or FORMAT's sector goes on\n"
         "// from S_PREPARE once it has passed under the head (a FORMAT's: any slot, a track in one\n"
         "// turn), after the steps of a read's or write's implied seek ((16 - SRT) units each, the\n"
         "// units of floppy.v's SEEK: 1 ms at 500 kbit/s, as an 82077 steps) and 15 units to settle.\n"
         "wire        rs_on   = real_speed && ~ext_chg_en[selected_drive[0]];\n"
         "wire  [7:0] rs_spt  = (media_sectors_per_track[selected_drive[0]] == 8'd0)? 8'd1 : media_sectors_per_track[selected_drive[0]];\n"
         "wire [27:0] rs_inc  = (rs_spt == 8'd15)? {18'd0, rs_spt, 2'b00} + {19'd0, rs_spt, 1'b0} : {18'd0, rs_spt, 2'b00} + {20'd0, rs_spt};\n"
         "reg  [27:0] rs_acc;   // rs_inc a clock, a slot per clk_rate: spt slots in 1/5 (1/6) s\n"
         "wire [28:0] rs_sum  = {1'b0, rs_acc} + {1'b0, rs_inc};\n"
         "reg   [7:0] rs_pos;   // the slot under the head\n"
         "reg   [7:0] rs_last;  // the slot that has just passed (rs_tick)\n"
         "reg         rs_tick;\n"
         "always @(posedge clk) begin\n"
         "\trs_tick <= 1'b0;\n"
         "\tif(~rst_n | ~rs_on)                begin rs_acc <= 28'd0; rs_pos <= 8'd0; rs_last <= 8'd0; end  // (no turn without it)\n"
         "\telse if(rs_sum >= {1'b0, clk_rate}) begin\n"
         "\t\trs_acc  <= rs_sum[27:0] - clk_rate;\n"
         "\t\trs_tick <= 1'b1;\n"
         "\t\trs_last <= rs_pos;\n"
         "\t\trs_pos  <= (rs_pos + 8'd1 >= rs_spt)? 8'd0 : rs_pos + 8'd1;\n"
         "\tend\n"
         "\telse                                    rs_acc <= rs_sum[27:0];\n"
         "end\n"
         "wire  [7:0] rs_sec  = sector[selected_drive[0]];\n"
         "wire  [7:0] rs_want = (rs_sec == 8'd0 || rs_sec > rs_spt)? 8'd0 : rs_sec - 8'd1;\n"
         "reg  [27:0] rs_macc;  // the step units (delay_adder a clock, a unit per clk_rate)\n"
         "wire [28:0] rs_msum = {1'b0, rs_macc} + {1'b0, delay_adder};\n"
         "reg         rs_unit;\n"
         "always @(posedge clk) begin\n"
         "\trs_unit <= 1'b0;\n"
         "\tif(~rst_n)                          rs_macc <= 28'd0;\n"
         "\telse if(rs_msum >= {1'b0, clk_rate}) begin rs_macc <= rs_msum[27:0] - clk_rate; rs_unit <= 1'b1; end\n"
         "\telse                                 rs_macc <= rs_msum[27:0];\n"
         "end\n"
         "wire  [7:0] rs_dist = (command[47:40] > head_pcn[selected_drive[0]])? command[47:40] - head_pcn[selected_drive[0]] : head_pcn[selected_drive[0]] - command[47:40];\n"
         "reg  [12:0] rs_seek;  // units left of the implied seek\n"
         "always @(posedge clk) begin\n"
         "\tif(~rst_n)                                                    rs_seek <= 13'd0;\n"
         "\telse if(cmd_read_write_ok_at_start && rs_on && rs_dist != 8'd0) rs_seek <= rs_dist * (13'd16 - specify_srt) + 13'd15;\n"
         "\telse if(rs_unit && rs_seek != 13'd0)                           rs_seek <= rs_seek - 13'd1;\n"
         "end\n"
         "assign rs_go = ~rs_on || (rs_seek == 13'd0 && rs_tick && (cmd_format_in_progress || rs_last == rs_want));\n\n"
         "endmodule"),
    ],
    # sound_dsp.v: the write status port (2xCh) reads busy for 3 us after a DMA request starts,
    # not for as long as it is up. The DSP holds a request until the DMA controller answers it,
    # which a masked channel (a driver reprogramming or stopping it) or one past its terminal
    # count never does: the port read busy for good, and a driver waiting for it to send its
    # next command (Phantasmagoria's DACBLAST.DRV, port 22Ch) hung. A real SB16's status port
    # does not follow its DMA requests.
    # A new DMA command (B6h, C6h, 1Ch...) waits in dma_command for the transfer in progress to
    # reach the end of its block. Phantasmagoria's driver stops a sound by masking its DMA
    # channel, without a pause or exit command, so that block never ends: the DSP's request
    # stays up, and the next sound's command waited behind it. With dma_take_starved a command
    # starts at once when the block in progress has starved, its request unanswered for two
    # sample periods, since it began; while the DMA controller keeps up, the old rule holds.
    # Not only while it starves: the title music unmasks the channel at its new buffer 3 us
    # before its B6h, the old block took the rest of its samples from there, and every IRQ
    # then came that far into a buffer half, while the driver refilled the half it counts as
    # played (crackle: jumps at the same two places in every block, I/O trace 2026-11-02).
    # A switch (mega65.vhd, qmon.py sbfix) so the same core can play it both ways;
    # dbg_cmd_wait is for the I/O trace, and so are the dbg_smp_ outputs: each DMA output
    # sample's jump from the one before (left channel) and its index in the block. Jumps at
    # the same index in every block come from the buffer halves; jumps anywhere, from the data.
    "z486_MiSTer/src/soc/sound/sound_dsp.v": [
        ("wire dsp_busy_start = cmd_start || dma_req || pause_decrement;",
         "// MEGA65: busy at a new DMA request only, not while it waits (z486_sources.py)\n"
         "reg dma_req_last;\n"
         "always @(posedge clk) dma_req_last <= dma_req;\n"
         "wire dsp_busy_start = cmd_start || (dma_req && !dma_req_last) || pause_decrement;"),
        ("\tinput             sbp_stereo_ff_rst,",
         "\tinput             sbp_stereo_ff_rst,\n"
         "\tinput             dma_take_starved,  // MEGA65: a new command takes over a starved transfer\n"
         "\toutput            dbg_cmd_wait,      // MEGA65: a new DMA command waits for the old block\n"
         "\toutput reg        dbg_smp_stb,       // MEGA65: a DMA output sample (the I/O trace's jump log)\n"
         "\toutput reg [15:0] dbg_smp_dif,       // MEGA65: its distance from the one before (left)\n"
         "\toutput reg [15:0] dbg_smp_pos,       // MEGA65: its index in the block\n"
         "\toutput reg        dbg_out_stb,       // MEGA65: the output (left) changed (the I/O trace)\n"
         "\toutput reg [15:0] dbg_out_dif,       // MEGA65: by how much\n"
         "\toutput reg  [1:0] dbg_out_why,       // MEGA65: 0 a DMA sample, 1 held at 0, 2 direct/ADPCM\n"
         "\toutput reg        out_new_tgl,       // MEGA65: toggles with each sample the DSP outputs\n"
         "\toutput            out_mute,          // MEGA65: the output held at 0 (speaker off in SB Pro mode, 80h)"),
        ("wire dma_restart_possible = ~tr0 || (",
         "// MEGA65: sample periods the DMA request has gone unanswered, up to 2 (z486_sources.py)\n"
         "reg [1:0] dma_starved;\n"
         "always @(posedge clk) begin\n"
         "\tif(!rst_n || sw_reset || ~dma_normal_req)  dma_starved <= 2'd0;\n"
         "\telse if(timer_0_isr && ~dma_starved[1])    dma_starved <= dma_starved + 2'd1;\n"
         "end\n"
         "// MEGA65: the block in progress has starved since it began, though its request may be\n"
         "// answered again (a driver unmasking the channel before its next command)\n"
         "reg dma_stalled;\n"
         "always @(posedge clk) begin\n"
         "\tif(!rst_n || sw_reset || dma_single_start || dma_auto_start || dma_auto_restart || dma_finished) dma_stalled <= 1'b0;\n"
         "\telse if(dma_starved[1])                                                                         dma_stalled <= 1'b1;\n"
         "end\n"
         "assign dbg_cmd_wait = dma_command != S_IDLE;\n\n"
         "wire dma_restart_possible = ~tr0 || (dma_take_starved && (dma_starved[1] || dma_stalled)) || ("),
        ("// Attenuation should not be needed",
         "// MEGA65: each DMA output sample's distance from the one before (left channel) and its\n"
         "// index in the block, for the I/O trace's jump log (mega65.vhd; z486_sources.py)\n"
         "reg  [15:0] dbg_cnt;\n"
         "reg  [15:0] dbg_smp_last;\n"
         "wire [16:0] dbg_smp_sub = {sample_dma_l[15], sample_dma_l} - {dbg_smp_last[15], dbg_smp_last};\n"
         "always @(posedge clk) begin\n"
         "\tif(dma_single_start || dma_auto_start || dma_auto_restart || dma_finished)  dbg_cnt <= 16'd0;\n"
         "\telse if(dma_output)                                                         dbg_cnt <= dbg_cnt + 1'd1;\n"
         "\tif(dma_output) dbg_smp_pos <= dbg_cnt;\n"
         "\tdbg_smp_stb <= sample_output && adpcm_type == ADPCM_NONE;\n"
         "\tif(sample_output && adpcm_type == ADPCM_NONE) begin\n"
         "\t\tdbg_smp_last <= sample_dma_l;\n"
         "\t\tdbg_smp_dif  <= dbg_smp_sub[16] ? 16'd0 - dbg_smp_sub[15:0] : dbg_smp_sub[15:0];\n"
         "\tend\n"
         "end\n\n"
         "// Attenuation should not be needed"),
        ("\tend\nend\n\n//------------------------------------------------------------------------------\n\nendmodule",
         "\tend\nend\n\n"
         "// MEGA65: the output's changes and their cause (the I/O trace), a toggle with each sample\n"
         "// the DSP outputs and its hold at 0, for z486_mega65.sv's output stage (z486_sources.py)\n"
         "wire out_zero = (~speaker_on & sbp) | pause_active;\n"
         "wire out_dma  = sample_output && adpcm_type == ADPCM_NONE;\n"
         "wire out_dir  = cmd_direct_output | adpcm_active | (~adpcm_reference_awaiting & adpcm_reference_output);\n"
         "assign out_mute = out_zero;\n"
         "reg  [1:0]  dbg_out_cause;\n"
         "reg  [15:0] dbg_out_last;\n"
         "wire [16:0] dbg_out_sub = {sample_value_l[15], sample_value_l} - {dbg_out_last[15], dbg_out_last};\n"
         "always @(posedge clk) begin\n"
         "\tdbg_out_cause <= out_zero ? 2'd1 : out_dma ? 2'd0 : 2'd2;\n"
         "\tdbg_out_last  <= sample_value_l;\n"
         "\tdbg_out_stb   <= sample_value_l != dbg_out_last;\n"
         "\tdbg_out_dif   <= dbg_out_sub[16] ? 16'd0 - dbg_out_sub[15:0] : dbg_out_sub[15:0];\n"
         "\tdbg_out_why   <= dbg_out_cause;\n"
         "\tif(!rst_n)                              out_new_tgl <= 1'b0;\n"
         "\telse if(~out_zero && (out_dma || out_dir)) out_new_tgl <= ~out_new_tgl;\n"
         "end\n\n"
         "//------------------------------------------------------------------------------\n\nendmodule"),
    ],
    "z486_MiSTer/src/soc/sound/sound.v": [
        ("\tinput      [27:0] clock_rate\n",
         "\tinput             dma_take_starved,  // MEGA65: sound_dsp.v (z486_sources.py)\n"
         "\tinput             mixer_reset,       // MEGA65: the mixer to its reset levels (the menu)\n"
         "\toutput            dbg_cmd_wait,\n"
         "\toutput            dbg_smp_stb,\n"
         "\toutput     [15:0] dbg_smp_dif,\n"
         "\toutput     [15:0] dbg_smp_pos,\n"
         "\toutput            dbg_out_stb,\n"
         "\toutput     [15:0] dbg_out_dif,\n"
         "\toutput      [1:0] dbg_out_why,\n"
         "\toutput            sample_sb_new,     // MEGA65: toggles with each DSP output sample (clk_audio)\n"
         "\toutput            sample_sb_mute,    // MEGA65: the DSP holds its output at 0 (clk_audio)\n\n"
         "\tinput      [27:0] clock_rate\n"),
        ("\t.sbp_stereo_ff_rst (sbp_stereo_ff_rst),",
         "\t.sbp_stereo_ff_rst (sbp_stereo_ff_rst),\n"
         "\t.dma_take_starved  (dma_take_starved),\n"
         "\t.dbg_cmd_wait      (dbg_cmd_wait),\n"
         "\t.dbg_smp_stb       (dbg_smp_stb),\n"
         "\t.dbg_smp_dif       (dbg_smp_dif),\n"
         "\t.dbg_smp_pos       (dbg_smp_pos),\n"
         "\t.dbg_out_stb       (dbg_out_stb),\n"
         "\t.dbg_out_dif       (dbg_out_dif),\n"
         "\t.dbg_out_why       (dbg_out_why),\n"
         "\t.out_new_tgl       (dsp_new_tgl),\n"
         "\t.out_mute          (dsp_mute),"),
        # The menu's "Reset mixer levels" (mega65.vhd: one clock on the item's edge) resets the
        # mixer as a program's write of 00h to its register 00h does: a game that leaves its
        # levels behind (Ultima Underworld II sets the voice per sound and keeps the last) no
        # longer carries them into the next one, without resetting the PC
        ("\tif(~rst_n || (write && sb_cs && address == 4'h5 && mixer_reg == 8'h00)) begin",
         "\tif(~rst_n || mixer_reset ||   // MEGA65: the menu's \"Reset mixer levels\" (z486_sources.py)\n"
         "\t   (write && sb_cs && address == 4'h5 && mixer_reg == 8'h00)) begin"),
        ("wire [15:0] dsp_value_l, dsp_value_r;",
         "wire [15:0] dsp_value_l, dsp_value_r;\n"
         "wire        dsp_new_tgl, dsp_mute;   // MEGA65 (z486_sources.py)"),
        ("\t.DATA_WIDTH(16*2 + 9*2)\n) audio_cdc (\n\t.clk_in(clk),\n\t.clk_out(clk_audio),\n"
         "\t.data_in({dsp_value_l, dsp_value_r, cms_l, cms_r}),\n"
         "\t.data_out({sample_sb_l, sample_sb_r, sample_cms_l, sample_cms_r})",
         "\t.DATA_WIDTH(16*2 + 9*2 + 2)          // MEGA65: + the DSP's sample toggle and hold at 0\n"
         ") audio_cdc (\n\t.clk_in(clk),\n\t.clk_out(clk_audio),\n"
         "\t.data_in({dsp_value_l, dsp_value_r, cms_l, cms_r, dsp_new_tgl, dsp_mute}),\n"
         "\t.data_out({sample_sb_l, sample_sb_r, sample_cms_l, sample_cms_r, sample_sb_new, sample_sb_mute})"),
    ],
    "z486_MiSTer/src/soc/pic.v": [
        ("wire [7:0] edge_detect = interrupt_input & ~interrupt_last;",
         "// MEGA65: an input that is high when ICW1 ends counts as a new edge (z486_sources.py)\n"
         "reg icw1_last;\n"
         "always @(posedge clk) begin\n"
         "\tif(rst_n == 1'b0)   icw1_last <= 1'b0;\n"
         "\telse                icw1_last <= init_icw1;\n"
         "end\n"
         "wire [7:0] edge_detect = interrupt_input & ~((icw1_last && ~init_icw1) ? 8'h00 : interrupt_last);"),
        ("\tinput               interrupt_done\n);\n\nwire [7:0] mas_readdata;",
         "\tinput               interrupt_done,\n\n"
         "\tinput               vector_hold,  // MEGA65: the vectors stay as they are (z486_sources.py)\n"
         "\toutput      [47:0]  dbg_regs      // MEGA65: IRR, ISR, IMR of the master, then the slave\n"
         ");\n\nwire [7:0] mas_readdata;"),
        ("\t.interrupt_done(interrupt_done)\n);",
         "\t.interrupt_done(interrupt_done),\n\n"
         "\t.vector_hold(vector_hold),\n"
         "\t.dbg_regs(dbg_regs[47:24])\n);"),
        ("\t.interrupt_done(sla_select & interrupt_done)\n);",
         "\t.interrupt_done(sla_select & interrupt_done),\n\n"
         "\t.vector_hold(vector_hold),\n"
         "\t.dbg_regs(dbg_regs[23:0])\n);"),
        ("\tinput            interrupt_done\n);",
         "\tinput            interrupt_done,\n\n"
         "\tinput            vector_hold,  // MEGA65 (z486_sources.py)\n"
         "\toutput    [23:0] dbg_regs\n);"),
        ("else if(irq || interrupt_do) slave_active <= irr_slave[irq_value];",
         "else if((irq || interrupt_do) && ~vector_hold) slave_active <= irr_slave[irq_value];  // MEGA65: held"),
        ("else if(irq || interrupt_do) interrupt_vector <= { interrupt_offset, irq_value };",
         "else if((irq || interrupt_do) && ~vector_hold) interrupt_vector <= { interrupt_offset, irq_value };  // MEGA65: held"),
        ("wire [7:0] interrupt_vector_bits = 8'h01 << interrupt_vector[2:0];",
         "wire [7:0] interrupt_vector_bits = 8'h01 << interrupt_vector[2:0];\n\n"
         "assign dbg_regs = {irr, isr, imr};  // MEGA65 (z486_sources.py)"),
    ],
    # pic_inta_bridge.sv, pic.v: the bridge gives the CPU the vector on its second INTA and pulses
    # interrupt_done a clock later, and the 8259 acknowledges (IRR bit off, ISR bit on) the vector
    # it holds then. Its vector register follows the highest request every clock, so a request
    # that wins in that clock is acknowledged while the CPU runs the other one's handler: the CPU
    # takes IRQ15 (the CD-ROM) or IRQ14, the slave acknowledges IRQ12 (the mouse), the disk's
    # handler's EOI clears IRQ12's ISR bit, and the mouse's line, high until port 60h is read,
    # never makes a new edge. The mouse is dead for good, and so is the keyboard, its bytes
    # behind the mouse's in the 8042 (Wing Commander III, 2026-11-02: no access to ports 60h/64h
    # for minutes, the mouse inhibited after 60 bytes, mid-stream). An 8259 fixes the vector at
    # the first INTA; with vector_hold the vectors and the cascade's select stay as they are
    # from the first INTA to the acknowledge. A switch (mega65.vhd, qmon.py intahold) so the
    # same core runs both ways; the bridge counts the INTAs where the PIC acknowledged another
    # vector than the CPU took (CORE/sim/tb_inta.sv)
    "z486_MiSTer/src/pic_inta_bridge.sv": [
        ("    output reg         cpu_inta_ready          // Ready signal during INTA\n);",
         "    output reg         cpu_inta_ready,         // Ready signal during INTA\n\n"
         "    input              vector_hold_en,         // MEGA65: hold the PIC's vector from the first INTA\n"
         "    output             vector_hold,            // MEGA65: to the PIC (z486_sources.py)\n"
         "    output reg  [15:0] dbg_mismatches,         // MEGA65: INTAs the PIC acknowledged with another vector\n"
         "    output reg  [15:0] dbg_mismatch_last       // MEGA65: the last one: the CPU's vector, the PIC's\n"
         ");"),
        ("\nendmodule",
         "\n// MEGA65: the PIC keeps its vector from the first INTA to its acknowledge, as an 8259 does;\n"
         "// and the INTAs where the vector the CPU took is not the one the PIC acknowledges, the clock\n"
         "// after (z486_sources.py)\n"
         "assign vector_hold = vector_hold_en && state != S_IDLE;\n\n"
         "always @(posedge clk) begin\n"
         "    if (!reset_n) begin\n"
         "        dbg_mismatches    <= 16'd0;\n"
         "        dbg_mismatch_last <= 16'd0;\n"
         "    end else if (pic_interrupt_done && cpu_inta_din[7:0] != pic_interrupt_vector) begin\n"
         "        if (dbg_mismatches != 16'hFFFF)\n"
         "            dbg_mismatches <= dbg_mismatches + 16'd1;\n"
         "        dbg_mismatch_last <= {cpu_inta_din[7:0], pic_interrupt_vector};\n"
         "    end\n"
         "end\n\n"
         "endmodule"),
    ],
    # vga.v: a HiColor DAC's command and extended registers, as Tseng's BIOS V8.00N programs and
    # reads them for its DAC type 20h (the type it detects on z486; Sierra SC1502x-like: 86Box
    # pairs that BIOS family with one). int 10h AX=10F0h sets a HiColor mode through them,
    # 10F2h reads it back, and the VESA call 4F03h (the current mode) asks 10F2h. vga.v had no
    # such registers: after 4F02h set 110h or 111h (640x480, 15 or 16 bit), 4F03h answered 101h
    # (8 bit), and The Eleventh Hour stopped with "unable to set requested graphic mode"; and
    # every 16-bit picture went out as 555. After four reads of 3C6h in a row the next access is
    # the command register; a fifth read with its bit 4 set opens the extended registers: the
    # next write is an index, the one after it is skipped, further writes go to the indexed
    # register on (the index counts up), reads return it; an access to 3C7h-3C9h ends a
    # sequence. Register 3 holds the mode the BIOS set: 02h 15 bit, 03h 16 bit, 09h 24 bit.
    # The index is 8 bits, registers 0..7 kept, the rest ignored (they read 0): at power-on
    # the BIOS loads 34 bytes from index 20h; a 3-bit index wrapped them onto register 1,
    # which the BIOS's detection reads, and it took the DAC for type 24h, the one that can
    # do 800x600 at 24 bit (VESA 115h), which z486's display could not show (stripes). Since
    # 2026-11-10 register 1 reads 01h, so the BIOS takes type 24h on purpose: it sets 115h
    # through the DAC's 16-bit path (attribute 16h = A0h, CRTC 37h = 8Bh, the CRTC counting
    # 16-bit words: 01h = 95h, offset 12Ch), which vga_flags calls 16 bit; vga_dac24 (register 3
    # at 09h) tells the wrapper the pixels are 24 bit (CORE/sim/build/vbe/VBECRTC.COM).
    # vga_565 tells the wrapper to read 16-bit pixels as 565 (CORE/sim/build/vbe/VBEPROBE.COM
    # shows what the BIOS reads back)
    # main_memory.sv: chain-4 banks 4 and up outside the SVGA modes. The plane RAM holds four
    # 64 KB banks in chain 4 (vga.v takes seg[1:0]); on an ET4000 the bank (3CDh, 3CBh) reaches
    # the whole linear memory whatever the display mode. OS/2's SVGA.EXE (TsengGetVRAMSize)
    # sizes the memory so: chain 4 on in text mode, a pattern in bank 0, then banks 4, 8 ... 64
    # until bank 0 changes; it found 256 KB, so SVGADATA.PMI got no 256-colour mode. Banks 4..31
    # now go to the DDR3 framebuffer at bank * 64 KB like the SVGA modes; bank bit 5 is ignored
    # there, so bank 32 is bank 0 again: 2 MB, as CR37/CR32 and the VESA BIOS report. Banks 0..3
    # stay in the plane RAM (shown in mode 13h-like modes, Alien Carnage), the SVGA modes
    # (vga_fb_en) are unchanged.
    "z486_MiSTer/src/memory/main_memory.sv": [
        ("wire vga_rgn = (cpu_addr[31:17] == 'h5) && ((cpu_addr[16:15] & vga_mask) == vga_cmp);",
         "wire vga_rgn = (cpu_addr[31:17] == 'h5) && ((cpu_addr[16:15] & vga_mask) == vga_cmp);\n"
         "// MEGA65: chain-4 banks 4..31 outside the SVGA modes in the DDR3 framebuffer (z486_sources.py)\n"
         "wire [5:0] vga_c4_seg = cpu_write ? vga_wr_seg : vga_rd_seg;\n"
         "wire       vga_c4_hi  = !vga_fb_en && vga_chain4 && (vga_c4_seg[4:2] != 3'd0);\n"
         "wire       vga_fb_use = vga_fb_en || vga_c4_hi;\n"
         "wire [5:0] vga_fb_rd_bank = vga_c4_hi ? {1'b0, vga_rd_seg[4:0]} : vga_rd_seg;\n"
         "wire [5:0] vga_fb_wr_bank = vga_c4_hi ? {1'b0, vga_wr_seg[4:0]} : vga_wr_seg;"),
        ("                if (!vga_fb_en) begin\n                    vga_address[16:2] <= cpu_addr[16:2];",
         "                if (!vga_fb_use) begin\n                    vga_address[16:2] <= cpu_addr[16:2];"),
        ("                        if (vga_fb_en) begin\n"
         "                            // SVGA: read back from the DDR3 framebuffer (banked by vga_rd_seg)\n"
         "                            state <= FB_READ;\n"
         "                            if (vga_chain4) begin\n"
         "                                fb_ddram_addr <= framebuffer_byte_address(vga_rd_seg) >> 3;\n"
         "                                fb_read_high_dword <= cpu_addr[2];\n"
         "                            end else begin\n"
         "                                fb_ddram_addr <= framebuffer_byte_address(vga_rd_seg) >> 3;",
         "                        if (vga_fb_use) begin\n"
         "                            // SVGA: read back from the DDR3 framebuffer (banked by vga_rd_seg)\n"
         "                            state <= FB_READ;\n"
         "                            if (vga_chain4) begin\n"
         "                                fb_ddram_addr <= framebuffer_byte_address(vga_fb_rd_bank) >> 3;\n"
         "                                fb_read_high_dword <= cpu_addr[2];\n"
         "                            end else begin\n"
         "                                fb_ddram_addr <= framebuffer_byte_address(vga_rd_seg) >> 3;"),
        ("                    end else if (vga_fb_en) begin\n"
         "                        // SVGA: write into the DDR3 linear framebuffer (banked by vga_wr_seg)\n"
         "                        state <= FB_WRITE;\n"
         "                        if (vga_chain4) begin\n"
         "                            fb_ddram_addr <= framebuffer_byte_address(vga_wr_seg) >> 3;",
         "                    end else if (vga_fb_use) begin\n"
         "                        // SVGA: write into the DDR3 linear framebuffer (banked by vga_wr_seg)\n"
         "                        state <= FB_WRITE;\n"
         "                        if (vga_chain4) begin\n"
         "                            fb_ddram_addr <= framebuffer_byte_address(vga_fb_wr_bank) >> 3;"),
    ],
    "z486_MiSTer/src/soc/vga.v": [
        ("\toutput reg          scanline_done\n);",
         "\toutput reg          scanline_done,\n\n"
         "\toutput              vga_565,           // MEGA65: the HiColor DAC is in 16-bit 565 (z486_sources.py)\n"
         "\toutput              vga_dac24,         // MEGA65: the HiColor DAC is in 24-bit mode (z486_sources.py)\n"
         "\toutput              vga_dblscan        // MEGA65: the CRTC repeats each row (z486_sources.py)\n"
         ");"),
        # the CRTC repeats each row: CR09 bit 7 or maximum scan line 1 (320x200, 320x240 and the
        # other 200-line modes, which reach the scaler as 400 or 480 lines)
        ("wire vertical_doublescan = crtc_vertical_doublescan || crtc_row_max == 5'd1;",
         "wire vertical_doublescan = crtc_vertical_doublescan || crtc_row_max == 5'd1;\n"
         "assign vga_dblscan = vertical_doublescan;   // MEGA65 (z486_sources.py)"),
        ("always @(posedge clk_sys) if(~rst_n) dac_mask <= 8'hFF; else if(io_c_write && io_address == 4'h6) dac_mask <= io_writedata[7:0];",
         "// MEGA65: the HiColor DAC's command and extended registers (z486_sources.py)\n"
         "reg  [2:0] hdac_cnt;                   // reads of 3C6h in a row, up to 4\n"
         "reg  [7:0] hdac_cr;                    // the command register\n"
         "reg  [1:0] hdac_ext;                   // 0 off, 1 the index next, 2 a byte to skip, 3 data\n"
         "reg  [7:0] hdac_idx;                   // registers 0..7 kept, the rest read 0\n"
         "reg  [7:0] hdac_reg [0:7];\n"
         "wire       hdac_rd6     = io_c_read_valid && io_address == 4'h6;\n"
         "wire       hdac_wr6     = io_c_write && io_address == 4'h6;\n"
         "wire       hdac_end     = (io_c_read_valid || io_c_write) && (io_address == 4'h7 || io_address == 4'h8 || io_address == 4'h9);\n"
         "wire       hdac_mask_wr = hdac_wr6 && hdac_ext == 2'd0 && hdac_cnt != 3'd4;\n"
         "// register 1 reads 01h: the BIOS's detection (7A6Bh) then takes the DAC for type 24h, which\n"
         "// adds 800x600 at 24 bit (VESA 115h); the BIOS never writes it\n"
         "wire [7:0] hdac_rreg    = (hdac_idx == 8'd1) ? 8'h01 :\n"
         "                          (hdac_idx[7:3] == 5'd0) ? hdac_reg[hdac_idx[2:0]] : 8'h00;\n"
         "wire [7:0] hdac_read    = (hdac_ext == 2'd3) ? hdac_rreg : (hdac_cnt == 3'd4) ? hdac_cr : dac_mask;\n"
         "\n"
         "integer hdac_i;\n"
         "always @(posedge clk_sys) begin\n"
         "\tif(~rst_n) begin\n"
         "\t\thdac_cnt <= 3'd0;\n"
         "\t\thdac_cr  <= 8'd0;\n"
         "\t\thdac_ext <= 2'd0;\n"
         "\t\thdac_idx <= 8'd0;\n"
         "\t\tfor(hdac_i = 0; hdac_i < 8; hdac_i = hdac_i + 1) hdac_reg[hdac_i] <= 8'd0;\n"
         "\tend\n"
         "\telse if(hdac_end) begin\n"
         "\t\thdac_cnt <= 3'd0;\n"
         "\t\thdac_ext <= 2'd0;\n"
         "\tend\n"
         "\telse if(hdac_rd6) begin\n"
         "\t\tif(hdac_ext == 2'd0) begin\n"
         "\t\t\tif(hdac_cnt != 3'd4) hdac_cnt <= hdac_cnt + 3'd1;\n"
         "\t\t\telse if(hdac_cr[4])  hdac_ext <= 2'd1;\n"
         "\t\tend\n"
         "\tend\n"
         "\telse if(hdac_wr6) begin\n"
         "\t\tcase(hdac_ext)\n"
         "\t\t\t2'd1: begin hdac_idx <= io_writedata[7:0]; hdac_ext <= 2'd2; end\n"
         "\t\t\t2'd2: hdac_ext <= 2'd3;\n"
         "\t\t\t2'd3: begin\n"
         "\t\t\t\tif(hdac_idx[7:3] == 5'd0) hdac_reg[hdac_idx[2:0]] <= io_writedata[7:0];\n"
         "\t\t\t\thdac_idx <= hdac_idx + 8'd1;\n"
         "\t\t\tend\n"
         "\t\t\tdefault: begin\n"
         "\t\t\t\tif(hdac_cnt == 3'd4) hdac_cr <= io_writedata[7:0];\n"
         "\t\t\t\thdac_cnt <= 3'd0;\n"
         "\t\t\tend\n"
         "\t\tendcase\n"
         "\tend\n"
         "end\n"
         "\n"
         "// 16-bit pixels are 565 in extended mode (command bit 3) with register 3 at 03h, or with\n"
         "// command bits 7:5 = 110 (C0h, 16 bit on the BIOS's other path, as on AT&T/Sierra DACs)\n"
         "assign vga_565 = hdac_cr[3] ? (hdac_reg[3] == 8'h03) : (hdac_cr[7:5] == 3'b110);\n"
         "// 24-bit pixels: extended mode with register 3 at 09h (the BIOS's 24-bit modes; 800x600 sends\n"
         "// them over the 16-bit path, attribute 16h bits 5:4 = 10b, which vga_flags reads as 16 bit)\n"
         "assign vga_dac24 = hdac_cr[3] && (hdac_reg[3] == 8'h09);\n"
         "\n"
         "always @(posedge clk_sys) if(~rst_n) dac_mask <= 8'hFF; else if(hdac_mask_wr) dac_mask <= io_writedata[7:0];"),
        ("\t(io_c_read_valid && io_address == 4'h6)                      ? dac_mask : //pel mask",
         "\t(io_c_read_valid && io_address == 4'h6)                      ? hdac_read : //pel mask; MEGA65: the HiColor DAC's registers"),
    ],
    # ps2.v: status bit 5 said "mouse data" whenever the mouse's FIFO held a byte, also while the
    # byte in the output buffer (port 60h) was a key; on an 8042 it says where that byte came
    # from. A keyboard handler that leaves "mouse data" alone (SeaBIOS's does) left the key
    # there, and IRQ1, high until it is read, made no new edge. And its state for the debug
    # snapshot: bits 0/1 IRQ1/IRQ12, 2 the output buffer full, 3 with the mouse's byte, 4/5 the
    # keyboard/mouse disabled, 6/7 their IRQs enabled (command byte), 11..8/15..12 the
    # keyboard's/mouse's line state; the FIFOs' bytes, the mouse's in 14..8, the keyboard's 6..0.
    # And its mouse FIFO, which an 8042 does not have (one output byte; a mouse drops what it
    # has not sent when a command comes): a command to the mouse (D4) drops the bytes queued,
    # also one in the output buffer, when its byte is written and again when it goes out
    # (mouse_drop; by then a byte the mouse was still sending has arrived); while the mouse port is off (command byte bit 5, A7)
    # and from a command's D4 byte until it has gone out (mouse_hold) they wait in the FIFO,
    # not in the output buffer: the D4 byte turns the port on, and the PC reads the answer at
    # once. Windows quitting writes command byte 75h
    # (IRQ12 and the port off), sends D4 F4 and wants FA next; it read an old packet byte
    # instead (I/O trace, 2026-11-02), left IRQ12 off, and the mouse's bytes, unread, held the
    # keyboard's back for good. A D3 byte (the PC's own, as if from the mouse) drops the bytes
    # queued as well and comes out at once, also while the port is off (mouse_loop): Linux's
    # i8042_check_aux loops 5Ah back with the port off, and when that byte waited, the A8 check
    # read it as the command byte and the IRQ12 test timed out behind the real one, so Linux
    # took the mouse port for absent (TinyCore's X without a pointer, 2026-11-14)
    "z486_MiSTer/src/soc/ps2.v": [
        ("\toutput                  ps2_mousedat_out   // Mouse data output (open-drain)\n);",
         "\toutput                  ps2_mousedat_out,  // Mouse data output (open-drain)\n\n"
         "\toutput       [15:0]     dbg_state,  // MEGA65: IRQs, output buffer, enables, states (z486_sources.py)\n"
         "\toutput       [15:0]     dbg_fifo    // MEGA65: the bytes in the mouse's and the keyboard's FIFOs\n"
         ");"),
        ("        ~(mouse_fifo_empty),         // Bit 5: Mouse output buffer full",
         "        status_mousebufferfull,      // Bit 5: MEGA65: the output buffer's byte is the mouse's"),
        ("\nendmodule",
         "\n// MEGA65: the state for the debug snapshot (z486_sources.py)\n"
         "assign dbg_state = {mouse_state, keyb_state, allow_irq_mouse, allow_irq_keyb, disable_mouse,\n"
         "                    disable_keyboard, status_mousebufferfull, status_outputbufferfull,\n"
         "                    irq_mouse, irq_keyb};\n"
         "assign dbg_fifo  = {1'b0, mouse_fifo_counter, 1'b0, keyb_fifo_counter};\n\n"
         "endmodule"),
        ("    else if(io_read_valid && io_address[2:0] == 3'd0 && status_mousebufferfull) irq_mouse <= 1'b0;",
         "    else if(io_read_valid && io_address[2:0] == 3'd0 && status_mousebufferfull) irq_mouse <= 1'b0;\n"
         "    else if(mouse_drop)                                                         irq_mouse <= 1'b0;  // MEGA65"),
        ("    else if(outputbuffer_idle && ~(mouse_fifo_empty))   status_mousebufferfull <= 1'b1;  // Set when mouse data available",
         "    else if(mouse_drop)                                 status_mousebufferfull <= 1'b0;  // MEGA65: a command drops the mouse's bytes\n"
         "    else if(outputbuffer_idle && ~(mouse_fifo_empty) && ~(mouse_hold))      status_mousebufferfull <= 1'b1;  // MEGA65: not while held"),
        ("    else if(outputbuffer_idle && (~(mouse_fifo_empty) || ~(keyb_fifo_empty)))   status_outputbufferfull <= 1'b1;  // Set when any data available",
         "    else if(mouse_drop && status_mousebufferfull)                               status_outputbufferfull <= 1'b0;  // MEGA65\n"
         "    else if(outputbuffer_idle && ((~(mouse_fifo_empty) && ~(mouse_hold)) || ~(keyb_fifo_empty)))   status_outputbufferfull <= 1'b1;  // MEGA65: no mouse data while held"),
        ("    .sclr       (cmd_self_test),                                                //Clear on self-test",
         "    .sclr       (cmd_self_test || mouse_drop),                                  //Clear on self-test; MEGA65: and a command to the mouse"),
        ("// Mouse FIFO signals",
         "// MEGA65: a byte to the mouse is written and goes out: what the mouse sent before is dropped;\n"
         "// its bytes wait while its port is off and from a command's D4 byte until it went out; a D3\n"
         "// byte (the PC's own, as if from the mouse) drops them as well and comes out at once, also\n"
         "// while the port is off: the hold starts again once the PC has read it (z486_sources.py)\n"
         "reg mouse_loop;\n"
         "always @(posedge clk) begin\n"
         "    if(rst_n == 1'b0)                                                               mouse_loop <= 1'b0;\n"
         "    else if(cmd_write_to_mouse_output)                                              mouse_loop <= 1'b1;\n"
         "    else if(cmd_self_test || write_to_mouse ||\n"
         "            (io_read_valid && io_address[2:0] == 3'd0 && status_mousebufferfull))   mouse_loop <= 1'b0;\n"
         "end\n"
         "wire mouse_drop = write_to_mouse || cmd_write_to_mouse_output || mouse_state == PS2_SEND_INHIBIT;\n"
         "wire mouse_hold = (disable_mouse && ~(mouse_loop)) || write_to_mouse || (status_inputbufferfull && input_for_mouse && ~(input_write_done));\n\n"
         "// Mouse FIFO signals"),
    ],
}

# The Tseng ET4000/W32i (rev B) beside vga.v's ET4000AX (CORE/sv/w32/, plan 2026-12-11), phase
# 1: the W32's IMA port 21xAh/21xBh (w32_top.sv), CRTC 30h (the linear window's base), CRTC 37h
# reading 2 MB, sequencer 7 bit 2, 3CBh read back whole, the ICS5301 GENDAC of 86Box's
# ET4KW32I.VBI card, the CR30 linear window in main_memory.sv and 2 MB of video memory. w32_on
# (the menu) switches all of it; off, everything is the ET4000AX as before. Behaviour after
# 86Box (vid_et4000w32.c, ramdac/vid_ramdac_sdac.c; GPL-2.0-or-later), reimplemented.
W32_PATCHES = {
    "z486_MiSTer/src/soc/vga.v": [
        ("\toutput              vga_dblscan        // MEGA65: the CRTC repeats each row (z486_sources.py)\n);",
         "\toutput              vga_dblscan,       // MEGA65: the CRTC repeats each row (z486_sources.py)\n\n"
         "\t// MEGA65: the ET4000/W32i (z486_sources.py, CORE/sv/w32)\n"
         "\tinput               w32_on,            // the W32i personality (menu)\n"
         "\toutput      [7:0]   w32_cr30,          // CRTC 30h: the linear window's base, 4 MB units\n"
         "\toutput      [7:0]   w32_cr36,          // CRTC 36h: video system configuration\n"
         "\toutput      [2:0]   w32_dac_mode,      // the GENDAC's command bits 7:5\n"
         "\toutput      [1:0]   w32_gdc5_shift,    // GDC 5 bits 6:5\n"
         "\toutput      [1:0]   w32_gdc6_map       // GDC 6 bits 3:2 (the memory map)\n"
         ");"),
        # The GENDAC's RS2 (CRTC 31h bit 6) takes 3C6h-3C9h from the VGA DAC to its own registers:
        # those accesses leave io_c_read/io_c_write. A registered copy, CRTC 31h comes later.
        ("wire io_c_read  = io_read  & io_c_cs;\nwire io_c_write = io_write & io_c_cs;",
         "// MEGA65 W32i (z486_sources.py): with the GENDAC's RS2 (CRTC 31h bit 6, a registered copy;\n"
         "// CRTC 31h is declared below) 3C6h-3C9h address its own registers, not the VGA DAC\n"
         "reg  gd_rs2_r;\n"
         "wire gd_sel     = gd_rs2_r && (io_address == 4'h6 || io_address == 4'h7 ||\n"
         "                               io_address == 4'h8 || io_address == 4'h9);\n"
         "wire io_c_read  = io_read  & io_c_cs & ~gd_sel;\n"
         "wire io_c_write = io_write & io_c_cs & ~gd_sel;\n"
         "wire gd_c_read  = io_read  & io_c_cs &  gd_sel;\n"
         "wire gd_c_write = io_write & io_c_cs &  gd_sel;"),
        ("wire io_c_read_valid = io_c_read && ~io_c_read_last;",
         "wire io_c_read_valid = io_c_read && ~io_c_read_last;\n\n"
         "reg gd_c_read_last;   // MEGA65 W32i (z486_sources.py)\n"
         "always @(posedge clk_sys) if(~rst_n) gd_c_read_last <= 1'b0; else if(gd_c_read_last) gd_c_read_last <= 1'b0; else gd_c_read_last <= gd_c_read;\n"
         "wire gd_c_read_valid = gd_c_read && ~gd_c_read_last;"),
        # sequencer 7 bit 2 reads 1 on the W32i (86Box et4000w32p_in)
        ("7: host_io_read_seq = seq_reg7;",
         "7: host_io_read_seq = seq_reg7 | {5'd0, w32_on, 2'd0};   // MEGA65 W32i: bit 2 reads 1"),
        ("reg [7:0] crtc_reg31, crtc_reg32, crtc_reg33, crtc_reg34, crtc_reg35, crtc_reg36, crtc_reg37, crtc_reg3f;",
         "reg [7:0] crtc_reg31, crtc_reg32, crtc_reg33, crtc_reg34, crtc_reg35, crtc_reg36, crtc_reg37, crtc_reg3f;\n\n"
         "// MEGA65 W32i (z486_sources.py): CRTC 30h, the linear window's base in 4 MB units\n"
         "reg [7:0] crtc_reg30;\n"
         "always @(posedge clk_sys) if(~rst_n) crtc_reg30 <= 0; else if(crtc_io_write && crtc_io_index == 6'h30) crtc_reg30 <= io_writedata;\n"
         "always @(posedge clk_sys) gd_rs2_r <= rst_n && w32_on && crtc_reg31[6];\n"
         "assign w32_cr30 = crtc_reg30;\n"
         "assign w32_cr36 = crtc_reg36;"),
        ("6'h31: host_io_read_crtc = crtc_reg31;",
         "6'h30: host_io_read_crtc = w32_on ? crtc_reg30 : 8'h00;   // MEGA65 W32i\n"
         "\t\t6'h31: host_io_read_crtc = crtc_reg31;"),
        # the W32i card reads 2 MB in CRTC 37h whatever was written: bits 0 and 3 read 0 (86Box's
        # AXIS card; the BIOS writes 0Fh at power-on and sizes the memory from the read)
        ("6'h37: host_io_read_crtc = crtc_reg37;",
         "6'h37: host_io_read_crtc = w32_on ? (crtc_reg37 & 8'hF6) : crtc_reg37;   // MEGA65 W32i: 2 MB"),
        ("else if(io_c_write && io_address == 'hB) {seg_rd[5:4], seg_wr[5:4]} <= {io_writedata[5:4],io_writedata[1:0]};\nend",
         "else if(io_c_write && io_address == 'hB) {seg_rd[5:4], seg_wr[5:4]} <= {io_writedata[5:4],io_writedata[1:0]};\nend\n\n"
         "reg [7:0] seg_3cb;   // MEGA65 W32i (z486_sources.py): 3CBh reads back whole on the W32i\n"
         "always @(posedge clk_sys) if(~rst_n) seg_3cb <= 8'd0; else if(io_c_write && io_address == 'hB) seg_3cb <= io_writedata[7:0];"),
        ("(io_c_read_valid && io_address == 4'hB)                      ? { 2'b00, seg_rd[5:4], 2'b00, seg_wr[5:4] } :",
         "(io_c_read_valid && io_address == 4'hB)                      ? (w32_on ? seg_3cb : { 2'b00, seg_rd[5:4], 2'b00, seg_wr[5:4] }) :"),
        # The ICS5301 GENDAC (86Box vid_ramdac_sdac.c, the ET4KW32I.VBI card's DAC). Without RS2:
        # the first read of 3C6h is the pel mask, the next three read 00h, the fifth access is the
        # command register; an access to 3C7h-3C9h (or any RS2 access) starts over; a write to
        # 3C6h before the fifth goes to the pel mask. With RS2: 3C8h/3C7h the write/read index,
        # 3C9h the indexed 16-bit register (low byte first, the index counts up after the high
        # byte; 2-7, 0Ah and 0Eh writable, 0 and 1 the PLL's fixed 6128h/623Dh, the rest read 0),
        # 3C6h the command register. Its bits 7:5 give the depth: 0 8 bit, 1/4/5 15, 3/6 16,
        # 2/7 24.
        ("always @(posedge clk_sys) if(~rst_n) dac_mask <= 8'hFF; else if(hdac_mask_wr) dac_mask <= io_writedata[7:0];",
         "// MEGA65 W32i (z486_sources.py): the ICS5301 GENDAC\n"
         "reg  [2:0]  gd_cnt;                    // reads of 3C6h in a row\n"
         "reg  [7:0]  gd_cmd;                    // the command register\n"
         "reg  [7:0]  gd_windex, gd_rindex;\n"
         "reg         gd_ff;                     // the high byte is next\n"
         "reg  [15:0] gd_reg [0:15];\n"
         "wire        gd_rd6     = io_c_read_valid && io_address == 4'h6;\n"
         "wire        gd_wr6     = io_c_write && io_address == 4'h6;\n"
         "wire        gd_other   = (io_c_read_valid || io_c_write) &&\n"
         "                         (io_address == 4'h7 || io_address == 4'h8 || io_address == 4'h9);\n"
         "wire        gd_mask_wr = gd_wr6 && gd_cnt != 3'd4;\n"
         "wire [7:0]  gd_read6   = (gd_cnt == 3'd0) ? dac_mask : (gd_cnt == 3'd4) ? gd_cmd : 8'h00;\n"
         "wire [15:0] gd_rreg    = (gd_rindex[7:4] == 4'd0) ? gd_reg[gd_rindex[3:0]] : 16'h0000;\n"
         "wire        gd_wable   = (gd_windex[7:4] == 4'd0) &&\n"
         "                         ((gd_windex[3:0] >= 4'd2 && gd_windex[3:0] <= 4'd7) ||\n"
         "                          gd_windex[3:0] == 4'hA || gd_windex[3:0] == 4'hE);\n"
         "reg  [7:0]  gd_rdata;\n"
         "always @(*) begin\n"
         "\tcase(io_address)\n"
         "\t\t4'h6:    gd_rdata = gd_cmd;\n"
         "\t\t4'h7:    gd_rdata = gd_rindex;\n"
         "\t\t4'h8:    gd_rdata = gd_windex;\n"
         "\t\tdefault: gd_rdata = gd_ff ? gd_rreg[15:8] : gd_rreg[7:0];\n"
         "\tendcase\n"
         "end\n"
         "integer gd_i;\n"
         "always @(posedge clk_sys) begin\n"
         "\tif(~rst_n) begin\n"
         "\t\tgd_cnt <= 3'd0; gd_cmd <= 8'd0; gd_windex <= 8'd0; gd_rindex <= 8'd0; gd_ff <= 1'b0;\n"
         "\t\tfor(gd_i = 0; gd_i < 16; gd_i = gd_i + 1) gd_reg[gd_i] <= 16'h0000;\n"
         "\t\tgd_reg[0] <= 16'h6128;\n"
         "\t\tgd_reg[1] <= 16'h623D;\n"
         "\tend\n"
         "\telse begin\n"
         "\t\tif(gd_other || gd_c_write || gd_c_read_valid)  gd_cnt <= 3'd0;\n"
         "\t\telse if(gd_rd6)                           gd_cnt <= (gd_cnt == 3'd4) ? 3'd0 : gd_cnt + 3'd1;\n"
         "\t\telse if(gd_wr6 && gd_cnt == 3'd4)        begin gd_cmd <= io_writedata[7:0]; gd_cnt <= 3'd0; end\n"
         "\t\tif(gd_c_write) begin\n"
         "\t\t\tcase(io_address)\n"
         "\t\t\t\t4'h6: gd_cmd <= io_writedata[7:0];\n"
         "\t\t\t\t4'h7: begin gd_rindex <= io_writedata[7:0]; gd_ff <= 1'b0; end\n"
         "\t\t\t\t4'h8: begin gd_windex <= io_writedata[7:0]; gd_ff <= 1'b0; end\n"
         "\t\t\t\tdefault: begin\n"
         "\t\t\t\t\tif(gd_wable && ~gd_ff) gd_reg[gd_windex[3:0]][7:0]  <= io_writedata[7:0];\n"
         "\t\t\t\t\tif(gd_wable &&  gd_ff) gd_reg[gd_windex[3:0]][15:8] <= io_writedata[7:0];\n"
         "\t\t\t\t\tgd_ff <= ~gd_ff;\n"
         "\t\t\t\t\tif(gd_ff) gd_windex <= gd_windex + 8'd1;\n"
         "\t\t\t\tend\n"
         "\t\t\tendcase\n"
         "\t\tend\n"
         "\t\tif(gd_c_read_valid && io_address == 4'h9) begin\n"
         "\t\t\tgd_ff <= ~gd_ff;\n"
         "\t\t\tif(gd_ff) gd_rindex <= gd_rindex + 8'd1;\n"
         "\t\tend\n"
         "\tend\n"
         "end\n"
         "assign w32_dac_mode   = gd_cmd[7:5];\n"
         "assign w32_gdc5_shift = graph_shift_mode;\n"
         "assign w32_gdc6_map   = graph_system_memory;\n"
         "\n"
         "always @(posedge clk_sys) if(~rst_n) dac_mask <= 8'hFF; else if(w32_on ? gd_mask_wr : hdac_mask_wr) dac_mask <= io_writedata[7:0];"),
        ("? hdac_read : //pel mask; MEGA65: the HiColor DAC's registers",
         "? (w32_on ? gd_read6 : hdac_read) : //pel mask; MEGA65: the HiColor DAC's registers, the W32i's GENDAC"),
        ("assign vga_565 = hdac_cr[3] ? (hdac_reg[3] == 8'h03) : (hdac_cr[7:5] == 3'b110);",
         "assign vga_565 = w32_on ? (gd_cmd[7:5] == 3'b011 || gd_cmd[7:5] == 3'b110) :   // MEGA65 W32i: GENDAC 16 bit\n"
         "                 hdac_cr[3] ? (hdac_reg[3] == 8'h03) : (hdac_cr[7:5] == 3'b110);"),
        ("assign vga_dac24 = hdac_cr[3] && (hdac_reg[3] == 8'h09);",
         "assign vga_dac24 = w32_on ? (gd_cmd[7:5] == 3'b010 || gd_cmd[7:5] == 3'b111) :   // MEGA65 W32i: GENDAC 24 bit\n"
         "                   (hdac_cr[3] && (hdac_reg[3] == 8'h09));"),
        # The W32i BIOS sets its 15/16/24-bit modes in the GENDAC alone (attribute 16h stays 80h
        # in every packed mode, VBEPROBE in the system simulation, 2026-12-11): the depth for
        # the framebuffer comes from the GENDAC's command register (86Box: svga->bpp from
        # sdac_control_write); the wrapper (z486_mega65.sv) halves the width for 15/16 bit
        # (the CRTC counts bytes) and divides it by 3 for 24 bit (fb_24_8)
        ("\t                    ~attrib_reg16[7] ?                 2'b00 :  // NOT Bypass internal palette (disables fb_en)\n",
         "\t                    ~attrib_reg16[7] ?                 2'b00 :  // NOT Bypass internal palette (disables fb_en)\n"
         "\t                    w32_on ? ((gd_cmd[7:5] == 3'b000) ? 2'b01 :                         // MEGA65 W32i: the\n"
         "\t                              (gd_cmd[7:5] == 3'b010 || gd_cmd[7:5] == 3'b111) ? 2'b11 : // GENDAC's depth\n"
         "\t                                                                                2'b10) :\n"),
        ("\tio_readdata <= host_io_read_wire;",
         "\tio_readdata <= host_io_read_wire;\n"
         "\tif(gd_c_read_valid) io_readdata <= gd_rdata;   // MEGA65 W32i: the GENDAC's registers"),
    ],
    "z486_MiSTer/src/system.sv": [
        ("    input      [47:0] ne2k_mac,         // MEGA65: its station address (eth_port.vhd)",
         "    input      [47:0] ne2k_mac,         // MEGA65: its station address (eth_port.vhd)\n"
         "    input             w32_on,           // MEGA65: the ET4000/W32i personality (CORE/sv/w32)\n"
         "    output     [31:0] dbg_w32,          // MEGA65: CR30, CR36, the GENDAC's depth, the sprite and window\n"
         "    output     [56:0] w32_spr,          // MEGA65: the W32i's sprite registers (CORE/sv/w32/w32_sprite.sv)"),
        ("main_memory #(.ENABLE_SHARED_MAILBOX(ENABLE_SHARED_MAILBOX)) main_memory (",
         "// MEGA65: the ET4000/W32i (CORE/sv/w32/w32_top.sv; z486_sources.py), declared before main_memory\n"
         "wire  [7:0] w32_cr30, w32_cr36;\n"
         "wire  [2:0] w32_dac_mode;\n"
         "wire  [1:0] w32_gdc5_shift, w32_gdc6_map;\n"
         "wire        w32_lin_ok, w32_lin_low, w32_spr_en;\n"
         "wire  [7:0] w32_lin_base;\n"
         "assign w32_spr[56] = w32_spr_en;\n"
         "assign dbg_w32 = {w32_cr30, w32_cr36, 10'd0, w32_dac_mode, w32_spr_en, w32_lin_low, w32_lin_ok};\n\n"
         "main_memory #(.ENABLE_SHARED_MAILBOX(ENABLE_SHARED_MAILBOX)) main_memory ("),
        ("    .ram_size          (ram_size),\n",
         "    .ram_size          (ram_size),\n"
         "    .w32_on            (w32_on),            // MEGA65 W32i (z486_sources.py)\n"
         "    .w32_lin_ok        (w32_lin_ok),\n"
         "    .w32_lin_base      (w32_lin_base),\n"),
        ("wire [7:0] iobus_readdata8 =",
         "// MEGA65: the ET4000/W32i's IMA port 21xAh/21xBh (CORE/sv/w32/w32_top.sv; z486_sources.py)\n"
         "reg         w32_cs;\n"
         "wire  [7:0] w32_readdata;\n"
         "w32_top w32 (\n"
         "    .clk               (clk_sys),\n"
         "    .reset             (rst[15]),\n"
         "    .w32_on            (w32_on),\n"
         "    .io_cs             (w32_cs),\n"
         "    .io_address        (iobus_address),\n"
         "    .io_read           (iobus_read),\n"
         "    .io_write          (iobus_write),\n"
         "    .io_writedata      (iobus_writedata_byte),\n"
         "    .io_readdata       (w32_readdata),\n"
         "    .cr30              (w32_cr30),\n"
         "    .cr36              (w32_cr36),\n"
         "    .dac_mode          (w32_dac_mode),\n"
         "    .gdc5_shift        (w32_gdc5_shift),\n"
         "    .lin_ok            (w32_lin_ok),\n"
         "    .lin_base          (w32_lin_base),\n"
         "    .spr_x             (w32_spr[10:0]),\n"
         "    .spr_y             (w32_spr[21:11]),\n"
         "    .spr_xoff          (w32_spr[28:22]),\n"
         "    .spr_yoff          (w32_spr[35:29]),\n"
         "    .spr_addr_dw       (w32_spr[54:36]),\n"
         "    .spr_128           (w32_spr[55]),\n"
         "    .spr_en            (w32_spr_en),\n"
         "    .lin_low           (w32_lin_low)\n"
         ");\n\n"
         "wire [7:0] iobus_readdata8 ="),
        ("\t( ne2k_cs                                ) ? ne2k_readdata     :  // MEGA65\n",
         "\t( ne2k_cs                                ) ? ne2k_readdata     :  // MEGA65\n"
         "\t( w32_cs                                 ) ? w32_readdata      :  // MEGA65: the W32i's IMA port\n"),
        ("\t\tne2k_cs       <= ne2k_enable && ({iobus_address_next[15:5], 5'd0} == 16'h0300);  // MEGA65",
         "\t\tne2k_cs       <= ne2k_enable && ({iobus_address_next[15:5], 5'd0} == 16'h0300);  // MEGA65\n"
         "\t\tw32_cs        <= w32_on && (iobus_address_next[15:8] == 8'h21) && !iobus_address_next[7] &&\n"
         "\t\t                 (iobus_address_next[3:1] == 3'b101);  // MEGA65: the W32i's 21xAh/21xBh"),
        ("\t.vga_dblscan       (video_dblscan),   // MEGA65 (z486_sources.py)",
         "\t.vga_dblscan       (video_dblscan),   // MEGA65 (z486_sources.py)\n"
         "\t.w32_on            (w32_on),          // MEGA65 W32i (z486_sources.py)\n"
         "\t.w32_cr30          (w32_cr30),\n"
         "\t.w32_cr36          (w32_cr36),\n"
         "\t.w32_dac_mode      (w32_dac_mode),\n"
         "\t.w32_gdc5_shift    (w32_gdc5_shift),\n"
         "\t.w32_gdc6_map      (w32_gdc6_map),"),
    ],
    "z486_MiSTer/src/memory/main_memory.sv": [
        ("    input      [1:0]  ram_size,         // 0/1/2/3 = 16/32/64/128MB",
         "    input      [1:0]  ram_size,         // 0/1/2/3 = 16/32/64/128MB\n"
         "    input             w32_on,           // MEGA65 W32i (z486_sources.py): 2 MB of video memory\n"
         "    input             w32_lin_ok,       // MEGA65 W32i: CRTC 36h bit 4 with CR30 from 64 MB up\n"
         "    input      [7:0]  w32_lin_base,     // MEGA65 W32i: CR30, the window's base in 4 MB units"),
        ("wire lfb_rgn = (cpu_addr[31:22] == 10'h03E);",
         "wire lfb_rgn = (cpu_addr[31:22] == 10'h03E) ||   // MEGA65 W32i (z486_sources.py): and CR30's window\n"
         "               (w32_lin_ok && cpu_addr[31:22] == {2'b00, w32_lin_base});"),
        # the W32i card has 2 MB (CRTC 37h): its banks and the linear window wrap at 2 MB
        ("(vga_chain4 ? {10'b0, bank, cpu_addr[15:0]} :",
         "(vga_chain4 ? {10'b0, bank[5] & ~w32_on, bank[4:0], cpu_addr[15:0]} :   // MEGA65 W32i: 2 MB"),
        ("{8'b0, bank, cpu_addr[15:2],",
         "{8'b0, bank[5] & ~w32_on, bank[4:0], cpu_addr[15:2],"),
        ("fb_ddram_addr <= (32'h3F80_0000 | {10'b0, cpu_addr[21:0]}) >> 3;",
         "fb_ddram_addr <= (32'h3F80_0000 | {10'b0, cpu_addr[21] & ~w32_on, cpu_addr[20:0]}) >> 3;   // MEGA65 W32i: 2 MB"),
    ],
}
for _rel, _patches in W32_PATCHES.items():
    PATCHES.setdefault(_rel, []).extend(_patches)

# The W32i, phase 3: the MMU region (32 KB at B8000h with GDC 6's memory map 01, at A8000h with
# 10/11, while CRTC 36h bit 3 or 5 is set and bit 4, the linear window, is not; 86Box
# et4000w32p_recalcmapping) goes from main_memory.sv to CORE/sv/w32/w32_acl.sv (the apertures,
# the register page and the accelerator), whose DDR3 port system.sv hands out to the wrapper's
# w32_arb. The CPU does not cache A0000h-BFFFFh (z486_pkg.sv is_device_page).
W32_ACL_PATCHES = {
    "z486_MiSTer/src/memory/main_memory.sv": [
        ("    input      [7:0]  w32_lin_base,     // MEGA65 W32i: CR30, the window's base in 4 MB units",
         "    input      [7:0]  w32_lin_base,     // MEGA65 W32i: CR30, the window's base in 4 MB units\n"
         "    input      [1:0]  w32_mmu_at,       // MEGA65 W32i: the MMU region: 0 none, 1 A8000h, 2 B8000h\n"
         "    output reg        w32m_req,         // MEGA65 W32i: an access to it (CORE/sv/w32/w32_acl.sv)\n"
         "    output reg [14:0] w32m_addr,\n"
         "    output reg  [3:0] w32m_be,\n"
         "    output reg [31:0] w32m_din,\n"
         "    output reg        w32m_we,\n"
         "    input             w32m_done,\n"
         "    input      [31:0] w32m_dout,"),
        ("               (w32_lin_ok && cpu_addr[31:22] == {2'b00, w32_lin_base});",
         "               (w32_lin_ok && cpu_addr[31:22] == {2'b00, w32_lin_base});\n"
         "// MEGA65 W32i (z486_sources.py): the MMU region, 32 KB\n"
         "wire w32_mmu_rgn = (w32_mmu_at == 2'd1 && cpu_addr[31:15] == 17'h00015) ||\n"
         "                   (w32_mmu_at == 2'd2 && cpu_addr[31:15] == 17'h00017);"),
        ("assign mem_valid      = cpu_valid && !vga_rgn && !shared_rgn && !vga_busy && ram_address_in_range(cpu_addr, ram_size);",
         "assign mem_valid      = cpu_valid && !vga_rgn && !shared_rgn && !w32_mmu_rgn && !vga_busy && ram_address_in_range(cpu_addr, ram_size);"),
        ("logic [2:0] state;",
         "logic [3:0] state;   // MEGA65 W32i: W32_WAIT"),
        ("localparam SHARED_DROP = 7;",
         "localparam SHARED_DROP = 7;\n"
         "localparam W32_WAIT = 8;   // MEGA65 W32i: an MMU region access in w32_acl.sv"),
        ("        fb_linear <= 0;\n    end else begin",
         "        fb_linear <= 0;\n"
         "        w32m_req <= 0;   // MEGA65 W32i\n"
         "    end else begin"),
        ("                end else if (cpu_valid && (vga_rgn || lfb_rgn) && !cpu_write &&",
         "                end else if (cpu_valid && (vga_rgn || lfb_rgn || w32_mmu_rgn) && !cpu_write &&   // MEGA65 W32i"),
        ("                end else if (cpu_valid && lfb_rgn) begin",
         "                end else if (cpu_valid && w32_mmu_rgn) begin\n"
         "                    // MEGA65 W32i: the MMU region (CORE/sv/w32/w32_acl.sv), a byte lane at a time there\n"
         "                    vga_accepted <= 1;\n"
         "                    vga_busy <= 1;\n"
         "                    w32m_req <= 1;\n"
         "                    w32m_addr <= cpu_addr[14:0];\n"
         "                    w32m_be <= cpu_be;\n"
         "                    w32m_din <= cpu_din;\n"
         "                    w32m_we <= cpu_write;\n"
         "                    state <= W32_WAIT;\n"
         "                end else if (cpu_valid && lfb_rgn) begin"),
        ("            default: ;\n        endcase",
         "            W32_WAIT: begin   // MEGA65 W32i\n"
         "                w32m_req <= 0;\n"
         "                if (w32m_done) begin\n"
         "                    if (!w32m_we) begin\n"
         "                        vga_dout <= w32m_dout;\n"
         "                        vga_dout_ready <= 1;\n"
         "                    end else\n"
         "                        vga_wr_done <= 1;\n"
         "                    state <= IDLE;\n"
         "                    vga_busy <= 0;\n"
         "                end\n"
         "            end\n"
         "            default: ;\n        endcase"),
    ],
    "z486_MiSTer/src/system.sv": [
        ("    output     [56:0] w32_spr,          // MEGA65: the W32i's sprite registers (CORE/sv/w32/w32_sprite.sv)",
         "    output     [56:0] w32_spr,          // MEGA65: the W32i's sprite registers (CORE/sv/w32/w32_sprite.sv)\n"
         "    output     [28:0] w32a_ddram_addr,  // MEGA65: the W32i's accelerator's DDR3 port (w32_acl.sv; w32_arb)\n"
         "    output     [63:0] w32a_ddram_din,\n"
         "    output      [7:0] w32a_ddram_be,\n"
         "    output            w32a_ddram_we,\n"
         "    output            w32a_ddram_rd,\n"
         "    output      [7:0] w32a_ddram_burstcnt,\n"
         "    input             w32a_ddram_busy,\n"
         "    input             w32a_ddram_dout_ready,"),
        ("assign dbg_w32 = {w32_cr30, w32_cr36, 10'd0, w32_dac_mode, w32_spr_en, w32_lin_low, w32_lin_ok};",
         "// the MMU region (main_memory.sv): 86Box et4000w32p_recalcmapping; and the accelerator\n"
         "reg   [1:0] w32_mmu_at;\n"
         "always @(posedge clk_sys)\n"
         "\tw32_mmu_at <= (!w32_on || w32_cr36[4] || !(w32_cr36[5] || w32_cr36[3])) ? 2'd0 :\n"
         "\t              (w32_gdc6_map == 2'b01) ? 2'd2 : w32_gdc6_map[1] ? 2'd1 : 2'd0;\n"
         "wire        w32m_req, w32m_we, w32m_done;\n"
         "wire [14:0] w32m_addr;\n"
         "wire  [3:0] w32m_be;\n"
         "wire [31:0] w32m_din, w32m_dout;\n"
         "wire  [7:0] w32_acl_status;\n"
         "wire  [3:0] w32_acl_starts;\n"
         "assign dbg_w32 = {w32_cr30, w32_cr36, w32_acl_starts, w32_mmu_at, w32_acl_status[3:0],\n"
         "                  w32_dac_mode, w32_spr_en, w32_lin_low, w32_lin_ok};"),
        ("    .w32_lin_base      (w32_lin_base),\n",
         "    .w32_lin_base      (w32_lin_base),\n"
         "    .w32_mmu_at        (w32_mmu_at),        // MEGA65 W32i, phase 3\n"
         "    .w32m_req          (w32m_req),\n"
         "    .w32m_addr         (w32m_addr),\n"
         "    .w32m_be           (w32m_be),\n"
         "    .w32m_din          (w32m_din),\n"
         "    .w32m_we           (w32m_we),\n"
         "    .w32m_done         (w32m_done),\n"
         "    .w32m_dout         (w32m_dout),\n"),
        ("wire [7:0] iobus_readdata8 =",
         "// MEGA65: the W32i's MMU region and accelerator (CORE/sv/w32/w32_acl.sv; z486_sources.py)\n"
         "w32_acl w32_acl (\n"
         "    .clk               (clk_sys),\n"
         "    .reset             (reset),\n"
         "    .req               (w32m_req),\n"
         "    .req_addr          (w32m_addr),\n"
         "    .req_be            (w32m_be),\n"
         "    .req_din           (w32m_din),\n"
         "    .req_we            (w32m_we),\n"
         "    .done              (w32m_done),\n"
         "    .dout              (w32m_dout),\n"
         "    .cpu_wr            (ddram_we && !ddram_busy),\n"
         "    .cpu_wr_addr       (ddram_addr),\n"
         "    .m_addr            (w32a_ddram_addr),\n"
         "    .m_din             (w32a_ddram_din),\n"
         "    .m_be              (w32a_ddram_be),\n"
         "    .m_we              (w32a_ddram_we),\n"
         "    .m_rd              (w32a_ddram_rd),\n"
         "    .m_burstcnt        (w32a_ddram_burstcnt),\n"
         "    .m_busy            (w32a_ddram_busy),\n"
         "    .m_dout            (ddram_dout),\n"
         "    .m_dout_ready      (w32a_ddram_dout_ready),\n"
         "    .status            (w32_acl_status),\n"
         "    .busy              (),\n"
         "    .starts            (w32_acl_starts)\n"
         ");\n\n"
         "wire [7:0] iobus_readdata8 ="),
    ],
}
for _rel, _patches in W32_ACL_PATCHES.items():
    PATCHES.setdefault(_rel, []).extend(_patches)

# The CPU's reset release. z486_mister.sdc cuts every path from cpu_reset_n and boot_done
# ("asynchronous by design"), and CORE.xdc did the same, but both are clk_sys registers: the
# release of z486's synchronous reset (and of some asynchronous clears) went untimed and reached
# its ~12,400 endpoints over two to three clocks, differently in every layout (31-49 ns measured,
# ~7,500 endpoints past one 15.15 ns period, good and bad layouts alike: tools/reset_skew.tcl).
# Now cpu_reset_n is timed (CORE.xdc) and replicated, and it releases the CPU 8 clocks after
# boot_done rose, so boot_done (bounded to two clocks into the CPU, CORE.xdc) is steady by then.
# tools/reset_check.tcl checks a routed layout's reset paths (recovery/removal, setup/hold).
RESET_PATCHES = {
    "z486_MiSTer/src/system.sv": [
        ("reg         cpu_reset_n;\n",
         "(* max_fanout = 256 *)  // MEGA65: replicated near its loads, and timed (CORE.xdc)\n"
         "reg         cpu_reset_n;\n"),
        ("            BOOT_COMPLETE: begin\n                boot_done <= 1;\n",
         "            BOOT_COMPLETE: begin\n                boot_done <= 1;\n"
         "                // MEGA65 (z486_sources.py): the CPU leaves reset 8 clocks after boot_done\n"
         "                // rose (cpu_reset_n stays low meanwhile), so boot_done is steady by then\n"
         "                if (!boot_done)\n"
         "                    cpu_warm_reset_count <= 4'd8;\n"
         "                else\n"),
    ],
}
for _rel, _patches in RESET_PATCHES.items():
    PATCHES.setdefault(_rel, []).extend(_patches)

# Rollin' Llama's mt32_la32.sv: the menu's MT-32 volume BEFORE the wrapper's 16-bit clip of the dry
# sound plus the reverb return (pre_shift: 0, -6, -12 dB). Applied after it, the volume could not
# stop a loud song (General MIDI rock through Windows) from clipping, on the CM-32L the more (its
# master volume is the VCA, after the clip); 0 is the card's mix bit for bit (2026-12-16)
#
# And the menu's "MT-32 output" (2026-12-17). On its way to the DAC the LA32's 16-bit sum is
# doubled in the real boards' bit order (mt32-hdl la32_chip.sv fG1/fG2, Munt's GENERATION1/2): its
# bit 14 dropped (MT-32) or moved to bit 0 (CM-32L), so a peak beyond half the range WRAPS - a
# click at any volume, the same song crackling at -12 dB. Clean (dac_clean 1, the default) is
# Munt's default instead (NICE, DOSBox and ScummVM): the chip hands out the plain sums (dac_pure)
# and the wrapper doubles them in its 32-bit mix, AFTER the volume, so -6 dB never clips; the
# reverb keeps its 16-bit side (the MT-32's return doubled here too, the CM-32L's input clipped
# in the chip, Munt's NICE). dac_clean 0 is the chip's and the card's output bit for bit.
MT32_VOL_PATCHES = {
    "rollin-llama/hdl/mt32/mt32_la32.sv": [
        ("    input  wire        root_rst,\n",
         "    input  wire        root_rst,\n"
         "    input  wire [1:0]  pre_shift,     // z486 (z486_sources.py): the volume before the clip\n"
         "    input  wire        dac_clean,     // z486: 1 = the LA32's plain sums, doubled after the volume\n"),
        ("        .gen2    (gen2_e),\n",
         "        .gen2    (gen2_e),\n"
         "        .dac_pure(dac_clean),\n"),
        ("    wire signed [31:0] wg_l = (32'($signed(h_ret_l)) * 32'sd174) >>> 8;",
         "    wire signed [31:0] wg_l = ((32'($signed(h_ret_l)) <<< (dac_clean && !gen2_e)) * 32'sd174) >>> 8;"),
        ("    wire signed [31:0] wg_r = (32'($signed(h_ret_r)) * 32'sd174) >>> 8;",
         "    wire signed [31:0] wg_r = ((32'($signed(h_ret_r)) <<< (dac_clean && !gen2_e)) * 32'sd174) >>> 8;"),
        ("    assign mix_l = clip16(32'($signed(h_dry_l)) + 32'($signed(h_send_l)) + wg_l);",
         "    assign mix_l = clip16($signed(((32'($signed(h_dry_l)) + 32'($signed(h_send_l))) <<< dac_clean) + wg_l) >>> pre_shift);"),
        ("    assign mix_r = clip16(32'($signed(h_dry_r)) + 32'($signed(h_send_r)) + wg_r);",
         "    assign mix_r = clip16($signed(((32'($signed(h_dry_r)) + 32'($signed(h_send_r))) <<< dac_clean) + wg_r) >>> pre_shift);"),
    ],
    # (on la32_share's and la32_lutram's text: PATCHES apply after TRANSFORMS)
    "mt32-hdl/rtl/la32_chip.sv": [
        ("    input  wire         gen2,\n",
         "    input  wire         gen2,\n"
         "    input  wire         dac_pure,   // z486 (z486_sources.py): the plain sums, no DAC bit order\n"),
        ("        return (w & 16'h8000) | ({w[14:0], 1'b0} & 16'h7FFE) | {15'b0, w[14]};\n"
         "    endfunction\n",
         "        return (w & 16'h8000) | ({w[14:0], 1'b0} & 16'h7FFE) | {15'b0, w[14]};\n"
         "    endfunction\n"
         "    // z486: Munt's NICE - doubled, clipped instead of wrapped\n"
         "    function automatic logic signed [15:0] fnice(input logic signed [15:0] w);\n"
         "        if (w > 16'sd16383)  return 16'sd32767;\n"
         "        if (w < -16'sd16384) return -16'sd32768;\n"
         "        return {w[14:0], 1'b0};\n"
         "    endfunction\n"),
        ("                    if (!gen2) begin\n"
         "                        o_dry_l <= $signed(fG1(acc_dl));\n",
         "                    if (dac_pure) begin\n"
         "                        // z486: the sums as they are (mt32_la32 doubles them after the\n"
         "                        // volume, the MT-32's reverb return too); the CM-32L's reverb\n"
         "                        // input, 16 bits after the DAC, as Munt's NICE\n"
         "                        o_dry_l <= acc_dl;  o_dry_r <= acc_dr;\n"
         "                        o_snd_l <= acc_sl;  o_snd_r <= acc_sr;\n"
         "                        o_rvi_l <= gen2 ? fnice(acc_sl) : acc_sl;\n"
         "                        o_rvi_r <= gen2 ? fnice(acc_sr) : acc_sr;\n"
         "                        o_ret_l <= rvout_l; o_ret_r <= rvout_r;\n"
         "                    end else if (!gen2) begin\n"
         "                        o_dry_l <= $signed(fG1(acc_dl));\n"),
    ],
}
for _rel, _patches in MT32_VOL_PATCHES.items():
    PATCHES.setdefault(_rel, []).extend(_patches)

# z486's fast paths one by one (z486.sv fast_off_sel, 2026-12-18): a debug switch per path, set
# from QNICE (mega65.vhd C_DEV_PC_CTL 0x0059, qmon.py fast), to find which one a program trips
# over at full speed (Ultima Underworld 2's freezes). 0 = every path on, as before.
FAST_SEL_PATCHES = {
    "z486_MiSTer/src/system.sv": [
        ("\tinput         fast_off,       // Dev menu: fast paths off",
         "\tinput         fast_off,       // Dev menu: fast paths off\n"
         "\tinput   [7:0] fast_off_sel,   // MEGA65 debug: z486's fast paths one by one (z486.sv)"),
        ("\t.fast_off_req      (fast_off),",
         "\t.fast_off_req      (fast_off),\n"
         "\t.fast_off_sel      (fast_off_sel),"),
    ],
}
for _rel, _patches in FAST_SEL_PATCHES.items():
    PATCHES.setdefault(_rel, []).extend(_patches)

# Write combining for the SVGA framebuffer (2026-12-29). Every CPU store to it was one HyperRAM
# write of its own: 4 bytes in a 64-bit word, 4 words to HyperRAM, 14-18 clocks of its 100 MHz
# (command, latency, data, recovery: hyperram_ctrl.vhd), about 25 MB/s whatever the CPU does,
# and the scaler goes first. Stores through the linear window and the packed (chain-4) banks
# now collect in a 32-byte buffer (4 words of 64 bits, a byte enable each), accepted in one
# clock, and leave it as one burst of the words they touched: when a store goes to another 32
# bytes, before any other access to the video memory, the VGA window, the W32i's MMU region
# (so a blit starts after the stores before it) or the mailbox, and 15 clocks after the last
# store. A later store to the same byte wins, as in memory. Planar stores (the VGA's latches and
# write modes) and the mailbox's go as before. wc_off (debug, C_DEV_PC_CTL 0x0059 bit 8,
# qmon.py wc) sends every store on its own again. Benches: CORE/sim/run_main_memory_wc.sh
# (byte for byte against a model, with the W32i's arbiter), CORE/sim/run_hr_wc.sh (the
# HyperRAM path's rate).
WC_PATCHES = {
    "z486_MiSTer/src/memory/main_memory.sv": [
        ("    input      [1:0]  ram_size,         // 0/1/2/3 = 16/32/64/128MB",
         "    input      [1:0]  ram_size,         // 0/1/2/3 = 16/32/64/128MB\n"
         "    input             wc_off,           // MEGA65 debug: framebuffer stores one by one (z486_sources.py)"),
        ("localparam W32_WAIT = 8;   // MEGA65 W32i: an MMU region access in w32_acl.sv",
         "localparam W32_WAIT = 8;   // MEGA65 W32i: an MMU region access in w32_acl.sv\n"
         "localparam WC_FLUSH = 9;   // MEGA65: the write-combining buffer as one burst (z486_sources.py)\n"
         "\n"
         "// MEGA65 write combining (z486_sources.py): framebuffer stores per 32 bytes, 4 words of 64\n"
         "// bits with a byte enable each; wc_blk is the block's byte address bits 21..5 in the 4 MB\n"
         "// framebuffer (DDR3 0x3F800000)\n"
         "reg         wc_valid;\n"
         "reg  [16:0] wc_blk;\n"
         "reg [255:0] wc_data;\n"
         "reg  [31:0] wc_be;\n"
         "reg   [3:0] wc_idle;           // clocks since the last store into it\n"
         "reg   [1:0] wc_pos;            // the word the burst sends now\n"
         "reg   [1:0] wc_last;\n"
         "reg   [2:0] wc_cnt;            // the burst's length\n"
         "wire  [3:0] wc_used  = {|wc_be[31:24], |wc_be[23:16], |wc_be[15:8], |wc_be[7:0]};\n"
         "wire  [1:0] wc_first = wc_used[0] ? 2'd0 : wc_used[1] ? 2'd1 : wc_used[2] ? 2'd2 : 2'd3;\n"
         "wire  [1:0] wc_lastw = wc_used[3] ? 2'd3 : wc_used[2] ? 2'd2 : wc_used[1] ? 2'd1 : 2'd0;\n"
         "integer     wc_b;"),
        ("assign fb_ddram_we       = (state == FB_WRITE);",
         "assign fb_ddram_we       = (state == FB_WRITE) || (state == WC_FLUSH);   // MEGA65 write combining"),
        ("assign fb_ddram_burstcnt = 8'd1;",
         "assign fb_ddram_burstcnt = (state == WC_FLUSH) ? {5'd0, wc_cnt} : 8'd1;   // MEGA65 write combining"),
        ("wire [5:0] vga_fb_wr_bank = vga_c4_hi ? {1'b0, vga_wr_seg[4:0]} : vga_wr_seg;",
         "wire [5:0] vga_fb_wr_bank = vga_c4_hi ? {1'b0, vga_wr_seg[4:0]} : vga_wr_seg;\n"
         "// MEGA65 write combining (z486_sources.py): a store that goes into the buffer, its byte\n"
         "// address in the framebuffer (as FB_WRITE's below) and its byte enables in the 64-bit word\n"
         "wire        wc_comb  = !wc_off && cpu_write && !shared_rgn && !w32_mmu_rgn &&\n"
         "                       (lfb_rgn || (vga_rgn && vga_fb_use && vga_chain4));\n"
         "// (written out: a function of module signals in a continuous assignment would only follow\n"
         "// its arguments in simulation)\n"
         "wire [31:0] wc_byte  = lfb_rgn ? (32'h3F80_0000 | {10'b0, cpu_addr[21] & ~w32_on, cpu_addr[20:0]}) :\n"
         "                                 (32'h3F80_0000 | {10'b0, vga_fb_wr_bank[5] & ~w32_on,\n"
         "                                                   vga_fb_wr_bank[4:0], cpu_addr[15:0]});\n"
         "wire [16:0] wc_tag   = wc_byte[21:5];\n"
         "wire  [1:0] wc_slot  = wc_byte[4:3];\n"
         "wire  [7:0] wc_bmask = cpu_addr[2] ? {cpu_be, 4'b0} : {4'b0, cpu_be};"),
        ("        w32m_req <= 0;   // MEGA65 W32i\n    end else begin",
         "        w32m_req <= 0;   // MEGA65 W32i\n"
         "        wc_valid <= 0;   // MEGA65 write combining\n"
         "        wc_be <= 32'd0;\n"
         "        wc_idle <= 4'd0;\n"
         "    end else begin"),
        ("                fb_shared <= 0;\n                if (cpu_valid && shared_rgn) begin",
         "                fb_shared <= 0;\n"
         "                if (wc_valid && !(&wc_idle)) wc_idle <= wc_idle + 4'd1;   // MEGA65 write combining\n"
         "                if (vga_accepted) begin\n"
         "                    // MEGA65 write combining: cpu_ready is up for the store just taken into\n"
         "                    // the buffer, which the CPU still shows in this clock\n"
         "                end else if (cpu_valid && wc_comb && (!wc_valid || wc_tag == wc_blk)) begin\n"
         "                    // MEGA65 write combining: into the buffer, taken in this clock\n"
         "                    vga_accepted <= 1;\n"
         "                    wc_valid <= 1;\n"
         "                    wc_blk <= wc_tag;\n"
         "                    wc_idle <= 4'd0;\n"
         "                    for (wc_b = 0; wc_b < 32; wc_b = wc_b + 1)\n"
         "                        if (wc_slot == wc_b / 8 && wc_bmask[wc_b % 8]) begin\n"
         "                            wc_data[wc_b * 8 +: 8] <= cpu_din[(wc_b % 4) * 8 +: 8];\n"
         "                            wc_be[wc_b] <= 1'b1;\n"
         "                        end\n"
         "                end else if (wc_valid && ((cpu_valid && (vga_rgn || lfb_rgn || w32_mmu_rgn ||\n"
         "                                                        shared_rgn)) || &wc_idle)) begin\n"
         "                    // MEGA65 write combining: the buffer goes first, the words it holds from\n"
         "                    // the first to the last as one burst; the access waits for it\n"
         "                    state <= WC_FLUSH;\n"
         "                    vga_busy <= 1;\n"
         "                    fb_ddram_addr <= 29'h07F0_0000 | {10'd0, wc_blk, wc_first};\n"
         "                    fb_ddram_din  <= wc_data[wc_first * 64 +: 64];\n"
         "                    fb_ddram_be   <= wc_be[wc_first * 8 +: 8];\n"
         "                    wc_pos  <= wc_first;\n"
         "                    wc_last <= wc_lastw;\n"
         "                    wc_cnt  <= {1'b0, wc_lastw} - {1'b0, wc_first} + 3'd1;\n"
         "                end else if (cpu_valid && shared_rgn) begin"),
        ("            W32_WAIT: begin   // MEGA65 W32i",
         "            WC_FLUSH:   // MEGA65 write combining: a word of the burst each time the port takes one\n"
         "                if (!fb_ddram_busy) begin\n"
         "                    if (wc_pos == wc_last) begin\n"
         "                        wc_valid <= 0;\n"
         "                        wc_be <= 32'd0;\n"
         "                        wc_idle <= 4'd0;\n"
         "                        state <= IDLE;\n"
         "                        vga_busy <= 0;\n"
         "                    end else begin\n"
         "                        wc_pos <= wc_pos + 2'd1;\n"
         "                        fb_ddram_din <= wc_data[(wc_pos + 2'd1) * 64 +: 64];\n"
         "                        fb_ddram_be  <= wc_be[(wc_pos + 2'd1) * 8 +: 8];\n"
         "                    end\n"
         "                end\n"
         "            W32_WAIT: begin   // MEGA65 W32i"),
    ],
    "z486_MiSTer/src/system.sv": [
        ("\tinput   [7:0] fast_off_sel,   // MEGA65 debug: z486's fast paths one by one (z486.sv)",
         "\tinput   [7:0] fast_off_sel,   // MEGA65 debug: z486's fast paths one by one (z486.sv)\n"
         "\tinput         wc_off,         // MEGA65 debug: framebuffer stores one by one (main_memory.sv)"),
        ("    .ram_size          (ram_size),",
         "    .ram_size          (ram_size),\n"
         "    .wc_off            (wc_off),            // MEGA65 write combining (z486_sources.py)"),
    ],
}
for _rel, _patches in WC_PATCHES.items():
    PATCHES.setdefault(_rel, []).extend(_patches)

# A read buffer for the SVGA framebuffer (2026-12-29), write combining's other half. Every CPU
# read of it was one HyperRAM read of its own, about 40 clocks (W32SPD: 6.6 MB/s in dwords, 1.67
# in bytes). The packed reads (the linear window, the chain-4 banks; one dword, not an
# instruction fetch's burst) now fetch the 32 bytes around them as one burst of 4 words and
# answer the next reads in that block from it, a clock after taking them. Coherence: a store
# that goes into the write-combining buffer goes into the read buffer too when it holds the
# block; any other store to the framebuffer (planar, wc_off, the mailbox) empties it, and so
# does every write of the W32i's accelerator (its MMU region and blits: rb_inval, system.sv). A
# read of a block the write-combining buffer has bytes of empties that first; a read of another
# block does not. HyperRAM holds 2 MB, so the tag leaves out byte address bit 21 (the ET4000AX's
# bank bit 5 folds onto the same memory in mega65.vhd). rb_off (debug, C_DEV_PC_CTL 0x0059 bit
# 9, qmon.py rb) reads every dword on its own again; dbg_fb_rd (a clock per CPU read of video
# memory) and dbg_rb_fill (per burst) feed mega65.vhd's counters (qmon.py vram). Bench:
# CORE/sim/run_main_memory_wc.sh.
RB_PATCHES = {
    "z486_MiSTer/src/memory/main_memory.sv": [
        ("    input             wc_off,           // MEGA65 debug: framebuffer stores one by one (z486_sources.py)",
         "    input             wc_off,           // MEGA65 debug: framebuffer stores one by one (z486_sources.py)\n"
         "    input             rb_off,           // MEGA65 debug: framebuffer reads one by one (z486_sources.py)\n"
         "    input             rb_inval,         // MEGA65: the W32i's accelerator wrote the framebuffer\n"
         "    output reg        dbg_fb_rd,        // MEGA65 debug: a CPU read of the framebuffer (a clock)\n"
         "    output reg        dbg_rb_fill,      // MEGA65 debug: a read-buffer burst (a clock)"),
        ("localparam WC_FLUSH = 9;   // MEGA65: the write-combining buffer as one burst (z486_sources.py)\n",
         "localparam WC_FLUSH = 9;   // MEGA65: the write-combining buffer as one burst (z486_sources.py)\n"
         "localparam RB_FILL = 10;   // MEGA65 read buffer: its burst asked for (z486_sources.py)\n"
         "localparam RB_WAIT = 11;   // MEGA65 read buffer: its 4 words coming\n"
         "localparam RB_HIT = 12;    // MEGA65 read buffer: a dword from it answered\n"),
        ("integer     wc_b;",
         "integer     wc_b;\n"
         "\n"
         "// MEGA65 read buffer (z486_sources.py): the 32 bytes the last framebuffer read fetched;\n"
         "// rb_tag is their byte address bits 20..5 (HyperRAM has 2 MB: bit 21 folds onto it)\n"
         "reg         rb_valid;\n"
         "reg  [15:0] rb_tag;\n"
         "reg [255:0] rb_data;\n"
         "reg   [1:0] rb_cnt;            // the word of the burst that comes next\n"
         "reg   [2:0] rb_want;           // the dword the read asked for"),
        ("assign fb_ddram_rd       = (state == FB_READ);",
         "assign fb_ddram_rd       = (state == FB_READ) || (state == RB_FILL);   // MEGA65 read buffer"),
        ("assign fb_ddram_burstcnt = (state == WC_FLUSH) ? {5'd0, wc_cnt} : 8'd1;   // MEGA65 write combining",
         "assign fb_ddram_burstcnt = (state == WC_FLUSH) ? {5'd0, wc_cnt} :   // MEGA65 write combining\n"
         "                           (state == RB_FILL)  ? 8'd4 : 8'd1;       // MEGA65 read buffer"),
        ("wire  [7:0] wc_bmask = cpu_addr[2] ? {cpu_be, 4'b0} : {4'b0, cpu_be};",
         "wire  [7:0] wc_bmask = cpu_addr[2] ? {cpu_be, 4'b0} : {4'b0, cpu_be};\n"
         "// MEGA65 read buffer (z486_sources.py): a read it serves (write combining's packed regions,\n"
         "// a single dword: not an instruction fetch's burst), its byte address (as FB_READ's below),\n"
         "// whether it holds the block, whether the write-combining buffer has bytes of it\n"
         "wire        rb_rd    = !rb_off && cpu_valid && !cpu_write && (cpu_burstcount <= 8'd1) &&\n"
         "                       !shared_rgn && !w32_mmu_rgn &&\n"
         "                       (lfb_rgn || (vga_rgn && vga_fb_use && vga_chain4));\n"
         "wire [31:0] rb_byte  = lfb_rgn ? (32'h3F80_0000 | {10'b0, cpu_addr[21] & ~w32_on, cpu_addr[20:0]}) :\n"
         "                                 (32'h3F80_0000 | {10'b0, vga_fb_rd_bank[5] & ~w32_on,\n"
         "                                                   vga_fb_rd_bank[4:0], cpu_addr[15:0]});\n"
         "wire        rb_hit   = rb_valid && (rb_tag == rb_byte[20:5]);\n"
         "wire        rb_wc    = wc_valid && (wc_blk[15:0] == rb_byte[20:5]);\n"
         "wire [31:0] rb_dword = rb_data[rb_byte[4:2] * 32 +: 32];"),
        ("        wc_valid <= 0;   // MEGA65 write combining\n"
         "        wc_be <= 32'd0;\n"
         "        wc_idle <= 4'd0;\n"
         "    end else begin",
         "        wc_valid <= 0;   // MEGA65 write combining\n"
         "        wc_be <= 32'd0;\n"
         "        wc_idle <= 4'd0;\n"
         "        rb_valid <= 0;   // MEGA65 read buffer\n"
         "        dbg_fb_rd <= 0;\n"
         "        dbg_rb_fill <= 0;\n"
         "    end else begin"),
        ("        vga_accepted <= 0;\n        case (state)",
         "        vga_accepted <= 0;\n"
         "        dbg_fb_rd <= 0;     // MEGA65 read buffer\n"
         "        dbg_rb_fill <= 0;\n"
         "        case (state)"),
        ("                            wc_be[wc_b] <= 1'b1;\n"
         "                        end\n"
         "                end else if (wc_valid && ((cpu_valid && (vga_rgn || lfb_rgn || w32_mmu_rgn ||\n"
         "                                                        shared_rgn)) || &wc_idle)) begin",
         "                            wc_be[wc_b] <= 1'b1;\n"
         "                        end\n"
         "                    // MEGA65 read buffer: the store's bytes in it too while it holds the block\n"
         "                    if (rb_valid && rb_tag == wc_tag[15:0])\n"
         "                        for (wc_b = 0; wc_b < 32; wc_b = wc_b + 1)\n"
         "                            if (wc_slot == wc_b / 8 && wc_bmask[wc_b % 8])\n"
         "                                rb_data[wc_b * 8 +: 8] <= cpu_din[(wc_b % 4) * 8 +: 8];\n"
         "                end else if (rb_rd && rb_hit) begin\n"
         "                    // MEGA65 read buffer: the dword from it, answered in the next clock (as an\n"
         "                    // unmapped read); the write-combining buffer's bytes are in it already\n"
         "                    vga_accepted <= 1;\n"
         "                    vga_busy <= 1;\n"
         "                    vga_dout <= rb_dword;\n"
         "                    dbg_fb_rd <= 1;\n"
         "                    state <= RB_HIT;\n"
         "                end else if (wc_valid && ((cpu_valid && (vga_rgn || lfb_rgn || w32_mmu_rgn ||\n"
         "                                                        shared_rgn) &&\n"
         "                                           !(rb_rd && !rb_wc)) || &wc_idle)) begin\n"
         "                    // (MEGA65 read buffer: not for a read of a block the buffer has no\n"
         "                    // bytes of: that burst can go first)"),
        ("                    wc_cnt  <= {1'b0, wc_lastw} - {1'b0, wc_first} + 3'd1;\n"
         "                end else if (cpu_valid && shared_rgn) begin",
         "                    wc_cnt  <= {1'b0, wc_lastw} - {1'b0, wc_first} + 3'd1;\n"
         "                end else if (rb_rd) begin\n"
         "                    // MEGA65 read buffer: the read's 32 bytes as one burst of 4 words; the\n"
         "                    // read is answered when its word comes\n"
         "                    vga_accepted <= 1;\n"
         "                    vga_busy <= 1;\n"
         "                    rb_valid <= 0;\n"
         "                    rb_tag <= rb_byte[20:5];\n"
         "                    rb_want <= rb_byte[4:2];\n"
         "                    rb_cnt <= 2'd0;\n"
         "                    fb_ddram_addr <= {rb_byte[31:5], 2'b00};\n"
         "                    dbg_fb_rd <= 1;\n"
         "                    dbg_rb_fill <= 1;\n"
         "                    state <= RB_FILL;\n"
         "                end else if (cpu_valid && shared_rgn) begin"),
        ("                if (!fb_ddram_busy) state <= FB_READ_WAIT;",
         "                if (!fb_ddram_busy) begin\n"
         "                    state <= FB_READ_WAIT;\n"
         "                    if (!fb_shared) dbg_fb_rd <= 1;   // MEGA65 read buffer: counted\n"
         "                end"),
        ("            W32_WAIT: begin   // MEGA65 W32i",
         "            RB_FILL:   // MEGA65 read buffer: rd held until the port takes the burst\n"
         "                if (!fb_ddram_busy) state <= RB_WAIT;\n"
         "            RB_WAIT:   // MEGA65 read buffer: the 4 words in order, the read's answered as it comes\n"
         "                if (fb_ddram_dout_ready) begin\n"
         "                    rb_data[rb_cnt * 64 +: 64] <= fb_ddram_dout;\n"
         "                    if (rb_cnt == rb_want[2:1]) begin\n"
         "                        vga_dout <= rb_want[0] ? fb_ddram_dout[63:32] : fb_ddram_dout[31:0];\n"
         "                        vga_dout_ready <= 1;\n"
         "                    end\n"
         "                    rb_cnt <= rb_cnt + 2'd1;\n"
         "                    if (rb_cnt == 2'd3) begin\n"
         "                        rb_valid <= 1;\n"
         "                        state <= IDLE;\n"
         "                        vga_busy <= 0;\n"
         "                    end\n"
         "                end\n"
         "            RB_HIT: begin   // MEGA65 read buffer\n"
         "                vga_dout_ready <= 1;\n"
         "                state <= IDLE;\n"
         "                vga_busy <= 0;\n"
         "            end\n"
         "            W32_WAIT: begin   // MEGA65 W32i"),
        ("            default: ;\n        endcase\n    end\nend\n",
         "            default: ;\n"
         "        endcase\n"
         "        // MEGA65 read buffer: emptied by a store past it, the accelerator's writes, rb_off\n"
         "        if (state == FB_WRITE || rb_inval || rb_off) rb_valid <= 0;\n"
         "    end\n"
         "end\n"),
    ],
    "z486_MiSTer/src/system.sv": [
        ("\tinput         wc_off,         // MEGA65 debug: framebuffer stores one by one (main_memory.sv)",
         "\tinput         wc_off,         // MEGA65 debug: framebuffer stores one by one (main_memory.sv)\n"
         "\tinput         rb_off,         // MEGA65 debug: framebuffer reads one by one (main_memory.sv)\n"
         "\toutput        dbg_fb_rd,      // MEGA65 debug: a CPU read of the framebuffer (a clock)\n"
         "\toutput        dbg_rb_fill,    // MEGA65 debug: a read-buffer burst (a clock)"),
        ("    .wc_off            (wc_off),            // MEGA65 write combining (z486_sources.py)",
         "    .wc_off            (wc_off),            // MEGA65 write combining (z486_sources.py)\n"
         "    .rb_off            (rb_off),            // MEGA65 read buffer (z486_sources.py)\n"
         "    .rb_inval          (w32a_ddram_we && !w32a_ddram_busy),   // an accelerator write taken\n"
         "    .dbg_fb_rd         (dbg_fb_rd),\n"
         "    .dbg_rb_fill       (dbg_rb_fill),"),
    ],
}
for _rel, _patches in RB_PATCHES.items():
    PATCHES.setdefault(_rel, []).extend(_patches)

# The IDE channels' missing slave (2026-12-29, issue 13). ide.v keeps one task file and status for
# both drives and knows which are there (present, set by pc_mgmt.vhd and pc_cdrom.vhd: the master
# only, on both channels), but with the slave selected it answered with the master's registers
# and status (ready, writable) and took its commands, which pc_mgmt/pc_cdrom aborted. NetBSD's
# wdc probe kept such a drive, its pre-ATA fallback made it a 68 MB "ST506" (1024 x 8 x 17) and
# every read of it failed. Now a drive that is not there reads 00h in registers 1-5, the status
# and the alternate status (an ATA-3 master answering for a missing slave; QEMU does the same),
# and a command written while it is selected is not taken, except EXECUTE DEVICE DIAGNOSTIC. The
# Bochs BIOS's probe then sees no echo of its 55h/AAh and stops there (it read cylinder FFFFh
# after a reset before). Benches: CORE/sim/run_disks.sh (tb_ide, tb_cdrom).
IDE_PATCHES = {
    "z486_MiSTer/src/soc/ide.v": [
    ("assign drive_en = present;\n",
     "assign drive_en = present;\n"
     "\n"
     "// MEGA65 (z486_sources.py): a drive that is not there (the slave, on both channels) reads\n"
     "// 00h in its task file and status, as an ATA-3 master answers for a missing slave (and as\n"
     "// QEMU), and a command written while it is selected is not taken, except EXECUTE DEVICE\n"
     "// DIAGNOSTIC (the master runs that for the channel). Before, the slave showed the master's\n"
     "// registers and status (ready, writable) and aborted IDENTIFY: NetBSD took it for a pre-ATA\n"
     "// disk, a 68 MB \"ST506\" of 1024 x 8 x 17 that no read reached (issue 13).\n"
     "wire sel_absent = ~present[drv_addr[4]];\n"
     "wire cmd_wr     = io_wr && io_address == 7 && !(sel_absent && io_writedata[7:0] != 8'h90);\n"),
    ("                   1: io_readdata <= error;\n"
     "                   2: io_readdata <= (hob ? sector_count[15:8] : sector_count[7:0] );\n"
     "                   3: io_readdata <= (hob ? sector[15:8]       : sector[7:0]       );\n"
     "                   4: io_readdata <= (hob ? cylinder[23:16]    : cylinder[7:0]     );\n"
     "                   5: io_readdata <= (hob ? cylinder[31:24]    : cylinder[15:8]    );\n"
     "                   6: io_readdata <= drv_addr;\n"
     "                   7: io_readdata <= status;\n"
     "                  14: io_readdata <= status;\n",
     "                   1: io_readdata <= sel_absent ? 32'd0 : error;   // MEGA65: sel_absent\n"
     "                   2: io_readdata <= sel_absent ? 32'd0 : (hob ? sector_count[15:8] : sector_count[7:0] );\n"
     "                   3: io_readdata <= sel_absent ? 32'd0 : (hob ? sector[15:8]       : sector[7:0]       );\n"
     "                   4: io_readdata <= sel_absent ? 32'd0 : (hob ? cylinder[23:16]    : cylinder[7:0]     );\n"
     "                   5: io_readdata <= sel_absent ? 32'd0 : (hob ? cylinder[31:24]    : cylinder[15:8]    );\n"
     "                   6: io_readdata <= drv_addr;\n"
     "                   7: io_readdata <= sel_absent ? 32'd0 : status;\n"
     "                  14: io_readdata <= sel_absent ? 32'd0 : status;\n"),
    ("    else if(io_wr && io_address == 7)        cmd <= io_writedata[7:0];\n",
     "    else if(cmd_wr)                          cmd <= io_writedata[7:0];   // MEGA65: cmd_wr\n"),
    ("    else if(io_wr && io_address == 7)        status <= 8'h80;\n",
     "    else if(cmd_wr)                          status <= 8'h80;   // MEGA65: cmd_wr\n"),
    ("    else if(io_wr && io_address == 7)        io_wait <= use_wait;\n",
     "    else if(cmd_wr)                          io_wait <= use_wait;   // MEGA65: cmd_wr\n"),
    ("    else if(io_wr && io_address == 7)        request <= 3'b100;\n",
     "    else if(cmd_wr)                          request <= 3'b100;   // MEGA65: cmd_wr\n"),
    ("    else if((io_read | io_wr) && io_address == 7)                                  irq <= 1'b0;\n",
     "    else if((io_read && io_address == 7) || cmd_wr)                                irq <= 1'b0;   // MEGA65: cmd_wr\n"),
    ],
}
for _rel, _patches in IDE_PATCHES.items():
    PATCHES.setdefault(_rel, []).extend(_patches)

# The PC memory window (2027-01-02, qmon.py "mem"): pcmem_port.sv (z486_mega65.sv) shares the
# SDRAM's port 1 with the ISA DMA and sends the window's writes into the DMA's snoop: the L1
# caches and the branch-target buffer drop the line as for a DMA write. The window owns the port
# for its write and HOLD clocks after it, so a DMA write never lands while the snoop shows the
# window's address; the DMA's own snoop is as before.
MEMWIN_PATCHES = {
    "z486_MiSTer/src/system.sv": [
        ("    output        ext_mem1_write,\n",
         "    output        ext_mem1_write,\n"
         "    input  [31:0] ext_mem1_snoop_addr,   // MEGA65 (z486_sources.py): the PC memory window's\n"
         "    input         ext_mem1_snoop_valid,  // write on port 1 (pcmem_port.sv), snooped as DMA's\n"),
        ("assign dma_snoop_addr = {8'h0, dma_held_addr};\n",
         "assign dma_snoop_addr = ext_mem1_snoop_valid ? ext_mem1_snoop_addr   // MEGA65 (z486_sources.py)\n"
         "                                             : {8'h0, dma_held_addr};\n"),
        ("assign dma_snoop_valid = boot_done && dma_held_valid && dma_held_wr;\n",
         "assign dma_snoop_valid = boot_done && ((dma_held_valid && dma_held_wr) ||\n"
         "                                      ext_mem1_snoop_valid);   // MEGA65 (z486_sources.py)\n"),
    ],
}
for _rel, _patches in MEMWIN_PATCHES.items():
    PATCHES.setdefault(_rel, []).extend(_patches)


def _manifest(path, base, skip=None):
    out = []
    for line in open(os.path.join(ROOT, path)):
        line = line.strip()
        if not line or line.startswith("#") or (skip and line.startswith(skip)):
            continue
        out.append(os.path.join(base, line))
    return out


def sources():
    """The z486 sources in compile order, as paths relative to the repository root."""
    cpu = _manifest("z486/boards/common/rtl_sources.f", "z486", skip="boards/common/")
    pc = _manifest("ooc/pc_sources.f", "z486_MiSTer")
    return cpu + pc + EXTRA + MT32


def needs_patch(rel):
    return rel in PATCHES or rel in TRANSFORMS or \
        bool(NETTYPE_NONE.search(open(os.path.join(ROOT, rel), errors="replace").read()))


def project_path(rel):
    """Where Vivado reads the file from, relative to the repository root."""
    return os.path.join("CORE", "gen", rel) if needs_patch(rel) else rel


def write_patched():
    count = 0
    for rel in sources():
        if not needs_patch(rel):
            continue
        text = open(os.path.join(ROOT, rel), errors="replace").read()
        dst = os.path.join(GEN, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        new = NETTYPE_NONE.sub("`default_nettype wire", text)
        if rel in TRANSFORMS:
            new = TRANSFORMS[rel](new)
        for old, rep in PATCHES.get(rel, []):
            if new.count(old) != 1:
                sys.exit("%s: the patch no longer applies: %s" % (rel, old))
            new = new.replace(old, rep)
        if not os.path.exists(dst) or open(dst, errors="replace").read() != new:
            open(dst, "w").write(new)
        count += 1
    return count


if __name__ == "__main__":
    missing = [f for f in sources() if not os.path.exists(os.path.join(ROOT, f))]
    if missing:
        sys.exit("missing sources (git submodule update --init?): " + ", ".join(missing))
    print("z486 sources: %d, patched copies in CORE/gen: %d" % (len(sources()), write_patched()))

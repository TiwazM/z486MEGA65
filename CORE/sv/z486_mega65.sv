// z486 PC for MEGA65: z486_MiSTer's system.sv and SDRAM backend, wired for the M2M shell.
//
// This replaces the parts of z486_mister.sv (the MiSTer top level) that are not MiSTer-only:
//   * system.sv (CPU, chipset, VGA/ET4000, OPL3/SB, IDE, floppy) with the same parameters
//   * split_sdram_backend.sv on the R6's SDRAM (IS42S16320F, 64 MB: sdram_size 2'd2); the R6
//     has DQM pins, so HAS_DQM = 1 (MiSTer's modules have none)
//   * a 256 KB second-level cache between the CPU's memory port and the SDRAM (guest_l2.sv,
//     after MegaMac's), which MiSTer has not
//   * the SVGA framebuffer descriptor (z486_mister.sv, MISTER_FB / MISTER_FB_PALETTE)
//   * the audio mix (SB Pro mixer volumes, OPL, speaker, CD-DA; no CMS), and a Roland MT-32
//     behind the MPU-401 (mt32_z486.sv: Rollin' Llama's machine) where MiSTer has its mt32-pi
//   * the video stream for M2M: positive syncs (video_cleaner) and separate H/V blanks that
//     cover the syncs; system.sv only gives a display enable
//
// The ddram_* port is MiSTer's DDR3 port (64-bit words, clk_sys): the boot image and the SVGA
// framebuffer. mega65.vhd maps it into HyperRAM. fb_base_o is still a DDR3 address.
//
// The PS/2 keyboard and mouse lines, the game port's joystick and the mgmt bus of ide.v /
// floppy.v come from mega65.vhd.

`default_nettype none

module z486_mega65 #(
    parameter int CLK_HZ = 64_000_000
) (
    input  wire        clk_sys,
    input  wire        clk_audio,          // 24.576 MHz (OPL3, SB)
    input  wire        clk_sdram,          // clk_sys's frequency, the SDRAM's phase (clk.vhd)
    input  wire        clk_mt32,           // 47.143 MHz: the MT-32's CPU (clk.vhd, mt32_z486.sv)
    input  wire        reset,              // asynchronous to clk_sys

    // Video (clk_sys, CE per pixel)
    output wire        video_ce,
    output wire  [7:0] video_r,
    output wire  [7:0] video_g,
    output wire  [7:0] video_b,
    output wire        video_hs,           // active high
    output wire        video_vs,           // active high
    output wire        video_hblank,       // covers video_hs
    output wire        video_vblank,       // covers video_vs

    // SVGA framebuffer descriptor and palette (clk_sys, MiSTer's FB_* semantics)
    output reg         fb_en,
    output reg  [11:0] fb_width,
    output reg  [11:0] fb_height,
    output reg   [4:0] fb_format,
    output reg  [31:0] fb_base,            // DDR3 byte address
    output reg  [13:0] fb_stride,
    output wire  [7:0] fb_pal_a,
    output wire [23:0] fb_pal_d,
    output wire        fb_pal_wr,
    output reg         scaler_16bpp,       // the scaler keeps this picture at 16bpp (below)

    // MiSTer DDR3 port (clk_sys): boot image and SVGA framebuffer
    input  wire        ddram_busy,
    output wire  [7:0] ddram_burstcnt,
    output wire [28:0] ddram_addr,
    input  wire [63:0] ddram_dout,
    input  wire        ddram_dout_ready,
    output wire        ddram_rd,
    output wire [63:0] ddram_din,
    output wire  [7:0] ddram_be,
    output wire        ddram_we,

    // SDRAM (R6: IS42S16320F)
    output wire        sdram_clk,
    output wire        sdram_cke,
    output wire [12:0] sdram_a,
    output wire  [1:0] sdram_ba,
    inout  wire [15:0] sdram_dq,
    output wire        sdram_dqml,
    output wire        sdram_dqmh,
    output wire        sdram_ncs,
    output wire        sdram_ncas,
    output wire        sdram_nras,
    output wire        sdram_nwe,

    // Audio (clk_audio)
    output reg  [15:0] audio_l,
    output reg  [15:0] audio_r,

    // Floppy / IDE management bus (clk_sys), MiSTer's HPS side of ide.v and floppy.v
    input  wire [15:0] mgmt_address,
    input  wire        mgmt_read,
    output wire [15:0] mgmt_readdata,
    input  wire        mgmt_write,
    input  wire [15:0] mgmt_writedata,
    output wire  [1:0] fdd_request,
    output wire  [1:0] fdd_motor,          // floppy.v: the DOR's motor bits, B: A: (drive sounds)
    output wire        fdd_sel,            // the selected floppy drive
    output wire [15:0] fdd_cyl,            // B:'s and A:'s head cylinders
    input  wire  [1:0] fdd_chg_en,         // B:, A: is the internal drive: DIR bit 7 from fdd_chg
    input  wire  [1:0] fdd_chg,            // its disk change line
    input  wire        fdd_real_speed,     // the images at a real drive's speed (floppy.v real_speed)
    input  wire  [1:0] fdd_wp,             // write protected (the internal drive's tab)
    output wire  [2:0] ide0_request,
    output wire  [2:0] ide1_request,

    // PS/2 lines (clk_sys): *_in = the device's lines, *_out = the controller's
    input  wire        ps2_kbd_clk_in,
    input  wire        ps2_kbd_data_in,
    output wire        ps2_kbd_clk_out,
    output wire        ps2_kbd_data_out,
    input  wire        ps2_mouse_clk_in,
    input  wire        ps2_mouse_data_in,
    output wire        ps2_mouse_clk_out,
    output wire        ps2_mouse_data_out,

    // The game port (201h): joystick 1, digital, active high (MiSTer's layout: 0 right, 1 left,
    // 2 down, 3 up, 4..7 buttons 1..4); a 4-button joystick, joystick 2 absent
    input  wire  [7:0] joy_dig,
    input  wire [15:0] joy_ana,            // its axes from the ramp (mega65.vhd, joy_ramp.vhd):
                                           // {y, x} signed, 0 = centre (then the directions)
    input  wire        joy_off,            // joystick 1 absent too: the game port reads FFh
    input  wire        joy_count,          // the axes count 201h reads (MiSTer's "Count 6+256")
                                           // instead of time (the IBM formula): the menu's Timing

    input  wire        sb_enable,          // the Sound Blaster 16 is there at 220h (the menu's Sound)
    input  wire        mt32_enable,        // the MT-32 is behind the MPU-401 (the menu's Sound)
    input  wire  [1:0] mt32_vol,           // its level in the output: 0 full, 1 -6 dB, 2 -12 dB
    input  wire        mt32_clean,         // 1: its LA32's plain sum, 0: the real DAC's bit order

    // The MT-32's ROMs from QNICE (mega65.vhd's C_DEV_PC_MT32, clk_sys): one 16-bit word at a
    // time, {byte 2i+1, byte 2i} of the file: the control ROM's word mt32_ld_addr[14:0]
    // (mt32_ld_crom) or the PCM ROM's (mt32_z486.sv's block RAM); then mt32_roms_ok
    input  wire        mt32_ld_valid,
    output wire        mt32_ld_ready,
    input  wire        mt32_ld_crom,
    input  wire [18:0] mt32_ld_addr,
    input  wire [15:0] mt32_ld_data,
    input  wire        mt32_roms_ok,       // the ROMs are in: the machine may run
    input  wire        mt32_cm,            // the module: 0 the MT-32, 1 the CM-32L (set by QNICE
                                           // with the control ROM, while mt32_roms_ok is 0)
    input  wire        mt32_sfx,           // the CM-32L's sound effects are in HyperRAM 0x600000
    // the MT-32's HyperRAM reads (mega65.vhd mt32_hrarb; clk_sys): one 64-bit word at a time
    output wire        mt32_hr_req,        // held until mt32_hr_acc
    output wire [19:0] mt32_hr_addr,       // HyperRAM, 64-bit words
    input  wire        mt32_hr_acc,
    input  wire        mt32_hr_val,        // the word is on mt32_hr_data (a pulse)
    input  wire [63:0] mt32_hr_data,

    input  wire        cpu_slow,           // the CPU at 33 MHz (z486's throttle), else full speed
    input  wire        video_f60,          // every VGA mode retimed to 60 Hz (MiSTer's default);
                                           // 0 = the VGA's own timing (the menu's "Refresh")
    input  wire  [5:0] boot_cfg,           // the BIOS's boot order (the menu's "Boot"): rtc.v
                                           // CMOS 3Dh/38h, 2 bits a place, 1st in [1:0]: 0 floppy
                                           // with a disk else hard disk, 1 floppy, 2 hard disk,
                                           // 3 CD-ROM (El Torito)
    input  wire  [1:0] ram_size,           // 0/1/2/3 = 16/32/64/128 MB; the R6 has 64 MB

    // The L2 cache (guest_l2.sv; clk_sys): on (a 0 -> 1 empties it first), and its line fills
    // from the cache and from the SDRAM
    input  wire        l2_enable,
    input  wire        cache_off,          // z486's L1 caches off (every access uncached)
    input  wire  [7:0] fast_off_sel,       // debug: z486's fast paths one by one (z486.sv)
    input  wire        wc_off,             // debug: framebuffer stores one by one (main_memory.sv)
    input  wire        rb_off,             // debug: framebuffer reads one by one (main_memory.sv)
    // the PC memory window (pc_memwin.vhd, crossed to clk_sys; pcmem_port.sv below): requests
    // {seq, armed, write, byte, address, data} and the echo {seq, status, data}
    input  wire [47:0] memwin_req,
    output wire [20:0] memwin_echo,
    output wire        dbg_fb_rd,          // debug: a CPU read of the framebuffer (a clock)
    output wire        dbg_rb_fill,        // debug: a read-buffer burst of 32 bytes (a clock)
    input  wire        sb_mixer_reset,     // the SB16 mixer to its reset levels (a clock: the menu)
    input  wire        sb_take_starved,    // a new Sound Blaster DMA command takes over a starved
                                           // transfer at once (sound_dsp.v, z486_sources.py)
    input  wire        inta_hold,          // the PIC holds its vector from the first INTA
                                           // (pic.v, pic_inta_bridge.sv, z486_sources.py)
    output wire [31:0] l2_hits,
    output wire [31:0] l2_misses,

    // Debug (clk_sys): system.sv's boot and POST state, the CPU's CS:EIP, and the bytes of its
    // debug port (the BIOS's port 0x402 and the stall watchdog's messages)
    output wire  [2:0] dbg_boot_stage,     // 1 copying, 2-3 reading HyperRAM, 4 copied, 5 running
    output wire        dbg_bios_loaded,
    output wire        dbg_vga_sig_checked,
    output wire        dbg_vga_sig_bad,
    output wire        dbg_first_instr,    // the CPU executed F000:FFF0
    output wire  [7:0] dbg_post_code,      // the last write to port 0x80 or 0x190
    output wire        dbg_post_write,
    output wire        vga_dblscan,        // the VGA repeats each row: 200/240-line modes (crt_post's
                                           // TV scanlines pair the lines only then)
    output wire        dbg_cpu_pe,
    output wire [15:0] dbg_cpu_cs,
    output wire [31:0] dbg_cpu_eip,
    output wire  [7:0] dbg_log_byte,
    output wire        dbg_log_we,
    output wire        dbg_mem_busy,       // the SDRAM controller (initialization, refresh)
    output wire [23:0] dbg_io_rd,          // the last I/O read: port, byte (z486_sources.py)
    output wire [23:0] dbg_io_wr,          // the last I/O write: port, byte
    output wire  [1:0] dbg_sb_req,         // the Sound Blaster's DMA requests: 16-bit, 8-bit
    output wire        dbg_sb_irq,         // the Sound Blaster's IRQ
    output wire        dbg_io_rd_stb,      // dbg_io_rd / dbg_io_wr hold a new access
    output wire        dbg_io_wr_stb,
    output wire        dbg_sb_cmd_wait,    // the Sound Blaster holds a new DMA command back
    output wire        dbg_sb_smp_stb,     // the Sound Blaster took a DMA output sample:
    output wire [15:0] dbg_sb_smp_dif,     // its distance from the one before (left channel),
    output wire [15:0] dbg_sb_smp_pos,     // its index in the DSP's block
    output wire        dbg_sb_out_stb,     // the DSP's output (left) changed (before sb_soft's
    output wire [15:0] dbg_sb_out_dif,     // stage): by how much, and why (0 a DMA sample,
    output wire  [1:0] dbg_sb_out_why,     // 1 held at 0, 2 direct output or ADPCM)
    input  wire        sb_soft,            // the DSP's output stage on (main clock)
    output wire [47:0] dbg_pic,            // the PICs: IRR, ISR, IMR of the master, the slave
    output wire [15:0] dbg_irq,            // the IRQ lines into them
    output wire [15:0] dbg_mt32,           // the MT-32's state (mt32_z486.sv status; clk_mt32)
    output wire [31:0] dbg_mt32_diag,      // its engine's frames repeated, ticks dropped (clk_audio)
    output wire [15:0] dbg_ps2,            // the 8042: IRQs, output buffer, enables, states
    output wire [15:0] dbg_ps2_fifo,       // the bytes in its mouse and keyboard FIFOs
    output wire [15:0] dbg_inta_bad,       // INTAs the PIC acknowledged with another vector
    output wire [15:0] dbg_inta_last,      // the last one: the CPU's vector, the PIC's

    // The NE2000 (ne2000_z486.sv in system.sv: 300h, IRQ 10) and eth_port.vhd's MAC streams
    // (eth_clk50); the menu's "Network card" switches it
    input  wire        ne2k_enable,
    input  wire [47:0] ne2k_mac,           // the station address (from the FPGA's DNA)

    // the menu's "ET4000/W32i": the VGA is a Tseng ET4000/W32i (CORE/sv/w32, z486_sources.py)
    input  wire        w32_on,
    output wire [31:0] dbg_w32,            // its CR30, CR36, the GENDAC's depth, the sprite and window
    // its sprite (hardware cursor) for the scaler (w32_sprite.sv; ascal's spr_*, clk_sys): the
    // image RAM's writes and the register bundle with its toggle
    output wire        spr_wr,
    output wire  [8:0] spr_a,
    output wire [63:0] spr_dw,
    output wire [41:0] spr_regs,
    output wire        spr_tog,
    input  wire        eth_clk50,
    input  wire        eth_rst50,
    input  wire        eth_rx_start,
    input  wire        eth_rx_valid,
    input  wire  [7:0] eth_rx_byte,
    input  wire        eth_rx_end,
    input  wire        eth_rx_ok,
    output wire        eth_tx_start,
    output wire [10:0] eth_tx_len,
    input  wire [10:0] eth_tx_addr,
    output wire  [7:0] eth_tx_data,
    input  wire        eth_tx_busy,

    // CD audio (pc_cdrom.vhd's cd_audio, clk_sys, 44.1 kHz): mixed with the SB Pro mixer's CD
    // volume, as z486_mister.sv mixes cdda.v's
    input  wire [15:0] cd_l,
    input  wire [15:0] cd_r
);

// 16 KB + 16 KB L1 (set bits 8; z486_mister.sv's build has 8 KB + 8 KB, set bits 7),
// critical-word-first line reads, x87 on, no CMS
localparam DCACHE_SET_BITS  = 8;
localparam DCACHE_LINE_WRAP = 1'b1;
localparam ICACHE_SET_BITS  = 8;
localparam ENABLE_X87       = 1'b1;
localparam ENABLE_CMS       = 1'b0;

// ------------------------------------------------------------------------------------------
// Reset: the input, plus the keyboard controller's 0xFE reset (MiSTer routes it through the
// HPS), synchronized to clk_sys
// ------------------------------------------------------------------------------------------

wire       software_reset;
reg  [3:0] soft_reset_cnt = 4'd0;
(* ASYNC_REG = "TRUE" *) reg [1:0] reset_meta = 2'b11;
reg  [2:0] reset_sync = 3'b111;

always @(posedge clk_sys) begin
    reset_meta <= {reset_meta[0], reset};
    if (reset_meta[1])
        soft_reset_cnt <= 4'd0;
    else if (software_reset)
        soft_reset_cnt <= 4'hF;
    else if (|soft_reset_cnt)
        soft_reset_cnt <= soft_reset_cnt - 4'd1;
    reset_sync <= {reset_sync[1:0], reset_meta[1] | (|soft_reset_cnt)};
end

wire core_reset = reset_sync[2];

// ------------------------------------------------------------------------------------------
// System RAM: the SDRAM backend
// ------------------------------------------------------------------------------------------

wire        guest_mem_busy;
// system.sv's memory port (the CPU's), before the L2 cache
wire [31:0] cpu_mem0_addr;
wire [31:0] cpu_mem0_din;
wire [31:0] cpu_mem0_dout;
wire        cpu_mem0_resp_valid;
wire  [3:0] cpu_mem0_be;
wire  [7:0] cpu_mem0_burstcount;
wire        cpu_mem0_line_read;
wire        cpu_mem0_ready;
wire        cpu_mem0_valid;
wire        cpu_mem0_write;
// the SDRAM's port 0, after the L2 cache
wire [31:0] guest_mem0_addr;
wire [31:0] guest_mem0_din;
wire [31:0] guest_mem0_dout;
wire        guest_mem0_resp_valid;
wire  [3:0] guest_mem0_be;
wire  [7:0] guest_mem0_burstcount;
wire        guest_mem0_line_read;
wire        guest_mem0_ready;
wire        guest_mem0_valid;
wire        guest_mem0_write;
wire [31:0] guest_mem1_addr;
wire [31:0] guest_mem1_din;
wire [31:0] guest_mem1_dout;
wire        guest_mem1_resp_valid;
wire  [3:0] guest_mem1_be;
wire  [7:0] guest_mem1_burstcount;
wire        guest_mem1_ready;
wire        guest_mem1_valid;
wire        guest_mem1_write;
// system.sv's port 1 (the ISA DMA) before pcmem_port, which shares the SDRAM's port 1 with the
// PC memory window (qmon.py's "mem": the QNICE's C_DEV_PC_MEM / C_DEV_PC_MEMB, pc_memwin.vhd)
wire [31:0] sys_mem1_addr;
wire [31:0] sys_mem1_din;
wire [31:0] sys_mem1_dout;
wire        sys_mem1_resp_valid;
wire  [3:0] sys_mem1_be;
wire  [7:0] sys_mem1_burstcount;
wire        sys_mem1_ready;
wire        sys_mem1_valid;
wire        sys_mem1_write;
wire [31:0] memwin_snoop_addr;
wire        memwin_snoop_valid;

pcmem_port memwin_port (
    .clk            (clk_sys),
    .reset          (core_reset),
    .req            (memwin_req),
    .echo           (memwin_echo),
    .sys_valid      (sys_mem1_valid),
    .sys_write      (sys_mem1_write),
    .sys_addr       (sys_mem1_addr),
    .sys_din        (sys_mem1_din),
    .sys_be         (sys_mem1_be),
    .sys_burstcount (sys_mem1_burstcount),
    .sys_ready      (sys_mem1_ready),
    .sys_resp_valid (sys_mem1_resp_valid),
    .sys_dout       (sys_mem1_dout),
    .mem_valid      (guest_mem1_valid),
    .mem_write      (guest_mem1_write),
    .mem_addr       (guest_mem1_addr),
    .mem_din        (guest_mem1_din),
    .mem_be         (guest_mem1_be),
    .mem_burstcount (guest_mem1_burstcount),
    .mem_ready      (guest_mem1_ready),
    .mem_resp_valid (guest_mem1_resp_valid),
    .mem_dout       (guest_mem1_dout),
    .snoop_addr     (memwin_snoop_addr),
    .snoop_valid    (memwin_snoop_valid)
);

// The L2 cache between the CPU's port and the SDRAM's port 0; DMA writes (port 1) drop lines.
// Its size: L2_IDX 14 = 256 KB (69 block RAMs), 13 = 128 KB, 12 = 64 KB; 0 = none (every
// request passes through, as with `qmon.py l2 off`; the unused RAMs are trimmed). 0 since
// 2026-11-17: its 69 block RAMs hold the GUS's second 256 KB instead (Quake 7.8 fps without
// it, 7.9 with; Dr. Hardware's RAM average 25.3 MB/s, 32.4 with); the MT32 branch took the
// GUS out: the 69 are free again
localparam int L2_IDX = 0;

guest_l2 #(
    .IDX_BITS(L2_IDX != 0 ? L2_IDX : 4)
) l2 (
    .clk          (clk_sys),
    .reset        (core_reset),
    .enable       (L2_IDX != 0 && l2_enable),
    .u_valid      (cpu_mem0_valid),
    .u_ready      (cpu_mem0_ready),
    .u_write      (cpu_mem0_write),
    .u_addr       (cpu_mem0_addr),
    .u_din        (cpu_mem0_din),
    .u_be         (cpu_mem0_be),
    .u_burstcount (cpu_mem0_burstcount),
    .u_line_read  (cpu_mem0_line_read),
    .u_dout       (cpu_mem0_dout),
    .u_resp_valid (cpu_mem0_resp_valid),
    .d_valid      (guest_mem0_valid),
    .d_ready      (guest_mem0_ready),
    .d_write      (guest_mem0_write),
    .d_addr       (guest_mem0_addr),
    .d_din        (guest_mem0_din),
    .d_be         (guest_mem0_be),
    .d_burstcount (guest_mem0_burstcount),
    .d_line_read  (guest_mem0_line_read),
    .d_dout       (guest_mem0_dout),
    .d_resp_valid (guest_mem0_resp_valid),
    .dma_we       (guest_mem1_valid && guest_mem1_ready && guest_mem1_write),
    .dma_addr     (guest_mem1_addr),
    .hits         (l2_hits),
    .misses       (l2_misses)
);

split_sdram_backend #(
    .FREQ(CLK_HZ),
    .HAS_DQM(1'b1),
    .FAST_GRADE(1'b1)
) guest_memory (
    .clk(clk_sys),
    .reset(core_reset),
    .refresh_allowed(1'b1),
    .sdram_size(ram_size),
    .busy(guest_mem_busy),
    .mem0_valid(guest_mem0_valid),
    .mem0_ready(guest_mem0_ready),
    .mem0_write(guest_mem0_write),
    .mem0_addr(guest_mem0_addr),
    .mem0_din(guest_mem0_din),
    .mem0_dout(guest_mem0_dout),
    .mem0_resp_valid(guest_mem0_resp_valid),
    .mem0_be(guest_mem0_be),
    .mem0_burstcount(guest_mem0_burstcount),
    .mem0_wrap(guest_mem0_line_read),
    .mem1_valid(guest_mem1_valid),
    .mem1_ready(guest_mem1_ready),
    .mem1_write(guest_mem1_write),
    .mem1_addr(guest_mem1_addr),
    .mem1_din(guest_mem1_din),
    .mem1_dout(guest_mem1_dout),
    .mem1_resp_valid(guest_mem1_resp_valid),
    .mem1_be(guest_mem1_be),
    .mem1_burstcount(guest_mem1_burstcount),
    .sdram_dq(sdram_dq),
    .sdram_a(sdram_a),
    .sdram_ba(sdram_ba),
    .sdram_dqm({sdram_dqmh, sdram_dqml}),
    .sdram_nwe(sdram_nwe),
    .sdram_nras(sdram_nras),
    .sdram_ncas(sdram_ncas),
    .sdram_ncs(sdram_ncs),
    .sdram_cke(sdram_cke)
);

// The SDRAM clock, forwarded through an ODDR: clk_sdram is clk_sys at 292.5 degrees, the
// middle of the window measured on an R6 (clk.vhd; MiSTer's PLL uses 180 at 85 MHz), plus a fine
// phase QNICE can set to measure it again.
ODDR #(
    .DDR_CLK_EDGE("SAME_EDGE"),
    .INIT(1'b0),
    .SRTYPE("SYNC")
) sdram_clk_oddr (
    .Q(sdram_clk),
    .C(clk_sdram),
    .CE(1'b1),
    .D1(1'b1),
    .D2(1'b0),
    .R(1'b0),
    .S(1'b0)
);

assign dbg_mem_busy = guest_mem_busy;

// ------------------------------------------------------------------------------------------
// The PC
// ------------------------------------------------------------------------------------------

wire        core_ce_pixel;
wire        core_de;
wire        core_hs;
wire        core_vs;
wire  [7:0] core_r;
wire  [7:0] core_g;
wire  [7:0] core_b;

wire [19:0] vga_start_addr;
wire  [8:0] vga_width;
wire [10:0] vga_height;
wire  [8:0] vga_stride;
wire  [3:0] vga_flags;
wire        vga_off;
wire        vga_565;      // the HiColor DAC is in 16-bit 565 (vga.v's DAC registers, z486_sources.py)
wire        vga_dac24;    // the HiColor DAC is in 24-bit mode (the same)
wire  [7:0] vga_pal_a;
wire [17:0] vga_pal_d;
wire        vga_pal_we;

wire  [8:0] sample_cms_l;
wire  [8:0] sample_cms_r;
wire [15:0] sample_sb_l;
wire [15:0] sample_sb_r;
wire        sample_sb_new;     // toggles with each sample the DSP outputs (clk_audio)
wire        sample_sb_mute;    // the DSP holds its output at 0 (clk_audio)
wire [15:0] sample_opl_l;
wire [15:0] sample_opl_r;
wire        mpu_tx;            // the MPU-401's MIDI out at 330h (31250 baud): the MT-32's in
wire        speaker_out;
wire        sbp;
wire  [4:0] vol_master_l;
wire  [4:0] vol_master_r;
wire  [4:0] vol_voice_l;
wire  [4:0] vol_voice_r;
wire  [4:0] vol_cd_l;
wire  [4:0] vol_cd_r;
wire  [4:0] vol_midi_l;
wire  [4:0] vol_midi_r;
wire  [4:0] vol_line_l;
wire  [4:0] vol_line_r;
wire  [1:0] vol_spk;
wire  [4:0] vol_en;

// system.sv's DDR3 port (the boot image, the CPU's framebuffer accesses) and the W32i's sprite
// registers, for w32_arb / w32_sprite (after the framebuffer descriptor)
wire        sys_ddram_busy;
wire  [7:0] sys_ddram_burstcnt;
wire [28:0] sys_ddram_addr;
wire        sys_ddram_dout_ready;
wire        sys_ddram_rd;
wire [63:0] sys_ddram_din;
wire  [7:0] sys_ddram_be;
wire        sys_ddram_we;
wire [56:0] w32_spr;
// the W32i's accelerator's DDR3 port (system.sv's w32_acl, phase 3), client 2 of w32_arb
wire [28:0] acl_ddram_addr;
wire [63:0] acl_ddram_din;
wire  [7:0] acl_ddram_be;
wire        acl_ddram_we;
wire        acl_ddram_rd;
wire  [7:0] acl_ddram_burstcnt;
wire        acl_ddram_busy;
wire        acl_ddram_dout_ready;

system #(
    .SYS_FREQ(CLK_HZ),
    .DCACHE_SET_BITS(DCACHE_SET_BITS),
    .DCACHE_LINE_WRAP(DCACHE_LINE_WRAP),
    .ICACHE_SET_BITS(ICACHE_SET_BITS),
    .ENABLE_X87(ENABLE_X87),
    .ENABLE_CMS(ENABLE_CMS),
    .ENABLE_SHARED_MAILBOX(1'b0),      // MiSTer's live HPS mailbox (shared folders)
    .ENABLE_VOODOO(1'b0)
) core (
    .clk_sys             (clk_sys),
    .reset               (core_reset),
    .hps_apply_reset     (1'b0),
    .software_reset      (software_reset),
    .clock_rate          (28'(CLK_HZ)),

    .fdd_request         (fdd_request),
    .fdd_motor           (fdd_motor),
    .fdd_sel             (fdd_sel),
    .fdd_cyl             (fdd_cyl),
    .fdd_chg_en          (fdd_chg_en),
    .fdd_chg             (fdd_chg),
    .fdd_real_speed      (fdd_real_speed),
    .sb_enable           (sb_enable),
    .ide0_request        (ide0_request),
    .ide1_request        (ide1_request),
    .floppy_wp           (fdd_wp),
    .joystick_dis        ({1'b1, joy_off}), // joystick 2 absent (its axes and buttons read 1),
                                            // joystick 1 too with the menu's "Joystick: Off"
    .joystick_dig_1      ({6'd0, joy_dig}),
    .joystick_dig_2      (14'd0),
    .joystick_ana_1      (joy_ana),        // the ramp's axes; 0 (Digital): the directions
    .joystick_ana_2      (16'd0),
    .joystick_mode       (3'd1),           // 4 buttons: buttons 3 and 4 are joystick 1's
    .joystick_timed      (joy_count ? 2'd3 : 2'd0), // Count 6+256 or Timed (static: the menu)

    .mgmt_address        (mgmt_address),
    .mgmt_read           (mgmt_read),
    .mgmt_readdata       (mgmt_readdata),
    .mgmt_write          (mgmt_write),
    .mgmt_writedata      (mgmt_writedata),

    .ext_mem_busy        (guest_mem_busy),
    .ext_mem0_addr       (cpu_mem0_addr),
    .ext_mem0_din        (cpu_mem0_din),
    .ext_mem0_dout       (cpu_mem0_dout),
    .ext_mem0_resp_valid (cpu_mem0_resp_valid),
    .ext_mem0_line_dout  (128'd0),
    .ext_mem0_line_resp_valid(1'b0),
    .ext_mem0_be         (cpu_mem0_be),
    .ext_mem0_burstcount (cpu_mem0_burstcount),
    .ext_mem0_line_read  (cpu_mem0_line_read),
    .ext_mem0_ready      (cpu_mem0_ready),
    .ext_mem0_valid      (cpu_mem0_valid),
    .ext_mem0_write      (cpu_mem0_write),
    .ext_mem1_addr       (sys_mem1_addr),        // the ISA DMA, through pcmem_port (below)
    .ext_mem1_din        (sys_mem1_din),
    .ext_mem1_dout       (sys_mem1_dout),
    .ext_mem1_resp_valid (sys_mem1_resp_valid),
    .ext_mem1_be         (sys_mem1_be),
    .ext_mem1_burstcount (sys_mem1_burstcount),
    .ext_mem1_ready      (sys_mem1_ready),
    .ext_mem1_valid      (sys_mem1_valid),
    .ext_mem1_write      (sys_mem1_write),
    .ext_mem1_snoop_addr (memwin_snoop_addr),    // the memory window's writes (z486_sources.py)
    .ext_mem1_snoop_valid(memwin_snoop_valid),

    .ddram_busy          (sys_ddram_busy),     // through w32_arb (below)
    .ddram_burstcnt      (sys_ddram_burstcnt),
    .ddram_addr          (sys_ddram_addr),
    .ddram_dout          (ddram_dout),
    .ddram_dout_ready    (sys_ddram_dout_ready),
    .ddram_rd            (sys_ddram_rd),
    .ddram_din           (sys_ddram_din),
    .ddram_be            (sys_ddram_be),
    .ddram_we            (sys_ddram_we),

    .sd_clk              (),
    .sd_cmd              (),
    .sd_dat              (),

    .ioctl_download      (1'b0),           // the boot image comes through ddram_*
    .ioctl_index         (16'd0),
    .ioctl_wr            (1'b0),
    .ioctl_addr          (27'd0),
    .ioctl_dout          (16'd0),
    .ioctl_wait          (),
    .img_mounted         (1'b0),
    .img_readonly        (1'b0),
    .img_size            (64'd0),
    .img_lba             (),
    .img_blk_cnt         (),
    .img_rd              (),
    .img_wr              (),
    .img_ack             (1'b0),
    .img_buff_addr       (),
    .img_buff_din        (16'd0),
    .img_buff_dout       (),
    .img_buff_wr         (),

    .ps2_mouseclk_in     (ps2_mouse_clk_in),
    .ps2_mousedat_in     (ps2_mouse_data_in),
    .ps2_mouseclk_out    (ps2_mouse_clk_out),
    .ps2_mousedat_out    (ps2_mouse_data_out),
    .ps2_kbclk_in        (ps2_kbd_clk_in),
    .ps2_kbdat_in        (ps2_kbd_data_in),
    .ps2_kbclk_out       (ps2_kbd_clk_out),
    .ps2_kbdat_out       (ps2_kbd_data_out),
    .mouse_data          (8'd0),
    .mouse_data_valid    (1'b0),
    .mouse_host_cmd      (),
    .mouse_host_cmd_clear(1'b0),
    .zsst_host_req_valid (),
    .zsst_host_req_ready (1'b0),
    .zsst_host_address   (),
    .zsst_host_writedata (),
    .zsst_host_byteenable(),
    .zsst_host_write     (),
    .zsst_host_rsp_valid (1'b0),
    .zsst_host_rsp_ready (),
    .zsst_host_readdata  (32'd0),
    .zsst_host_error     (1'b0),
    .zsst_memory_enable  (),
    .zsst_init_enable    (),

    .dbg_uart_byte       (dbg_log_byte),
    .dbg_uart_we         (dbg_log_we),
    .mpu_uart_tx         (mpu_tx),
    .dbg_sd_avm_address  (),
    .dbg_sd_avm_writedata(),
    .dbg_sd_avm_write    (),
    .dbg_sd_avm_wait     (),
    .dbg_sd_avm_accept   (),
    .dbg_mm_addr         (),
    .dbg_mm_din          (),
    .dbg_mm_dout         (),
    .dbg_mm_valid        (),
    .dbg_mm_write        (),
    .dbg_mm_ready        (),
    .dbg_mm_resp_valid   (),
    .dbg_mem_address     (),
    .dbg_mem_din         (),
    .dbg_mem_dout        (),
    .dbg_mem_valid       (),
    .dbg_mem_we          (),
    .dbg_mem_ready       (),
    .dbg_mem_resp_valid  (),
    .dbg_avm_address     (),
    .dbg_avm_readdata    (),
    .dbg_avm_ready       (),
    .dbg_avm_resp_valid  (),
    .dbg_cpu_din_z       (),

    .bootcfg             (boot_cfg),         // the boot order (rtc.v CMOS 3Dh/38h)
    .ram_size            (ram_size),
    .uma_ram             (1'b0),
    .cpu_speed_osd       (cpu_slow ? 3'd1 : 3'd0), // OSD "56" = 33 (z486_sources.py), or full
    .fast_off            (1'b0),
    .cache_off           (cache_off),
    .fast_off_sel        (fast_off_sel),
    .wc_off              (wc_off),
    .rb_off              (rb_off),
    .dbg_fb_rd           (dbg_fb_rd),
    .dbg_rb_fill         (dbg_rb_fill),
    .x87_off             (1'b0),
    .syscfg              (),

    .video_ce            (core_ce_pixel),
    .video_blank_n       (core_de),
    .video_hsync         (core_hs),
    .video_vsync         (core_vs),
    .video_r             (core_r),
    .video_g             (core_g),
    .video_b             (core_b),
    .video_f60           (video_f60),
    .video_border        (1'b0),
    .video_scanline_req  (1'b0),
    .video_scanline_ready(),
    .video_scanline_frame_start(1'b0),
    .video_scanline_y    (11'd0),
    .video_scanline_width(),
    .video_scanline_height(),
    .video_native_frames (),
    .video_scanline_done (),

    .video_start_addr    (vga_start_addr),
    .video_width         (vga_width),
    .video_height        (vga_height),
    .video_stride        (vga_stride),
    .video_flags         (vga_flags),
    .video_off           (vga_off),
    .video_565           (vga_565),
    .video_dac24         (vga_dac24),
    .video_dblscan       (vga_dblscan),
    .video_pal_a         (vga_pal_a),
    .video_pal_d         (vga_pal_d),
    .video_pal_we        (vga_pal_we),

    .clk_audio           (clk_audio),
    .sample_cms_l        (sample_cms_l),
    .sample_cms_r        (sample_cms_r),
    .sample_sb_l         (sample_sb_l),
    .sample_sb_r         (sample_sb_r),
    .sample_sb_new       (sample_sb_new),
    .sample_sb_mute      (sample_sb_mute),
    .sample_opl_l        (sample_opl_l),
    .sample_opl_r        (sample_opl_r),
    .sound_fm_mode       (1'b1),           // OPL3
    .sound_cms_en        (1'b0),
    .speaker_out         (speaker_out),
    .sbp                 (sbp),
    .vol_master_l        (vol_master_l),
    .vol_master_r        (vol_master_r),
    .vol_voice_l         (vol_voice_l),
    .vol_voice_r         (vol_voice_r),
    .vol_cd_l            (vol_cd_l),
    .vol_cd_r            (vol_cd_r),
    .vol_midi_l          (vol_midi_l),
    .vol_midi_r          (vol_midi_r),
    .vol_line_l          (vol_line_l),
    .vol_line_r          (vol_line_r),
    .vol_spk             (vol_spk),
    .vol_en              (vol_en),

    .debug_boot_stage    (dbg_boot_stage),
    .debug_sd_error      (),
    .debug_bios_loaded   (dbg_bios_loaded),
    .debug_vga_bios_sig_bad(dbg_vga_sig_bad),
    .debug_vga_bios_sig_checked(dbg_vga_sig_checked),
    .debug_first_instruction(dbg_first_instr),
    .debug_post_code     (dbg_post_code),
    .debug_post_write    (dbg_post_write),

    .cpu_pe              (dbg_cpu_pe),
    .cpu_vm              (),
    .cpu_cs              (dbg_cpu_cs),
    .cpu_eip             (dbg_cpu_eip),
    .cpu_cs_base         (),
    .dbg_io_rd           (dbg_io_rd),
    .dbg_io_wr           (dbg_io_wr),
    .dbg_sb_req          (dbg_sb_req),
    .dbg_sb_irq          (dbg_sb_irq),
    .dbg_io_rd_stb       (dbg_io_rd_stb),
    .dbg_io_wr_stb       (dbg_io_wr_stb),
    .dbg_sb_cmd_wait     (dbg_sb_cmd_wait),
    .sb_take_starved     (sb_take_starved),
    .sb_mixer_reset      (sb_mixer_reset),
    .dbg_sb_smp_stb      (dbg_sb_smp_stb),
    .dbg_sb_smp_dif      (dbg_sb_smp_dif),
    .dbg_sb_smp_pos      (dbg_sb_smp_pos),
    .dbg_sb_out_stb      (dbg_sb_out_stb),
    .dbg_sb_out_dif      (dbg_sb_out_dif),
    .dbg_sb_out_why      (dbg_sb_out_why),
    .inta_hold           (inta_hold),
    .dbg_pic             (dbg_pic),
    .dbg_irq             (dbg_irq),
    .dbg_ps2             (dbg_ps2),
    .dbg_ps2_fifo        (dbg_ps2_fifo),
    .dbg_inta_bad        (dbg_inta_bad),
    .dbg_inta_last       (dbg_inta_last),
    .ne2k_enable         (ne2k_enable),
    .ne2k_mac            (ne2k_mac),
    .w32_on              (w32_on),
    .dbg_w32             (dbg_w32),
    .w32_spr             (w32_spr),
    .w32a_ddram_addr     (acl_ddram_addr),
    .w32a_ddram_din      (acl_ddram_din),
    .w32a_ddram_be       (acl_ddram_be),
    .w32a_ddram_we       (acl_ddram_we),
    .w32a_ddram_rd       (acl_ddram_rd),
    .w32a_ddram_burstcnt (acl_ddram_burstcnt),
    .w32a_ddram_busy     (acl_ddram_busy),
    .w32a_ddram_dout_ready (acl_ddram_dout_ready),
    .eth_clk50           (eth_clk50),
    .eth_rst50           (eth_rst50),
    .eth_rx_start        (eth_rx_start),
    .eth_rx_valid        (eth_rx_valid),
    .eth_rx_byte         (eth_rx_byte),
    .eth_rx_end          (eth_rx_end),
    .eth_rx_ok           (eth_rx_ok),
    .eth_tx_start        (eth_tx_start),
    .eth_tx_len          (eth_tx_len),
    .eth_tx_addr         (eth_tx_addr),
    .eth_tx_data         (eth_tx_data),
    .eth_tx_busy         (eth_tx_busy)
);

// ------------------------------------------------------------------------------------------
// Video: system.sv gives a display enable; M2M wants active-high syncs and H/V blanks that
// cover them. A line without any display enable is a vertical-blank line (latched at the
// line's horizontal sync); video_cleaner turns the syncs positive and ORs them into the blanks.
// ------------------------------------------------------------------------------------------

wire core_hs_pos;                          // VGA modes differ in sync polarity
reg  core_hs_pos_d;
reg  line_had_de;
reg  core_vblank;

s_fix hs_polarity (
    .clk     (clk_sys),
    .sync_in (core_hs),
    .sync_out(core_hs_pos)
);

always @(posedge clk_sys) begin
    core_hs_pos_d <= core_hs_pos;
    if (core_de) begin
        line_had_de <= 1'b1;
        core_vblank <= 1'b0;
    end else if (core_hs_pos && !core_hs_pos_d) begin
        core_vblank <= !line_had_de;
        line_had_de <= 1'b0;
    end
end

video_cleaner video_cleaner (
    .clk_vid    (clk_sys),
    .ce_pix     (core_ce_pixel),
    .R          (core_r),
    .G          (core_g),
    .B          (core_b),
    .HSync      (core_hs),
    .VSync      (core_vs),
    .HBlank     (~core_de),
    .VBlank     (core_vblank),
    .DE_in      (core_de),
    .interlace  (1'b0),
    .f1         (1'b0),
    .VGA_R      (video_r),
    .VGA_G      (video_g),
    .VGA_B      (video_b),
    .VGA_VS     (video_vs),
    .VGA_HS     (video_hs),
    .VGA_DE     (),
    .HBlank_out (video_hblank),
    .VBlank_out (video_vblank),
    .DE_out     ()
);

assign video_ce = core_ce_pixel;

// ------------------------------------------------------------------------------------------
// SVGA framebuffer descriptor (z486_mister.sv, MISTER_FB): ET4000 linear hi-colour modes set
// vga_flags[1:0] != 0 with PELWIDTH (vga_flags[2]) = 0; the scaler then reads the pixels from
// the framebuffer instead of the VGA stream. Format bits 4:3 = BGR, 1555: a PC's pixel order
// (a 16-bit word's blue in bits 4..0, red in the top; 24 bit blue, green, red in memory) and
// 32K colours, what z486_mister.sv's menu defaults to ({~status[5], ~status[6]}, both 0).
// Until 2026-11-07 RGB and 565 here: Windows 95's High Color showed dark blue as dark red,
// teal as orange-brown, white as pale yellow-green, and True Color had red and blue swapped.
// Bit 3 follows the HiColor DAC's mode (vga.v's command and extended registers, as Tseng's
// BIOS programs them, z486_sources.py): 565 when it is in 16-bit mode (VESA 111h, 114h, 117h),
// 1555 otherwise. Until 2026-11-08 always 1555: 16-bit pictures had their greens off.
// ------------------------------------------------------------------------------------------

// 24-bit pictures (3 bytes a pixel, blue first): through the DAC's 8-bit path (CRTC 37h bits 7
// and 5, vga_flags 3: 640x480, VESA 112h) the CRTC counts bytes; through its 16-bit path
// (attribute 16h bits 5:4 = 10b, which vga_flags calls 16 bit, with the DAC in 24-bit mode:
// how Tseng's BIOS sets 800x600, VESA 115h) it counts 16-bit words. The width is those bytes / 3
// (x * 2731 >> 13, exact below 8192). Until 2026-11-10 every 24-bit picture was 640 wide (as
// z486_mister.sv), and the BIOS did not offer 115h (vga.v's DAC, z486_sources.py).
wire        fb_24_8   = vga_flags[1:0] == 2'd3;
wire        fb_24_16  = vga_flags[1:0] == 2'd2 && vga_dac24;
wire [12:0] fb_24_bytes = fb_24_16 ? {vga_width, 4'b0000} : {1'b0, vga_width, 3'b000};
wire [25:0] fb_24_div   = fb_24_bytes * 13'd2731;
// The W32i (the menu's "ET4000/W32i") sets 15/16 bit in its GENDAC with the CRTC counting
// bytes, two a pixel (86Box et4000w32p_recalctimings: hdisp >>= 1): the width is half
wire        fb_w32_16 = w32_on && vga_flags[1:0] == 2'd2;

always @(posedge clk_sys) begin
    fb_en          <= ~vga_flags[2] && |vga_flags[1:0];
    fb_base        <= {4'h3, 6'b111110, vga_start_addr, 2'b00};
    fb_width       <= (fb_24_8 || fb_24_16) ? fb_24_div[24:13] :
                      (vga_flags[2] || fb_w32_16) ? {1'b0, vga_width, 2'b00} : {vga_width, 3'b000};
    fb_stride      <= {2'b00, vga_stride, 3'b000};
    fb_height      <= vga_flags[3] ? {2'b0, vga_height[10:1]} : {1'b0, vga_height};
    fb_format[2:0] <= (fb_24_8 || fb_24_16)    ? 3'b101 :
                      (vga_flags[1:0] == 2'd2) ? 3'b100 : 3'b011;  // 24 / 16 / 8 bpp
    fb_format[4:3] <= {1'b1, ~vga_565};
end

// ------------------------------------------------------------------------------------------
// The scaler (ascal) writes the VGA picture into HyperRAM and reads it back for HDMI, at 24bpp
// unless told otherwise. 800x600 at 60 Hz is 86 MB/s each way, 172 MB/s, more than the
// HyperRAM gives (~160 MB/s with its 128-byte bursts): Windows 3.11's Super VGA 16 colours
// came out in shifted lines and stray pixel runs. Pictures wider than 90 characters (720
// pixels: 800x600 16 colours, 132-column text) go at 16bpp 565 instead, 115 MB/s; 640x480,
// 720-pixel text and the 320-pixel games keep 24bpp, the VGA DAC's 6 bits per colour.
// The SVGA framebuffer modes (fb_en) do not use this: the scaler reads the PC's framebuffer.
// ------------------------------------------------------------------------------------------

always @(posedge clk_sys) scaler_16bpp <= (vga_width > 9'd90);

// ------------------------------------------------------------------------------------------
// The W32i's sprite (the hardware cursor, CORE/sv/w32): once a PC frame w32_sprite reads its
// image from the framebuffer through the DDR3 port, which it shares with system.sv and the
// accelerator (w32_arb: system.sv first, then the sprite, then the accelerator), for the scaler, which draws it over the framebuffer picture (ascal's
// M2M-UPSTREAM w32-sprite). It works on the byte clock: x counts video memory bytes, 2 a pixel at
// 15/16 bit and 3 at 24 (86Box's adjust_cursor), and the W32i rev B's cursor is 8 bytes to the
// right at 15/16 bit and 640 wide (86Box's adjust_cursor_x).
// ------------------------------------------------------------------------------------------

wire        spr_rd;
wire [28:0] spr_addr;
wire  [7:0] spr_burstcnt;
wire        spr_busy;
wire        spr_dout_ready;
reg   [1:0] spr_bytes;
reg         spr_x_adj;

always @(posedge clk_sys) begin
    spr_bytes <= (fb_format[2:0] == 3'b101) ? 2'd3 : (fb_format[2:0] == 3'b100) ? 2'd2 : 2'd1;
    spr_x_adj <= (fb_format[2:0] == 3'b100) && (fb_width == 12'd640);
end

w32_sprite w32_sprite (
    .clk         (clk_sys),
    .reset       (core_reset),
    .w32_on      (w32_on),
    .vsync       (video_vs),
    .spr_x       (w32_spr[10:0]),
    .spr_y       (w32_spr[21:11]),
    .spr_xoff    (w32_spr[28:22]),
    .spr_yoff    (w32_spr[35:29]),
    .spr_addr_dw (w32_spr[54:36]),
    .spr_128     (w32_spr[55]),
    .spr_en      (w32_spr[56]),
    .fb_en       (fb_en),
    .bpp_bytes   (spr_bytes),
    .x_adj       (spr_x_adj),
    .dbl         (vga_flags[3]),
    .rd          (spr_rd),
    .addr        (spr_addr),
    .burstcnt    (spr_burstcnt),
    .busy        (spr_busy),
    .dout        (ddram_dout),
    .dout_ready  (spr_dout_ready),
    .img_wr      (spr_wr),
    .img_a       (spr_a),
    .img_d       (spr_dw),
    .regs_o      (spr_regs),
    .tog_o       (spr_tog),
    .busy_o      ()
);

w32_arb w32_arb (
    .clk           (clk_sys),
    .reset         (core_reset),
    .c0_addr       (sys_ddram_addr),
    .c0_din        (sys_ddram_din),
    .c0_be         (sys_ddram_be),
    .c0_we         (sys_ddram_we),
    .c0_rd         (sys_ddram_rd),
    .c0_burstcnt   (sys_ddram_burstcnt),
    .c0_busy       (sys_ddram_busy),
    .c0_dout_ready (sys_ddram_dout_ready),
    .c1_addr       (spr_addr),
    .c1_rd         (spr_rd),
    .c1_burstcnt   (spr_burstcnt),
    .c1_busy       (spr_busy),
    .c1_dout_ready (spr_dout_ready),
    .c2_addr       (acl_ddram_addr),
    .c2_din        (acl_ddram_din),
    .c2_be         (acl_ddram_be),
    .c2_we         (acl_ddram_we),
    .c2_rd         (acl_ddram_rd),
    .c2_burstcnt   (acl_ddram_burstcnt),
    .c2_busy       (acl_ddram_busy),
    .c2_dout_ready (acl_ddram_dout_ready),
    .addr          (ddram_addr),
    .din           (ddram_din),
    .be            (ddram_be),
    .we            (ddram_we),
    .rd            (ddram_rd),
    .burstcnt      (ddram_burstcnt),
    .busy          (ddram_busy),
    .dout_ready    (ddram_dout_ready)
);

assign fb_pal_a  = vga_pal_a;
assign fb_pal_d  = {vga_pal_d[17:12], vga_pal_d[17:16],
                    vga_pal_d[11:6],  vga_pal_d[11:10],
                    vga_pal_d[5:0],   vga_pal_d[5:4]};
assign fb_pal_wr = vga_pal_we;

// ------------------------------------------------------------------------------------------
// The Roland MT-32 (mt32_z486.sv) behind the MPU-401 at 330h: its MIDI is the MPU's serial line,
// its control ROM and its PCM ROM come from QNICE into its block RAM (the loader below), and its
// samples join the mix on clk_audio. The machine resets with the core's hard reset (reset_meta)
// and is held while its ROMs are not in (mt32_hold: QNICE clears mt32_roms_ok to load the other
// module's control ROM, then sets the module and releases it); a PC reset (the 8042's,
// Ctrl+Alt+Del) leaves it running, as a real MT-32 runs on.
// ------------------------------------------------------------------------------------------

// The loader (clk_sys): a control ROM word goes to the board's block RAM through a handshake
// into clk_mt32 (crom_*), a PCM ROM word into the PCM block RAM in the clock it arrives. `run`
// waits until the loader is empty (mt32_roms_ok is QNICE's last write).
wire        mt32_crom_ready;
wire [15:0] mt32_l, mt32_r;
wire        mt32_reset = reset_meta[1];
wire        mt32_hold  = !mt32_roms_ok;

assign mt32_ld_ready = mt32_ld_crom ? mt32_crom_ready : 1'b1;

// the machine runs once its ROMs are in, the loader is empty, and the menu has it
reg mt32_run;
always @(posedge clk_sys)
    mt32_run <= mt32_enable && mt32_roms_ok && !mt32_ld_valid && mt32_crom_ready;

// the MT-32's level (the menu's "MT-32 volume", static: two flops into clk_audio): its full
// scale is the output's, the SB16's comes through its mixer (-14 dB master and voice after a
// reset), so "Full" is loud; -6 dB by default. Applied inside the module before the 16-bit clip
// of its dry sound and reverb (mt32_z486 vol_shift), so a lower setting is headroom.
wire [1:0]  mt32_vol_audio;

synchronizer #(
    .DATA_WIDTH(2)
) mt32_vol_sync (
    .clk(clk_audio),
    .in (mt32_vol),
    .out(mt32_vol_audio)
);

// the menu's "MT-32 output" (static, two flops into clk_audio): clean, the LA32's sum as it is
// (Munt's default), or the real boards' DAC bit order, whose peaks beyond half the range wrap
wire        mt32_clean_audio;

synchronizer #(
    .DATA_WIDTH(1)
) mt32_clean_sync (
    .clk(clk_audio),
    .in (mt32_clean),
    .out(mt32_clean_audio)
);

mt32_z486 mt32 (
    .clk_ctrl   (clk_mt32),
    .clk_root   (clk_audio),
    .clk_sys    (clk_sys),
    .reset      (mt32_reset),
    .hold       (mt32_hold),
    .cm_mode    (mt32_cm),
    .vol_shift  (mt32_vol_audio),
    .dac_clean  (mt32_clean_audio),
    .sfx_ok     (mt32_sfx),
    .hr_req     (mt32_hr_req),
    .hr_addr    (mt32_hr_addr),
    .hr_acc     (mt32_hr_acc),
    .hr_val     (mt32_hr_val),
    .hr_data    (mt32_hr_data),
    .run        (mt32_run),
    .midi_tx    (mpu_tx),
    .crom_valid (mt32_ld_valid && mt32_ld_crom),
    .crom_ready (mt32_crom_ready),
    .crom_addr  (mt32_ld_addr[14:0]),
    .crom_data  (mt32_ld_data),
    .pcm_we     (mt32_ld_valid && !mt32_ld_crom),
    .pcm_wa     (mt32_ld_addr[17:0]),
    .pcm_wd     (mt32_ld_data),
    .audio_l    (mt32_l),
    .audio_r    (mt32_r),
    .status     (dbg_mt32),
    .diag       (dbg_mt32_diag)
);

// ------------------------------------------------------------------------------------------
// Audio (clk_audio): z486_mister.sv's mix without CMS. The SB Pro mixer volumes apply to the
// voice (SB), MIDI (OPL) and CD channels and, as master, to the whole mix; the mixer's output
// switches (vol_en) turn the CD's left and right on and off, as on MiSTer. The MT-32 is a box
// of its own: added after the SB Pro mixer, which never touches it (z486_mister.sv adds the
// mt32-pi's samples the same way), at the menu's "MT-32 volume".
// ------------------------------------------------------------------------------------------

wire [15:0] cdda_l;
wire [15:0] cdda_r;

cdc_vector_handshake_continuous #(
    .DATA_WIDTH(32)
) cd_cdc (
    .clk_in  (clk_sys),
    .clk_out (clk_audio),
    .data_in ({cd_l, cd_r}),
    .data_out({cdda_l, cdda_r})
);


wire        speaker_out_audio;
reg  [16:0] spk;
reg  [16:0] spk_out;

synchronizer speaker_out_sync (
    .clk(clk_audio),
    .in (speaker_out),
    .out(speaker_out_audio)
);

always @(posedge clk_audio) begin
    spk     <= {2'b00, {3'b000, speaker_out_audio} << 2'd2, 11'd0};
    spk_out <= spk >> ~vol_spk;
end

// The Sound Blaster DSP's output stage (sb_soft.sv): the DSP's samples as they are while it
// plays; its held level glides to 0 when it stops or mutes (a pop otherwise)
wire        sb_soft_audio;
wire [15:0] sbs_l, sbs_r;

synchronizer sb_soft_sync (
    .clk(clk_audio),
    .in (sb_soft),
    .out(sb_soft_audio)
);

sb_soft sb_soft_inst (
    .clk   (clk_audio),
    .on    (sb_soft_audio),
    .in_l  (sample_sb_l),
    .in_r  (sample_sb_r),
    .newt  (sample_sb_new),
    .mute  (sample_sb_mute),
    .out_l (sbs_l),
    .out_r (sbs_r)
);

reg  [15:0] mix_dry_l;
reg  [15:0] mix_dry_r;
reg  [16:0] mix_tmp_l;
reg  [16:0] mix_tmp_r;
wire [15:0] master_l, master_r, sb_l, sb_r, opl_l, opl_r, cdv_l, cdv_r;
wire        sb_volume_valid;
wire [15:0] mt32_lv = mt32_l;            // the volume is applied in the module, before its clip
wire [15:0] mt32_rv = mt32_r;

// the mix after the SB Pro mixer, the MT-32 added (saturating)
wire [16:0] out_sum_l = {master_l[15], master_l} + {mt32_lv[15], mt32_lv};
wire [16:0] out_sum_r = {master_r[15], master_r} + {mt32_rv[15], mt32_rv};

sb_volume #(
    .NUM_CH(8),
    .SAMPLE_WIDTH(16)
) sb_volume_inst (
    .clk        (clk_audio),
    .sbp        (sbp),
    .volumes_in ({vol_master_l, vol_master_r,
                  vol_voice_l,  vol_voice_r,
                  vol_midi_l,   vol_midi_r,
                  vol_cd_l,     vol_cd_r}),
    .samples_in ({mix_dry_l,    mix_dry_r,
                  sbs_l,        sbs_r,             // the DSP through its output stage
                  sample_opl_l, sample_opl_r,
                  cdda_l,       cdda_r}),
    .samples_out({master_l, master_r,
                  sb_l,     sb_r,
                  opl_l,    opl_r,
                  cdv_l,    cdv_r}),
    .valid      (sb_volume_valid)
);

always @(posedge clk_audio) begin
    if (sb_volume_valid) begin
        audio_l   <= (^out_sum_l[16:15]) ? {out_sum_l[16], {15{out_sum_l[15]}}} : out_sum_l[15:0];
        audio_r   <= (^out_sum_r[16:15]) ? {out_sum_r[16], {15{out_sum_r[15]}}} : out_sum_r[15:0];
        mix_tmp_l <= spk_out + {sb_l[15], sb_l} + {opl_l[15], opl_l}
                   + (vol_en[2] ? {cdv_l[15], cdv_l} : 17'd0);
        mix_tmp_r <= spk_out + {sb_r[15], sb_r} + {opl_r[15], opl_r}
                   + (vol_en[1] ? {cdv_r[15], cdv_r} : 17'd0);
    end
    mix_dry_l <= (^mix_tmp_l[16:15]) ? {mix_tmp_l[16], {15{mix_tmp_l[15]}}} : mix_tmp_l[15:0];
    mix_dry_r <= (^mix_tmp_r[16:15]) ? {mix_tmp_r[16], {15{mix_tmp_r[15]}}} : mix_tmp_r[15:0];
end

endmodule

`default_nettype wire

// z486 for MEGA65: the Tseng ET4000/W32i (rev B) beside vga.v's ET4000AX core.
//
// Phase 1 (2026-12-11): the W32's "IMA" index port at 21xAh/21xBh (x = 0..7; 86Box decodes
// all eight, the BIOS uses 217Ah/217Bh), whose registers E0h-F7h hold the sprite (hardware
// cursor, phase 2) and the chip's identity, and the linear window's decode condition for
// main_memory.sv. vga.v (through z486_sources.py) adds CRTC 30h, the 2 MB answer in CRTC 37h,
// sequencer 7 bit 2, 3CBh read back whole and the ICS5301 GENDAC; w32_on (the menu) switches
// all of it, off = the ET4000AX as before.
//
// Behaviour after 86Box src/video/vid_et4000w32.c (Sarah Walker, Miran Grca, the 86Box team;
// GPL-2.0-or-later), reimplemented here; GPL-3.0-or-later.
//
// Reads (et4000w32p_in): ECh = the low nibble as written, the revision in the high one (3 = W32i
// rev B); EEh = the pixel depth the chip reports (8 bit: 3 for GDC 5's 256-colour shift, 1 for
// its interleaved shift, 2 otherwise; 15/16 bit: 4; 24 bit: FFh, nothing answers); EFh = bits
// 7 and 3..0 as written, the revision in 5:4 and bit 6 the VLB bus (W32_VLB: 86Box's AXIS ISA
// card reads 0 there; the VLB answer makes drivers expect the window's full address decode).
// Everything else reads back as written.
module w32_top #(
    parameter bit W32_VLB = 1'b1,
    // the lowest CR30 window base that decodes, 4 MB units: 64 MB, the R6's RAM top, from where
    // the CPU does not cache (z486_pkg.sv is_device_page with Z486_DEVICE_FROM_64MB)
    parameter logic [7:0] LIN_MIN = 8'h10
) (
    input             clk,
    input             reset,

    input             w32_on,          // the W32i personality (the menu)

    // the I/O bus (system.sv's byte-sequential peripheral bus)
    input             io_cs,           // 21xAh/21xBh, registered with the address
    input      [15:0] io_address,
    input             io_read,
    input             io_write,
    input       [7:0] io_writedata,
    output reg  [7:0] io_readdata,     // valid the clock after io_read, as vga.v's

    // from vga.v
    input       [7:0] cr30,            // CRTC 30h: the linear window's base, 4 MB units
    input       [7:0] cr36,            // CRTC 36h: bit 4 the linear window on
    input       [2:0] dac_mode,        // the GENDAC's command bits 7:5
    input       [1:0] gdc5_shift,      // GDC 5 bits 6:5

    // to main_memory.sv
    output reg        lin_ok,          // the CR30 window decodes (registered)
    output reg  [7:0] lin_base,        // its base, 4 MB units

    // the sprite's registers, for phase 2
    output reg [10:0] spr_x,
    output reg [10:0] spr_y,
    output reg  [6:0] spr_xoff,
    output reg  [6:0] spr_yoff,
    output reg [18:0] spr_addr_dw,     // E8h..EAh: the image's start in dwords
    output reg        spr_128,         // EFh bit 2: 128x128
    output reg        spr_en,          // F7h bit 7
    output reg        lin_low          // CR36 bit 4 set with a base below LIN_MIN (not decoded)
);

localparam [3:0] REV = 4'd3;           // W32i rev B (86Box ET4000W32I_REVB)

reg  [7:0] index;
reg  [7:0] regs [0:255];               // distributed RAM; the sprite's copies below

wire is_data = io_address[0];          // 21xBh; 21xAh is the index

// the depth EEh reports (dac_mode: the GENDAC's command bits 7:5, 86Box sdac_control_write)
wire bpp15_16 = (dac_mode == 3'd1) || (dac_mode == 3'd3) || (dac_mode == 3'd4) ||
                (dac_mode == 3'd5) || (dac_mode == 3'd6);
wire bpp24    = (dac_mode == 3'd2) || (dac_mode == 3'd7);
wire [7:0] ee_read = bpp15_16 ? 8'h04 :
                     bpp24    ? 8'hFF :
                     (gdc5_shift[1]) ? 8'h03 :   // (gdcreg[5] & 60h) >= 40h
                     (gdc5_shift == 2'b01) ? 8'h01 : 8'h02;

wire [7:0] reg_q = regs[index];
always @(posedge clk) begin
    if (!is_data)
        io_readdata <= index;
    else if (index == 8'hEC)
        io_readdata <= {REV, reg_q[3:0]};
    else if (index == 8'hEE)
        io_readdata <= ee_read;
    else if (index == 8'hEF)
        io_readdata <= {reg_q[7], W32_VLB, REV[1:0], reg_q[3:0]};
    else
        io_readdata <= reg_q;
end

always @(posedge clk) begin
    if (reset)
        index <= 8'd0;
    else if (io_cs && io_write && !is_data)
        index <= io_writedata;
    if (io_cs && io_write && is_data)
        regs[index] <= io_writedata;
end

// the sprite registers as flip-flops (et4000w32p_out's hwcursor fields)
always @(posedge clk) begin
    if (reset) begin
        spr_x <= 11'd0; spr_y <= 11'd0; spr_xoff <= 7'd0; spr_yoff <= 7'd0;
        spr_addr_dw <= 19'd0; spr_128 <= 1'b0; spr_en <= 1'b0;
    end else if (io_cs && io_write && is_data) begin
        case (index)
            8'hE0: spr_x[7:0]          <= io_writedata;
            8'hE1: spr_x[10:8]         <= io_writedata[2:0];
            8'hE2: spr_xoff            <= io_writedata[6:0];
            8'hE4: spr_y[7:0]          <= io_writedata;
            8'hE5: spr_y[10:8]         <= io_writedata[2:0];
            8'hE6: spr_yoff            <= io_writedata[6:0];
            8'hE8: spr_addr_dw[7:0]    <= io_writedata;
            8'hE9: spr_addr_dw[15:8]   <= io_writedata;
            8'hEA: spr_addr_dw[18:16]  <= io_writedata[2:0];
            8'hEF: spr_128             <= io_writedata[2];
            8'hF7: spr_en              <= io_writedata[7];
            default: ;
        endcase
    end
end

// The CR30 window: only from LIN_MIN up (64 MB), above the guest RAM and where the CPU does not
// cache (z486_pkg.sv is_device_page); 86Box's W32i maps it while CRTC 36h bit 4 is set. The
// game player of The 11th Hour (UniVBE built in) puts it at 64 MB (CR30 = 10h), directly above
// the R6's 64 MB, and draws only there.
always @(posedge clk) begin
    lin_ok      <= w32_on && cr36[4] && (cr30 >= LIN_MIN);
    lin_base    <= cr30;
    lin_low     <= w32_on && cr36[4] && (cr30 < LIN_MIN);
end

endmodule

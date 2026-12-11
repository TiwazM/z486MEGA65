// z486 for MEGA65: the ET4000/W32i's sprite (hardware cursor), phase 2 (2026-12-11): its image and
// registers for the scaler, which draws it over the framebuffer picture (ascal.vhd, M2M-UPSTREAM
// w32-sprite).
//
// Once a PC frame, at the start of the VGA's vertical sync, this takes the sprite registers
// (w32_top.sv) and, with the sprite on, reads its image from video memory through the DDR3 port
// (w32_arb.sv, after the CPU) into the scaler's image RAM: 64x64 or 128x128 pixels of 2 bits, 4 a
// byte, the first pixel in bits 1:0, a row 16 or 32 bytes, from (EAh..E8h) x 4 (a dword address;
// 86Box et4000w32p_out). The reads are 64-byte bursts from the 64-byte block the image starts in;
// a start inside a qword (bit 2) is put right as the data comes (each RAM qword is the image's).
// When the image is in (or at once with the sprite off), the register bundle goes to the scaler
// with a toggle (tog_o): the scaler takes it at the top of its next output frame. No write
// snooping: whatever writes the image (banked, linear, later the accelerator), it shows within a
// frame.
//
// The bundle, regs_o (stable whenever tog_o changes):
//   [41]    the sprite on (F7h bit 7, the W32i, and the scaler showing the framebuffer)
//   [40]    128x128 (EFh bit 2), else 64x64
//   [39:28] x, in video memory bytes from the line's start (E1h..E0h; + 8 at 15/16 bit and 640
//           wide: 86Box's adjust_cursor_x for the W32i rev B)
//   [27:17] y, in scan lines (E5h..E4h)
//   [16:10] the first column shown (E2h, & 3Fh at 64x64)
//   [9:3]   the first row shown (E6h, & 3Fh at 64x64)
//   [2:1]   video memory bytes a pixel: 1, 2 (15/16 bit) or 3 (24 bit). The W32i's sprite runs on
//           the byte clock: a pixel takes the sprite pixel at its first byte (86Box: xx % shift)
//   [0]     the CRTC doubles scan lines: a framebuffer line is two scan lines
//
// Behaviour after 86Box src/video/vid_et4000w32.c (Sarah Walker, Miran Grca, the 86Box team;
// GPL-2.0-or-later), reimplemented here; GPL-3.0-or-later.

`default_nettype none

module w32_sprite (
    input  wire        clk,
    input  wire        reset,

    input  wire        w32_on,
    input  wire        vsync,          // the VGA's vertical sync, active high (clk)

    // the sprite registers (w32_top.sv)
    input  wire [10:0] spr_x,
    input  wire [10:0] spr_y,
    input  wire  [6:0] spr_xoff,
    input  wire  [6:0] spr_yoff,
    input  wire [18:0] spr_addr_dw,
    input  wire        spr_128,
    input  wire        spr_en,

    // the picture (z486_mega65.sv's framebuffer descriptor)
    input  wire        fb_en,          // the scaler shows the framebuffer
    input  wire  [1:0] bpp_bytes,      // 1, 2, 3
    input  wire        x_adj,          // + 8 to x
    input  wire        dbl,            // scan lines doubled

    // DDR3 port reads (w32_arb.sv): 64-bit words, the framebuffer at byte 0x3F800000
    output reg         rd,
    output wire [28:0] addr,
    output wire  [7:0] burstcnt,
    input  wire        busy,
    input  wire [63:0] dout,
    input  wire        dout_ready,

    // to the scaler (ascal's spr_clk = clk)
    output reg         img_wr,
    output reg   [8:0] img_a,
    output reg  [63:0] img_d,
    output reg  [41:0] regs_o,
    output reg         tog_o,

    output reg         busy_o          // fetching (debug)
);

reg         vs_d;
reg  [41:0] regs_n;                    // the bundle of the frame being fetched
reg  [14:0] blk;                       // the next burst's 64-byte block (video memory wraps at 2 MB)
reg   [6:0] bursts;                    // bursts still to issue
reg   [9:0] j;                         // the fetch's qword index
reg   [3:0] lead;                      // qwords before the image's first: qword offset + bit 2
reg         half;                      // the image starts at bit 2: qwords put right
reg   [9:0] nq;                        // the image's qwords: 128 or 512
reg  [31:0] prev_hi;
reg   [3:0] beats;                     // beats of the burst still to come
reg         fetching;
reg         gap;                       // a clock without a request between bursts (w32_arb.sv)
reg         pub;                       // the image is in: the bundle next

assign addr     = {2'b00, 7'h7F, 2'b00, blk, 3'b000};   // (0x3F800000 + blk * 64) / 8
assign burstcnt = 8'd8;

wire [20:0] base_b = {spr_addr_dw, 2'b00};
wire  [9:0] q      = j - {6'd0, lead};

always @(posedge clk) begin
    img_wr <= 1'b0;
    if (reset) begin
        vs_d     <= 1'b0;
        rd       <= 1'b0;
        gap      <= 1'b0;
        pub      <= 1'b0;
        fetching <= 1'b0;
        busy_o   <= 1'b0;
        regs_o   <= 42'd0;
        tog_o    <= 1'b0;
    end else begin
        vs_d <= vsync;

        // the frame's registers; the image with the sprite on
        if (vsync && !vs_d && !fetching) begin
            regs_n <= {spr_en && w32_on && fb_en, spr_128,
                       {1'b0, spr_x} + (x_adj ? 12'd8 : 12'd0), spr_y,
                       spr_128 ? spr_xoff : {1'b0, spr_xoff[5:0]},
                       spr_128 ? spr_yoff : {1'b0, spr_yoff[5:0]},
                       bpp_bytes, dbl};
            if (spr_en && w32_on && fb_en) begin
                fetching <= 1'b1;
                busy_o   <= 1'b1;
                blk      <= base_b[20:6];
                lead     <= {1'b0, base_b[5:3]} + {3'b000, base_b[2]};
                half     <= base_b[2];
                nq       <= spr_128 ? 10'd512 : 10'd128;
                bursts   <= (spr_128 ? 7'd64 : 7'd16) + {6'd0, |base_b[5:2]};
                j        <= 10'd0;
                beats    <= 4'd0;
                rd       <= 1'b1;
            end else begin
                regs_o <= {1'b0, regs_o[40:0]};
                tog_o  <= ~tog_o;
            end
        end

        if (fetching) begin
            // one burst at a time: issued, then its eight beats, then a clock for system.sv
            if (gap) begin
                gap <= 1'b0;
                rd  <= 1'b1;
            end
            // the bundle a clock after the image's last word
            if (pub) begin
                pub      <= 1'b0;
                fetching <= 1'b0;
                busy_o   <= 1'b0;
                regs_o   <= regs_n;
                tog_o    <= ~tog_o;
            end
            if (rd && !busy) begin
                rd     <= 1'b0;
                beats  <= 4'd8;
                bursts <= bursts - 7'd1;
                blk    <= blk + 15'd1;
            end
            if (dout_ready && beats != 4'd0) begin
                prev_hi <= dout[63:32];
                if (j >= {6'd0, lead} && q < nq) begin
                    img_wr <= 1'b1;
                    img_a  <= q[8:0];
                    img_d  <= half ? {dout[31:0], prev_hi} : dout;
                end
                j     <= j + 10'd1;
                beats <= beats - 4'd1;
                if (beats == 4'd1) begin
                    if (bursts != 7'd0)
                        gap <= 1'b1;
                    else
                        pub <= 1'b1;
                end
            end
        end
    end
end

endmodule

`default_nettype wire

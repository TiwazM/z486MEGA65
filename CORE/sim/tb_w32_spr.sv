// z486 for MEGA65: testbench for the W32i sprite's fetch (CORE/sv/w32/w32_sprite.sv) and the
// DDR3 port's arbiter (CORE/sv/w32/w32_arb.sv).
//
// The port is an Avalon slave like mega65.vhd's avm_fifo: random waitrequest, several requests
// queued, read data in order after a random latency with random gaps. Behind it the video
// memory holds byte f(a) = (5a + 3 (a / 256) + 1) mod 256. A "CPU" (main_memory.sv's
// framebuffer port: single beats, a request held until taken, a read waits for its data, at
// least a clock idle between accesses) reads and writes at random in the first megabyte; the
// sprite's image is in the second. Each frame (a vsync pulse) the sprite registers change: 64x64
// or 128x128, an image start at every dword offset of a 64-byte block, near the 2 MB wrap too.
// Checks: every CPU read returns its data (from the memory as written), every image word the
// fetch writes is the image's (realigned), the whole image arrives each frame, and the register
// bundle (x with the 640 adjust, masks, bytes a pixel) comes with each toggle.
// GPL-3.0-or-later.

`timescale 1ns/1ps
`default_nettype none

module tb_w32_spr;

reg clk = 0;
always #7.5 clk = ~clk;
reg reset = 1;

// the sprite registers
reg  [10:0] spr_x, spr_y;
reg   [6:0] spr_xoff, spr_yoff;
reg  [18:0] spr_addr_dw;
reg         spr_128, spr_en;
reg         vsync = 0;
reg   [1:0] bpp_bytes;
reg         x_adj, dbl;

// client 0: the CPU
reg  [28:0] c0_addr;
reg  [63:0] c0_din;
reg   [7:0] c0_be;
reg         c0_we = 0, c0_rd = 0;
wire        c0_busy, c0_dout_ready;

// client 1: the sprite
wire [28:0] c1_addr;
wire  [7:0] c1_burstcnt;
wire        c1_rd, c1_busy, c1_dout_ready;

// the port
wire [28:0] addr;
wire [63:0] din;
wire  [7:0] be, burstcnt;
wire        we, rd;
reg         busy = 1;
reg  [63:0] dout;
reg         dout_ready = 0;

wire        img_wr;
wire  [8:0] img_a;
wire [63:0] img_d;
wire [41:0] regs_o;
wire        tog_o;

w32_sprite dut_spr (
    .clk(clk), .reset(reset), .w32_on(1'b1), .vsync(vsync),
    .spr_x(spr_x), .spr_y(spr_y), .spr_xoff(spr_xoff), .spr_yoff(spr_yoff),
    .spr_addr_dw(spr_addr_dw), .spr_128(spr_128), .spr_en(spr_en),
    .fb_en(1'b1), .bpp_bytes(bpp_bytes), .x_adj(x_adj), .dbl(dbl),
    .rd(c1_rd), .addr(c1_addr), .burstcnt(c1_burstcnt), .busy(c1_busy), .dout(dout),
    .dout_ready(c1_dout_ready),
    .img_wr(img_wr), .img_a(img_a), .img_d(img_d), .regs_o(regs_o), .tog_o(tog_o), .busy_o()
);

w32_arb dut_arb (
    .clk(clk), .reset(reset),
    .c0_addr(c0_addr), .c0_din(c0_din), .c0_be(c0_be), .c0_we(c0_we), .c0_rd(c0_rd),
    .c0_burstcnt(8'd1), .c0_busy(c0_busy), .c0_dout_ready(c0_dout_ready),
    .c1_addr(c1_addr), .c1_rd(c1_rd), .c1_burstcnt(c1_burstcnt), .c1_busy(c1_busy),
    .c1_dout_ready(c1_dout_ready),
    .c2_addr(29'd0), .c2_din(64'd0), .c2_be(8'd0), .c2_we(1'b0), .c2_rd(1'b0), .c2_burstcnt(8'd1),
    .c2_busy(), .c2_dout_ready(),
    .addr(addr), .din(din), .be(be), .we(we), .rd(rd), .burstcnt(burstcnt), .busy(busy),
    .dout_ready(dout_ready)
);

// ---------------------------------------------------------------------------------------------
// the video memory (2 MB at DDR3 0x3F800000: qword address 0x7F00000 + 0..0x3FFFF)
reg [7:0] vram [0:(1<<21)-1];
function [7:0] f(input integer a);
    f = (5 * a + 3 * (a / 256) + 1) % 256;
endfunction
integer i;
initial for (i = 0; i < (1 << 21); i = i + 1) vram[i] = f(i);

integer errors = 0;
integer seed = 7;

// the slave: requests into a queue (busy at random), reads answered in order
integer qa [0:63];  integer qn [0:63];
integer qh = 0, qt = 0;
integer lat = 0, left = 0, cur = 0;
integer k;
always @(posedge clk) begin
    dout_ready <= 1'b0;
    if (!reset) begin
        if ((rd || we) && !busy) begin
            if (addr[28:19] != 10'b0011111110) begin
                errors = errors + 1;
                $display("FAIL address %h outside the framebuffer", addr);
            end
            if (we) begin
                for (k = 0; k < 8; k = k + 1)
                    if (be[k]) vram[{addr[17:0], 3'b000} + k] = din[8*k +: 8];
            end else begin
                qa[qt % 64] = {addr[17:0], 3'b000};
                qn[qt % 64] = burstcnt;
                qt = qt + 1;
            end
        end
        busy <= ($random(seed) % 4 == 0);
        // answers
        if (left == 0 && qh != qt) begin
            cur  = qa[qh % 64];
            left = qn[qh % 64];
            qh   = qh + 1;
            lat  = 3 + ($random(seed) & 15);
        end
        if (left != 0) begin
            if (lat != 0) lat = lat - 1;
            else if ($random(seed) % 3 != 0) begin
                for (k = 0; k < 8; k = k + 1) dout[8*k +: 8] <= vram[(cur + k) & 21'h1FFFFF];
                dout_ready <= 1'b1;
                cur  = cur + 8;
                left = left - 1;
            end
        end
    end
end

// the CPU: single beats in the first megabyte, above 64 KB (the image's wrap)
reg  [63:0] exp_q;
integer cpu_reads = 0, cpu_writes = 0;
initial begin : cpu
    integer a, w;
    @(negedge reset);
    forever begin
        repeat (1 + ($random(seed) & 7)) @(posedge clk);
        a = 32'h0001_0000 + (($random(seed) & 32'h7FFF_FFFF) % 32'h000E_0000) & ~32'd7;
        if ($random(seed) & 1) begin
            c0_addr <= 29'h7F0_0000 | (a >> 3);
            c0_be   <= $random(seed);
            c0_din  <= {$random(seed), $random(seed)};
            c0_we   <= 1'b1;
            @(posedge clk);
            while (c0_busy) @(posedge clk);
            c0_we <= 1'b0;
            cpu_writes = cpu_writes + 1;
        end else begin
            c0_addr <= 29'h7F0_0000 | (a >> 3);
            c0_rd   <= 1'b1;
            @(posedge clk);
            while (c0_busy) @(posedge clk);
            c0_rd <= 1'b0;
            // what it reads: the memory as the writes before it left it (writes are taken in
            // order, before this read)
            for (w = 0; w < 8; w = w + 1) exp_q[8*w +: 8] = vram[a + w];
            @(posedge clk);
            while (!c0_dout_ready) @(posedge clk);
            if (dout !== exp_q) begin
                errors = errors + 1;
                if (errors < 10) $display("FAIL cpu read %h: %h, expected %h", a, dout, exp_q);
            end
            cpu_reads = cpu_reads + 1;
        end
    end
end

// the image check: every word written, all words of the frame
reg [511:0] seen;
reg [20:0]  img_base;
integer     img_words;
always @(posedge clk) begin
    if (img_wr) begin
        exp_q = 64'd0;
        for (k = 0; k < 8; k = k + 1)
            exp_q[8*k +: 8] = vram[(img_base + 8 * img_a + k) & 21'h1FFFFF];
        if (img_d !== exp_q) begin
            errors = errors + 1;
            if (errors < 10) $display("FAIL image word %0d (base %h): %h, expected %h",
                                      img_a, img_base, img_d, exp_q);
        end
        if (img_a >= img_words) begin
            errors = errors + 1;
            $display("FAIL image word %0d of %0d", img_a, img_words);
        end
        seen[img_a] = 1'b1;
    end
end

function all_seen(input integer nw);
    integer m;
    begin
        all_seen = 1'b1;
        for (m = 0; m < nw; m = m + 1)
            if (!seen[m]) all_seen = 1'b0;
    end
endfunction

// frames
integer fr, n, x_exp;
reg tog_d;
reg [41:0] want;
initial begin
    seen = 0;
    repeat (10) @(posedge clk);
    reset = 0;
    tog_d = 0;
    for (fr = 0; fr < 48; fr = fr + 1) begin
        spr_128     = fr[0];
        spr_en      = (fr % 7) != 6;
        spr_x       = $random(seed);
        spr_y       = $random(seed);
        spr_xoff    = $random(seed);
        spr_yoff    = $random(seed);
        bpp_bytes   = 1 + (fr % 3);
        x_adj       = (fr % 5) == 1;
        dbl         = (fr % 4) == 3;
        // image starts: every dword offset of a 64-byte block, in the second megabyte, the
        // last frames near the 2 MB wrap
        if (fr < 40)
            spr_addr_dw = (21'h100000 + 64 * fr + 4 * (fr % 16)) >> 2;
        else
            spr_addr_dw = (21'h1FF000 + 4 * fr) >> 2;
        img_base    = {spr_addr_dw, 2'b00};
        img_words   = spr_128 ? 512 : 128;
        seen        = 0;
        @(posedge clk);
        vsync <= 1'b1;
        repeat (3) @(posedge clk);
        vsync <= 1'b0;
        n = 0;
        while (tog_o == tog_d && n < 200000) begin @(posedge clk); n = n + 1; end
        tog_d = tog_o;
        x_exp = spr_x + (x_adj ? 8 : 0);
        want  = {spr_en, spr_128, x_exp[11:0], spr_y,
                 spr_128 ? spr_xoff : {1'b0, spr_xoff[5:0]},
                 spr_128 ? spr_yoff : {1'b0, spr_yoff[5:0]}, bpp_bytes, dbl};
        if (n >= 200000) begin
            errors = errors + 1;
            $display("FAIL frame %0d: no toggle", fr);
        end else if (spr_en && regs_o !== want) begin
            errors = errors + 1;
            $display("FAIL frame %0d: registers %h, expected %h", fr, regs_o, want);
        end else if (!spr_en && regs_o[41] !== 1'b0) begin
            errors = errors + 1;
            $display("FAIL frame %0d: sprite off, registers %h", fr, regs_o);
        end else if (spr_en && !all_seen(img_words)) begin
            errors = errors + 1;
            $display("FAIL frame %0d: image words missing", fr);
            for (k = 0; k < img_words; k = k + 1) if (!seen[k]) $display("  missing %0d", k);
        end else begin
            $display("ok frame %0d: %s base %h, %0d clocks", fr,
                     !spr_en ? "off   " : spr_128 ? "128x128" : "64x64 ", img_base, n);
        end
        repeat (200 + ($random(seed) & 255)) @(posedge clk);
    end
    $display("%0d CPU reads, %0d writes", cpu_reads, cpu_writes);
    if (errors == 0) $display("PASS");
    else $display("FAILED (%0d)", errors);
    $finish;
end

endmodule

`default_nettype wire

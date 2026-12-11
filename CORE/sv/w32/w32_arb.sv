// z486 for MEGA65: the DDR3 port (HyperRAM through mega65.vhd's avm_fifo) shared between
// system.sv (the boot image, the CPU's framebuffer accesses), the W32i's sprite fetcher
// (w32_sprite.sv, phase 2) and its accelerator (w32_acl.sv, phase 3), 2026-12-11.
//
// Avalon-MM, as all masters drive it: a request held until !waitrequest (busy), read data in
// order. The port has one owner at a time; the others see busy. Ownership changes only when no
// read beat is outstanding and no read is taken in that clock (then the answers belong to the
// owner, in order), to the first client that asks: system.sv, then the sprite, then the
// accelerator; with nobody asking it stays. A client that loses the port while it holds a request
// keeps holding it (it sees busy). system.sv idles at least a clock between its single-beat
// accesses, the sprite waits a clock between bursts, the accelerator between requests: the
// others get in.
//
// GPL-3.0-or-later.

`default_nettype none

module w32_arb (
    input  wire        clk,
    input  wire        reset,

    // client 0: system.sv (first)
    input  wire [28:0] c0_addr,
    input  wire [63:0] c0_din,
    input  wire  [7:0] c0_be,
    input  wire        c0_we,
    input  wire        c0_rd,
    input  wire  [7:0] c0_burstcnt,
    output wire        c0_busy,
    output wire        c0_dout_ready,

    // client 1: the sprite fetcher (reads)
    input  wire [28:0] c1_addr,
    input  wire        c1_rd,
    input  wire  [7:0] c1_burstcnt,
    output wire        c1_busy,
    output wire        c1_dout_ready,

    // client 2: the accelerator
    input  wire [28:0] c2_addr,
    input  wire [63:0] c2_din,
    input  wire  [7:0] c2_be,
    input  wire        c2_we,
    input  wire        c2_rd,
    input  wire  [7:0] c2_burstcnt,
    output wire        c2_busy,
    output wire        c2_dout_ready,

    // the port
    output wire [28:0] addr,
    output wire [63:0] din,
    output wire  [7:0] be,
    output wire        we,
    output wire        rd,
    output wire  [7:0] burstcnt,
    input  wire        busy,
    input  wire        dout_ready
);

reg [1:0] owner;                       // 0 system.sv, 1 the sprite, 2 the accelerator
reg [8:0] pend;                        // read beats asked for and not yet back

wire o1 = (owner == 2'd1);
wire o2 = (owner == 2'd2);

assign addr     = o1 ? c1_addr     : o2 ? c2_addr     : c0_addr;
assign din      = o2 ? c2_din      : c0_din;
assign be       = o1 ? 8'hFF       : o2 ? c2_be       : c0_be;
assign we       = o1 ? 1'b0        : o2 ? c2_we       : c0_we;
assign rd       = o1 ? c1_rd       : o2 ? c2_rd       : c0_rd;
assign burstcnt = o1 ? c1_burstcnt : o2 ? c2_burstcnt : c0_burstcnt;

assign c0_busy       = (owner != 2'd0) | busy;
assign c1_busy       = ~o1 | busy;
assign c2_busy       = ~o2 | busy;
assign c0_dout_ready = dout_ready & (owner == 2'd0);
assign c1_dout_ready = dout_ready & o1;
assign c2_dout_ready = dout_ready & o2;

wire taken = rd & ~busy;
wire req0  = c0_rd | c0_we;
wire req1  = c1_rd;
wire req2  = c2_rd | c2_we;

always @(posedge clk) begin
    if (reset) begin
        owner <= 2'd0;
        pend  <= 9'd0;
    end else begin
        pend <= pend + (taken ? {1'b0, burstcnt} : 9'd0) - {8'd0, dout_ready};
        if (pend == 9'd0 && !taken) begin
            if (req0)
                owner <= 2'd0;
            else if (req1)
                owner <= 2'd1;
            else if (req2)
                owner <= 2'd2;
        end
    end
end

endmodule

`default_nettype wire

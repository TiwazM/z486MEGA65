// z486MEGA65: the PC memory window, the PC's side (2027-01-02)
//
// Takes pc_memwin.vhd's requests (the QNICE's devices C_DEV_PC_MEM / C_DEV_PC_MEMB, crossed to
// main_clk) onto the SDRAM's port 1, the one the ISA DMA uses, and echoes each one back. Runs on
// core_reset, with the SDRAM controller: a request under way when it resets is dropped with it.
//
// Requests: {seq(2:0), armed, write, byte, address(25:0), data(15:0)}. Every seq seen is answered
// once in the echo {seq, status, data}: armed -> the access, "done" (a read: the 16-bit half
// that holds the address); not armed -> "cancelled"; disarmed again (the QNICE's timeout)
// before it was on the port -> "cancelled", it never runs. Out of reset: "cancelled", or
// "unknown" if an access was on the port (a write may or may not have landed), unless the
// echo already shows that seq. The echo and the "under way" bit have no reset (pc_memwin.vhd's rules need them to
// survive one).
//
// The port: the ISA DMA first. own (a register) is taken only while the DMA has no request up;
// while it is held, the DMA's request waits in system.sv's hold register, as when the SDRAM is
// busy. The request mux selects on own, so the DMA's path gains one LUT and no clock. ready goes
// to the owner; resp_own, taken at each ready, steers the read response (it comes after its
// ready and before the next one: sdram.v does one request at a time).
//
// A write is snooped (into system.sv's DMA snoop, tools/z486_sources.py MEMWIN_PATCHES) from the
// clock the port is owned until HOLD clocks after its ready, and the port stays owned for the
// hold, so no DMA write lands meanwhile with its snoop hidden. The hold covers a D-cache fill of
// the same line that read the SDRAM before the write and installs after it (z486/tests
// tb_snoop_race.sv: on this board the fill's beats reach the L1 without a register, needing no
// hold; a hold of H covers H register stages or more, and the bench passes 16 for 0 to 12).
module pcmem_port #(
    parameter int HOLD = 16
) (
    input  wire        clk,
    input  wire        reset,

    input  wire [47:0] req,
    output reg  [20:0] echo = {3'd0, 2'b10, 16'hEEEE},

    // system.sv's port 1 (the ISA DMA)
    input  wire        sys_valid,
    input  wire        sys_write,
    input  wire [31:0] sys_addr,
    input  wire [31:0] sys_din,
    input  wire  [3:0] sys_be,
    input  wire  [7:0] sys_burstcount,
    output wire        sys_ready,
    output wire        sys_resp_valid,
    output wire [31:0] sys_dout,

    // the SDRAM's port 1 (split_sdram_backend)
    output wire        mem_valid,
    output wire        mem_write,
    output wire [31:0] mem_addr,
    output wire [31:0] mem_din,
    output wire  [3:0] mem_be,
    output wire  [7:0] mem_burstcount,
    input  wire        mem_ready,
    input  wire        mem_resp_valid,
    input  wire [31:0] mem_dout,

    // to system.sv's snoop: registers only
    output wire [31:0] snoop_addr,
    output wire        snoop_valid
);

localparam [1:0] ST_DONE    = 2'b01;
localparam [1:0] ST_CANCEL  = 2'b10;
localparam [1:0] ST_UNKNOWN = 2'b11;

localparam [1:0] S_IDLE = 2'd0;
localparam [1:0] S_REQ  = 2'd1;
localparam [1:0] S_RESP = 2'd2;
localparam [1:0] S_HOLD = 2'd3;

wire  [2:0] req_seq   = req[47:45];
wire        req_armed = req[44];

reg   [1:0] state = S_IDLE;
reg         sync = 1'b1;          // out of reset: take the current seq as seen
reg   [2:0] last_seq = 3'd0;
reg         under_way = 1'b0;     // no reset
reg         own = 1'b0;
reg         resp_own = 1'b0;
reg         snoop_r = 1'b0;
reg         d_we = 1'b0;
reg  [25:2] d_addr = 24'd0;
reg         d_hi = 1'b0;          // the address's half: dout[31:16]
reg  [15:0] d_data = 16'd0;
reg   [3:0] d_be = 4'd0;
reg   [4:0] hold_left = 5'd0;

always @(posedge clk) begin
    if (reset) begin
        // nothing runs in reset: the "under way" bit and the echo keep what they were
        state    <= S_IDLE;
        sync     <= 1'b1;
        own      <= 1'b0;
        resp_own <= 1'b0;
        snoop_r  <= 1'b0;
    end else begin
    if (mem_ready)
        resp_own <= own;

    case (state)
    S_IDLE:
        if (sync) begin
            sync      <= 1'b0;
            last_seq  <= req_seq;
            under_way <= 1'b0;
            if (echo[20:18] != req_seq || under_way)
                echo <= {req_seq, under_way ? ST_UNKNOWN : ST_CANCEL, 16'hEEEE};
        end else if (req_seq != last_seq) begin
            last_seq <= req_seq;
            if (req_armed) begin
                d_we      <= req[43];
                d_addr    <= req[41:18];
                d_hi      <= req[17];
                d_data    <= req[15:0];
                d_be      <= req[42] ? (4'b0001 << req[17:16]) : (req[17] ? 4'b1100 : 4'b0011);
                state     <= S_REQ;
            end else begin
                echo <= {req_seq, ST_CANCEL, 16'hEEEE};
            end
        end
    S_REQ:
        if (!own) begin
            if (!req_armed && req_seq == last_seq) begin
                // the QNICE gave up on it (timeout) before it was on the port: it never runs
                echo  <= {last_seq, ST_CANCEL, 16'hEEEE};
                state <= S_IDLE;
            end else if (!sys_valid) begin
                own       <= 1'b1;
                snoop_r   <= d_we;
                under_way <= 1'b1;
            end
        end else if (mem_ready) begin
            if (d_we) begin
                echo      <= {last_seq, ST_DONE, d_data};
                under_way <= 1'b0;
                hold_left <= HOLD[4:0];
                state     <= S_HOLD;
            end else begin
                own   <= 1'b0;
                state <= S_RESP;
            end
        end
    S_RESP:
        if (mem_resp_valid && resp_own) begin
            echo      <= {last_seq, ST_DONE, d_hi ? mem_dout[31:16] : mem_dout[15:0]};
            under_way <= 1'b0;
            state     <= S_IDLE;
        end
    S_HOLD:
        if (hold_left == 5'd0) begin
            own     <= 1'b0;
            snoop_r <= 1'b0;
            state   <= S_IDLE;
        end else begin
            hold_left <= hold_left - 5'd1;
        end
    endcase
    end
end

wire dbg_valid = own && state == S_REQ;

assign mem_valid      = own ? dbg_valid : sys_valid;
assign mem_write      = own ? d_we : sys_write;
assign mem_addr       = own ? {6'd0, d_addr, 2'b00} : sys_addr;
assign mem_din        = own ? {d_data, d_data} : sys_din;
assign mem_be         = own ? d_be : sys_be;
assign mem_burstcount = own ? 8'd1 : sys_burstcount;
assign sys_ready      = mem_ready && !own;
assign sys_resp_valid = mem_resp_valid && !resp_own;
assign sys_dout       = mem_dout;

assign snoop_valid = snoop_r;
assign snoop_addr  = {6'd0, d_addr, 2'b00};

endmodule

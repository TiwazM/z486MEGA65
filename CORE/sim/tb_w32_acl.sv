// z486 for MEGA65: testbench for the W32i's MMU region and accelerator (CORE/sv/w32/w32_acl.sv)
// against tools/w32ref (86Box's model, transcribed). w32ref writes the operations (OPS) and the
// bytes of video memory they change (EXPECT); this bench applies the operations through the
// unit's CPU port (main_memory.sv's), with a random Avalon memory behind its DDR3 port
// (waitrequest at random, reads answered in order after a random latency with gaps, the data
// taken when the read is), and compares every read and, at the end, all 2 MB.
//
//   vvp tb_w32_acl.vvp +ops=OPS +exp=EXPECT [+seed=N]
//
// GPL-3.0-or-later.

`timescale 1ns/1ps
`default_nettype none

module tb_w32_acl;

reg clk = 0;
always #7.5 clk = ~clk;
reg reset = 1;

reg         req = 0;
reg  [14:0] req_addr = 0;
reg   [3:0] req_be = 0;
reg  [31:0] req_din = 0;
reg         req_we = 0;
wire        done;
wire [31:0] dout;
reg         cpu_wr = 0;
reg  [28:0] cpu_wr_addr = 0;

wire [28:0] m_addr;
wire [63:0] m_din;
wire  [7:0] m_be, m_burstcnt;
wire        m_we, m_rd;
reg         m_busy = 1;
reg  [63:0] m_dout = 0;
reg         m_dout_ready = 0;
wire  [7:0] status;
wire        busy;

w32_acl dut (
    .clk(clk), .reset(reset),
    .req(req), .req_addr(req_addr), .req_be(req_be), .req_din(req_din), .req_we(req_we),
    .done(done), .dout(dout),
    .cpu_wr(cpu_wr), .cpu_wr_addr(cpu_wr_addr),
    .m_addr(m_addr), .m_din(m_din), .m_be(m_be), .m_we(m_we), .m_rd(m_rd),
    .m_burstcnt(m_burstcnt), .m_busy(m_busy), .m_dout(m_dout), .m_dout_ready(m_dout_ready),
    .status(status), .busy(busy), .starts()
);

// ---------------------------------------------------------------------------------------------
// video memory

reg [7:0] vram [0:(1<<21)-1];
reg [7:0] expv [0:(1<<21)-1];

function [7:0] init_byte(input [31:0] a);
    reg [31:0] h;
    begin
        h = a * 32'h9E3779B1;
        h = h ^ (h >> 15);
        h = h * 32'h85EBCA77;
        h = h ^ (h >> 13);
        init_byte = h[7:0];
    end
endfunction

integer errors = 0;
integer seed = 1;

// the slave
reg  [63:0] rq [0:255];                // read data, taken when the read is
integer     rq_h = 0, rq_t = 0;
integer     lat = 0;
integer     k, b;
integer     n_rd = 0, n_wr = 0;
always @(posedge clk) begin
    m_dout_ready <= 1'b0;
    if (!reset) begin
        if ((m_rd || m_we) && !m_busy) begin
            if (m_addr[28:18] != 11'h1FC) begin
                errors = errors + 1;
                $display("FAIL access outside the framebuffer: %h", m_addr);
            end
            if (m_we) begin
                n_wr = n_wr + 1;
                for (k = 0; k < 8; k = k + 1)
                    if (m_be[k]) vram[{m_addr[17:0], 3'b000} + k] = m_din[8*k +: 8];
            end else begin
                n_rd = n_rd + 1;
                for (b = 0; b < m_burstcnt; b = b + 1) begin
                    for (k = 0; k < 8; k = k + 1)
                        rq[rq_t % 256][8*k +: 8] = vram[({m_addr[17:0], 3'b000} + 8 * b + k) & 21'h1FFFFF];
                    rq_t = rq_t + 1;
                end
                if (lat == 0) lat = 4 + ($random(seed) & 31);
            end
        end
        m_busy <= ($random(seed) % 4 == 0);
        if (rq_h != rq_t) begin
            if (lat != 0) lat = lat - 1;
            else if ($random(seed) % 4 != 0) begin
                m_dout       <= rq[rq_h % 256];
                m_dout_ready <= 1'b1;
                rq_h = rq_h + 1;
            end
        end else
            lat = 0;
    end
end

// ---------------------------------------------------------------------------------------------
// the operations

task access(input [14:0] a, input [3:0] be, input [31:0] d, input we);
    begin
        @(posedge clk);
        req      <= 1'b1;
        req_addr <= a;
        req_be   <= be;
        req_din  <= d;
        req_we   <= we;
        @(posedge clk);
        req <= 1'b0;
        while (!done) @(posedge clk);
    end
endtask

integer fd, r, line_no;
reg [8*16-1:0] opc;
reg [31:0] a1, a2, a3, a4;
integer test_no = -1;
integer t0, clocks;
reg [31:0] got;
integer n_ops = 0, mism = 0;
reg [8*256-1:0] ops_name, exp_name;

always @(posedge clk) clocks = clocks + 1;

initial begin
    clocks = 0;
    if (!$value$plusargs("ops=%s", ops_name)) begin $display("FAIL: +ops="); $finish; end
    if (!$value$plusargs("exp=%s", exp_name)) begin $display("FAIL: +exp="); $finish; end
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    for (k = 0; k < (1 << 21); k = k + 1) begin
        vram[k] = init_byte(k);
        expv[k] = vram[k];
    end
    $readmemh(exp_name, expv);
    fd = $fopen(ops_name, "r");
    if (fd == 0) begin $display("FAIL: cannot open %0s", ops_name); $finish; end
    repeat (5) @(posedge clk);
    reset = 0;
    line_no = 0;
    forever begin
        r = $fscanf(fd, "%s", opc);
        if (r != 1) begin $display("FAIL: the operations end without E"); errors = errors + 1; opc = "E"; end
        line_no = line_no + 1;
        n_ops = n_ops + 1;
        case (opc)
            "T": begin
                r = $fscanf(fd, "%d", a1);
                test_no = a1;
                if (test_no % 50 == 0) $display("test %0d, %0d clocks", test_no, clocks);
            end
            "W": begin
                r = $fscanf(fd, "%h %h %h", a1, a2, a3);
                access(a1[14:0], a2[3:0], a3, 1'b1);
            end
            "R": begin
                r = $fscanf(fd, "%h %h %h %h", a1, a2, a3, a4);
                access(a1[14:0], a2[3:0], 32'd0, 1'b0);
                if ((dout & a4) !== (a3 & a4)) begin
                    errors = errors + 1;
                    if (errors < 20)
                        $display("FAIL test %0d op %0d: read %h be %h = %h, expected %h (mask %h)",
                                 test_no, line_no, a1[14:0], a2[3:0], dout, a3, a4);
                end
            end
            "S": begin
                r = $fscanf(fd, "%h", a1);
                got = 32'h0002_0000;
                while (got[17]) begin
                    access(15'h6034, 4'b0100, 32'd0, 1'b0);
                    got = dout;
                end
                if (got[19:18] !== a1[1:0]) begin
                    errors = errors + 1;
                    if (errors < 20)
                        $display("FAIL test %0d op %0d: status %h, XYST/SSO expected %h",
                                 test_no, line_no, got[23:16], a1[1:0]);
                end
            end
            "C": begin
                r = $fscanf(fd, "%h %h", a1, a2);
                while (busy) @(posedge clk);
                @(posedge clk);
                vram[a1[20:0]] = a2[7:0];
                cpu_wr      <= 1'b1;
                cpu_wr_addr <= {11'h1FC, a1[20:3]};
                @(posedge clk);
                cpu_wr <= 1'b0;
            end
            "E": begin
                while (busy) @(posedge clk);
                repeat (20) @(posedge clk);
                for (k = 0; k < (1 << 21); k = k + 1)
                    if (vram[k] !== expv[k]) begin
                        mism = mism + 1;
                        if (mism <= 20)
                            $display("FAIL video memory %h = %h, expected %h", k, vram[k], expv[k]);
                    end
                errors = errors + mism;
                $display("%0d operations, %0d clocks, %0d bursts read, %0d qwords written, %0d bytes wrong",
                         n_ops, clocks, n_rd, n_wr, mism);
                if (errors == 0) $display("PASS");
                else $display("FAILED (%0d)", errors);
                $finish;
            end
            default: begin
                $display("FAIL: operation '%0s' at %0d", opc, line_no);
                $finish;
            end
        endcase
    end
end

endmodule

`default_nettype wire

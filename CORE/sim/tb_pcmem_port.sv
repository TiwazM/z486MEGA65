// tb_pcmem_port: pcmem_port.sv (the PC memory window's PC side and the SDRAM port-1 sharing)
// with random ISA DMA traffic, random window requests (reads and writes, words and bytes, often
// on the same dword and line as the DMA's), cancels (the QNICE's timeout) and core resets, on
// an SDRAM port model with random accept and response delays (sdram.v's handshake, DQM writes).
//
// Checks: a request on the port never changes or drops before its ready; each window seq runs
// at most once, and never goes on the port after its cancel; "cancelled" = it never ran,
// "done" = it ran once (reads: the right half),
// "unknown" only for a request on the port when the reset came; every DMA request runs once
// with the right read data; every window write is snooped (its dword) from before it is taken
// until HOLD clocks after its ready, and no DMA write is taken while the window's snoop is up.
// Run: CORE/sim/run_pcmem_port.sh [+seed=N]
`timescale 1ns/1ps

module tb_pcmem_port;
    localparam int HOLD   = 16;
    localparam int CYCLES = 400000;

    reg clk = 1'b0;
    always #7.5 clk = ~clk;
    reg reset = 1'b1;
    integer cycle = 0;
    always @(posedge clk) cycle <= cycle + 1;

    reg  [47:0] req = 48'd0;
    wire [20:0] echo;

    reg         sys_valid = 1'b0, sys_write = 1'b0;
    reg  [31:0] sys_addr = 32'd0, sys_din = 32'd0;
    reg   [3:0] sys_be = 4'hF;
    wire        sys_ready, sys_resp_valid;
    wire [31:0] sys_dout;

    wire        mem_valid, mem_write;
    wire [31:0] mem_addr, mem_din;
    wire  [3:0] mem_be;
    wire  [7:0] mem_burstcount;
    reg         mem_ready = 1'b0, mem_resp_valid = 1'b0;
    reg  [31:0] mem_dout = 32'd0;
    wire [31:0] snoop_addr;
    wire        snoop_valid;

    pcmem_port #(.HOLD(HOLD)) dut (
        .clk(clk), .reset(reset), .req(req), .echo(echo),
        .sys_valid(sys_valid), .sys_write(sys_write), .sys_addr(sys_addr), .sys_din(sys_din),
        .sys_be(sys_be), .sys_burstcount(8'd1), .sys_ready(sys_ready),
        .sys_resp_valid(sys_resp_valid), .sys_dout(sys_dout),
        .mem_valid(mem_valid), .mem_write(mem_write), .mem_addr(mem_addr), .mem_din(mem_din),
        .mem_be(mem_be), .mem_burstcount(mem_burstcount), .mem_ready(mem_ready),
        .mem_resp_valid(mem_resp_valid), .mem_dout(mem_dout),
        .snoop_addr(snoop_addr), .snoop_valid(snoop_valid)
    );

    integer errors = 0;
    task automatic fail(input string msg);
        errors = errors + 1;
        if (errors <= 20) $display("FAIL at %0d: %s", cycle, msg);
    endtask

    // -----------------------------------------------------------------------------------------
    // SDRAM port model: 256 dwords (every address folds onto them: many collisions)
    // -----------------------------------------------------------------------------------------
    reg  [31:0] mem [0:255];
    integer i;
    initial for (i = 0; i < 256; i = i + 1) mem[i] = $urandom;

    integer busy_until = 0;
    integer resp_at = -1;
    reg  [31:0] resp_data;
    reg         took = 1'b0;              // taken, ready not yet out
    // the request as presented, for the stability check
    reg         pend = 1'b0;
    reg  [31:0] pend_addr, pend_din;
    reg   [3:0] pend_be;
    reg         pend_write;

    // what the window's requests did on the port, by seq (0..7, reused: cleared at each issue)
    integer dbg_taken [0:7];
    reg  [31:0] dbg_snap [0:7];
    // the DMA's expected read data, in order
    reg  [31:0] dma_exp [0:1023];
    integer dma_exp_w = 0, dma_exp_r = 0;
    integer dma_taken = 0, dbg_total = 0;

    always @(posedge clk) begin : sdram
        reg [31:0] w;
        integer b;
        mem_ready <= 1'b0;
        mem_resp_valid <= 1'b0;
        // stability: once presented, held until ready
        if (pend && !reset) begin
            if (!mem_valid)
                fail("request dropped before its ready");
            else if (mem_addr !== pend_addr || mem_write !== pend_write ||
                     (pend_write && (mem_din !== pend_din || mem_be !== pend_be)))
                fail("request changed before its ready");
        end
        if (reset) begin
            busy_until = 0;
            resp_at = -1;
            took <= 1'b0;
            pend <= 1'b0;
        end else begin
            if (resp_at == cycle) begin
                mem_resp_valid <= 1'b1;
                mem_dout <= resp_data;
                resp_at = -1;
            end
            if (took) begin
                took <= 1'b0;
                pend <= 1'b0;
            end else if (mem_valid && !pend) begin
                pend <= 1'b1;
                pend_addr <= mem_addr; pend_din <= mem_din; pend_be <= mem_be; pend_write <= mem_write;
            end
            if (mem_valid && !took && cycle >= busy_until && resp_at < 0 && ($urandom % 4) != 0) begin
                took <= 1'b1;
                mem_ready <= 1'b1;
                if (mem_burstcount != 8'd1) fail("burstcount not 1");
                if (dut.own) begin
                    dbg_total = dbg_total + 1;
                    dbg_taken[dut.last_seq] = dbg_taken[dut.last_seq] + 1;
                    dbg_snap[dut.last_seq] = mem[mem_addr[9:2]];
                    if (mem_write) begin
                        if (!snoop_valid || snoop_addr[31:2] !== mem_addr[31:2])
                            fail("window write taken without its snoop");
                    end else if (snoop_valid)
                        fail("snoop up for a window read");
                end else begin
                    dma_taken = dma_taken + 1;
                    if (mem_write && snoop_valid)
                        fail("DMA write taken while the window's snoop is up");
                end
                if (mem_write) begin
                    w = mem[mem_addr[9:2]];
                    for (b = 0; b < 4; b = b + 1)
                        if (mem_be[b]) w[8*b +: 8] = mem_din[8*b +: 8];
                    mem[mem_addr[9:2]] = w;
                    busy_until = cycle + 2 + ($urandom % 4);
                end else begin
                    resp_data = mem[mem_addr[9:2]];
                    if (!dut.own) begin
                        dma_exp[dma_exp_w % 1024] = resp_data;
                        dma_exp_w = dma_exp_w + 1;
                    end
                    resp_at = cycle + 2 + ($urandom % 5);
                    busy_until = resp_at + ($urandom % 3);
                end
            end else if (!mem_valid && !took && ($urandom % 8) == 0) begin
                busy_until = cycle + ($urandom % 6);       // the CPU's traffic (port 0)
            end
        end
    end

    // the snoop after a window write: up for at least HOLD clocks after its ready
    integer snoop_since_ready = -1;
    always @(posedge clk) begin
        if (reset)
            snoop_since_ready <= -1;         // a reset ends the hold with the SDRAM's request
        else if (mem_ready && dut.own && mem_write)
            snoop_since_ready <= 0;
        else if (snoop_since_ready >= 0) begin
            if (!snoop_valid) begin
                if (snoop_since_ready < HOLD && !reset)
                    fail($sformatf("snoop dropped %0d clocks after the write's ready", snoop_since_ready));
                snoop_since_ready <= -1;
            end else
                snoop_since_ready <= snoop_since_ready + 1;
        end
    end

    // -----------------------------------------------------------------------------------------
    // ISA DMA model (system.sv's hold register): one request at a time, valid held to ready
    // -----------------------------------------------------------------------------------------
    integer dma_issued = 0, dma_reads_wait = 0;
    always @(posedge clk) begin
        if (reset) begin
            sys_valid <= 1'b0;
            dma_reads_wait = 0;
            dma_exp_r = dma_exp_w;
        end else begin
            if (sys_resp_valid) begin
                if (dma_reads_wait == 0) fail("DMA response without a read");
                else begin
                    if (sys_dout !== dma_exp[dma_exp_r % 1024])
                        fail($sformatf("DMA read %08x, expected %08x", sys_dout, dma_exp[dma_exp_r % 1024]));
                    dma_exp_r = dma_exp_r + 1;
                    dma_reads_wait = dma_reads_wait - 1;
                end
            end
            if (sys_valid) begin
                if (sys_ready) begin
                    sys_valid <= 1'b0;
                    if (!sys_write) dma_reads_wait = dma_reads_wait + 1;
                end
            end else if (dma_reads_wait == 0 && ($urandom % 6) == 0) begin
                sys_valid <= 1'b1;
                sys_write <= $urandom % 2;
                sys_addr  <= ($urandom % 32) << 2;   // the window's dwords too
                sys_din   <= $urandom;
                sys_be    <= ($urandom % 15) + 1;
                dma_issued = dma_issued + 1;
            end
        end
    end

    // -----------------------------------------------------------------------------------------
    // The window's requests, with pc_memwin.vhd's rules (a new seq only when caught up)
    // -----------------------------------------------------------------------------------------
    wire [2:0] echo_seq = echo[20:18];
    wire [1:0] echo_st  = echo[17:16];
    reg  [2:0] seq = 3'd0;
    integer n_done = 0, n_cancel = 0, n_unknown = 0, n_cancel_asked = 0, resets = 0;
    reg  resetting = 1'b0;
    integer reset_seen_seq [0:7];         // a reset came while that seq was on the port

    task automatic issue_and_check;
        reg [25:0] a;
        reg we, by, cancel;
        reg [15:0] d;
        reg [2:0] s;
        integer t, limit;
        reg [31:0] exp;
        a = $urandom % 128;                  // byte address: dwords 0..31
        by = $urandom % 2;
        if (!by) a[0] = 1'b0;
        we = $urandom % 2;
        d = $urandom;
        if (by) d = {d[7:0], d[7:0]};
        cancel = ($urandom % 10) == 0;
        s = seq + 3'd1;
        dbg_taken[s] = 0;
        reset_seen_seq[s] = 0;
        @(negedge clk);
        seq = s;
        req = {s, 1'b1, we, by, a, d};
        limit = cancel ? ($urandom % 12) : 3000;
        t = 0;
        while (echo_seq != s && t < limit) begin @(negedge clk); t = t + 1; end
        if (echo_seq != s) begin
            n_cancel_asked = n_cancel_asked + 1;
            req[44] = 1'b0;                  // disarmed: a cancel, same seq
            t = 0;
            while (echo_seq != s && t < 5000) begin @(negedge clk); t = t + 1; end
            if (echo_seq != s) begin
                fail($sformatf("no answer for seq %0d after a cancel", s));
                return;
            end
        end
        repeat (2) @(negedge clk);           // a late second run would show in dbg_taken
        case (echo_st)
        2'b01: begin
            n_done = n_done + 1;
            if (dbg_taken[s] != 1)
                fail($sformatf("seq %0d done but ran %0d times", s, dbg_taken[s]));
            if (!we) begin
                exp = dbg_snap[s];
                if (echo[15:0] !== (a[1] ? exp[31:16] : exp[15:0]))
                    fail($sformatf("window read %04x, expected %04x", echo[15:0], a[1] ? exp[31:16] : exp[15:0]));
            end
        end
        2'b10: begin
            n_cancel = n_cancel + 1;
            if (dbg_taken[s] != 0)
                fail($sformatf("seq %0d cancelled but ran %0d times", s, dbg_taken[s]));
        end
        2'b11: begin
            n_unknown = n_unknown + 1;
            if (!reset_seen_seq[s]) fail($sformatf("seq %0d unknown without a reset on the port", s));
            if (dbg_taken[s] > 1) fail($sformatf("seq %0d ran %0d times", s, dbg_taken[s]));
        end
        default: fail("echo status 00");
        endcase
    endtask

    // core resets at random moments (the SDRAM model drops its request with it)
    // a request disarmed (the QNICE's timeout) must never go on the port afterwards
    // (own_d, armed_d, seq_d: what pcmem_port saw at the edge that took the port)
    reg own_d = 1'b0, armed_d = 1'b0;
    reg [2:0] seq_d = 3'd0;
    always @(posedge clk) begin
        own_d   <= dut.own;
        armed_d <= req[44];
        seq_d   <= req[47:45];
        if (dut.own && !own_d && !armed_d && seq_d == dut.last_seq)
            fail($sformatf("seq %0d went on the port after its cancel", dut.last_seq));
    end

    // the first clock of a reset, before pcmem_port sees it: was a request on the port?
    reg reset_d = 1'b1;
    always @(posedge clk) begin
        reset_d <= reset;
        if (reset && !reset_d && dut.under_way) reset_seen_seq[dut.last_seq] <= 1;
    end
    always @(posedge clk) begin
        if (!reset && ($urandom % 30000) == 0) begin
            reset <= 1'b1;
            resets = resets + 1;
        end else if (reset && cycle > 20 && ($urandom % 20) == 0)
            reset <= 1'b0;
    end

    integer seed = 1, dummy;
    initial begin
        if ($value$plusargs("seed=%d", seed)) dummy = $urandom(seed);
        for (i = 0; i < 8; i = i + 1) begin dbg_taken[i] = 0; reset_seen_seq[i] = 0; end
        repeat (10) @(posedge clk);
        reset = 1'b0;
        repeat (10) @(posedge clk);
        while (cycle < CYCLES) begin
            issue_and_check();
            repeat ($urandom % 4) @(negedge clk);
        end
        repeat (200) @(posedge clk);
        $display("window: %0d done, %0d cancelled (%0d asked), %0d unknown; DMA %0d issued, %0d taken; %0d resets",
                 n_done, n_cancel, n_cancel_asked, n_unknown, dma_issued, dma_taken, resets);
        if (errors == 0 && n_done > 1000 && dma_taken > 1000)
            $display("tb_pcmem_port PASS");
        else
            $display("tb_pcmem_port FAIL (%0d errors)", errors);
        $finish;
    end
endmodule

// CORE/sim/tb_main_memory_wc.sv: the framebuffer's write combining and read buffer (main_memory.sv
// as tools/z486_sources.py patches it, WC_PATCHES and RB_PATCHES) behind the W32i's DDR3 port
// arbiter (CORE/sv/w32/w32_arb.sv), 2026-12-29.
//
// Random CPU traffic through main_memory's valid/ready port: stores through the linear window
// (CR30 at 64 MB and the fixed one at 248 MB) and the packed banks (A0000h, chain 4, SVGA mode
// and banks 4..31 outside it), of 1 to 4 bytes, in runs like REP MOVSD/MOVSW/MOVSB and
// scattered; reads through both, compared with a byte model; MMU region accesses (the
// accelerator's registers), where every store before them must already be in the video
// memory; plane RAM accesses outside the SVGA modes; system RAM accesses; idle gaps (the 15-clock
// flush); runs of reads (REP LODSD), read-modify-write runs, copies from video memory to video
// memory (overlapping too) and reads of what was just stored, all compared; the accelerator
// writing a block the read buffer holds (it must read it again); wc_off and rb_off switched now
// and then; the read counters (dbg_fb_rd, dbg_rb_fill) against the reads made. Beside it the
// sprite fetcher reads bursts and the
// accelerator writes and reads its own 64 KB, through the same arbiter. The port's slave is a
// 2 MB video memory checking the Avalon bursts (address and length held, the beats in a row, no
// read inside one). At the end all 2 MB are compared. Then the rate: 64 KB of REP MOVSD and of
// scattered stores, with combining off and on, into a slave that drains like HyperRAM behind
// mega65.vhd's avm_fifo (16 entries; 10 HyperRAM clocks a transaction plus 4 per 64-bit word,
// at 100 MHz against the PC's 64 MHz; the scaler not counted); and 64 KB of REP LODSD with the
// read buffer off and on (reads answered 30 clocks after they are taken, 3 more a word).
//
// Run: CORE/sim/run_main_memory_wc.sh

`timescale 1ns / 1ps

module tb_main_memory_wc #(parameter integer SEED = 1, parameter integer NOPS = 40000);
    logic clk = 0;
    logic reset = 1;
    always #5 clk = ~clk;

    // ---------------------------------------------------------------- main_memory's ports
    logic [31:0] cpu_addr = 0;
    logic [31:0] cpu_din = 0;
    logic [31:0] cpu_dout;
    logic        cpu_resp_valid;
    logic [127:0] cpu_line_dout;
    logic        cpu_line_resp_valid;
    logic  [3:0] cpu_be = 0;
    logic  [7:0] cpu_burstcount = 1;
    logic        cpu_line_read = 0;
    logic        cpu_ready;
    logic        cpu_valid = 0;
    logic        cpu_write = 0;
    logic  [1:0] ram_size = 2'd2;          // 64 MB
    logic        wc_off = 0;
    logic        rb_off = 0;
    logic        rb_inval;
    logic        dbg_fb_rd, dbg_rb_fill;
    logic        w32_on = 1;
    logic        w32_lin_ok = 1;
    logic  [7:0] w32_lin_base = 8'h10;    // 64 MB
    logic  [1:0] w32_mmu_at = 2'd2;       // B8000h
    logic        w32m_req;
    logic [14:0] w32m_addr;
    logic  [3:0] w32m_be;
    logic [31:0] w32m_din;
    logic        w32m_we;
    logic        w32m_done = 0;
    logic [31:0] w32m_dout = 32'h1234_5678;
    logic [31:0] mem_addr;
    logic [31:0] mem_din;
    logic [31:0] mem_dout = 32'hCAFE_F00D;
    logic        mem_resp_valid = 0;
    logic [127:0] mem_line_dout = 0;
    logic        mem_line_resp_valid = 0;
    logic  [3:0] mem_be;
    logic  [7:0] mem_burstcount;
    logic        mem_line_read;
    logic        mem_ready;
    logic        mem_valid;
    logic        mem_write;
    logic [16:0] vga_address;
    logic  [7:0] vga_readdata = 8'h5A;
    logic  [7:0] vga_writedata;
    logic  [2:0] vga_memmode = 3'b100;    // 128 KB at A0000h
    logic        vga_read;
    logic        vga_write;
    logic        vga_write_dword;
    logic [31:0] vga_writedata_dword;
    logic        vga_dword_write_ok = 1'b1;
    logic  [5:0] vga_wr_seg = 0;
    logic  [5:0] vga_rd_seg = 0;
    logic        vga_fb_en = 1;
    logic        vga_chain4 = 1;
    logic  [3:0] vga_map_mask = 4'hF;
    logic  [1:0] vga_read_plane = 0;
    logic  [1:0] vga_write_mode = 0;
    logic        vga_wr_done;
    logic [28:0] fb_ddram_addr;
    logic [63:0] fb_ddram_din;
    logic  [7:0] fb_ddram_be;
    logic        fb_ddram_we;
    logic        fb_ddram_rd;
    logic [63:0] fb_ddram_dout;
    logic        fb_ddram_dout_ready;
    logic  [7:0] fb_ddram_burstcnt;
    logic        fb_ddram_busy;

    main_memory #(.ENABLE_SHARED_MAILBOX(0)) dut (.*);

    // ---------------------------------------------------------------- w32_arb and its clients
    logic [28:0] s_addr = 0;               // client 1: the sprite fetcher (reads)
    logic        s_rd = 0;
    logic  [7:0] s_burst = 8'd16;
    logic        s_busy, s_rdy;
    logic [28:0] a_addr = 0;               // client 2: the accelerator
    logic [63:0] a_din = 0;
    logic  [7:0] a_be = 0;
    logic        a_we = 0, a_rd = 0;
    logic        a_busy, a_rdy;
    logic [28:0] p_addr;                   // the port
    logic [63:0] p_din;
    logic  [7:0] p_be;
    logic        p_we, p_rd;
    logic  [7:0] p_burst;
    logic        p_busy;
    logic        p_rdy;
    logic [63:0] p_dout;

    w32_arb arb (
        .clk(clk), .reset(reset),
        .c0_addr(fb_ddram_addr), .c0_din(fb_ddram_din), .c0_be(fb_ddram_be), .c0_we(fb_ddram_we),
        .c0_rd(fb_ddram_rd), .c0_burstcnt(fb_ddram_burstcnt), .c0_busy(fb_ddram_busy),
        .c0_dout_ready(fb_ddram_dout_ready),
        .c1_addr(s_addr), .c1_rd(s_rd), .c1_burstcnt(s_burst), .c1_busy(s_busy), .c1_dout_ready(s_rdy),
        .c2_addr(a_addr), .c2_din(a_din), .c2_be(a_be), .c2_we(a_we), .c2_rd(a_rd),
        .c2_burstcnt(8'd1), .c2_busy(a_busy), .c2_dout_ready(a_rdy),
        .addr(p_addr), .din(p_din), .be(p_be), .we(p_we), .rd(p_rd), .burstcnt(p_burst),
        .busy(p_busy), .dout_ready(p_rdy));
    assign fb_ddram_dout = p_dout;
    assign rb_inval = a_we && !a_busy;          // as system.sv: an accelerator write taken

    // ---------------------------------------------------------------- the video memory (slave)
    localparam [28:0] VBASE = 29'h07F0_0000;   // DDR3 byte 0x3F800000 in 64-bit words
    localparam integer VSIZE = 2 * 1024 * 1024;
    localparam integer ACL_LO = 32'h1F_0000;  // the accelerator's own 64 KB (the CPU stays out)
    logic [7:0] vram [0:VSIZE-1];
    logic [7:0] ref_m [0:VSIZE-1];             // what the CPU wrote, in order
    logic [7:0] acl_m [0:65535];               // what the accelerator wrote
    time        st_time [0:VSIZE-1];
    integer     fails = 0;
    task automatic fail(input string s);
        fails++;
        if (fails <= 20) $display("FAIL at %0t: %s", $time, s);
    endtask

    // the slave's flow: rate mode (a HyperRAM-like drain behind a 16-entry FIFO) or random busy
    logic        rate_mode = 0;
    integer      busy_pct = 30;
    integer      fifo_n = 0;                   // entries (64-bit beats) in the model's FIFO
    integer      tq_beats [0:63];              // its transactions' lengths, in order
    integer      tq_n = 0, tq_head = 0, tq_tail = 0;
    integer      credit = 0;                   // HyperRAM time, 1/100 of its clocks
    logic        rnd_busy = 0;
    assign p_busy = rate_mode ? (fifo_n >= 16) : rnd_busy;

    integer      wleft = 0;                    // beats left in the write burst
    logic [28:0] waddr;
    logic  [7:0] wcnt;
    integer      wbeat;
    integer      rq_n = 0;                     // read beats queued
    logic [28:0] rq_addr [0:255];
    integer      rq_due [0:255];
    integer      rq_h = 0, rq_t = 0;
    integer      cyc = 0;
    integer      c0_tx = 0, c0_beats = 0, c0_wr_q = 0; // the CPU's write transactions, beats
    logic        own0;                          // the port is client 0's (the CPU's) in this clock

    function automatic integer vidx(input logic [28:0] a, input integer b);
        vidx = (a - VBASE) * 8 + b;
    endfunction

    always @(posedge clk) begin
        cyc <= cyc + 1;
        p_rdy <= 0;
        if (!reset) begin
            // a write beat
            if (p_we && !p_busy) begin
                if (wleft == 0) begin
                    waddr = p_addr; wcnt = p_burst; wbeat = 0;
                    if (p_burst == 0 || p_burst > 8) fail($sformatf("write burst of %0d", p_burst));
                    wleft = p_burst;
                    if (rate_mode) begin
                        tq_beats[tq_tail] = p_burst; tq_tail = (tq_tail + 1) % 64; tq_n++;
                    end
                    if (arb.owner == 2'd0) begin c0_tx++; c0_wr_q = c0_wr_q + p_burst; end
                end else begin
                    if (p_addr != waddr || p_burst != wcnt)
                        fail($sformatf("burst beat %0d: address %h/%0d, expected %h/%0d", wbeat,
                                       p_addr, p_burst, waddr, wcnt));
                end
                if (p_addr + wbeat - VBASE >= VSIZE / 8 || p_addr < VBASE)
                    fail($sformatf("write outside the video memory: %h", p_addr));
                else
                    for (int b = 0; b < 8; b++)
                        if (p_be[b]) vram[vidx(waddr + wbeat, b)] = p_din[8*b +: 8];
                if (arb.owner == 2'd0) c0_beats++;
                if (rate_mode) fifo_n++;
                wbeat++;
                wleft--;
            end else if (p_we && wleft == 0 && p_rd)
                ;
            // a read
            if (p_rd && !p_busy) begin
                if (wleft != 0) fail("a read inside a write burst");
                for (int i = 0; i < p_burst; i++) begin
                    rq_addr[rq_t] = p_addr + i;
                    rq_due[rq_t] = rate_mode ? cyc + 30 + 3 * i : cyc + 3 + $urandom_range(0, 5) + i;
                    rq_t = (rq_t + 1) % 256; rq_n++;
                end
                if (rate_mode) begin
                    tq_beats[tq_tail] = p_burst; tq_tail = (tq_tail + 1) % 64; tq_n++; fifo_n++;
                end
            end
            if (rq_n > 0 && rq_due[rq_h] <= cyc) begin
                for (int b = 0; b < 8; b++)
                    p_dout[8*b +: 8] <= (rq_addr[rq_h] >= VBASE && rq_addr[rq_h] - VBASE < VSIZE / 8) ?
                                        vram[vidx(rq_addr[rq_h], b)] : 8'hEE;
                p_rdy <= 1;
                rq_h = (rq_h + 1) % 256; rq_n--;
            end
            // the HyperRAM-like drain: 156.25 HyperRAM clocks per 100 PC clocks
            if (rate_mode && tq_n > 0) begin
                credit = credit + 156;
                if (credit >= (10 + 4 * tq_beats[tq_head]) * 100) begin
                    credit = credit - (10 + 4 * tq_beats[tq_head]) * 100;
                    fifo_n = fifo_n - tq_beats[tq_head];
                    tq_head = (tq_head + 1) % 64; tq_n--;
                end
            end else if (rate_mode)
                credit = 0;
        end
    end
    always @(negedge clk) rnd_busy <= ($urandom_range(0, 99) < busy_pct);

    // ---------------------------------------------------------------- the sprite and the accelerator
    logic other_on = 1;
    // the sprite: a 16-word burst read now and then, held until taken
    always @(posedge clk) begin
        if (reset || !other_on) s_rd <= 0;
        else if (s_rd && !s_busy) s_rd <= 0;
        else if (!s_rd && $urandom_range(0, 399) == 0) begin
            s_addr <= VBASE + $urandom_range(0, VSIZE / 8 - 17);
            s_rd <= 1;
        end
    end
    // the accelerator: single writes and reads in its own 64 KB; dir_go: one write the test asks
    // for; other_on = 0 stops new random requests (one taken already completes)
    logic        dir_go = 0;
    logic [28:0] dir_addr = 0;
    logic [63:0] dir_din = 0;
    logic  [7:0] dir_be = 0;
    always @(posedge clk) begin
        if (reset) begin a_we <= 0; a_rd <= 0; end
        else if ((a_we || a_rd) && !a_busy) begin
            if (a_we)
                for (int b = 0; b < 8; b++)
                    if (a_be[b]) acl_m[(a_addr - VBASE) * 8 - ACL_LO + b] = a_din[8*b +: 8];
            a_we <= 0; a_rd <= 0;
        end else if (!a_we && !a_rd && dir_go) begin
            a_addr <= dir_addr; a_din <= dir_din; a_be <= dir_be; a_we <= 1;
            dir_go <= 0;
        end else if (other_on && !a_we && !a_rd && $urandom_range(0, 99) < 3) begin
            a_addr <= VBASE + ACL_LO / 8 + $urandom_range(0, 8191);
            a_din <= {$urandom, $urandom};
            a_be <= $urandom;
            if ($urandom_range(0, 2) == 0) a_rd <= 1; else a_we <= 1;
        end
    end

    // ---------------------------------------------------------------- system RAM and the MMU region
    // the SDRAM takes a request in a clock where it is free (1 in 3), answers a read a clock later
    logic ram_free = 0;
    always @(posedge clk) ram_free <= ($urandom_range(0, 2) == 0);
    assign mem_ready = mem_valid && ram_free;
    logic mem_rd_pend = 0;
    always @(posedge clk) begin
        mem_resp_valid <= 0;
        if (mem_valid && mem_ready && !mem_write) mem_rd_pend <= 1;
        else if (mem_rd_pend) begin mem_resp_valid <= 1; mem_rd_pend <= 0; end
    end

    // stores accepted since the last MMU access, which must be in the video memory by then
    integer dirty [0:4095];
    integer ndirty = 0;
    integer mmu_checks = 0;
    integer mmu_wait = 0;
    always @(posedge clk) begin
        w32m_done <= 0;
        if (mmu_wait > 0) begin
            mmu_wait <= mmu_wait - 1;
            if (mmu_wait == 1) w32m_done <= 1;
        end
        if (w32m_req) begin
            mmu_checks <= mmu_checks + 1;
            for (int i = 0; i < ndirty && i < 4096; i++)
                if (vram[dirty[i]] !== ref_m[dirty[i]]) begin
                    if (fails == 0)
                        $display("  wc_valid %0d blk %h be %h state %0d busy %0d owner %0d; byte %h vram %h ref %h stored at %0t; wc_off %0d",
                                 dut.wc_valid, dut.wc_blk, dut.wc_be, dut.state, dut.vga_busy, arb.owner,
                                 dirty[i], vram[dirty[i]], ref_m[dirty[i]], st_time[dirty[i]], wc_off);
                    fail($sformatf("MMU access with a store still held: byte %h", dirty[i]));
                end
            ndirty = 0;
            mmu_wait <= $urandom_range(1, 6);
        end
    end

    // ---------------------------------------------------------------- the CPU
    integer ops = 0, n_st = 0, n_rd = 0, n_mmu = 0, n_ram = 0, n_plane = 0;
    integer n_fbrd = 0, n_dbg_rd = 0, n_dbg_fill = 0, n_acl = 0;
    always @(posedge clk) begin
        if (dbg_fb_rd) n_dbg_rd <= n_dbg_rd + 1;
        if (dbg_rb_fill) n_dbg_fill <= n_dbg_fill + 1;
    end

    // one access; drives at negedges, a request is taken at the posedge after cpu_ready is seen
    task automatic cpu(input bit wr, input logic [31:0] a, input logic [31:0] d,
                       input logic [3:0] be, output logic [31:0] q);
        @(negedge clk);
        cpu_valid = 1; cpu_write = wr; cpu_addr = a; cpu_din = d; cpu_be = be; cpu_burstcount = 1;
        do @(negedge clk); while (!cpu_ready);
        @(posedge clk); #1;                          // taken at this edge: the CPU lets go
        cpu_valid = 0;
        if (!wr) begin
            while (!cpu_resp_valid) @(negedge clk);
            q = cpu_dout;
        end
    endtask
    task automatic idle(input integer n);
        @(negedge clk); cpu_valid = 0;
        repeat (n) @(negedge clk);
    endtask

    // where a CPU address lands in the 2 MB (-1: not in the video memory)
    function automatic integer fb_off(input logic [31:0] a, input bit rd);
        logic [5:0] bank;
        if (a[31:22] == {2'b00, w32_lin_base} || a[31:22] == 10'h03E) fb_off = a[20:0];
        else if (a[31:16] == 16'h000A && (vga_fb_en || (vga_chain4 &&
                 (rd ? vga_rd_seg[4:2] : vga_wr_seg[4:2]) != 0))) begin
            bank = rd ? vga_rd_seg : vga_wr_seg;
            fb_off = {bank[4:0], a[15:0]};
        end else fb_off = -1;
    endfunction

    task automatic store(input logic [31:0] a, input logic [31:0] d, input logic [3:0] be);
        logic [31:0] q;
        integer o;
        o = fb_off({a[31:2], 2'b00}, 0);
        cpu(1, {a[31:2], 2'b00}, d, be, q);
        n_st++;
        if (o >= 0)
            for (int b = 0; b < 4; b++)
                if (be[b]) begin
                    ref_m[o + b] = d[8*b +: 8];
                    st_time[o + b] = $time;
                    if (ndirty < 4096) begin dirty[ndirty] = o + b; ndirty++; end
                end
    endtask
    task automatic load(input logic [31:0] a);
        logic [31:0] q;
        integer o;
        o = fb_off({a[31:2], 2'b00}, 1);
        cpu(0, {a[31:2], 2'b00}, 0, 4'hF, q);
        n_rd++;
        if (o >= 0) begin
            n_fbrd++;
            for (int b = 0; b < 4; b++)
                if (q[8*b +: 8] !== ((o + b >= ACL_LO) ? acl_m[o + b - ACL_LO] : ref_m[o + b]))
                    fail($sformatf("read %h byte %0d: %h, expected %h (rb_off %0d wc_off %0d)", a, b,
                                   q[8*b +: 8], (o + b >= ACL_LO) ? acl_m[o + b - ACL_LO] : ref_m[o + b],
                                   rb_off, wc_off));
        end
    endtask

    // the accelerator writes a word of a block the read buffer holds: reading it again must
    // give the new bytes
    task automatic acl_check();
        integer o, w;
        logic [31:0] a;
        @(negedge clk); other_on = 0;
        repeat (4) @(negedge clk);
        while (a_we || a_rd) @(negedge clk);
        o = ACL_LO + ($urandom_range(0, 65535 - 32) & ~31);
        a = ($urandom_range(0, 1) ? 32'h0F80_0000 : 32'h0400_0000) + o;
        load(a + 4 * $urandom_range(0, 7));        // the block into the read buffer
        w = o / 8 + $urandom_range(0, 3);
        @(negedge clk);
        dir_addr = VBASE + w; dir_din = {$urandom, $urandom}; dir_be = $urandom_range(1, 255);
        dir_go = 1;
        do @(negedge clk); while (dir_go || a_we);
        for (int i = 0; i < 8; i++) load(a + 4 * i);
        n_acl++;
        @(negedge clk); other_on = 1;
    endtask

    // a byte enable of 1 to 4 bytes in a row
    function automatic logic [3:0] rnd_be();
        case ($urandom_range(0, 9))
            0, 1, 2, 3: rnd_be = 4'hF;
            4: rnd_be = 4'h3; 5: rnd_be = 4'hC; 6: rnd_be = 4'h1; 7: rnd_be = 4'h8;
            8: rnd_be = 4'h6; default: rnd_be = ($urandom_range(0, 1)) ? 4'h7 : 4'hE;
        endcase
    endfunction
    // a CPU address for a framebuffer offset outside the accelerator's 64 KB
    function automatic logic [31:0] rnd_lfb(input integer off);
        rnd_lfb = ($urandom_range(0, 3) == 0 ? 32'h0F80_0000 : 32'h0400_0000) + off;
    endfunction

    task automatic run_random();
        integer kind, n, off, step, bank;
        logic [31:0] base, q;
        logic [3:0] be;
        for (ops = 0; ops < NOPS; ops++) begin
            kind = $urandom_range(0, 99);
            if (kind < 30) begin                        // a run of stores through the window
                n = $urandom_range(1, 48);
                be = rnd_be();
                step = (be == 4'hF) ? 4 : ($urandom_range(0, 1) ? 4 : 2);
                off = $urandom_range(0, ACL_LO - 4 * 64 - 4) & ~3;
                base = rnd_lfb(off);
                for (int i = 0; i < n; i++) begin
                    store(base + i * step, $urandom, (step == 2 && i[0]) ? 4'hC : be);
                    if ($urandom_range(0, 15) == 0) idle($urandom_range(0, 20));
                end
            end else if (kind < 50) begin               // a run through the banks
                bank = $urandom_range(0, 30);
                @(negedge clk); vga_wr_seg = bank; vga_rd_seg = $urandom_range(0, 30);
                if (!vga_fb_en && bank < 4) vga_wr_seg = bank + 4;
                n = $urandom_range(1, 40);
                off = $urandom_range(0, 65535 - 4 * 48) & ~3;
                be = rnd_be();
                for (int i = 0; i < n; i++) store(32'h000A_0000 + off + 4 * i, $urandom, be);
            end else if (kind < 56) begin               // scattered stores
                store(rnd_lfb($urandom_range(0, ACL_LO - 4)), $urandom, rnd_be());
            end else if (kind < 62) begin               // reads, modify-writes, copies, store+read
                n = $urandom_range(1, 40);
                off = $urandom_range(0, ACL_LO - 4 * 128 - 4) & ~3;
                base = rnd_lfb(off);
                case ($urandom_range(0, 3))
                    0: for (int i = 0; i < n; i++) load(base + 4 * i);          // REP LODSD
                    1: for (int i = 0; i < n; i++) begin                        // read, modify, write
                        load(base + 4 * i);
                        store(base + 4 * i, $urandom, rnd_be());
                    end
                    2: begin                                                    // a copy, overlapping or not
                        step = $urandom_range(0, 1) ? 4 * $urandom_range(1, 12) : 4 * $urandom_range(16, 100);
                        for (int i = 0; i < n; i++) begin
                            load(base + 4 * i);
                            store(base + step + 4 * i, $urandom, 4'hF);
                        end
                    end
                    default: for (int i = 0; i < n; i++) begin                  // store, then read near it
                        store(base + 4 * i, $urandom, rnd_be());
                        load(base + 4 * ($urandom_range(0, 1) ? i : (i ^ $urandom_range(1, 7))));
                    end
                endcase
            end else if (kind < 74) begin               // reads through the window or a bank
                if ($urandom_range(0, 1)) load(rnd_lfb($urandom_range(0, ACL_LO - 4)));
                else begin
                    @(negedge clk);
                    vga_rd_seg = $urandom_range(0, 30);
                    if (!vga_fb_en && vga_rd_seg < 4) vga_rd_seg = vga_rd_seg + 4;
                    load(32'h000A_0000 + $urandom_range(0, 65535));
                end
            end else if (kind < 80) begin               // the accelerator's registers
                cpu($urandom_range(0, 1), 32'h000B_8000 + ($urandom_range(0, 32767) & ~3),
                    $urandom, 4'hF, q);
                n_mmu++;
            end else if (kind < 88) begin               // system RAM
                cpu($urandom_range(0, 1), $urandom_range(32'h0010_0000, 32'h00FF_FFFF) & ~3, $urandom, 4'hF, q);
                n_ram++;
            end else if (kind < 92) begin               // the plane RAM (outside the SVGA modes)
                @(negedge clk); vga_fb_en = 0; vga_wr_seg = $urandom_range(0, 3);
                vga_rd_seg = vga_wr_seg;
                cpu($urandom_range(0, 1), 32'h000A_0000 + ($urandom_range(0, 65535) & ~3),
                    $urandom, 4'hF, q);
                n_plane++;
                @(negedge clk); vga_fb_en = ($urandom_range(0, 3) != 0);
            end else if (kind < 97) begin               // idle: the buffer empties by itself
                idle($urandom_range(0, 40));
            end else if (kind < 98) begin               // the accelerator writes a held block
                acl_check();
            end else begin                              // write combining, the read buffer off or on
                @(negedge clk); wc_off = ($urandom_range(0, 3) == 0); rb_off = ($urandom_range(0, 3) == 0);
            end
        end
        idle(64);
    endtask

    // the rate: n stores (REP MOVSD, or scattered over the window), the clocks they take
    task automatic rate(input bit scattered, input bit off, input integer n, output integer clocks);
        integer t0;
        logic [31:0] q;
        @(negedge clk); wc_off = off;
        t0 = cyc;
        for (int i = 0; i < n; i++)
            store(32'h0400_0000 + (scattered ? ($urandom_range(0, ACL_LO / 4 - 1) * 4) : 4 * i),
                  $urandom, 4'hF);
        load(32'h0400_0000);                          // waits for every store to reach memory
        clocks = cyc - t0;
    endtask

    // the read rate: n dwords of REP LODSD through the window, the clocks they take
    task automatic rate_rd(input bit off, input integer n, output integer clocks);
        integer t0;
        @(negedge clk); rb_off = off;
        t0 = cyc;
        for (int i = 0; i < n; i++) load(32'h0400_0000 + 4 * i);
        clocks = cyc - t0;
    endtask

    integer c_off_seq, c_on_seq, c_off_sc, c_on_sc, tx0, b0, r_off, r_on, f0;
    initial begin
        repeat (SEED * 101) void'($urandom);
        for (int i = 0; i < VSIZE; i++) begin vram[i] = 0; ref_m[i] = 0; end
        for (int i = 0; i < 65536; i++) acl_m[i] = 0;
        repeat (5) @(posedge clk);
        reset = 0;
        repeat (5) @(posedge clk);

        run_random();
        for (int i = 0; i < VSIZE; i++)
            if (i < ACL_LO && vram[i] !== ref_m[i]) begin
                fail($sformatf("video memory byte %h: %h, expected %h", i, vram[i], ref_m[i]));
            end else if (i >= ACL_LO && vram[i] !== acl_m[i - ACL_LO]) begin
                fail($sformatf("accelerator byte %h: %h, expected %h", i, vram[i], acl_m[i - ACL_LO]));
            end
        $display("random: %0d operations (%0d stores, %0d reads, %0d MMU, %0d RAM, %0d plane RAM), the CPU's write transactions %0d with %0d words; MMU checks %0d",
                 NOPS, n_st, n_rd, n_mmu, n_ram, n_plane, c0_tx, c0_beats, mmu_checks);
        $display("random: %0d framebuffer reads, counted %0d, read-buffer bursts %0d; accelerator checks %0d",
                 n_fbrd, n_dbg_rd, n_dbg_fill, n_acl);
        if (n_dbg_rd != n_fbrd) fail($sformatf("dbg_fb_rd counted %0d reads, %0d made", n_dbg_rd, n_fbrd));
        if (n_dbg_fill == 0 || n_dbg_fill >= n_fbrd) fail("read-buffer bursts out of range");

        // the rate, without the other clients
        @(negedge clk); other_on = 0; busy_pct = 0; rate_mode = 1;
        repeat (20) @(posedge clk);
        tx0 = c0_tx; b0 = c0_beats;
        rate(0, 1, 16384, c_off_seq);
        $display("REP MOVSD 64 KB, combining off: %0d clocks, %0d transactions (%0d words): %0.1f MB/s at 64 MHz",
                 c_off_seq, c0_tx - tx0, c0_beats - b0, 65536.0 * 64.0 / c_off_seq);
        tx0 = c0_tx; b0 = c0_beats;
        rate(0, 0, 16384, c_on_seq);
        $display("REP MOVSD 64 KB, combining on:  %0d clocks, %0d transactions (%0d words): %0.1f MB/s at 64 MHz",
                 c_on_seq, c0_tx - tx0, c0_beats - b0, 65536.0 * 64.0 / c_on_seq);
        tx0 = c0_tx; b0 = c0_beats;
        rate(1, 1, 4096, c_off_sc);
        $display("4096 scattered stores, combining off: %0d clocks (%0d transactions)", c_off_sc, c0_tx - tx0);
        tx0 = c0_tx; b0 = c0_beats;
        rate(1, 0, 4096, c_on_sc);
        $display("4096 scattered stores, combining on:  %0d clocks (%0d transactions)", c_on_sc, c0_tx - tx0);
        if (c_on_seq * 2 > c_off_seq) fail("REP MOVSD not at least twice as fast with combining");
        rate_rd(1, 16384, r_off);
        $display("REP LODSD 64 KB, read buffer off: %0d clocks: %0.1f MB/s at 64 MHz", r_off, 65536.0 * 64.0 / r_off);
        f0 = n_dbg_fill;
        rate_rd(0, 16384, r_on);
        $display("REP LODSD 64 KB, read buffer on:  %0d clocks (%0d bursts): %0.1f MB/s at 64 MHz", r_on,
                 n_dbg_fill - f0, 65536.0 * 64.0 / r_on);
        if (r_on * 2 > r_off) fail("REP LODSD not at least twice as fast with the read buffer");
        if (c_on_sc > c_off_sc + c_off_sc / 20) fail("scattered stores more than 5 % slower with combining");

        if (fails == 0) $display("PASS (seed %0d)", SEED);
        else $display("FAILED: %0d errors (seed %0d)", fails, SEED);
        $finish;
    end
    initial begin
        #200_000_000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule

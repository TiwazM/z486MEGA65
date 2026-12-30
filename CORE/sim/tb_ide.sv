`timescale 1ns/1ps

// z486 for MEGA65
//
// Testbench: the hard disk from the SD card. z486_MiSTer's ide.v (the first IDE channel, driven
// through its real I/O adapter, 8-bit registers and the 16-bit data port) and rtc.v (the CMOS)
// against pc_mgmt.vhd (the management bus) and disk_sd.vhd (the image file through the SD engine
// port), with a model of the SD host controller's engine port behind them. The test does what
// the Bochs BIOS's ATA probe and INT 13h do: soft reset (the master, then the slave, which is
// not there: its task file and status read 00h, a command for it is not taken), IDENTIFY, LBA28 reads across the image file's two extents, writes, SET
// MULTIPLE and READ MULTIPLE, an unknown command (aborted), CHS reads and a write (16 heads x 63
// sectors, the task file counting on); block mode (SET MULTIPLE 16 and 4, READ and WRITE MULTIPLE:
// a DRQ block and an interrupt per 16 or 4 sectors, the last block what is left, READ/WRITE
// SECTORS still one); and the CMOS's hard disk bytes. Then
// a reset on the clock that starts a sector's copy: the next read's copy still checked.
// SLOT/CARD0/CARD1: the image on the back card, or a slot without a card (sdslots' ready).
// CORE/sim/run_disks.sh runs it with xsim.
//
// Licensed under GPL v3

module tb_ide #(
    // the engine model's pace: clocks per read byte, and clocks between a block's last byte
    // and its e_blk (the real engine: 2 and ~34, its CRC; 1 and 0: as fast as it goes)
    parameter int E_PER = 1,
    parameter int E_CRC = 0,
    // disk_sd's G_FAULT: every FAULT-th answer's first copy reads its last byte wrong (pc_mgmt
    // must copy it again)
    parameter int FAULT = 0,
    // disk_sd's G_LUTRAM: 1, the ring and the write buffer in LUT RAM; 2, the ring in block RAM
    // with its ECC
    parameter int LUTRAM = 0,
    // disk_sd's G_ECC_INJ / G_ECC_INJ2 (LUTRAM 2): every ECC-th word written into the ring gets
    // one bit wrong (the ECC puts it right: no copy may fail), every ECC2-th two (not put right:
    // the checksum fails and the sector comes again fresh from the card, as with FAULT)
    parameter int ECC = 0,
    parameter int ECC2 = 0,
    // the image's card (MODE bit 1: 0 the bottom tray, 1 the back slot), and which slots have a
    // card: sdslots holds a slot's controller in reset without one, so the engine port shows
    // that slot not ready while its slot bit names it
    parameter int SLOT = 0,
    parameter int CARD0 = 1,
    parameter int CARD1 = 1,
    // pc_mgmt's hr_gap_i: the least time from ide.v's request (a command, or the PC's read of a
    // block's last word) to a read sector's DRQ and interrupt, in 32 clocks (issue 7; 0: none)
    parameter int GAP = 29,
    // RAND: so many commands of a random mix at the end (SEED), 0: none
    parameter int RAND = 0,
    parameter int SEED = 4711
);
    // a copy may fail (FAULT, or two wrong bits from ECC2): the SD read counts then differ
    localparam bit FLT = FAULT != 0 || ECC2 != 0;
    reg clk = 0;
    always #7.8125 clk = ~clk;              // the PC's 64 MHz
    reg qclk = 0;
    always #10 qclk = ~qclk;                // QNICE's 50 MHz
    reg reset_n = 0;
    reg qrst = 1;

    // ------------------------------------------------------------------------------------------
    // The PC: I/O adapter, IDE channel, CMOS
    // ------------------------------------------------------------------------------------------
    reg [31:2] cpu_addr = 0;
    reg [3:0] cpu_be = 0;
    reg [31:0] cpu_din = 0;
    wire [31:0] cpu_dout;
    reg cpu_io_rd = 0, cpu_io_wr = 0;
    wire cpu_io_ready;
    wire [15:0] io_address;
    wire io_read, io_write;
    wire [7:0] io_writedata, rtc_readdata;
    wire [3:0] w_address;
    wire w_read, w_write, w_32;
    wire [31:0] w_writedata, ide_readdata;
    wire ide_sel = io_address[15:3] == (16'h1f0 >> 3) || io_address == 16'h3f6;
    wire rtc_sel = io_address[15:1] == (16'h070 >> 1);
    iobus_adapter adapter (
        .clk(clk), .reset_n(reset_n),
        .cpu_addr(cpu_addr), .cpu_be(cpu_be), .cpu_din(cpu_din),
        .cpu_dout(cpu_dout), .cpu_io_rd(cpu_io_rd), .cpu_io_wr(cpu_io_wr),
        .cpu_io_ready(cpu_io_ready), .io_address(io_address),
        .io_read(io_read), .io_write(io_write), .io_writedata(io_writedata),
        .io_readdata(ide_sel ? ide_readdata[7:0] : rtc_sel ? rtc_readdata : 8'hff),
        .ide_address(w_address), .ide_read(w_read), .ide_write(w_write),
        .ide_writedata(w_writedata), .ide_readdata(ide_readdata), .ide_32(w_32),
        .ide_hold(1'b0), .direct_readdata(8'hff), .direct_handled(1'b0)
    );

    wire [15:0] mgmt_address, mgmt_writedata, mgmt_readdata, ide_mgmt_readdata;
    wire mgmt_read, mgmt_write;
    wire [2:0] ide_request;
    wire irq14, nodata;
    wire wide = w_read | w_write;
    ide ide0 (
        .clk(clk), .rst_n(reset_n), .irq(irq14), .drq(),
        .use_fast(1'b1), .no_data(nodata), .drive_en(),
        .io_address(wide ? w_address : {io_address[9], io_address[2:0]}),
        .io_read((io_read && ide_sel) || w_read), .io_readdata(ide_readdata),
        .io_write((io_write && ide_sel) || w_write),
        .io_writedata(wide ? w_writedata : {24'd0, io_writedata}),
        .io_32(wide ? w_32 : 1'b0), .io_wait(),
        .request(ide_request),
        .mgmt_address(mgmt_address[3:0]),
        .mgmt_write(mgmt_write && mgmt_address[15:8] == 8'hF0),
        .mgmt_writedata(mgmt_writedata),
        .mgmt_read(mgmt_read && mgmt_address[15:8] == 8'hF0),
        .mgmt_readdata(ide_mgmt_readdata)
    );
    assign mgmt_readdata = mgmt_address[15:8] == 8'hF0 ? ide_mgmt_readdata : 16'h0001;
    rtc u_rtc (
        .clk(clk), .rst_n(reset_n), .irq(),
        .io_address(io_address[0]), .io_read(io_read && rtc_sel), .io_readdata(rtc_readdata),
        .io_write(io_write && rtc_sel), .io_writedata(io_writedata),
        .bootcfg(6'd0), .ram_size(2'd2), .fpu_off(1'b0),
        .mgmt_address(mgmt_address[7:0]), .mgmt_write(mgmt_write && mgmt_address[15:8] == 8'hF4),
        .mgmt_writedata(mgmt_writedata[7:0]), .clock_rate(28'd64000000)
    );

    // ------------------------------------------------------------------------------------------
    // The bridge
    // ------------------------------------------------------------------------------------------
    wire sd_req, sd_req_wr, sd_done, sd_err;
    wire [1:0] sd_req_unit;
    wire [31:0] sd_req_lba;
    wire [8:0] sd_req_cnt;
    wire [8:0] buf_addr;
    wire buf_we;
    wire [7:0] buf_wd, buf_rd;
    wire buf_bad, sd_req_fresh;
    wire [159:0] mnt;
    reg  [64:0] rtc_word = {1'b0, 8'h40, 8'h04, 8'h26, 8'h10, 8'h30, 8'h12, 8'h34, 8'h56};
    reg         rtc_sync = 1'b0;   // the PC restarts (mega65.vhd p_main_rtc_sync)

    pc_mgmt #(.G_CLK_HZ(6400000)) mgmt (
        .clk_i(clk), .rst_i(!reset_n),
        .mgmt_address_o(mgmt_address), .mgmt_read_o(mgmt_read), .mgmt_write_o(mgmt_write),
        .mgmt_writedata_o(mgmt_writedata), .mgmt_readdata_i(mgmt_readdata),
        .fdd_request_i(2'b00), .ide_request_i(ide_request), .hr_gap_i(8'(GAP)), .ide1_request_i(3'b000), .rtc_i(rtc_word), .rtc_sync_i(rtc_sync), .mnt_i(mnt),
        .sd_req_o(sd_req), .sd_req_wr_o(sd_req_wr), .sd_req_unit_o(sd_req_unit),
        .sd_req_lba_o(sd_req_lba), .sd_req_cnt_o(sd_req_cnt), .sd_req_fresh_o(sd_req_fresh), .sd_done_i(sd_done), .sd_err_i(sd_err),
        .buf_addr_o(buf_addr), .buf_we_o(buf_we), .buf_wd_o(buf_wd), .buf_rd_i(buf_rd), .buf_bad_i(buf_bad)
    );

    reg [27:0] q_addr = 0;

    // Issue 7: the clocks from ide.v's request (a command, or the PC's read of a block's last
    // word) to a read sector's DRQ and interrupt (pc_mgmt's status write with DRQ), the least
    // of them over the run's READ SECTORS (20h, 21h, C4h)
    reg [7:0] g_cmd = 8'h00;
    integer g_clk = 0, g_min = 1 << 30, g_n = 0;
    always @(posedge clk) begin
        if (io_write && ide_sel && io_address == 16'h1f7) g_cmd <= io_writedata;
        if (ide_request == 3'b000) g_clk <= 0;
        else g_clk <= g_clk + 1;
        if (mgmt_write && mgmt_address == 16'hF005 && mgmt_writedata[11] &&
            (g_cmd == 8'h20 || g_cmd == 8'h21 || g_cmd == 8'hC4)) begin
            g_n <= g_n + 1;
            if (g_clk < g_min) g_min <= g_clk;
        end
    end
    reg [15:0] q_wdata = 0;
    reg q_ce = 0, q_we = 0;
    wire [15:0] q_rdata;
    wire q_wait;
    wire [63:0] q2c;
    wire [75:0] c2q;
    disk_sd #(.G_QNICE_HZ(50000000), .G_LUTRAM(LUTRAM), .G_FAULT(FAULT), .G_ECC_INJ(ECC), .G_ECC_INJ2(ECC2)) sd (
        .qnice_clk_i(qclk), .qnice_rst_i(qrst),
        .qnice_addr_i(q_addr), .qnice_data_i(q_wdata), .qnice_ce_i(q_ce), .qnice_unit_i(2'b00), .qnice_we_i(q_we),
        .qnice_data_o(q_rdata), .qnice_wait_o(q_wait),
        .sd_q2c_i(q2c), .sd_c2q_o(c2q), .mnt_o(mnt),
        .req_i(sd_req), .req_wr_i(sd_req_wr), .req_unit_i(sd_req_unit), .req_lba_i(sd_req_lba),
        .req_cnt_i(sd_req_cnt), .req_fresh_i(sd_req_fresh), .done_o(sd_done), .done_err_o(sd_err),
        .main_clk_i(clk), .buf_addr_i(buf_addr), .buf_we_i(buf_we), .buf_wd_i(buf_wd),
        .buf_rd_o(buf_rd), .buf_bad_o(buf_bad)
    );

    // ------------------------------------------------------------------------------------------
    // The image: 200000 sectors, base 9000, 8 sectors per cluster, extents (100, 10) and
    // (500, 100000): sectors 0..79 in the first, 80.. in the second
    // ------------------------------------------------------------------------------------------
    localparam integer TOTAL = 200000;
    function automatic integer blk(input integer lba);
        integer c;
        c = lba / 8;
        blk = 9000 + ((c < 10) ? 100 + c : 500 + c - 10) * 8 + lba % 8;
    endfunction
    function automatic [7:0] sdbyte(input integer b, input integer i);
        sdbyte = 8'(b * 7 ^ i ^ (i >> 8) ^ 8'h5a);
    endfunction
    function automatic [15:0] pattern(input integer lba, input integer w);
        pattern = 16'(lba * 1000 + w * 3 + 16'h1234);
    endfunction

    // The SD engine port: ready; a START moves COUNT blocks from ADDR on, each after a while;
    // block k only once k < LIMIT (it waits), ABORT ends the transfer at the next block
    // boundary. RDBLK / WRBLK: the block within the transfer. preempt_after ends a transfer
    // early after that many blocks (as QNICE's own SD access does), err_block fails the transfer
    // that reaches that SD block once. A write block takes WR_BUSY clocks after its data (the
    // card programming it), so the PC gets ahead of the card.
    reg e_busy = 0, e_done = 0, e_err = 0, e_blk = 0, e_rdwe = 0;
    reg [8:0] e_rdidx = 0, e_wridx = 0;
    reg [7:0] e_rddata = 0;
    reg [15:0] e_rdblk = 0, e_wrblk = 0;
    // sdslots: during a transfer the port is its slot's controller, else the one the slot bit
    // names (C2Q_SLOT, bit 75)
    reg eng_slot = 0;
    wire eng_cur = e_busy ? eng_slot : c2q[75];
    wire e_ready = eng_cur ? CARD1 != 0 : CARD0 != 0;
    assign q2c = {e_wridx, e_wrblk, e_rddata, e_rdidx, e_rdblk, e_rdwe, e_blk, e_err, e_done,
                  e_busy, e_ready};
    integer eng_reads = 0, eng_blocks = 0, eng_writes = 0, eng_aborts = 0, write_errors = 0;
    integer eng_waborts = 0;                    // the aborts that ended a write transfer
    integer eng_wblocks = 0, eng_wwait = 0, wr_busy = 200;
    integer preempt_after = -1, err_block = -1, max_ahead = 0;
    integer written [integer];                  // SD block: how many times it was written
    integer expect_write_lba [integer];
    always begin
        integer b, i, k, n;
        bit wr, stop;
        @(posedge qclk);
        if (c2q[0]) begin
            b = c2q[34:3];
            wr = c2q[1];
            n = c2q[50:35];
            if (c2q[75] != SLOT) $fatal(1, "engine: a transfer on slot %0d, the image is on %0d", c2q[75], SLOT);
            if (!e_ready) $fatal(1, "engine: a START to slot %0d, which has no card", c2q[75]);
            eng_slot <= c2q[75];
            e_busy <= 1;
            repeat (40) @(posedge qclk);
            if (!wr) begin
                eng_reads++;
                stop = 0;
                for (k = 0; k < n && !stop; k++) begin
                    while (!c2q[2] && k >= c2q[66:51]) @(posedge qclk);
                    if (c2q[2]) begin
                        stop = 1;
                    end else if (b + k == err_block) begin
                        err_block = -1;
                        e_err <= 1;
                        stop = 1;
                    end else begin
                        e_rdblk <= k;
                        for (i = 0; i < 512; i++) begin
                            e_rdwe <= 1; e_rdidx <= i; e_rddata <= sdbyte(b + k, i);
                            @(posedge qclk);
                            if (E_PER > 1) begin e_rdwe <= 0; repeat (E_PER - 1) @(posedge qclk); end
                        end
                        e_rdwe <= 0;
                        repeat (E_CRC) @(posedge qclk);
                        e_blk <= 1; @(posedge qclk); e_blk <= 0;
                        eng_blocks++;
                        if (c2q[2]) stop = 1;
                        if (preempt_after > 0) begin
                            preempt_after--;
                            if (preempt_after == 0) begin preempt_after = -1; stop = 1; end
                        end
                    end
                end
                if (c2q[2]) eng_aborts++;
                repeat (10) @(posedge qclk);
            end else begin
                eng_writes++;
                stop = 0;
                for (k = 0; k < n && !stop; k++) begin
                    // between blocks the card waits (clock stopped) until the block is there
                    if (!c2q[2] && k >= c2q[66:51]) eng_wwait++;
                    while (!c2q[2] && k >= c2q[66:51]) @(posedge qclk);
                    if (c2q[2]) begin
                        stop = 1;
                    end else if (b + k == err_block) begin
                        err_block = -1;
                        e_err <= 1;
                        stop = 1;
                    end else begin
                        e_wrblk <= k;
                        for (i = 0; i < 512; i++) begin
                            e_wridx <= i;
                            @(posedge qclk);
                            @(negedge qclk);
                            if (!expect_write_lba.exists(b + k)) begin
                                if (i == 0) $error("engine: write to unexpected block %0d", b + k);
                                write_errors++;
                            end else if (c2q[74:67] !== (i[0] ? pattern(expect_write_lba[b + k], i / 2) >> 8
                                                              : pattern(expect_write_lba[b + k], i / 2) & 8'hff)) begin
                                if (write_errors < 5)
                                    $error("engine: block %0d byte %0d = %02x", b + k, i, c2q[74:67]);
                                write_errors++;
                            end
                        end
                        @(posedge qclk);
                        repeat (wr_busy) @(posedge qclk);
                        written[b + k] = written.exists(b + k) ? written[b + k] + 1 : 1;
                        eng_wblocks++;
                        e_blk <= 1; @(posedge qclk); e_blk <= 0;
                        if (preempt_after > 0) begin
                            preempt_after--;
                            if (preempt_after == 0) begin preempt_after = -1; stop = 1; end
                        end
                    end
                end
                if (c2q[2]) begin eng_aborts++; eng_waborts++; end
                repeat (10) @(posedge qclk);
            end
            e_done <= 1; @(posedge qclk); e_done <= 0; e_err <= 0;
            e_busy <= 0;
        end
    end

    // disk_sd's answers to pc_mgmt (done toggles), counted as G_FAULT counts them: with FAULT,
    // answer FAULT, 2 * FAULT, ... has the wrong first copy
    integer answers = 0;
    reg done_q = 0;
    always @(posedge qclk) begin
        done_q <= sd_done;
        if (sd_done === ~done_q) answers++;
    end
    // pc_mgmt's synchronizer of them (done_s), the same flops: it sees an answer at the edge
    // where bits 2 and 1 differ
    reg [2:0] done_s = 0;
    always @(posedge clk) done_s <= {done_s[1:0], sd_done};

    // ------------------------------------------------------------------------------------------
    // QNICE writes, the PC's I/O
    // ------------------------------------------------------------------------------------------
    task automatic qwr(input [27:0] a, input [15:0] d);
        @(posedge qclk);
        q_addr <= a; q_wdata <= d; q_ce <= 1; q_we <= 1;
        @(posedge qclk);
        q_ce <= 0; q_we <= 0;
    endtask
    task automatic qrd(input [27:0] a, output [15:0] d);
        @(posedge qclk);
        q_addr <= a; q_ce <= 1; q_we <= 0;
        @(posedge qclk);
        d = q_rdata;
        q_ce <= 0;
    endtask
    task automatic io_wr(input [15:0] port, input [31:0] value, input [3:0] be);
        @(negedge clk);
        cpu_addr = port[15:2]; cpu_be = be; cpu_din = value; cpu_io_wr = 1;
        do @(posedge clk); while (!cpu_io_ready);
        @(negedge clk); cpu_io_wr = 0;
        repeat (2) @(posedge clk);
    endtask
    task automatic io_rd(input [15:0] port, input [3:0] be, output [31:0] value);
        @(negedge clk);
        cpu_addr = port[15:2]; cpu_be = be; cpu_io_rd = 1;
        do @(posedge clk); while (!cpu_io_ready);
        value = cpu_dout;
        @(negedge clk); cpu_io_rd = 0;
        repeat (2) @(posedge clk);
    endtask
    task automatic outb(input [15:0] port, input [7:0] v);
        io_wr(port, {4{v}}, 4'b0001 << port[1:0]);
    endtask
    task automatic inb(input [15:0] port, output [7:0] v);
        reg [31:0] x;
        io_rd(port, 4'b0001 << port[1:0], x);
        v = 8'(x >> (port[1:0] * 8));
    endtask
    task automatic inw(output [15:0] v);
        reg [31:0] x;
        io_rd(16'h1f0, 4'b0011, x);
        v = x[15:0];
    endtask
    task automatic outw(input [15:0] v);
        io_wr(16'h1f0, {16'd0, v}, 4'b0011);
    endtask
    task automatic cmos_rd(input [6:0] index, output [7:0] v);
        outb(16'h070, {1'b0, index});
        inb(16'h071, v);
    endtask

    // the hard disk's interrupts (ide.v sets irq with a block's or a command's status)
    integer irq_count = 0;
    always @(posedge irq14) irq_count++;

    integer errors = 0;
    task automatic check(input bit ok, input string what);
        if (ok) $display("ok    %s", what);
        else begin $error("FAIL  %s", what); errors++; end
    endtask

    // the status once BSY is clear (BSY = 80h)
    task automatic wait_ready(output [7:0] st);
        integer k;
        for (k = 0; k < 20000; k++) begin
            inb(16'h1f7, st);
            if (!st[7]) return;
            repeat (20) @(posedge clk);
        end
        $fatal(1, "IDE: still busy, status %02x", st);
    endtask
    task automatic wait_drq(input string what);
        reg [7:0] st;
        wait_ready(st);
        if ((st & 8'hC9) != 8'h48) $fatal(1, "%s: status %02x, not DRQ", what, st);
    endtask

    // INT 13h: LBA28, `n` sectors from `lba`, one sector per DRQ block
    task automatic ata_cmd(input [7:0] cmd, input integer lba, input integer n);
        outb(16'h1f2, n[7:0]);
        outb(16'h1f3, lba[7:0]); outb(16'h1f4, lba[15:8]); outb(16'h1f5, lba[23:16]);
        outb(16'h1f6, 8'he0 | lba[27:24]);
        outb(16'h1f7, cmd);
    endtask
    task automatic read_sectors(input [7:0] cmd, input integer lba, input integer n);
        reg [15:0] w;
        reg [7:0] st;
        integer s, k, bad;
        bad = 0;
        ata_cmd(cmd, lba, n);
        for (s = 0; s < n; s++) begin
            wait_drq("read");
            for (k = 0; k < 256; k++) begin
                inw(w);
                if (w !== {sdbyte(blk(lba + s), 2 * k + 1), sdbyte(blk(lba + s), 2 * k)}) bad++;
            end
        end
        wait_ready(st);
        check(bad == 0 && (st & 8'hC9) == 8'h40,
              $sformatf("read %02x LBA %0d-%0d (%0d words wrong, status %02x)", cmd, lba, lba + n - 1, bad, st));
    endtask
    // CHS, as the BIOS sends it for a disk of 504 MB or less (its translated geometry is the
    // drive's: 16 heads x 63 sectors): the sectors (c * 16 + h) * 63 + s - 1 on; when the
    // command ends, the task file holds the last sector moved
    function automatic integer chs_lba(input integer c, input integer h, input integer s);
        chs_lba = (c * 16 + h) * 63 + s - 1;
    endfunction
    task automatic chs_cmd(input [7:0] cmd, input integer c, input integer h, input integer s,
                           input integer n);
        outb(16'h1f2, n[7:0]);
        outb(16'h1f3, s[7:0]); outb(16'h1f4, c[7:0]); outb(16'h1f5, c[15:8]);
        outb(16'h1f6, 8'ha0 | h[3:0]);
        outb(16'h1f7, cmd);
    endtask
    task automatic chs_regs(input integer c, input integer h, input integer s, input integer n,
                            input string what);
        integer lc, lh, ls, k;
        reg [7:0] sn, cl, ch, dh;
        lc = c; lh = h; ls = s;
        for (k = 1; k < n; k++) begin
            ls++;
            if (ls > 63) begin ls = 1; lh++; if (lh > 15) begin lh = 0; lc++; end end
        end
        inb(16'h1f3, sn); inb(16'h1f4, cl); inb(16'h1f5, ch); inb(16'h1f6, dh);
        check(sn == ls && {ch, cl} == lc && dh[3:0] == lh && !dh[6],
              $sformatf("  %s: the task file C %0d H %0d S %0d (the last sector: C %0d H %0d S %0d)",
                        what, {ch, cl}, dh[3:0], sn, lc, lh, ls));
    endtask
    task automatic read_chs(input integer c, input integer h, input integer s, input integer n);
        reg [15:0] w;
        reg [7:0] st;
        integer i, k, bad, lba;
        bad = 0;
        lba = chs_lba(c, h, s);
        chs_cmd(8'h20, c, h, s, n);
        for (i = 0; i < n; i++) begin
            wait_drq("CHS read");
            for (k = 0; k < 256; k++) begin
                inw(w);
                if (w !== {sdbyte(blk(lba + i), 2 * k + 1), sdbyte(blk(lba + i), 2 * k)}) bad++;
            end
        end
        wait_ready(st);
        check(bad == 0 && (st & 8'hC9) == 8'h40,
              $sformatf("CHS read C %0d H %0d S %0d, %0d sectors = LBA %0d-%0d (%0d words wrong, status %02x)",
                        c, h, s, n, lba, lba + n - 1, bad, st));
        chs_regs(c, h, s, n, "after it");
    endtask
    task automatic write_chs(input integer c, input integer h, input integer s, input integer n);
        reg [7:0] st;
        integer i, k, once, lba;
        integer w_prev [integer];
        lba = chs_lba(c, h, s);
        for (i = 0; i < n; i++) begin
            expect_write_lba[blk(lba + i)] = lba + i;
            w_prev[i] = written.exists(blk(lba + i)) ? written[blk(lba + i)] : 0;
        end
        chs_cmd(8'h30, c, h, s, n);
        for (i = 0; i < n; i++) begin
            wait_drq("CHS write");
            for (k = 0; k < 256; k++) outw(pattern(lba + i, k));
        end
        wait_ready(st);
        once = 0;
        for (i = 0; i < n; i++)
            if (written.exists(blk(lba + i)) && written[blk(lba + i)] == w_prev[i] + 1) once++;
        check((st & 8'hC9) == 8'h40 && write_errors == 0 && once == n,
              $sformatf("CHS write C %0d H %0d S %0d, %0d sectors = LBA %0d-%0d (status %02x, %0d bytes wrong, %0d of %0d once)",
                        c, h, s, n, lba, lba + n - 1, st, write_errors, once, n));
        chs_regs(c, h, s, n, "after it");
    endtask
    // ... and when the command ends, its data is on the card (the run over, every block once)
    task automatic write_sectors(input integer lba, input integer n);
        reg [7:0] st;
        integer s, k, once;
        integer w_prev [integer];
        for (s = 0; s < n; s++) begin
            expect_write_lba[blk(lba + s)] = lba + s;
            w_prev[s] = written.exists(blk(lba + s)) ? written[blk(lba + s)] : 0;
        end
        ata_cmd(8'h30, lba, n);
        for (s = 0; s < n; s++) begin
            wait_drq("write");
            for (k = 0; k < 256; k++) outw(pattern(lba + s, k));
        end
        wait_ready(st);
        once = 0;
        for (s = 0; s < n; s++)
            if (written.exists(blk(lba + s)) && written[blk(lba + s)] == w_prev[s] + 1) once++;
        check((st & 8'hC9) == 8'h40 && write_errors == 0 && once == n && !e_busy,
              $sformatf("write LBA %0d-%0d (status %02x, %0d bytes wrong, %0d of %0d blocks written once, engine %s)",
                        lba, lba + n - 1, st, write_errors, once, n, e_busy ? "busy" : "idle"));
    endtask

    // Block mode. SET MULTIPLE MODE with n sectors: taken (1, 2, 4, 8, 16) or aborted
    task automatic set_multiple(input integer n, input bit ok);
        reg [7:0] st, er;
        outb(16'h1f2, n[7:0]); outb(16'h1f6, 8'ha0); outb(16'h1f7, 8'hc6);
        wait_ready(st);
        inb(16'h1f1, er);
        check(ok ? (st & 8'hC9) == 8'h40 : ((st & 8'h01) && er == 8'h04),
              $sformatf("SET MULTIPLE %0d: status %02x, error %02x (%s)", n, st, er, ok ? "taken" : "aborted"));
    endtask
    // the task file when a command has ended: the last sector moved, the count 0
    task automatic lba_regs(input integer last, input string what);
        reg [7:0] sc, sn, cl, ch, dh;
        inb(16'h1f2, sc); inb(16'h1f3, sn); inb(16'h1f4, cl); inb(16'h1f5, ch); inb(16'h1f6, dh);
        check(sc == 0 && {dh[3:0], ch, cl, sn} == 28'(last) && dh[6],
              $sformatf("  %s: the task file LBA %0d, count %0d (the last sector: %0d)",
                        what, {dh[3:0], ch, cl, sn}, sc, last));
    endtask
    // READ MULTIPLE, `bs` sectors a block: one DRQ block and one interrupt per bs sectors, the
    // last block what is left; DRQ stays through a block (the status after its first sector)
    task automatic read_multiple(input integer lba, input integer n, input integer bs);
        reg [15:0] w;
        reg [7:0] st, mid;
        integer s, j, k, m, bad, blocks, i0, nodrq;
        bad = 0; blocks = 0; nodrq = 0;
        i0 = irq_count;
        ata_cmd(8'hc4, lba, n);
        s = 0;
        while (s < n) begin
            m = (n - s < bs) ? n - s : bs;
            wait_drq("read multiple");
            for (j = 0; j < m; j++) begin
                for (k = 0; k < 256; k++) begin
                    inw(w);
                    if (w !== {sdbyte(blk(lba + s + j), 2 * k + 1), sdbyte(blk(lba + s + j), 2 * k)}) bad++;
                end
                if (j == 0 && m > 1) begin
                    inb(16'h1f7, mid);
                    if ((mid & 8'h88) != 8'h08) nodrq++;
                end
            end
            s += m;
            blocks++;
        end
        wait_ready(st);
        check(bad == 0 && (st & 8'hC9) == 8'h40 && irq_count - i0 == blocks && nodrq == 0,
              $sformatf("READ MULTIPLE %0d: LBA %0d-%0d in %0d blocks (%0d words wrong, status %02x, %0d interrupts, DRQ lost in %0d blocks)",
                        bs, lba, lba + n - 1, blocks, bad, st, irq_count - i0, nodrq));
        lba_regs(lba + n - 1, "after it");
    endtask
    // WRITE MULTIPLE: the same blocks; an interrupt after each (the next block's DRQ, or done),
    // and when the command ends, its data is on the card (every sector once)
    task automatic write_multiple(input integer lba, input integer n, input integer bs);
        reg [7:0] st;
        integer s, j, k, m, once, blocks, i0;
        integer w_prev [integer];
        for (s = 0; s < n; s++) begin
            expect_write_lba[blk(lba + s)] = lba + s;
            w_prev[s] = written.exists(blk(lba + s)) ? written[blk(lba + s)] : 0;
        end
        blocks = 0;
        i0 = irq_count;
        ata_cmd(8'hc5, lba, n);
        s = 0;
        while (s < n) begin
            m = (n - s < bs) ? n - s : bs;
            wait_drq("write multiple");
            for (j = 0; j < m; j++)
                for (k = 0; k < 256; k++) outw(pattern(lba + s + j, k));
            s += m;
            blocks++;
        end
        wait_ready(st);
        once = 0;
        for (s = 0; s < n; s++)
            if (written.exists(blk(lba + s)) && written[blk(lba + s)] == w_prev[s] + 1) once++;
        check((st & 8'hC9) == 8'h40 && write_errors == 0 && once == n && !e_busy && irq_count - i0 == blocks,
              $sformatf("WRITE MULTIPLE %0d: LBA %0d-%0d in %0d blocks (status %02x, %0d bytes wrong, %0d of %0d sectors written once, %0d interrupts, engine %s)",
                        bs, lba, lba + n - 1, blocks, st, write_errors, once, n, irq_count - i0, e_busy ? "busy" : "idle"));
        lba_regs(lba + n - 1, "after it");
    endtask

    initial begin
        reg [7:0] v, sc, sn, cl, ch, st, er, hi, lo;
        reg [15:0] id [0:255];
        integer k, sum, d;
        bit hit;
        reg [15:0] ck_good, ck_bad, ck_fixed, ck_fresh, ck_b0;
        repeat (5) @(negedge clk);
        reset_n = 1;
        repeat (5) @(posedge qclk);
        qrst = 0;

        // the firmware's DISK_PREP for the hard disk (unit 2): its map in window 2, its
        // registers at 0x40, MODE last
        qwr(28'h0002000, 16'd2);
        qwr(28'h0002001, 16'd100); qwr(28'h0002002, 16'd0); qwr(28'h0002003, 16'd10); qwr(28'h0002004, 16'd0);
        qwr(28'h0002005, 16'd500); qwr(28'h0002006, 16'd0); qwr(28'h0002007, 16'(100000)); qwr(28'h0002008, 16'(100000 >> 16));
        qwr(28'h0000041, 16'(TOTAL)); qwr(28'h0000042, 16'(TOTAL >> 16));
        qwr(28'h0000043, 16'd9000); qwr(28'h0000044, 16'd0);
        qwr(28'h0000045, 16'd3);
        qwr(28'h0000040, 16'(1 | (SLOT << 1)));

        // the CMOS: 12h F0h, 19h 2Fh, the checksum
        for (k = 0; k < 200; k++) begin
            cmos_rd(7'h12, v);
            if (v == 8'hF0) break;
            repeat (500) @(posedge clk);
        end
        cmos_rd(7'h19, st);
        sum = 0;
        for (k = 16'h10; k <= 16'h2D; k++) begin cmos_rd(k[6:0], er); sum += er; end
        cmos_rd(7'h2E, hi); cmos_rd(7'h2F, lo);
        check(v == 8'hF0 && st == 8'h2F && {hi, lo} == 16'(sum),
              $sformatf("CMOS: 12h %02x, 19h %02x, checksum %02x%02x (sum %04x)", v, st, hi, lo, 16'(sum)));

        // soft reset, the master selected: the signature of an ATA disk
        outb(16'h1f6, 8'ha0);
        outb(16'h3f6, 8'h04); repeat (50) @(posedge clk); outb(16'h3f6, 8'h00);
        wait_ready(st);
        inb(16'h1f2, sc); inb(16'h1f3, sn); inb(16'h1f4, cl); inb(16'h1f5, ch);
        check(sc == 1 && sn == 1 && cl == 0 && ch == 0 && st == 8'h50,
              $sformatf("reset, master: %02x %02x %02x %02x, status %02x", sc, sn, cl, ch, st));
        // the error register holds the diagnostic code: 01h, passed (00h is a failed drive to
        // Linux: "Drive reports diagnostics failure")
        inb(16'h1f1, er);
        check(er == 8'h01, $sformatf("reset, master: diagnostic code %02x", er));

        // the slave selected: not there. As an ATA-3 master answers for a missing slave (and
        // QEMU): its task file and status read 00h, a write to it does not read back (NetBSD's
        // writability test), a command for it is not taken (no interrupt, the master's status
        // as it was). Until 2026-12-29 it showed the master's registers (ready, writable,
        // cylinder FFFFh after a reset) and aborted IDENTIFY: NetBSD made a 68 MB "ST506" of
        // it (issue 13; z486_sources.py IDE_PATCHES)
        outb(16'h1f6, 8'hb0);
        outb(16'h3f6, 8'h04); repeat (50) @(posedge clk); outb(16'h3f6, 8'h00);
        outb(16'h1f6, 8'ha0);                    // the reset done, seen from the master
        wait_ready(st);
        outb(16'h1f6, 8'hb0);
        inb(16'h1f1, er); inb(16'h1f2, sc); inb(16'h1f3, sn); inb(16'h1f4, cl); inb(16'h1f5, ch);
        inb(16'h1f7, st);
        check(er == 0 && sc == 0 && sn == 0 && cl == 0 && ch == 0 && st == 0,
              $sformatf("reset, slave: %02x %02x %02x %02x %02x, status %02x", er, sc, sn, cl, ch, st));
        inb(16'h3f6, st);
        check(st == 0, $sformatf("slave: alternate status %02x", st));
        outb(16'h1f4, 8'h02); inb(16'h1f4, cl);
        check(cl == 0, $sformatf("slave: cylinder low %02x after writing 02h", cl));
        k = irq_count;
        outb(16'h1f7, 8'hec);
        repeat (3000) @(posedge clk);
        check(irq_count == k, $sformatf("slave: IDENTIFY not taken (%0d interrupts)", irq_count - k));
        outb(16'h1f6, 8'ha0);
        inb(16'h1f7, st);
        check(st == 8'h50, $sformatf("master after the slave's IDENTIFY: status %02x", st));
        inb(16'h1f4, cl);
        check(cl == 8'h02, $sformatf("master: cylinder low %02x (written with the slave selected)", cl));

        // IDENTIFY
        outb(16'h1f6, 8'ha0);
        outb(16'h1f7, 8'hec);
        wait_drq("IDENTIFY");
        for (k = 0; k < 256; k++) inw(id[k]);
        wait_ready(st);
        // 16 heads x 63 sectors (Linux 2.0-2.4 keep the sectors in a byte: 256 was 0), the
        // cylinders the size / 1008; the current geometry the same, its capacity C * 1008
        check(id[1] == TOTAL / 1008 && id[3] == 16 && id[6] == 63 && id[5] == 512 &&
              id[54] == TOTAL / 1008 && id[55] == 16 && id[56] == 63 &&
              {id[58], id[57]} == (TOTAL / 1008) * 1008 &&
              {id[61], id[60]} == TOTAL && id[27] == 16'h7A34 && id[47] == 16'h8010 && id[59] == 16'h0110 &&
              id[49][9] && (st & 8'hC9) == 8'h40,
              $sformatf("IDENTIFY: C %0d H %0d S %0d (current %0d/%0d/%0d, %0d), %0d sectors, model %04x, status %02x",
                        id[1], id[3], id[6], id[54], id[55], id[56], {id[58], id[57]},
                        {id[61], id[60]}, id[27], st));

        // reads: across the two extents (79 | 80: two runs), then a single one far in
        k = eng_reads;
        read_sectors(8'h20, 78, 3);
        read_sectors(8'h20, 150000, 1);
        check(FLT || (eng_reads - k == 3), $sformatf("reads across the extents: %0d SD reads", eng_reads - k));
        // 64 sectors in one SD read (twice the ring: the engine waits for the PC)
        k = eng_reads; sum = eng_blocks;
        read_sectors(8'h20, 1000, 64);
        check(FLT || (eng_reads - k == 1 && eng_blocks - sum == 64),
              $sformatf("64 sectors: %0d SD reads, %0d blocks", eng_reads - k, eng_blocks - sum));
        // again, from the ring: the last 20 of them, no SD read
        k = eng_reads;
        read_sectors(8'h20, 1044, 20);
        check(FLT || (eng_reads == k), $sformatf("from the ring: %0d SD reads", eng_reads - k));
        // one older than the ring holds: an SD read
        k = eng_reads;
        read_sectors(8'h20, 1010, 1);
        check(FLT || (eng_reads - k == 1), $sformatf("older than the ring: %0d SD reads", eng_reads - k));
        // QNICE takes the card after 5 blocks: the rest in a second transfer
        k = eng_reads; preempt_after = 5;
        read_sectors(8'h20, 20000, 12);
        check(FLT || (eng_reads - k == 2), $sformatf("preempted run: %0d SD reads", eng_reads - k));
        // a failing block: tried again from it
        k = eng_reads; sum = eng_blocks; err_block = blk(30003);
        read_sectors(8'h20, 30000, 8);
        check(FLT || (err_block == -1 && eng_reads - k == 2 && eng_blocks - sum == 8),
              $sformatf("an SD error: %0d SD reads, %0d blocks", eng_reads - k, eng_blocks - sum));
        // writes drop the drive's run: the sectors are read from the card again
        read_sectors(8'h20, 4, 4);
        write_sectors(5, 2);
        k = eng_reads;
        read_sectors(8'h20, 5, 1);
        check(FLT || (eng_reads - k == 1), $sformatf("after a write: %0d SD reads", eng_reads - k));
        // SET MULTIPLE (1), READ MULTIPLE
        outb(16'h1f2, 8'h01); outb(16'h1f6, 8'ha0); outb(16'h1f7, 8'hc6);
        wait_ready(st);
        check((st & 8'hC9) == 8'h40, $sformatf("SET MULTIPLE 1: status %02x", st));
        read_sectors(8'hc4, 1000, 2);
        // an unknown command: aborted
        outb(16'h1f6, 8'ha0); outb(16'h1f7, 8'hfa);
        wait_ready(st);
        inb(16'h1f1, er);
        check((st & 8'h01) && er == 8'h04, $sformatf("unknown command FAh: status %02x, error %02x", st, er));
        // the reads still work after it
        read_sectors(8'h21, 0, 1);
        check(eng_writes == 1 && eng_wblocks == 2,
              $sformatf("engine: %0d SD writes, %0d blocks (the 2 sectors in one run)", eng_writes, eng_wblocks));

        // write runs: one multi-block SD write per command, the PC ahead of a slow card (its
        // four slots full: an answer waits for a slot)
        k = eng_writes; sum = eng_wblocks; wr_busy = 4000;
        write_sectors(2000, 64);
        wr_busy = 200;
        check(eng_writes - k == 1 && eng_wblocks - sum == 64,
              $sformatf("64 sectors written: %0d SD writes, %0d blocks", eng_writes - k, eng_wblocks - sum));
        // a fast card: it waits for the PC between blocks
        k = eng_writes; sum = eng_wwait; wr_busy = 2;
        write_sectors(2100, 16);
        wr_busy = 200;
        check(eng_writes - k == 1 && eng_wwait - sum > 0,
              $sformatf("16 sectors to a fast card: %0d SD writes, it waited for the PC %0d times",
                        eng_writes - k, eng_wwait - sum));
        // across the extents (76..79 in the first, 80..83 in the second): two runs
        k = eng_writes;
        write_sectors(76, 8);
        check(eng_writes - k == 2, $sformatf("a write across the extents: %0d SD writes", eng_writes - k));
        // QNICE takes the card after 5 blocks: the rest in a second transfer
        k = eng_writes; preempt_after = 5;
        write_sectors(4000, 12);
        check(eng_writes - k == 2, $sformatf("a preempted write run: %0d SD writes", eng_writes - k));
        // a failing block: tried again from it
        k = eng_writes; sum = eng_wblocks; err_block = blk(5003);
        write_sectors(5000, 8);
        check(err_block == -1 && eng_writes - k == 2 && eng_wblocks - sum == 8,
              $sformatf("an SD error in a write run: %0d SD writes, %0d blocks", eng_writes - k, eng_wblocks - sum));
        // one sector: a run of one
        k = eng_writes; sum = eng_wblocks;
        write_sectors(5100, 1);
        check(eng_writes - k == 1 && eng_wblocks - sum == 1,
              $sformatf("one sector: %0d SD writes, %0d blocks", eng_writes - k, eng_wblocks - sum));
        // the PC abandons a write of 8 after 3 (a soft reset), then reads: the 3 go to the card,
        // then the run ends at that block boundary, and the read works. The write run's aborts
        // only: with FAULT, the read's fresh copy may end the read run early too (since the
        // 2-clock copy, 2026-11-29, the fresh request comes before the run's last block)
        begin
            integer s, w, a0, b0;
            reg [7:0] st2;
            for (s = 0; s < 8; s++) expect_write_lba[blk(6000 + s)] = 6000 + s;
            a0 = eng_waborts; b0 = eng_wblocks; wr_busy = 3000;
            ata_cmd(8'h30, 6000, 8);
            for (s = 0; s < 3; s++) begin
                wait_drq("abandoned write");
                for (w = 0; w < 256; w++) outw(pattern(6000 + s, w));
            end
            repeat (50) @(posedge clk);
            outb(16'h3f6, 8'h04); repeat (50) @(posedge clk); outb(16'h3f6, 8'h00);
            wait_ready(st2);
            read_sectors(8'h20, 7000, 2);
            wr_busy = 200;
            w = 0;
            for (s = 0; s < 3; s++) if (written.exists(blk(6000 + s)) && written[blk(6000 + s)] == 1) w++;
            for (s = 3; s < 8; s++) if (written.exists(blk(6000 + s))) w = -100;
            check(w == 3 && eng_wblocks - b0 == 3 && eng_waborts - a0 == 1 && write_errors == 0,
                  $sformatf("an abandoned write: %0d of its 3 sectors on the card (once), %0d blocks, %0d write aborts",
                            w, eng_wblocks - b0, eng_waborts - a0));
        end
        // and the next write still runs
        write_sectors(6100, 4);
        // CHS: the first sector; across a head and a cylinder; far in (the second extent);
        // a write across a head
        read_chs(0, 0, 1, 1);
        read_chs(1, 15, 62, 4);
        read_chs(120, 15, 63, 2);
        write_chs(3, 2, 63, 3);
        // Block mode: 16 sectors a block is the default. SET MULTIPLE 1 was sent above; a PC
        // restart (rtc_sync) brings the default back, and READ/WRITE MULTIPLE go by it without
        // a SET MULTIPLE MODE
        @(negedge clk) rtc_sync = 1'b1;
        @(negedge clk) rtc_sync = 1'b0;
        repeat (2000) @(posedge clk);
        outb(16'h1f6, 8'ha0);
        outb(16'h1f7, 8'hec);
        wait_drq("IDENTIFY");
        for (k = 0; k < 256; k++) inw(id[k]);
        wait_ready(st);
        check(id[59] == 16'h0110, $sformatf("IDENTIFY, the default: the setting %04x", id[59]));
        read_multiple(39000, 20, 16);
        write_multiple(39100, 20, 16);
        // one sector a block shows in IDENTIFY word 59
        set_multiple(1, 1);
        outb(16'h1f6, 8'ha0);
        outb(16'h1f7, 8'hec);
        wait_drq("IDENTIFY");
        for (k = 0; k < 256; k++) inw(id[k]);
        wait_ready(st);
        check(id[59] == 16'h0101, $sformatf("IDENTIFY after SET MULTIPLE 1: the setting %04x", id[59]));
        read_multiple(39200, 3, 1);
        // SET MULTIPLE 0 turns block mode off: word 59 0000h, READ/WRITE MULTIPLE aborted
        set_multiple(0, 1);
        outb(16'h1f6, 8'ha0);
        outb(16'h1f7, 8'hec);
        wait_drq("IDENTIFY");
        for (k = 0; k < 256; k++) inw(id[k]);
        wait_ready(st);
        check(id[59] == 16'h0000, $sformatf("IDENTIFY after SET MULTIPLE 0: the setting %04x", id[59]));
        for (k = 0; k < 2; k++) begin
            outb(16'h1f2, 8'd4); outb(16'h1f3, 8'h00); outb(16'h1f4, 8'h9c);
            outb(16'h1f5, 8'h00); outb(16'h1f6, 8'he0);
            outb(16'h1f7, k ? 8'hc5 : 8'hc4);
            wait_ready(st);
            inb(16'h1f1, er);
            check((st & 8'h09) == 8'h01 && er == 8'h04,
                  $sformatf("  %s with block mode off: status %02x, error %02x (aborted)",
                            k ? "WRITE MULTIPLE" : "READ MULTIPLE", st, er));
        end
        read_sectors(8'h20, 39300, 2);              // READ SECTORS still runs
        // only 1, 2, 4, 8, 16 are taken; 16 shows in IDENTIFY word 59
        set_multiple(3, 0);
        set_multiple(32, 0);
        set_multiple(16, 1);
        outb(16'h1f6, 8'ha0);
        outb(16'h1f7, 8'hec);
        wait_drq("IDENTIFY");
        for (k = 0; k < 256; k++) inw(id[k]);
        wait_ready(st);
        check(id[47] == 16'h8010 && id[59] == 16'h0110,
              $sformatf("IDENTIFY: multiple %04x, the setting %04x", id[47], id[59]));
        // 40 sectors: blocks of 16, 16, 8 out of one SD read
        k = eng_reads; sum = eng_blocks;
        read_multiple(40000, 40, 16);
        check(FLT || (eng_reads - k == 1 && eng_blocks - sum == 40),
              $sformatf("  %0d SD reads, %0d blocks", eng_reads - k, eng_blocks - sum));
        read_multiple(41000, 16, 16);               // one whole block
        read_multiple(41100, 5, 16);                // one short block
        read_multiple(41200, 17, 16);               // a block and one sector
        read_multiple(72, 16, 16);                  // across the extents (79 | 80) within a block
        read_multiple(42000, 256, 16);              // count 0: 256 sectors, 16 blocks
        // a failing SD block within a block: tried again from it
        err_block = blk(43005);
        read_multiple(43000, 16, 16);
        check(err_block == -1, "  the SD error was met");
        // READ SECTORS and WRITE SECTORS stay one sector a block
        d = irq_count;
        read_sectors(8'h20, 44000, 3);
        check(irq_count - d == 3, $sformatf("  READ SECTORS with multiple 16: %0d interrupts for 3 sectors", irq_count - d));
        d = irq_count;
        write_sectors(44100, 3);
        check(irq_count - d == 3, $sformatf("  WRITE SECTORS with multiple 16: %0d interrupts for 3 sectors", irq_count - d));
        // writes: 16, 16, 8 in one SD write; a short block; a block and one sector; a slow card
        // (the PC's block waits for its slots); across the extents; 256 sectors
        k = eng_writes; sum = eng_wblocks;
        write_multiple(45000, 40, 16);
        check(eng_writes - k == 1 && eng_wblocks - sum == 40,
              $sformatf("  %0d SD writes, %0d blocks", eng_writes - k, eng_wblocks - sum));
        write_multiple(45100, 3, 16);
        write_multiple(45200, 17, 16);
        wr_busy = 4000;
        write_multiple(45300, 32, 16);
        wr_busy = 200;
        write_multiple(8, 16, 16);                  // sectors 8..23, the first extent
        write_multiple(70, 16, 16);                 // 70..85: across the extents within a block
        write_multiple(46000, 256, 16);
        // a failing SD block within a block of a write
        err_block = blk(47009);
        write_multiple(47000, 16, 16);
        check(err_block == -1, "  the SD error was met");
        // blocks of 4: 4, 4, 2 and 4, 4, 1
        set_multiple(4, 1);
        read_multiple(48000, 10, 4);
        write_multiple(48100, 9, 4);
        // the PC restarts (rtc_sync): the setting is the default again, 16
        @(negedge clk) rtc_sync = 1'b1;
        @(negedge clk) rtc_sync = 1'b0;
        repeat (2000) @(posedge clk);
        outb(16'h1f6, 8'ha0);
        outb(16'h1f7, 8'hec);
        wait_drq("IDENTIFY");
        for (k = 0; k < 256; k++) inw(id[k]);
        wait_ready(st);
        check(id[59] == 16'h0110, $sformatf("after a PC restart: the setting %04x", id[59]));
        read_multiple(48200, 20, 16);
        // a reset (pc_mgmt's, with the PC's) on the clock that starts a copy: pc_mgmt's ring
        // address stays 0 through it, as at power-up. The next read's copy must still be
        // checked (disk_sd checks a copy that moves to 0): with FAULT it is the wrong one, and
        // the PC gets it right. The reset goes low after the edge where pc_mgmt sees the answer
        // (the next one sets the address to 0), or d edges later on a retry; before each try,
        // reads until the read after the reset is answer FAULT, 2 * FAULT, ...
        hit = 0;
        for (d = 0; d < 4 && !hit; d++) begin
            while (FAULT > 1 && (answers + 2) % FAULT != 0) read_sectors(8'h20, 3100 + answers, 1);
            ata_cmd(8'h20, 3000 + d, 1);
            do @(posedge clk); while (done_s[2] == done_s[1]);
            repeat (d) @(posedge clk);
            @(negedge clk) reset_n = 0;
            repeat (4) @(posedge clk);
            @(negedge clk) reset_n = 1;
            // pc_mgmt starts again: the CMOS, the hard disk mounted again
            for (k = 0; k < 200; k++) begin
                cmos_rd(7'h12, v);
                if (v == 8'hF0) break;
                repeat (500) @(posedge clk);
            end
            if (v != 8'hF0) $fatal(1, "after the reset: CMOS 12h %02x", v);
            hit = buf_addr === 9'd0;
        end
        check(hit && d == 1, $sformatf("a reset on the clock that starts a copy (%0d edges late): the ring address stays 0", d - 1));
        qrd(28'h000004a, ck_b0);
        read_sectors(8'h20, 3200, 1);
        qrd(28'h000004a, ck_bad);
        check(FAULT <= 1 || ck_bad == ck_b0 + 1,
              $sformatf("  the read after it: its wrong first copy checked (%0d copies did not match)", ck_bad - ck_b0));
        // the ring's checksums: with FAULT, every wrong copy came again fresh from the card
        // (the SD read counts above do not hold then) and then matched
        qrd(28'h0000049, ck_good); qrd(28'h000004a, ck_bad); qrd(28'h000004b, ck_fixed);
        qrd(28'h000004f, ck_fresh);
        // (ECC2's two wrong bits may also land in a fresh run's blocks: that copy fails again
        // and the sector comes fresh a second time, so fewer are right at the first fresh read;
        // every wrong copy still gets its fresh read, and the reads above check the data)
        check(!FLT ? (ck_bad == 0 && ck_good > 0 && ck_fresh == 0) :
              ECC2 != 0 && FAULT == 0 ? (ck_bad > 0 && ck_fixed > 0 && ck_fixed <= ck_bad && ck_fresh == ck_bad) :
                           (ck_bad > 0 && ck_fixed == ck_bad && ck_fresh == ck_bad),
              $sformatf("ring checksums: %0d copies matched, %0d did not, %0d right when fresh from the card (%0d fresh reads)",
                        ck_good, ck_bad, ck_fixed, ck_fresh));
        // the ECC ring (LUTRAM 2): with ECC, words read with a bit put right and none with two;
        // with ECC2, words read with two wrong (their copies are the ones that did not match)
        begin
            reg [15:0] e1, e2, lr, ec;
            qrd(28'h0000080, e1); qrd(28'h0000081, e2); qrd(28'h0000082, lr); qrd(28'h0000083, ec);
            check(lr == LUTRAM && (LUTRAM != 2 || ((ECC == 0 || e1 > 0) && (ECC2 == 0 ? e2 == 0 : e2 > 0))),
                  $sformatf("ECC ring (G_LUTRAM %0d): %0d words read with a bit put right, %0d with two wrong, %0d reads left out (the word written then)",
                            lr, e1, e2, ec));
        end
        // issue 7: no read sector's DRQ and interrupt before GAP x 32 clocks from the request
        check(g_n > 0 && (GAP == 0 || g_min >= GAP * 32),
              $sformatf("issue 7: %0d read sectors, the least time from the request to one's DRQ and interrupt %0d clocks = %.1f us (GAP %0d: %0d clocks)",
                        g_n, g_min, g_min * 0.015625, GAP, GAP * 32));
        // The CMOS clock from the RTC word (pc_mgmt at its start). A new RTC time without the
        // framework's toggle is not copied; a PC restart (rtc_sync) copies it.
        begin
            reg [7:0] mi, hr, dy, mo, yr;
            cmos_rd(7'h02, mi); cmos_rd(7'h04, hr); cmos_rd(7'h07, dy); cmos_rd(7'h08, mo); cmos_rd(7'h09, yr);
            check({yr, mo, dy, hr, mi} == {8'h26, 8'h10, 8'h30, 8'h12, 8'h34},
                  $sformatf("CMOS clock from the RTC at the start: 20%02x-%02x-%02x %02x:%02x", yr, mo, dy, hr, mi));
            rtc_word = {1'b0, 8'h40, 8'h04, 8'h26, 8'h11, 8'h06, 8'h23, 8'h59, 8'h00};
            repeat (2000) @(posedge clk);
            cmos_rd(7'h02, mi); cmos_rd(7'h04, hr); cmos_rd(7'h07, dy); cmos_rd(7'h08, mo); cmos_rd(7'h09, yr);
            check({yr, mo, dy, hr, mi} == {8'h26, 8'h10, 8'h30, 8'h12, 8'h34},
                  "  a new RTC time without the framework's toggle: not copied");
            @(negedge clk) rtc_sync = 1'b1;
            @(negedge clk) rtc_sync = 1'b0;
            repeat (2000) @(posedge clk);
            cmos_rd(7'h02, mi); cmos_rd(7'h04, hr); cmos_rd(7'h07, dy); cmos_rd(7'h08, mo); cmos_rd(7'h09, yr);
            check({yr, mo, dy, hr, mi} == {8'h26, 8'h11, 8'h06, 8'h23, 8'h59},
                  $sformatf("  after a PC restart (rtc_sync): 20%02x-%02x-%02x %02x:%02x", yr, mo, dy, hr, mi));
        end
        // a random mix, as an operating system sends it: READ/WRITE SECTORS and MULTIPLE of 1 to
        // 256 sectors (mostly short), the block size changed now and then, a slow and a fast card
        if (RAND > 0) begin
            integer it, op, n, l, bs, r;
            r = $urandom(SEED);
            bs = 16;
            for (it = 0; it < RAND; it++) begin
                op = $urandom_range(0, 19);
                r = $urandom_range(0, 99);
                n = (r < 50) ? $urandom_range(1, 4) : (r < 80) ? $urandom_range(5, 20) :
                    (r < 97) ? $urandom_range(21, 130) : 256;
                l = $urandom_range(0, TOTAL - 300);
                if (op == 0) begin
                    bs = 1 << $urandom_range(0, 4);
                    set_multiple(bs, 1);
                end else if (op == 1) begin
                    wr_busy = ($urandom_range(0, 2) == 0) ? 2 : ($urandom_range(0, 1) ? 200 : 4000);
                end else if (op < 7) read_multiple(l, n, bs);
                else if (op < 13) write_multiple(l, n, bs);
                else if (op < 16) read_sectors(8'h20, l, n);
                else write_sectors(l, n);
            end
            wr_busy = 200;
        end
        if (errors == 0) $display("PASS: all checks");
        else $display("FAILED: %0d checks", errors);
        $finish;
    end
    initial begin
        #(64'd1500000000 + RAND * 64'd100000000);
        $fatal(1, "timeout");
    end
endmodule

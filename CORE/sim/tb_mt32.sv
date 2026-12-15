// Testbench for CORE/sv/mt32_z486.sv's own paths (the parts around Rollin' Llama's machine that
// are not on the card): the control ROM's fill from clk_sys into mt32_board's block RAM, the PCM
// ROM's fill and its read channel (mt32_fetch's protocol, as mt32_la32 drives it), and the MIDI
// receiver on the MPU-401's serial line into the pacing FIFO. No ROM: the CPU is held in
// reset (run = 0), so nothing but these paths moves. Prints "ok ..." / "FAIL ..." and at the
// end PASS or FAILED. Run by run_mt32.sh (Verilator --binary --timing).
`timescale 1ns/1ps

module tb_mt32;
    // clk_sys 66 MHz, clk_ctrl 47.143 MHz, clk_root 24.558 MHz (clk.vhd)
    logic clk_sys = 0, clk_ctrl = 0, clk_root = 0;
    always #7.576  clk_sys  = ~clk_sys;
    always #10.606 clk_ctrl = ~clk_ctrl;
    always #20.360 clk_root = ~clk_root;

    logic        reset = 1;
    logic        hold = 0;
    logic        midi_tx = 1;
    logic        crom_valid = 0;
    logic [14:0] crom_addr;
    logic [15:0] crom_data;
    wire         crom_ready;
    logic        pcm_we = 0;
    logic [17:0] pcm_wa;
    logic [15:0] pcm_wd;
    wire  [15:0] audio_l, audio_r, status;

    mt32_z486 dut (
        .clk_ctrl(clk_ctrl), .clk_root(clk_root), .clk_sys(clk_sys), .reset(reset),
        .hold(hold), .cm_mode(1'b0),
        .run(1'b0), .midi_tx(midi_tx),
        .crom_valid(crom_valid), .crom_ready(crom_ready),
        .crom_addr(crom_addr), .crom_data(crom_data),
        .pcm_we(pcm_we), .pcm_wa(pcm_wa), .pcm_wd(pcm_wd),
        .audio_l(audio_l), .audio_r(audio_r), .status(status)
    );

    int fails = 0;
    logic [23:0] req_a;      // a force is continuous: the request's address, set at the falling edge
    task automatic check(input bit cond, input string what);
        if (cond) $display("ok   %s", what);
        else begin $display("FAIL %s", what); fails++; end
    endtask

    // one ROM word through the loader's handshake (clk_sys)
    task automatic crom_write(input [14:0] a, input [15:0] d);
        @(posedge clk_sys);
        crom_addr <= a; crom_data <= d; crom_valid <= 1;
        do @(posedge clk_sys); while (!crom_ready);
        crom_valid <= 0;
    endtask

    // one MIDI byte, 8N1 at 31250 baud (32 us a bit)
    task automatic midi_byte(input [7:0] b);
        midi_tx = 0; #32000;
        for (int i = 0; i < 8; i++) begin midi_tx = b[i]; #32000; end
        midi_tx = 1; #32000;
    endtask

    // the bytes the receiver hands the pacing FIFO
    byte got[$];
    always @(posedge clk_ctrl) if (dut.rx_valid) got.push_back(dut.rx_byte);

    initial begin
        crom_addr = '0; crom_data = '0;
        #200 reset = 0;
        #2000;

        // the control ROM: word i = {ROM[2i+1], ROM[2i]}: rom_e gets the low byte, rom_o the high
        crom_write(15'h0000, 16'hA55A);
        crom_write(15'h0001, 16'h1234);
        crom_write(15'h7FFF, 16'hBEEF);
        crom_write(15'h4000, 16'h0102);
        crom_write(15'h4000, 16'h0304);       // the same word again: the later one stays
        #2000;
        check(dut.u_board.u_ga.rom_e[0] == 8'h5A && dut.u_board.u_ga.rom_o[0] == 8'hA5,
              $sformatf("ROM word 0 = A55A (e %02X, o %02X)", dut.u_board.u_ga.rom_e[0],
                        dut.u_board.u_ga.rom_o[0]));
        check(dut.u_board.u_ga.rom_e[1] == 8'h34 && dut.u_board.u_ga.rom_o[1] == 8'h12,
              "ROM word 1 = 1234");
        check(dut.u_board.u_ga.rom_e[15'h7FFF] == 8'hEF && dut.u_board.u_ga.rom_o[15'h7FFF] == 8'hBE,
              "ROM word 7FFF = BEEF (the last)");
        check(dut.u_board.u_ga.rom_e[15'h4000] == 8'h04 && dut.u_board.u_ga.rom_o[15'h4000] == 8'h03,
              "ROM word 4000 = 0304 (written twice)");

        // held (the firmware's module switch): the machine in reset, the fill path not
        hold = 1; #2000;
        crom_write(15'h0002, 16'hC0DE);
        #2000;
        check(dut.u_board.u_ga.rom_e[2] == 8'hDE && dut.u_board.u_ga.rom_o[2] == 8'hC0,
              "a ROM word lands while the machine is held");
        check(dut.ctrl_rst == 1'b1 && dut.root_rst == 1'b1, "held: the machine's resets are up");
        hold = 0; #2000;
        check(dut.ctrl_rst == 1'b0 && dut.root_rst == 1'b0, "released: the resets are down");

        // a reset with no word in flight writes nothing
        reset = 1; #500 reset = 0; #3000;
        check(dut.u_board.u_ga.rom_e[0] == 8'h5A && dut.u_board.u_ga.rom_o[0] == 8'hA5 &&
              dut.u_board.u_ga.rom_e[15'h4000] == 8'h04, "a reset leaves the ROM alone");

        // MIDI: a note on, a SysEx start, and a byte with every other bit set
        midi_byte(8'h90); midi_byte(8'h3C); midi_byte(8'h7F);
        midi_byte(8'hF0); midi_byte(8'h55); midi_byte(8'hAA);
        #100000;
        check(got.size() == 6, $sformatf("6 MIDI bytes received (%0d)", got.size()));
        if (got.size() == 6)
            check(got[0] == 8'h90 && got[1] == 8'h3C && got[2] == 8'h7F && got[3] == 8'hF0 &&
                  got[4] == 8'h55 && got[5] == 8'hAA, "in order and intact");
        check(status[7:0] == 8'd6, $sformatf("status counts them (%0d)", status[7:0]));
        check(status[15] == 1'b0, "the CPU stays in reset without run");
        check(status[9] == 1'b0, "no byte counted lost while the machine is off");

        // a glitch shorter than half a bit is no start bit
        midi_tx = 0; #5000 midi_tx = 1; #400000;
        check(got.size() == 6, "a 5 us glitch is not a byte");

        check(audio_l == 16'd0 && audio_r == 16'd0, "silence while the machine is off");

        // the PCM ROM: words in, then read through the engine's channel (forced: the LA32 asks
        // only for a playing partial). Raw {hi, lo} = 16'hC3A5 -> shufflePcm
        // {lo[7], hi[6], lo[6:0], hi[5:0], hi[7]} = {1, 1, 0100101, 000011, 1} = 16'hD287
        @(posedge clk_sys);
        pcm_wa <= 18'h00000; pcm_wd <= 16'hC3A5; pcm_we <= 1;
        @(posedge clk_sys); pcm_wa <= 18'h00001; pcm_wd <= 16'h0001;
        @(posedge clk_sys); pcm_wa <= 18'h3FFFF; pcm_wd <= 16'h8000;
        @(posedge clk_sys); pcm_wa <= 18'h12345; pcm_wd <= 16'h00FF;
        @(posedge clk_sys); pcm_we <= 0;
        repeat (3) @(posedge clk_sys);
        check(dut.pcm[18'h00000] == 16'hD287, $sformatf("PCM word 0 in the engine's order (%04X)",
                                                     dut.pcm[18'h00000]));
        check(dut.pcm[18'h00001] == 16'h0080, $sformatf("lo bit 0 -> bit 7 (%04X)", dut.pcm[1]));
        check(dut.pcm[18'h3FFFF] == 16'h0001, $sformatf("hi bit 7 -> bit 0 (%04X)",
                                                     dut.pcm[18'h3FFFF]));
        check(dut.pcm[18'h12345] == 16'hBF80, $sformatf("lo 7 -> 15, 6..0 -> 13..7 (%04X)",
                                                     dut.pcm[18'h12345]));

        // requests as mt32_la32 makes them (valid held until ready), nobody popping: three are
        // taken, the fourth waits; the answers come in order and the fourth goes in after a pop
        force dut.crsp_p = 1'b0;
        force dut.caddr  = req_a;
        begin
            logic [17:0] want_a [4] = '{18'h00000, 18'h12345, 18'h3FFFF, 18'h00001};
            logic [15:0] want_d [4] = '{16'hD287, 16'hBF80, 16'h0001, 16'h0080};
            int taken = 0;
            for (int t = 0; t < 40 && taken < 4; t++) begin
                bit go;
                @(negedge clk_root);
                force dut.creq_v = 1'b1;
                req_a = {6'd0, want_a[taken]};
                #1 go = dut.creq_r;               // stable until the rising edge takes it
                @(posedge clk_root);
                if (go) taken++;
            end
            @(negedge clk_root);
            check(taken == 3, $sformatf("three requests taken with no answer popped (%0d)", taken));
            check(dut.rq_n == 3'd3, $sformatf("three answers queued (%0d)", dut.rq_n));
            for (int i = 0; i < 4; i++) begin
                for (int t = 0; t < 8 && !dut.crsp_v; t++) @(negedge clk_root);
                check(dut.crsp_v && dut.crsp_d == want_d[i],
                      $sformatf("answer %0d = %04X (%04X)", i, want_d[i], dut.crsp_d));
                begin
                    bit go;
                    force dut.crsp_p = 1'b1;
                    #1 go = dut.creq_r;
                    @(posedge clk_root);
                    if (taken == 3 && go) taken++;   // the fourth goes in
                    @(negedge clk_root);
                    force dut.crsp_p = 1'b0;
                    if (taken == 4) force dut.creq_v = 1'b0;
                end
            end
            check(taken == 4, "the fourth request taken after a pop");
        end
        release dut.creq_v; release dut.caddr; release dut.crsp_p;

        if (fails != 0) $display("FAILED");
        else            $display("PASS");
        $finish;
    end
endmodule

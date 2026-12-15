// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Eivind Bøhler (mt32_board.sv, cm32l_board.sv: Rollin' Llama)
// Copyright (C) 2026 Steve Hanff (the merge, z486MEGA65)
//
// mt32cm_board: Rollin' Llama's two control boards in one, chosen at run time by `gen2`:
//   gen2 = 0  the MT-32's first-generation board (mt32_board.sv: 8095, a 16-bit bus, the
//             control ROM and the SRAM as even/odd byte halves, a word access in one bus cycle)
//   gen2 = 1  the CM-32L's second-generation board (cm32l_board.sv: 8098, an 8-bit bus, a word
//             access as two byte beats at A and A+1, the LA32 window byte-strided at 0C00-0DFF)
// Change `gen2` only while the board is in reset (the control ROM is reloaded with it).
//
// The memories are the MT-32's four byte-wide block RAMs for both: the CM-32L's byte-indexed
// ROM and SRAM are the same bytes in the same places (byte a = half a[0], index a >> 1; the
// control-ROM fill writes {ROM[2i+1], ROM[2i]} to index i of the odd and even halves in both).
// A gen-2 byte read reads both halves at a >> 1 and picks the byte with a[0], which is the
// gen-1 board's own byte read. The bus beats, the decode on the beat's address and the window
// are cm32l_gatearray's, each behind `gen2`; with gen2 = 0 every term reduces to
// mt32_gatearray's, cycle for cycle.
//
// The CPU's second-generation settings (BUS16 0, CCB_RESET_READ 1, RESET_STATES 10, AD_STATES
// 88, P0_MASK F0) take effect through mcs96_top's `cm_mode` input (z486: tools/mt32_cm.py
// patches the CPU's parameters into run-time choices).

module mt32cm_gatearray #(
    parameter logic [7:0] SRAM_FILL = 8'h00,
    parameter bit HAS_LA32 = 1'b0
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        gen2,          // 0 = MT-32 (gen-1), 1 = CM-32L (gen-2)

    input  logic [15:0] bus_addr,
    input  logic        bus_rd,
    input  logic        bus_wr,
    input  logic        bus_size,      // 0 = byte, 1 = word
    input  logic [15:0] bus_wdata,
    output logic [15:0] bus_rdata,
    output logic        bus_rdy,
    input  logic        bus_stall,

    input  logic [7:0]  sw_col0,
    input  logic [7:0]  sw_col1,

    output logic [5:0]  bank_latch,
    output logic [7:0]  so_latch,

    output logic        lcd_v,
    output logic        lcd_ctrl,
    output logic [7:0]  lcd_byte,

    input  logic        crom_we,
    input  logic [14:0] crom_addr,
    input  logic [15:0] crom_data,

    output logic        la32_v,
    output logic        la32_we,
    output logic [15:0] la32_addr,
    output logic [7:0]  la32_wdata,
    input  logic [7:0]  la32_rdata,

    output logic        unm_v,
    output logic [15:0] unm_addr,
    output logic        unm_we,
    output logic        unm_size,
    output logic [15:0] unm_wdata,     // gen-2: the beat's byte in [7:0]
    output logic        wdir_v,
    output logic [15:0] wdir_addr,
    output logic        wdir_we
);

    // ---------------------------------------------------------------- memory
    (* ram_style = "block" *) logic [7:0] rom_e  [0:32767] /*verilator public_flat_rd*/;
    (* ram_style = "block" *) logic [7:0] rom_o  [0:32767] /*verilator public_flat_rd*/;
    (* ram_style = "block" *) logic [7:0] sram_e [0:16383] /*verilator public_flat_rw*/;
    (* ram_style = "block" *) logic [7:0] sram_o [0:16383] /*verilator public_flat_rw*/;

    initial begin
        int i;
        for (i = 0; i < 16384; i++) begin
            sram_e[i] = SRAM_FILL;
            sram_o[i] = SRAM_FILL;
        end
    end

    // ------------------------------------------------------------ bus beats
    // gen-2 (cm32l_gatearray): a word read is RS_IDLE -> RS_B1 -> RS_DONE, a word write two
    // beats. gen-1 (mt32_gatearray): rd_pend, one cycle per access. beat_ix is 0 in gen-1.
    localparam logic [1:0] RS_IDLE = 2'd0, RS_B1 = 2'd1, RS_DONE = 2'd2;

    logic [1:0] rd_st;
    logic       wr_beat;
    logic       rd_pend;

    wire rd_launch = gen2 ? (bus_rd && ((rd_st == RS_IDLE) || (rd_st == RS_B1)))
                          : (bus_rd && !rd_pend);
    // the write strobe: gen-2's per beat; gen-1's wr_go (bus_wr && bus_rdy) is the same
    // expression there, since bus_rdy is !bus_stall whenever bus_wr is up
    wire wr_cyc = bus_wr && !bus_stall;
    wire wr_fin = bus_wr && (!bus_size || wr_beat);

    assign bus_rdy = gen2 ? (!bus_stall && (wr_fin || (rd_st == RS_DONE)))
                          : (!bus_stall && (bus_wr || rd_pend));

    wire        beat_ix = gen2 && (bus_wr ? wr_beat : (rd_st == RS_B1));
    wire [15:0] a_beat  = bus_addr + {15'd0, beat_ix};
    wire [7:0]  d_beat  = beat_ix ? bus_wdata[15:8] : bus_wdata[7:0];

    // ---------------------------------------------------------------- decode
    localparam logic [3:0] R_NONE = 4'd0, R_ROM = 4'd1, R_SRAM = 4'd2, R_BANK = 4'd3,
                           R_SO = 4'd4, R_SW0 = 4'd5, R_SW1 = 4'd6, R_LCD = 4'd7,
                           R_LA32 = 4'd8;

    logic [3:0]  region;
    logic        lcd_is_ctrl;
    logic [15:0] rom_off;
    logic [14:0] sram_off;

    wire bank_is_rom  = (bank_latch[5:4] == 2'b00) && (bank_latch[3:2] == 2'b00);
    wire bank_is_sram = (bank_latch[5:4] == 2'b01) && (bank_latch[3:1] == 3'b000);
    // the LA32 window: gen-1 0C00-0FFE even, gen-2 0C00-0DFF every byte
    wire in_la32 = HAS_LA32 && (a_beat >= 16'h0C00) &&
                   (gen2 ? (a_beat <= 16'h0DFF) : !a_beat[0]);

    always_comb begin
        region      = R_NONE;
        lcd_is_ctrl = 1'b0;
        rom_off     = 16'h0000;
        sram_off    = 15'h0000;

        if (a_beat >= 16'hC000) begin
            region   = R_SRAM;
            sram_off = {1'b0, a_beat[13:0]};
        end else if (a_beat >= 16'h8000) begin
            if (bank_is_rom) begin
                region  = R_ROM;
                rom_off = {bank_latch[1:0], a_beat[13:0]};
            end else if (bank_is_sram) begin
                region   = R_SRAM;
                sram_off = {bank_latch[0], a_beat[13:0]};
            end
        end else if (a_beat >= 16'h1000) begin
            region  = R_ROM;
            rom_off = a_beat;
        end else if (in_la32) begin
            region = R_LA32;
        end else begin
            case (a_beat)
                16'h0100: region = R_BANK;
                16'h0200: region = R_SO;
                16'h021A: region = R_SW0;
                16'h021C: region = R_SW1;
                16'h0300: begin region = R_LCD; lcd_is_ctrl = 1'b0; end
                16'h0380: begin region = R_LCD; lcd_is_ctrl = 1'b1; end
                default:  region = R_NONE;
            endcase
        end
    end

    wire ok_rd = (region == R_ROM) || (region == R_SRAM) ||
                 (region == R_SW0) || (region == R_SW1) ||
                 (region == R_LA32) ||
                 ((region == R_LCD) && lcd_is_ctrl);
    wire ok_wr = (region == R_ROM)  || (region == R_SRAM) || (region == R_BANK) ||
                 (region == R_SO)   || (region == R_LCD)  || (region == R_LA32);

    // non-memory read sources at the launch cycle: gen-1 puts the LA32 on the even lane only
    // (its window is even), gen-2 has it at every byte
    logic [7:0] o_e, o_o;
    always_comb begin
        o_e = 8'h00;
        o_o = 8'h00;
        case (region)
        R_SW0:  begin o_e = sw_col0;    o_o = sw_col0; end
        R_SW1:  begin o_e = sw_col1;    o_o = sw_col1; end
        R_LA32: begin o_e = la32_rdata; o_o = gen2 ? la32_rdata : 8'h00; end
        default: ;
        endcase
    end

    // ----------------------------------------------------------- write path
    wire [7:0] wr_lo   = bus_wdata[7:0];
    wire [7:0] wr_hi   = bus_wdata[15:8];
    wire       sram_wr = wr_cyc && (region == R_SRAM);
    wire       wr_e_en = gen2 ? !sram_off[0] : (bus_size || !bus_addr[0]);
    wire       wr_o_en = gen2 ?  sram_off[0] : (bus_size ||  bus_addr[0]);
    wire [7:0] wr_e_d  = gen2 ? d_beat : wr_lo;
    wire [7:0] wr_o_d  = gen2 ? d_beat : (bus_size ? wr_hi : wr_lo);

    // ---------------------------------------------------------- the memories
    logic [7:0] rom_q_e, rom_q_o;
    logic [7:0] sram_q_e, sram_q_o;
    wire [14:0] rom_ix  = rom_off[15:1];
    wire [13:0] sram_ix = sram_off[14:1];

    always_ff @(posedge clk) begin
        if (crom_we)   rom_e[crom_addr] <= crom_data[7:0];
        if (rd_launch) rom_q_e <= rom_e[rom_ix];
    end
    always_ff @(posedge clk) begin
        if (crom_we)   rom_o[crom_addr] <= crom_data[15:8];
        if (rd_launch) rom_q_o <= rom_o[rom_ix];
    end
    always_ff @(posedge clk) begin
        if (sram_wr && wr_e_en) sram_e[sram_ix] <= wr_e_d;
        if (rd_launch)          sram_q_e <= sram_e[sram_ix];
    end
    always_ff @(posedge clk) begin
        if (sram_wr && wr_o_en) sram_o[sram_ix] <= wr_o_d;
        if (rd_launch)          sram_q_o <= sram_o[sram_ix];
    end

`ifndef SYNTHESIS
    // cm32l_gatearray's byte view of the SRAM (Rollin' Llama's cm32ltop bench reads
    // u_ga.sram[]): simulation only, written with the halves
    logic [7:0] sram [0:32767] /*verilator public_flat_rw*/;
    initial for (int k = 0; k < 32768; k++) sram[k] = SRAM_FILL;
    always_ff @(posedge clk) begin
        if (sram_wr && wr_e_en) sram[{sram_ix, 1'b0}] <= wr_e_d;
        if (sram_wr && wr_o_en) sram[{sram_ix, 1'b1}] <= wr_o_d;
    end
`endif

    // ---------------------------------------------- completion-cycle mux
    logic [3:0] rd_region;
    logic       rd_a0, rd_size;
    logic [7:0] rd_o_e, rd_o_o;
    logic [7:0] lo_q;          // gen-2: byte 0 of a word read

    logic [7:0] f_e, f_o;
    always_comb begin
        case (rd_region)
        R_ROM:   begin f_e = rom_q_e;  f_o = rom_q_o;  end
        R_SRAM:  begin f_e = sram_q_e; f_o = sram_q_o; end
        default: begin f_e = rd_o_e;   f_o = rd_o_o;   end
        endcase
    end
    wire [7:0] f_byte = rd_a0 ? f_o : f_e;
    assign bus_rdata = gen2 ? (bus_size ? {f_byte, lo_q} : {8'h00, f_byte})
                            : (rd_size  ? {f_o, f_e}     : {8'h00, f_byte});

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_pend    <= 1'b0;
            rd_st      <= RS_IDLE;
            wr_beat    <= 1'b0;
            rd_region  <= R_NONE;
            rd_a0      <= 1'b0;
            rd_size    <= 1'b0;
            rd_o_e     <= 8'h00;
            rd_o_o     <= 8'h00;
            lo_q       <= 8'h00;
            bank_latch <= 6'h00;
            so_latch   <= 8'h00;
        end else begin
            // the launch: what the completion cycle needs (gen-1: once per access; gen-2:
            // once per beat)
            if (rd_launch) begin
                rd_region <= region;
                rd_a0     <= a_beat[0];
                rd_size   <= bus_size;
                rd_o_e    <= o_e;
                rd_o_o    <= o_o;
            end
            // gen-1's access
            if (bus_rd) begin
                if (!rd_pend)     rd_pend <= 1'b1;
                else if (bus_rdy) rd_pend <= 1'b0;
            end else begin
                rd_pend <= 1'b0;
            end
            // gen-2's beats
            case (rd_st)
            RS_IDLE: if (bus_rd) rd_st <= bus_size ? RS_B1 : RS_DONE;
            RS_B1:   begin lo_q <= f_byte; rd_st <= RS_DONE; end
            default: if (!bus_rd || bus_rdy) rd_st <= RS_IDLE;
            endcase
            if (!bus_wr)     wr_beat <= 1'b0;
            else if (wr_cyc) wr_beat <= bus_size && !wr_beat;

            if (wr_cyc) begin
                case (region)
                R_BANK: bank_latch <= d_beat[5:0];
                R_SO:   so_latch   <= d_beat;
                default: ;
                endcase
            end
        end
    end

    // --------------------------------------------------------- observability
    always_comb begin
        lcd_v     = wr_cyc && (region == R_LCD);
        lcd_ctrl  = lcd_is_ctrl;
        lcd_byte  = d_beat;

        la32_v     = (region == R_LA32) && (wr_cyc || rd_launch);
        la32_we    = bus_wr;
        la32_addr  = a_beat;
        la32_wdata = d_beat;

        unm_v     = (region == R_NONE) && (wr_cyc || rd_launch);
        unm_addr  = a_beat;
        unm_we    = bus_wr;
        unm_size  = bus_size;
        unm_wdata = gen2 ? {8'h00, d_beat} : bus_wdata;

        wdir_v    = (region != R_NONE) &&
                    ((wr_cyc && !ok_wr) || (rd_launch && !ok_rd));
        wdir_addr = a_beat;
        wdir_we   = bus_wr;
    end

endmodule

module mt32cm_board #(
    parameter logic [7:0]  SRAM_FILL    = 8'h00,
    parameter int          AD_STATES    = 168,   // gen-1 (C8095-90)
    parameter int          AD_STATES_CM = 88,    // gen-2 (P8098)
    parameter logic [7:0]  P0_STATIC    = 8'h00, // gen-2's static port-0 pins (cm32l_board)
    parameter bit          HAS_LA32     = 1'b0
) (
    input  logic        clk,
    input  logic        gen2,          // 0 = MT-32, 1 = CM-32L; change only in reset
    input  logic [9:0]  ach7_level,
    input  logic        rst_n,
    input  logic        st_tick,
    input  logic        bus_stall,
    input  logic [7:0]  sw_col0,
    input  logic [7:0]  sw_col1,

    input  logic        crom_we,
    input  logic [14:0] crom_addr,
    input  logic [15:0] crom_data,

    input  logic        ser_rx_stb,
    input  logic [7:0]  ser_rx_byte,

    input  logic        la32_int,

    output logic [5:0]  bank_latch,
    output logic [7:0]  so_latch,
    output logic        lcd_v,
    output logic        lcd_ctrl,
    output logic [7:0]  lcd_byte,
    output logic        la32_v,
    output logic        la32_we,
    output logic [15:0] la32_addr,
    output logic [7:0]  la32_wdata,
    input  logic [7:0]  la32_rdata,
    output logic        unm_v,
    output logic [15:0] unm_addr,
    output logic        unm_we,
    output logic        unm_size,
    output logic [15:0] unm_wdata,
    output logic        wdir_v,
    output logic [15:0] wdir_addr,
    output logic        wdir_we,
    output logic        p0_sample_clk,
    output logic        wdt_reset,
    output logic        pwm_out,       // the CM-32L's VCA control pin

    output logic        dbg_unimpl,
    output logic        dbg_halt,
    output logic [31:0] st_cycles,
    output logic [7:0]  dbg_ccb,
    output logic        dbg_ccb_v
);

    logic [15:0] bus_addr;
    logic        bus_rd, bus_wr;
    logic        bus_size, bus_rdy;
    logic [15:0] bus_wdata, bus_rdata;

    // P0.4: the 32 kHz sample-slot square (both boards)
    localparam int SAMP_NUM = 2;
    localparam int SAMP_DEN = 125;
    logic [7:0] samp_acc;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            samp_acc      <= 8'd0;
            p0_sample_clk <= 1'b0;
        end else if (st_tick) begin
            if (samp_acc + 8'(SAMP_NUM) >= 8'(SAMP_DEN)) begin
                samp_acc      <= samp_acc + 8'(SAMP_NUM) - 8'(SAMP_DEN);
                p0_sample_clk <= ~p0_sample_clk;
            end else begin
                samp_acc <= samp_acc + 8'(SAMP_NUM);
            end
        end
    end

    wire [7:0]  p0_in = (gen2 ? (P0_STATIC & 8'hEF) : 8'h00) | {3'b000, p0_sample_clk, 4'b0000};
    wire [79:0] ach   = {ach7_level, 70'd0};
    wire [7:0]  p2_in = HAS_LA32 ? {5'b11111, la32_int, 2'b11} : 8'hFF;

    /* verilator lint_off UNUSEDSIGNAL */
    wire [5:0] hso_out, hso_oe;
    wire [7:0] p1_out, p2_out;
    wire       txd;
    wire       ser_rx_overrun, hsi_overflow, ser_mode_unimpl;
    /* verilator lint_on UNUSEDSIGNAL */

    mcs96_top #(
        .BUS16             (1'b1),
        .AD_STATES         (AD_STATES),
        .HAS_P1            (1'b0),
        .P0_MASK           (8'hFF),
        .CCB_RESET_READ    (1'b0),
        .RESET_STATES      (0),
        .BUS16_CM          (1'b0),
        .AD_STATES_CM      (AD_STATES_CM),
        .P0_MASK_CM        (8'hF0),
        .CCB_RESET_READ_CM (1'b1),
        .RESET_STATES_CM   (10)
    ) u_cpu (
        .clk            (clk),
        .rst_n          (rst_n),
        .cm_mode        (gen2),
        .bus_addr       (bus_addr),
        .bus_rd         (bus_rd),
        .bus_wr         (bus_wr),
        .bus_size       (bus_size),
        .bus_wdata      (bus_wdata),
        .bus_rdata      (bus_rdata),
        .bus_rdy        (bus_rdy),
        .st_tick        (st_tick),
        .p0_in          (p0_in),
        .ach            (ach),
        .extint         (la32_int),
        .t2_clk         (1'b0),
        .t2_rst         (1'b0),
        .hsi_in         (4'b0000),
        .hso_out        (hso_out),
        .hso_oe         (hso_oe),
        .pwm_out        (pwm_out),
        .p1_in          (8'hFF),
        .p1_out         (p1_out),
        .p2_in          (p2_in),
        .p2_out         (p2_out),
        .rxd            (1'b1),
        .txd            (txd),
        .wdt_reset      (wdt_reset),
        .ser_rx_stb     (ser_rx_stb),
        .ser_rx_byte    (ser_rx_byte),
        .ser_rx_overrun (ser_rx_overrun),
        .hsi_overflow   (hsi_overflow),
        .ser_mode_unimpl(ser_mode_unimpl),
        .force_valid    (1'b0),
        .force_pc       (16'h0000),
        .force_psw      (16'h0000),
        .force_st_cycles(32'h0),
        .force_reg_we   (1'b0),
        .force_reg_addr (8'h00),
        .force_reg_data (8'h00),
        .dbg_unimpl     (dbg_unimpl),
        .dbg_halt       (dbg_halt),
        .st_cycles      (st_cycles),
        .dbg_ccb        (dbg_ccb),
        .dbg_ccb_v      (dbg_ccb_v)
    );

    mt32cm_gatearray #(
        .SRAM_FILL (SRAM_FILL),
        .HAS_LA32  (HAS_LA32)
    ) u_ga (
        .clk        (clk),
        .rst_n      (rst_n),
        .gen2       (gen2),
        .bus_addr   (bus_addr),
        .bus_rd     (bus_rd),
        .bus_wr     (bus_wr),
        .bus_size   (bus_size),
        .bus_wdata  (bus_wdata),
        .bus_rdata  (bus_rdata),
        .bus_rdy    (bus_rdy),
        .bus_stall  (bus_stall),
        .crom_we    (crom_we),
        .crom_addr  (crom_addr),
        .crom_data  (crom_data),
        .sw_col0    (sw_col0),
        .sw_col1    (sw_col1),
        .bank_latch (bank_latch),
        .so_latch   (so_latch),
        .lcd_v      (lcd_v),
        .lcd_ctrl   (lcd_ctrl),
        .lcd_byte   (lcd_byte),
        .la32_v     (la32_v),
        .la32_we    (la32_we),
        .la32_addr  (la32_addr),
        .la32_wdata (la32_wdata),
        .la32_rdata (la32_rdata),
        .unm_v      (unm_v),
        .unm_addr   (unm_addr),
        .unm_we     (unm_we),
        .unm_size   (unm_size),
        .unm_wdata  (unm_wdata),
        .wdir_v     (wdir_v),
        .wdir_addr  (wdir_addr),
        .wdir_we    (wdir_we)
    );

endmodule


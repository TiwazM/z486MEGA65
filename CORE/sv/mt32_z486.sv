//
// z486 for MEGA65: a Roland MT-32 behind the MPU-401 at 330h.
//
// The machine is Rollin' Llama's (github.com/eivindbohler/rollin-llama, Eivind Bøhler,
// GPL-2.0-or-later; submodules rollin-llama and mt32-hdl): Roland's own control firmware (the
// MT-32's v1.07 control ROM) on an MCS-96 CPU, Roland's first-edition board around it (bank
// latch, LCD port, 64 KB of control ROM, 32 KB of SRAM: mt32_board.sv), the LA32 synthesis chip
// and the Boss reverb chip (mt32-hdl, from Munt, bit for bit Munt's output) with their PCM fetch
// and its clock crossing (mt32_la32.sv, mt32_xing.sv). This file is the card top
// (hdl/card/rl_top_mt32.sv) for z486: the card's shell (the RP2040's bulk link, the PSRAM, I2S,
// the telemetry UART, the acceptance replayer and hash) replaced by
//   * MIDI from the MPU-401's serial line (system.sv mpu_uart_tx, 31250 baud): received here and
//     handed to the CPU's serial port through rl_top_mt32's pacing FIFO, one byte per 1288 state
//     times (the FIFO waits until the firmware has booted);
//   * the control ROM from the core's loader (z486_mega65.sv, from QNICE: mega65.vhd's
//     C_DEV_PC_MT32), one 16-bit word {ROM[2i+1], ROM[2i]} at a time, into mt32_board's block RAM;
//   * the PCM ROM in block RAM here (512 KB: 128 tiles, where the Gravis Ultrasound's sample RAM
//     was), written from clk_sys by the same loader, read on clk_root: the LA32 wrapper's PCM
//     channel (mt32_fetch's protocol on the card) is answered from it in two clocks, so no read
//     ever waits for memory. The loader writes the ROM's words {ROM[2a+1], ROM[2a]}; the RAM keeps
//     them in the bit order Rollin' Llama's PSRAM holds ({lo[7], hi[6], lo[6:0], hi[5:0], hi[7]}:
//     docs/transforms.js shufflePcm), wired at the write;
//   * the samples at 32 kHz on clk_root, which is z486's clk_audio (24.558 MHz, 0.07 % below the
//     card's 24.576: the engine's tick is 768 of its clocks, 31.977 kHz).
// Clocks: clk_ctrl is clk.vhd's CLKOUT3, 47.143 MHz (the card: 49.152); the state-time pacer
// turns it into exactly 4.000 M state times a second (660/14 MHz x 14/165), the MT-32's
// 12.000 MHz crystal / 3. The card runs clk_ctrl at exactly twice clk_root and times that pair;
// here they are not related, and CORE.xdc declares clk_ctrl asynchronous: every crossing in
// mt32_xing and mt32_la32 is built async-safe (gray pointers, toggles, 2FF syncs); the PCM RAM's
// write port (clk_sys) is used only before the machine runs.
//
// The release (rl_top_mt32's arstate 1, live mode): when `run` is up (the MT-32 is in the menu's
// Sound and its two ROMs are in), the CPU leaves reset on an engine tick, so the state-time grid
// and the engine's tick start together. Until the LCD sign-on the pacer runs one state time per
// clock (rl_top_mt32's TURBO BOOT: the firmware's boot is delay loops, ~76 ms instead of 899),
// at most TURBO_CLKS clocks (another ROM than v1.07 draws another sign-on).
//
// The MT-32 or the CM-32L (cm_mode, 2026-12-14): Rollin' Llama's two boards in one
// (mt32cm_board.sv: the 8095 with a 16-bit bus or the P8098 with an 8-bit bus, the same block
// RAMs), the CPU's and the LA32 wrapper's second-generation settings as an input (tools/mt32_cm.py),
// and the CM-32L's output stage: rl_top_cm32l.sv's VCA, the CPU's PWM pin measured over 256 state
// times as the master volume's gain. The CM-32L's PCM ROM is 1 MB; its first half is the MT-32's
// (the same bytes), the second half (its sound effects) is not in the block RAM yet: reads there
// answer 0000, silence in the LA32's log format. cm_mode changes only while `hold` is up: the
// firmware holds the machine, loads the other control ROM, sets the mode, then releases it.
//
`default_nettype none

module mt32_z486 #(
    parameter int CTRL_HZ         = 47_142_857, // clk_ctrl: the MIDI receiver's bit time
    parameter int PACE_ADD        = 14,         // state times per PACE_DEN clk_ctrl cycles
    parameter int PACE_DEN        = 165,
    parameter int AD_STATES       = 168,        // the C8095-90's A/D conversion (the MT-32)
    parameter int AD_STATES_CM    = 88,         // the P8098's (the CM-32L)
    parameter int MIDI_GAP_STATES = 1288,       // state times between bytes into the CPU
    parameter int TURBO_CLKS      = 8_388_607,  // the turbo boot's limit (178 ms of clk_ctrl)
    parameter int VCA_D0          = 250,        // the CM-32L's VCA (rl_top_cm32l.sv's fitted law):
    parameter int VCA_K           = 262         //   gain = (VCA_D0 - duty) * VCA_K / 65536
) (
    input  wire        clk_ctrl,       // 47.143 MHz: the CPU and the board
    input  wire        clk_root,       // clk_audio: the LA32, the reverb, the samples
    input  wire        clk_sys,        // the PC's clock: the controls, the loader, the memory
    input  wire        reset,          // the core's reset (clk_sys): everything
    input  wire        hold,           // clk_sys: the machine in reset, the ROM fill paths not
    input  wire        cm_mode,        // clk_sys: 1 = the CM-32L; changes only while `hold` is up
    input  wire        sfx_ok,         // clk_sys: the PCM ROM's second half is in HyperRAM
    input  wire [1:0]  vol_shift,      // clk_root: the menu's volume, 0/-6/-12 dB, applied
                                       // before the mix's 16-bit clip (mt32_la32 pre_shift)
    input  wire        dac_clean,      // clk_root: 1 = the LA32's plain sum, doubled after the
                                       // volume (Munt's default); 0 = the real DAC's bit order,
                                       // whose peaks beyond half the range wrap (mt32_la32 dac_clean)

    // the PCM ROM's second half from HyperRAM (clk_sys; mega65.vhd mt32_hrarb): one 64-bit word
    // of four PCM words at a time, the ROM's words {ROM[2a+1], ROM[2a]} as the loader wrote them
    output logic       hr_req,         // held until hr_acc
    output logic [19:0] hr_addr,       // HyperRAM, 64-bit words: 0xC0000 + the line
    input  wire        hr_acc,
    input  wire        hr_val,         // the word is on hr_data (a pulse)
    input  wire [63:0] hr_data,

    input  wire        run,            // clk_sys: the MT-32 is there and its ROMs are in
    input  wire        midi_tx,        // the MPU-401's MIDI out (any clock: synchronized here)

    // the control ROM's fill (clk_sys): word i = {ROM[2i+1], ROM[2i]}
    input  wire        crom_valid,
    output wire        crom_ready,
    input  wire [14:0] crom_addr,
    input  wire [15:0] crom_data,

    // the PCM ROM's fill (clk_sys): halfword pcm_wa = {ROM[2a+1], ROM[2a]}, one per clock
    input  wire        pcm_we,
    input  wire [17:0] pcm_wa,
    input  wire [15:0] pcm_wd,

    // the samples (clk_root), 0 while the machine is in reset
    output reg  [15:0] audio_l,
    output reg  [15:0] audio_r,

    // clk_ctrl, quasi-static: [15] the CPU runs, [14] it drew the sign-on, [13] turbo boot,
    // [12] halt, [11] unimplemented opcode, [10] watchdog reset (sticky), [9] a MIDI byte lost,
    // [8] a sample other than 0 since the release, [7:0] MIDI bytes received (mod 256)
    output wire [15:0] status,
    // clk_root, quasi-static: [15:0] engine frames repeated (a tick late), [31:16] ticks dropped
    // (mt32_la32's counters since the machine's start)
    output wire [31:0] diag
);

    // =========================================================================
    // Resets: the core's reset or `hold` for the machine, the core's reset alone for the control
    // ROM's fill (it must work while the machine is held); asserted at once, released on each
    // clock
    // =========================================================================
    logic mach_rst;                  // clk_sys
    always_ff @(posedge clk_sys) mach_rst <= reset || hold;
    (* ASYNC_REG = "TRUE" *) logic [2:0] rc_ctrl = 3'b111;
    (* ASYNC_REG = "TRUE" *) logic [2:0] rc_root = 3'b111;
    (* ASYNC_REG = "TRUE" *) logic [2:0] rf_ctrl = 3'b111;
    always_ff @(posedge clk_ctrl or posedge mach_rst)
        if (mach_rst) rc_ctrl <= 3'b111; else rc_ctrl <= {rc_ctrl[1:0], 1'b0};
    always_ff @(posedge clk_root or posedge mach_rst)
        if (mach_rst) rc_root <= 3'b111; else rc_root <= {rc_root[1:0], 1'b0};
    always_ff @(posedge clk_ctrl or posedge reset)
        if (reset) rf_ctrl <= 3'b111; else rf_ctrl <= {rf_ctrl[1:0], 1'b0};
    wire ctrl_rst = rc_ctrl[2];
    wire root_rst = rc_root[2];
    wire fill_rst = rf_ctrl[2];

    // the module (quasi-static: it changes only while the machine is held)
    (* ASYNC_REG = "TRUE" *) logic [1:0] cm_cs, cm_rs;
    always_ff @(posedge clk_ctrl) cm_cs <= {cm_cs[0], cm_mode};
    always_ff @(posedge clk_root) cm_rs <= {cm_rs[0], cm_mode};
    wire cm_c = cm_cs[1];
    wire cm_r = cm_rs[1];

    // `run` into clk_ctrl and clk_root (a level)
    (* ASYNC_REG = "TRUE" *) logic [1:0] run_cs, run_rs;
    always_ff @(posedge clk_ctrl) run_cs <= {run_cs[0], run};
    always_ff @(posedge clk_root) run_rs <= {run_rs[0], run};
    wire run_c = run_cs[1];
    wire run_r = run_rs[1];

    // =========================================================================
    // Engine sample tick (clk_root): rl_top_mt32's free-running 768-cycle divider
    // =========================================================================
    logic [9:0] tickcnt;
    logic       tick;
    always_ff @(posedge clk_root) begin
        if (root_rst) begin tickcnt <= '0; tick <= 1'b0; end
        else if (tickcnt == 10'd767) begin tickcnt <= '0; tick <= 1'b1; end
        else begin tickcnt <= tickcnt + 10'd1; tick <= 1'b0; end
    end

    // =========================================================================
    // The release: the CPU leaves reset on an engine tick once `run` is up
    // =========================================================================
    logic soc_tick;                  // the engine's sample strobe in clk_ctrl (mt32_xing)
    logic brd_run, brd_rst_n;
    always_ff @(posedge clk_ctrl) begin
        if (ctrl_rst || !run_c) brd_run <= 1'b0;
        else if (soc_tick)      brd_run <= 1'b1;
        brd_rst_n <= !ctrl_rst && brd_run;
    end
    wire brd_rst = ~brd_rst_n;

    // =========================================================================
    // The LCD sign-on (rl_top_mt32's detector: "vol:" in the v1.07 idle screen's second flush)
    // =========================================================================
    wire        lcd_v, lcd_ctrl;
    wire [7:0]  lcd_byte;
    logic [2:0] sg;
    logic       signon;
    always_ff @(posedge clk_ctrl) begin
        if (brd_rst) begin
            sg <= 3'd0; signon <= 1'b0;
        end else if (lcd_v) begin
            if (!lcd_ctrl) begin
                case (sg)
                    3'd0: sg <= (lcd_byte == 8'h76) ? 3'd1 : 3'd0;   // 'v'
                    3'd1: sg <= (lcd_byte == 8'h6F) ? 3'd2 :
                                (lcd_byte == 8'h76) ? 3'd1 : 3'd0;   // 'o'
                    3'd2: sg <= (lcd_byte == 8'h6C) ? 3'd3 :
                                (lcd_byte == 8'h76) ? 3'd1 : 3'd0;   // 'l'
                    3'd3: sg <= (lcd_byte == 8'h3A) ? 3'd4 :
                                (lcd_byte == 8'h76) ? 3'd1 : 3'd0;   // ':'
                    default: sg <= (lcd_byte == 8'h76) ? 3'd1 : 3'd4;
                endcase
            end else begin
                if (sg == 3'd4) signon <= 1'b1;
                sg <= 3'd0;
            end
        end
    end

    // the turbo boot: until the sign-on, at most TURBO_CLKS clocks after the release
    logic [23:0] turbo_cnt;          // TURBO_CLKS < 2^24
    logic        turbo_out;          // the limit passed
    always_ff @(posedge clk_ctrl) begin
        if (brd_rst) begin
            turbo_cnt <= '0; turbo_out <= 1'b0;
        end else if (!turbo_out) begin
            if (turbo_cnt == 24'(TURBO_CLKS)) turbo_out <= 1'b1;
            else                              turbo_cnt <= turbo_cnt + 24'd1;
        end
    end
    wire booted     = signon || turbo_out;
    wire pace_turbo = brd_rst_n && !booted;

    // =========================================================================
    // State times: the pacer, and the throttle that holds the CPU to them
    // (rl_top_mt32's STATE-TIME THROTTLE: bus_rdy low while the core has charged more state
    // times than the pacer has paid)
    // =========================================================================
    wire st_tick;
    mcs96_pacer #(.ADD_NUM(PACE_ADD), .ACC_DEN(PACE_DEN)) u_pacer (
        .clk(clk_ctrl), .rst_n(~ctrl_rst), .en(brd_rst_n),
        .turbo(pace_turbo), .st_tick(st_tick)
    );

    wire [31:0]  b_st_cycles;
    logic [31:0] st_paid;
    always_ff @(posedge clk_ctrl) begin
        if (brd_rst)      st_paid <= 32'd0;
        else if (st_tick) st_paid <= st_paid + 32'd1;
    end
    wire bus_stall = ($signed(b_st_cycles - st_paid) > 32'sd0);

    // =========================================================================
    // The control ROM's fill: clk_sys -> clk_ctrl, a toggle per word (the loader is slow)
    // =========================================================================
    logic        cf_busy, cf_req_t;
    logic [14:0] cf_addr;
    logic [15:0] cf_data;
    (* ASYNC_REG = "TRUE" *) logic [1:0] cf_ack_s;
    logic        cf_ack_t;
    always_ff @(posedge clk_sys) begin
        cf_ack_s <= {cf_ack_s[0], cf_ack_t};
        if (reset) begin
            cf_busy <= 1'b0; cf_req_t <= 1'b0;
        end else if (!cf_busy) begin
            if (crom_valid) begin
                cf_addr  <= crom_addr;
                cf_data  <= crom_data;
                cf_req_t <= ~cf_req_t;
                cf_busy  <= 1'b1;
            end
        end else if (cf_ack_s[1] == cf_req_t)
            cf_busy <= 1'b0;
    end
    assign crom_ready = !cf_busy;

    (* ASYNC_REG = "TRUE" *) logic [1:0] cf_req_s;
    logic        cf_req_d;
    logic        crom_we;
    logic [14:0] crom_wa;
    logic [15:0] crom_wd;
    always_ff @(posedge clk_ctrl) begin
        cf_req_s <= {cf_req_s[0], cf_req_t};
        cf_req_d <= cf_req_s[1];
        crom_we  <= 1'b0;
        if (fill_rst) begin                  // both sides reset together: no word in flight
            cf_ack_t <= cf_req_s[1];
        end else if (cf_req_s[1] != cf_req_d) begin   // the word is held since the toggle
            crom_we  <= 1'b1;
            crom_wa  <= cf_addr;
            crom_wd  <= cf_data;
        end else if (crom_we)
            cf_ack_t <= ~cf_ack_t;
    end

    // =========================================================================
    // MIDI in: the MPU-401's line (8N1, 31250 baud) received on clk_ctrl
    // =========================================================================
    localparam int BIT_CLKS = (CTRL_HZ + 15625) / 31250;   // 1509
    (* ASYNC_REG = "TRUE" *) logic [2:0] mrx_s = 3'b111;
    always_ff @(posedge clk_ctrl) mrx_s <= {mrx_s[1:0], midi_tx};
    wire mrx = mrx_s[2];

    logic [10:0] rx_cnt;
    logic [3:0]  rx_bit;             // 0 idle, 1 start, 2..9 data, 10 stop
    logic [7:0]  rx_sh;
    logic        rx_valid;
    logic [7:0]  rx_byte;
    always_ff @(posedge clk_ctrl) begin
        rx_valid <= 1'b0;
        if (ctrl_rst) begin
            rx_bit <= 4'd0;
        end else if (rx_bit == 4'd0) begin
            if (!mrx) begin                         // a start bit's edge: its middle next
                rx_bit <= 4'd1;
                rx_cnt <= 11'(BIT_CLKS / 2);
            end
        end else if (rx_cnt != 11'd0) begin
            rx_cnt <= rx_cnt - 11'd1;
        end else begin
            rx_cnt <= 11'(BIT_CLKS - 1);
            if (rx_bit == 4'd1) begin
                rx_bit <= mrx ? 4'd0 : 4'd2;        // a glitch: back to idle
            end else if (rx_bit != 4'd10) begin
                rx_sh  <= {mrx, rx_sh[7:1]};         // LSB first
                rx_bit <= rx_bit + 4'd1;
            end else begin
                rx_bit <= 4'd0;
                if (mrx) begin                       // the stop bit: a byte
                    rx_valid <= 1'b1;
                    rx_byte  <= rx_sh;
                end
            end
        end
    end

    // the pacing FIFO (rl_top_mt32's): into the CPU's serial port one byte per MIDI_GAP_STATES
    // state times, from the firmware's boot on. 1288 state times are 322 us, MIDI's bytes come
    // every 320 us: a continuous stream gains a byte of backlog every ~160 bytes. The card's 64
    // entries overflowed on the board (2026-12-14) during King's Quest VI's MT-32 instrument
    // upload (Sierra's driver streams its timbres as one long SysEx): 1024 here, LUT-RAM, which
    // rides out ~160 KB at full rate
    localparam int MQ_AW = 10;
    (* ram_style = "distributed" *) logic [7:0] mq [0:(1 << MQ_AW) - 1];
    logic [MQ_AW:0] mq_wp, mq_rp;
    wire        mq_empty = (mq_wp == mq_rp);
    wire        mq_full  = (mq_wp[MQ_AW-1:0] == mq_rp[MQ_AW-1:0]) && (mq_wp[MQ_AW] != mq_rp[MQ_AW]);
    logic       mq_lost;
    logic [7:0] mi_count;
    always_ff @(posedge clk_ctrl) begin
        if (brd_rst) begin
            mq_wp <= '0;
        end else if (rx_valid && !mq_full) begin
            mq[mq_wp[MQ_AW-1:0]] <= rx_byte;
            mq_wp <= mq_wp + 1'b1;
        end
        if (ctrl_rst) begin
            mq_lost <= 1'b0; mi_count <= '0;
        end else if (rx_valid) begin
            mi_count <= mi_count + 8'd1;
            if (mq_full && !brd_rst) mq_lost <= 1'b1;   // (in reset the machine is off)
        end
    end

    logic        mi_stb;
    logic [7:0]  mi_byte;
    logic [11:0] mi_gap;
    always_ff @(posedge clk_ctrl) begin
        mi_stb <= 1'b0;
        if (brd_rst) begin
            mq_rp <= '0; mi_gap <= '0; mi_byte <= '0;
        end else if (st_tick && booted) begin
            if (mi_gap != 12'd0) mi_gap <= mi_gap - 12'd1;
            else if (!mq_empty) begin
                mi_stb  <= 1'b1;
                mi_byte <= mq[mq_rp[MQ_AW-1:0]];
                mq_rp   <= mq_rp + 1'b1;
                mi_gap  <= 12'(MIDI_GAP_STATES);
            end
        end
    end

    // =========================================================================
    // The board: mcs96_top + Roland's gate array (control ROM, SRAM, LCD, MIDI)
    // =========================================================================
    wire        la32_v, la32_we;
    wire [15:0] la32_addr;
    wire [7:0]  la32_wdata, la32_rdata;
    wire        unm_v, unm_we;
    wire [15:0] unm_addr, unm_wdata;
    wire [7:0]  so_latch;
    wire        wdt_reset, dbg_unimpl, dbg_halt;
    wire        fe_int;
    wire        pwm_pin;             // the CM-32L's VCA control (the CPU's PWM output)

    mt32cm_board #(                  // no Roland data in the bitstream: the loader fills it
        .SRAM_FILL    (8'h00),
        .AD_STATES    (AD_STATES),
        .AD_STATES_CM (AD_STATES_CM),
        .HAS_LA32     (1'b1)
    ) u_board (
        .clk           (clk_ctrl),
        .gen2          (cm_c),
        .ach7_level    (10'h3FF),    // the VOLUME knob at full scale (the menu sets the level)
        .rst_n         (brd_rst_n),
        .st_tick       (st_tick),
        .bus_stall     (bus_stall),
        .crom_we       (crom_we),
        .crom_addr     (crom_wa),
        .crom_data     (crom_wd),
        .sw_col0       (8'hFF),      // the panel: no button pressed
        .sw_col1       (8'hFF),
        .ser_rx_stb    (mi_stb),
        .ser_rx_byte   (mi_byte),
        .la32_int      (fe_int),
        .bank_latch    (),
        .so_latch      (so_latch),
        .lcd_v         (lcd_v),
        .lcd_ctrl      (lcd_ctrl),
        .lcd_byte      (lcd_byte),
        .la32_v        (la32_v),
        .la32_we       (la32_we),
        .la32_addr     (la32_addr),
        .la32_wdata    (la32_wdata),
        .la32_rdata    (la32_rdata),
        .unm_v         (unm_v),
        .unm_addr      (unm_addr),
        .unm_we        (unm_we),
        .unm_size      (),
        .unm_wdata     (unm_wdata),
        .wdir_v        (),
        .wdir_addr     (),
        .wdir_we       (),
        .p0_sample_clk (),
        .wdt_reset     (wdt_reset),
        .pwm_out       (pwm_pin),
        .dbg_unimpl    (dbg_unimpl),
        .dbg_halt      (dbg_halt),
        .st_cycles     (b_st_cycles),
        .dbg_ccb       (),
        .dbg_ccb_v     ()
    );

    // =========================================================================
    // The crossing (mt32_xing): here only the engine's tick into clk_ctrl, as on the card (the
    // LA32 wrapper owns the window's writes and the status reads)
    // =========================================================================
    wire out_valid;

    mt32_xing #(.PW_LOG2DEPTH(6)) u_xing (
        .clk_soc(clk_ctrl), .rst_soc(brd_rst),
        .soc_pw_valid(1'b0), .soc_pw_slot(5'd0), .soc_pw_reg(4'd0), .soc_pw_data(16'd0),
        .soc_pw_full(),
        .soc_clr_amp(32'd0), .soc_clr_cut(32'd0),
        .soc_amp_irq(), .soc_cut_irq(), .soc_active(),
        .soc_tick(soc_tick),
        .soc_fw_req_valid(1'b0), .soc_fw_req_ready(), .soc_fw_we(1'b0),
        .soc_fw_addr(24'd0), .soc_fw_wdata(16'd0),
        .soc_fw_resp_valid(), .soc_fw_resp_data(), .soc_fw_resp_pop(1'b1),
        .clk_mclk(clk_root), .rst_mclk(root_rst),
        .eng_pw_valid(), .eng_pw_slot(), .eng_pw_reg(), .eng_pw_data(),
        .eng_pw_hold(1'b0),
        .eng_amp_irq(32'd0), .eng_cut_irq(32'd0), .eng_active(32'd0),
        .eng_tick(out_valid),
        .mclk_fw_req_valid(), .mclk_fw_req_ready(1'b0), .mclk_fw_we(),
        .mclk_fw_addr(), .mclk_fw_wdata(),
        .mclk_fw_resp_valid(1'b0), .mclk_fw_resp_data(16'd0),
        .mclk_fw_resp_pop()
    );

    // =========================================================================
    // The PCM ROM: 256K x 16 of block RAM, written on clk_sys, read on clk_root
    // =========================================================================
    (* ram_style = "block" *) logic [15:0] pcm [0:262143];
    always_ff @(posedge clk_sys)
        if (pcm_we)   // the engine's bit order (shufflePcm) of lo = ROM[2a], hi = ROM[2a+1]
            pcm[pcm_wa] <= {pcm_wd[7], pcm_wd[14], pcm_wd[6:0], pcm_wd[13:8], pcm_wd[15]};

    // The PCM channel (mt32_fetch's protocol: a request taken when valid and ready, the answers
    // in order, valid until popped): a read takes two clocks (the RAM's address and output
    // registers), answers queue in four entries; a request is taken while the queue has room
    // for it and the reads in flight.
    //
    // The CM-32L's second 512 KB (word address bit 18: its sound effects) come from HyperRAM
    // 0x600000 through a cache of four lines of four words (direct mapped by word address bits
    // 3:2): a request there that misses waits (pcm_req_ready low) while the line is fetched,
    // so the answers stay in order. The wrapper's own word cache sits in front of this one.
    // Without sfx_ok (the half not loaded) those words are 0000, silence in the LA32's log
    // format. A fetch that gets no answer within 4096 clocks (167 us: HyperRAM reset under it)
    // fills its line with silence.
    wire        creq_v, crsp_p;
    logic       creq_r;
    wire [23:0] caddr;
    logic [15:0] pcm_q1, pcm_q2;
    logic        rd1, rd2;
    logic [15:0] rq [0:3];
    logic [2:0]  rq_wp, rq_rp;
    wire  [2:0]  rq_n = rq_wp - rq_rp;
    wire         crsp_v = (rq_n != 3'd0);
    wire  [15:0] crsp_d = rq[rq_rp[1:0]];

    (* ASYNC_REG = "TRUE" *) logic [1:0] sfx_rs;
    always_ff @(posedge clk_root) sfx_rs <= {sfx_rs[0], sfx_ok};
    wire sfx_r = sfx_rs[1];

    logic [63:0] lc_data [0:3];
    logic [14:0] lc_tag  [0:3];              // word address bits 18:4
    logic [3:0]  lc_val;
    wire  [1:0]  lc_ix   = caddr[3:2];
    wire         c_hi    = caddr[18];
    wire         lc_hit  = lc_val[lc_ix] && (lc_tag[lc_ix] == caddr[18:4]);
    wire         c_wait  = creq_v && c_hi && sfx_r && !lc_hit;    // a line to fetch first
    always_comb creq_r = ((rq_n + {2'b0, rd1} + {2'b0, rd2}) < 3'd3) && !c_wait;
    wire  [63:0] lc_line = lc_data[lc_ix];
    wire  [15:0] lc_raw  = lc_line[16 * caddr[1:0] +: 16];       // {ROM[2a+1], ROM[2a]}

    logic        hi1;
    logic [15:0] lw1;
    always_ff @(posedge clk_root) begin       // the RAM: address and output registers
        if (creq_v && creq_r) begin
            pcm_q1 <= pcm[caddr[17:0]];
            hi1    <= c_hi;
            lw1    <= sfx_r ? {lc_raw[7], lc_raw[14], lc_raw[6:0], lc_raw[13:8], lc_raw[15]}
                            : 16'h0000;       // the engine's bit order, as at the RAM's write
        end
        pcm_q2 <= hi1 ? lw1 : pcm_q1;
    end
    always_ff @(posedge clk_root) begin
        if (root_rst) begin
            rq_wp <= '0; rq_rp <= '0; rd1 <= 1'b0; rd2 <= 1'b0;
        end else begin
            rd1 <= creq_v && creq_r;
            rd2 <= rd1;
            if (rd2) begin rq[rq_wp[1:0]] <= pcm_q2; rq_wp <= rq_wp + 3'd1; end
            if (crsp_p && crsp_v) rq_rp <= rq_rp + 3'd1;
        end
    end

    // the line fetch (clk_root): a toggle into clk_sys with the line's address held, the word
    // back by a toggle with the data held in clk_sys
    logic        hf_busy, hf_req_t;
    logic [16:0] hf_line;                    // word address bits 18:2
    logic [11:0] hf_tmo;
    logic        hf_ack_t;                   // clk_sys
    logic [63:0] hf_data;                    // clk_sys, stable once hf_ack_t has turned
    (* ASYNC_REG = "TRUE" *) logic [1:0] hf_ack_s;
    always_ff @(posedge clk_root) begin
        hf_ack_s <= {hf_ack_s[0], hf_ack_t};
        if (root_rst) begin
            hf_busy <= 1'b0; lc_val <= 4'd0;
            hf_req_t <= hf_ack_s[1];         // no request in flight
        end else if (!hf_busy) begin
            if (c_wait) begin
                hf_busy  <= 1'b1;
                hf_line  <= caddr[18:2];
                hf_req_t <= ~hf_req_t;
                hf_tmo   <= 12'd0;
            end
        end else if (hf_ack_s[1] == hf_req_t || hf_tmo == 12'hFFF) begin
            lc_data[hf_line[1:0]] <= (hf_ack_s[1] == hf_req_t) ? hf_data : 64'd0;
            lc_tag[hf_line[1:0]]  <= hf_line[16:2];
            lc_val[hf_line[1:0]]  <= 1'b1;
            hf_busy <= 1'b0;
        end else
            hf_tmo <= hf_tmo + 12'd1;
    end

    // clk_sys: the request to the arbiter, the word back. Reset with the machine (mach_rst,
    // as the clk_root half): while it is held both halves follow each other (req = ack), so
    // no stale word meets a later fetch; a word still on its way then is dropped
    (* ASYNC_REG = "TRUE" *) logic [1:0] hf_req_s;
    logic hf_req_d, hf_wait;
    always_ff @(posedge clk_sys) begin
        hf_req_s <= {hf_req_s[0], hf_req_t};
        hf_req_d <= hf_req_s[1];
        if (mach_rst) begin
            hr_req <= 1'b0; hf_wait <= 1'b0;
            hf_ack_t <= hf_req_s[1];
        end else begin
            if (hf_req_s[1] != hf_req_d) begin           // a line: HyperRAM 0x600000 + its offset
                hr_req  <= 1'b1;
                hr_addr <= 20'hC0000 + {4'd0, hf_line[15:0]};
            end
            if (hr_req && hr_acc) begin
                hr_req  <= 1'b0;
                hf_wait <= 1'b1;
            end
            if (hf_wait && hr_val) begin
                hf_data  <= hr_data;
                hf_wait  <= 1'b0;
                hf_ack_t <= hf_req_s[1];
            end
        end
    end

    // =========================================================================
    // The LA32, the reverb and the instrument's mix (mt32_la32 around mt32-hdl's chips)
    // =========================================================================
    wire signed [15:0] mix_l, mix_r;
    wire        [15:0] d_tick_drop, d_frame_rep;
    assign diag = {d_tick_drop, d_frame_rep};

    mt32_la32 #(
        .GEN2     (1'b0),            // the first-generation board (v1.07), or by cm_mode the
        .CM32L    (1'b0),            // second (the CM-32L's) with its reverb tables
        .PCM_BASE (24'h000000)
    ) u_la32 (
        .clk_ctrl (clk_ctrl), .ctrl_rst (ctrl_rst),
        .cm_mode  (cm_c),            // static while the machine runs (tools/mt32_cm.py)
        .cw_v     (la32_v),  .cw_we (la32_we),
        .cw_addr  (la32_addr), .cw_wdata (la32_wdata),
        .cw_rdata (la32_rdata),
        .aux_v    (unm_v), .aux_we (unm_we),
        .aux_addr (unm_addr), .aux_wdata (unm_wdata[7:0]),
        .so_rev_bank (so_latch[2:1]),
        .la32_int (fe_int),
        .clk_root (clk_root), .root_rst (root_rst),
        .pre_shift(vol_shift),
        .dac_clean(dac_clean),
        .tick     (tick),
        .pcm_req_valid (creq_v), .pcm_req_ready (creq_r),
        .pcm_addr      (caddr),
        .pcm_resp_valid(crsp_v), .pcm_resp_data (crsp_d),
        .pcm_resp_pop  (crsp_p),
        .out_valid (out_valid),
        .mix_l (mix_l), .mix_r (mix_r),
        .dbg_wfifo_ovf (), .dbg_st_reads (), .dbg_st_dry (), .dbg_tick_drop (d_tick_drop),
        .dbg_race_retry(), .dbg_ev_cancel(), .dbg_live (), .dbg_frame_rep (d_frame_rep),
        .dbg_rep_max (), .dbg_tick_defer(), .dbg_stuck_dur (), .dbg_stuck_slot(),
        .dbg_stuck_pith(), .dbg_stuck_ep (), .dbg_busy ()
    );

    // =========================================================================
    // The CM-32L's VCA (rl_top_cm32l.sv): the CPU's PWM pin, high state times per 256-state
    // window, is the master volume's control voltage; gain = (VCA_D0 - duty) * VCA_K / 65536,
    // saturating (duty 0 = wide open, 255 = mute). The MT-32 has none: unity.
    // =========================================================================
    logic [8:0] pwm_acc;
    logic [7:0] pwm_ix;
    logic [7:0] vca_duty;
    always_ff @(posedge clk_ctrl) begin
        if (brd_rst) begin
            pwm_acc <= '0; pwm_ix <= '0; vca_duty <= 8'h00;
        end else if (st_tick) begin
            if (pwm_ix == 8'd255) begin
                vca_duty <= (pwm_acc + {8'd0, pwm_pin}) > 9'd255
                          ? 8'hFF : 8'((pwm_acc + {8'd0, pwm_pin}));
                pwm_acc  <= '0;
                pwm_ix   <= '0;
            end else begin
                pwm_acc <= pwm_acc + {8'd0, pwm_pin};
                pwm_ix  <= pwm_ix + 8'd1;
            end
        end
    end
    // into clk_root by a toggle (the value is then stable for a whole PWM period)
    logic [7:0] vca_hold;
    logic       vca_tog;
    always_ff @(posedge clk_ctrl) begin
        if (ctrl_rst) begin vca_hold <= 8'h00; vca_tog <= 1'b0; end
        else if (soc_tick && (vca_duty != vca_hold)) begin
            vca_hold <= vca_duty;
            vca_tog  <= ~vca_tog;
        end
    end
    (* ASYNC_REG = "TRUE" *) logic vca_tog_m, vca_tog_s;
    logic       vca_tog_q;
    logic [7:0] vca_gain;
    always_ff @(posedge clk_root) begin
        if (root_rst) begin
            vca_tog_m <= 1'b0; vca_tog_s <= 1'b0; vca_tog_q <= 1'b0;
            vca_gain  <= 8'h00;
        end else begin
            vca_tog_m <= vca_tog;  vca_tog_s <= vca_tog_m;
            vca_tog_q <= vca_tog_s;
            if (vca_tog_s != vca_tog_q) vca_gain <= vca_hold;
        end
    end
    wire [8:0]  vca_inv   = (vca_gain >= 8'(VCA_D0)) ? 9'd0 : 9'(8'(VCA_D0) - vca_gain);
    wire [17:0] vca_fit18 = 18'(vca_inv) * 18'(VCA_K);
    wire [15:0] vca_mul   = (vca_fit18 > 18'd65535) ? 16'hFFFF : vca_fit18[15:0];
    wire signed [32:0] vca_pl = $signed({1'b0, vca_mul}) * mix_l;
    wire signed [32:0] vca_pr = $signed({1'b0, vca_mul}) * mix_r;
    wire signed [15:0] out_l  = cm_r ? vca_pl[31:16] : mix_l;
    wire signed [15:0] out_r  = cm_r ? vca_pr[31:16] : mix_r;

    // the samples: 0 while the machine is in reset (the LA32 keeps its last parameters, so a
    // note sounding when the CPU was stopped would go on)
    logic heard;
    always_ff @(posedge clk_root) begin
        if (root_rst || !run_r) begin
            audio_l <= 16'd0; audio_r <= 16'd0; heard <= 1'b0;
        end else if (out_valid) begin
            audio_l <= out_l; audio_r <= out_r;
            if ((out_l | out_r) != 16'd0) heard <= 1'b1;
        end
    end

    // =========================================================================
    // Status (clk_ctrl)
    // =========================================================================
    logic sticky_wdt, sticky_unimpl, sticky_halt;
    always_ff @(posedge clk_ctrl) begin
        if (ctrl_rst || !run_c) begin
            sticky_wdt <= 1'b0; sticky_unimpl <= 1'b0; sticky_halt <= 1'b0;
        end else begin
            if (wdt_reset)  sticky_wdt    <= 1'b1;
            if (dbg_unimpl) sticky_unimpl <= 1'b1;
            if (dbg_halt)   sticky_halt   <= 1'b1;
        end
    end
    (* ASYNC_REG = "TRUE" *) logic [1:0] heard_s;
    always_ff @(posedge clk_ctrl) heard_s <= {heard_s[0], heard};

    assign status = {brd_run, signon, pace_turbo, sticky_halt, sticky_unimpl, sticky_wdt,
                     mq_lost, heard_s[1], mi_count};

endmodule

`default_nettype wire

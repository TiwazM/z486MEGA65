// z486 for MEGA65: the Tseng ET4000/W32i's memory-mapped part, phase 3 (2026-12-11): the MMU's
// three apertures and its register page (the 32 KB region main_memory.sv decodes at B8000h or
// A8000h by GDC 6's memory map and CRTC 36h bits 3/5), and the accelerator (ACL).
//
// Behaviour after 86Box src/video/vid_et4000w32.c (Sarah Walker, Miran Grca, the 86Box team;
// GPL-2.0-or-later): et4000w32p_mmu_write / _mmu_read, et4000w32p_accel_write_fifo and _mmu,
// et4000w32_blit_start and et4000w32_blit, the W32i's paths, reimplemented here; tools/w32ref
// holds the transcribed model the bench compares against (CORE/sim/run_w32_acl.sh).
// GPL-3.0-or-later.
//
// The region (offset bits 14:13): apertures 0..2 (8 KB each) and the register page (3, its 256
// bytes repeated). An aperture reaches video memory at its base (registers 00h-0Bh) plus the
// offset, or, with its bit in register 13h, feeds the ACL: a write while no XY block is open
// starts one at that address, CPU data (control routing 1: source, 2: mix, 4/5: the X or Y
// count) goes to the engine; reads return FFh. The register page: 80h-AFh the queued ACL
// registers (written), 80h-A3h the internal ones (read), a write to A3h starts a block; 36h the
// status: bit 1 the engine busy (RDST), 2 the XY block open (XYST), 3 SSO, bit 0 (WRST) 0 (a
// write that needs the engine waits instead, as the access stalls the CPU).
//
// The CPU's access is taken a byte lane at a time, low lane first, as 86Box takes it a byte at a
// time; a lane that needs the engine waits until it is idle, so every lane sees the state the
// bytes before it left, as in 86Box, where everything runs inside the write. A block that runs
// on its own (control routing 0: an A3h write or an aperture write) runs in the background: the
// access ends at once and the status says busy.
//
// The engine is 86Box's byte loop: per destination byte the pattern byte (pattern address plus
// its X, wrapping), the source byte (the same, or the CPU's byte), the destination byte, the ROP
// (foreground or background by the mix bit: ROP3, bit = rop[P*4 + S*2 + D]), the result written
// back, the X/Y steps with the pattern's and source's wraps. Only the operands the ROP uses are
// read. Three 32-byte line buffers (pattern, source, destination; LUT RAM) hold the operands,
// filled with 4-beat bursts; the engine's writes update any buffer holding the byte and go
// through a one-qword write buffer; a CPU write to the framebuffer (main_memory.sv's port)
// invalidates a buffer holding its line. A byte a clock when its operands are in.

`default_nettype none

module w32_acl (
    input  wire        clk,
    input  wire        reset,

    // the 32 KB MMU region (main_memory.sv), one access at a time
    input  wire        req,            // a pulse with the access
    input  wire [14:0] req_addr,       // the offset in the region (bits 1:0 not used)
    input  wire  [3:0] req_be,
    input  wire [31:0] req_din,
    input  wire        req_we,
    output reg         done,           // a pulse: the access is complete
    output reg  [31:0] dout,           // its read data

    // the CPU's own framebuffer writes (main_memory.sv's port, each as it is taken)
    input  wire        cpu_wr,
    input  wire [28:0] cpu_wr_addr,    // its DDR3 qword address

    // the DDR3 port (w32_arb client 2)
    output reg  [28:0] m_addr,
    output reg  [63:0] m_din,
    output reg   [7:0] m_be,
    output reg         m_we,
    output reg         m_rd,
    output reg   [7:0] m_burstcnt,
    input  wire        m_busy,
    input  wire [63:0] m_dout,
    input  wire        m_dout_ready,

    output wire  [7:0] status,         // the ACL status register (36h)
    output wire        busy,           // the engine or its write buffer busy
    output reg   [3:0] starts          // blocks started (mod 16), for the debug snapshot
);

// the framebuffer in the DDR3 port's qword addresses: 0x3F800000 >> 3 = 0x7F00000
localparam [10:0] FB_Q = 11'h1FC;

// ---------------------------------------------------------------------------------------------
// registers

reg [31:0] base0, base1, base2;        // MMU 00h-0Bh: the apertures' bases
reg  [7:0] mctrl;                      // 13h: bits 0..2 an aperture feeds the ACL

// the queued ACL registers (written) and the internal set (copied at a block's start, read)
reg [31:0] q_pa, q_sa, q_da, i_pa, i_sa, i_da;
reg [15:0] q_po, q_so, q_do, q_cx, q_cy, i_po, i_so, i_do, i_cx, i_cy;
reg  [1:0] q_vbus, q_xy, q_rl, i_vbus, i_xy, i_rl;
reg  [7:0] q_pw, q_sw, q_rt, q_rbg, q_rfg, i_pw, i_sw, i_rt, i_rbg, i_rfg;

reg        xyst, sso;                  // status bits 2, 3
reg [31:0] cin;                        // the CPU data gathered (vbus bytes)
reg  [2:0] cnum;

// ---------------------------------------------------------------------------------------------
// the engine's state

localparam [2:0] E_IDLE = 3'd0, E_START = 3'd1, E_START2 = 3'd2, E_RUN = 3'd3, E_DIR = 3'd4;
localparam [1:0] M_IDLE = 2'd0, M_WR = 2'd1, M_RD = 2'd2, M_RDATA = 2'd3;
localparam [1:0] RM_G = 2'd0, RM_X = 2'd1, RM_Y = 2'd2;

reg  [2:0] estate;
reg  [1:0] mstate;

// (power-up values, no reset: defined operands for the simulation from the first byte)
reg [20:0] pa = 0, sa = 0, da = 0, dback = 0, pback = 0, sback = 0, px = 0, sx = 0, pxb = 0,
           sxb = 0, pa_cur = 0, sa_cur = 0;
reg signed [5:0] py = 0, sy = 0;
reg        pfree = 0, sfree = 0;       // the pattern's / source's Y started past its wrap
reg [15:0] xc = 0, yc = 0;             // x_count, y_count
reg [16:0] rcnt = 0;                   // the run: G bytes left, X the row's bytes left, Y rows
reg [15:0] rrel = 0;                   // X: the row length
reg        rinf = 0;                   // G: until the block ends
reg  [1:0] rmode = 0, rkind = 0;       // kind 0 none, 1 CPU source, 2 CPU mix
reg [31:0] rsrc = 0, rmix = 0;

reg        d_we = 0;                   // a direct aperture access
reg [20:0] d_a = 0;
reg  [7:0] d_val = 0, d_res = 0;

// commands from the port side (one-clock pulses, taken in E_IDLE)
reg        cmd_start, cmd_run, cmd_dir;
reg  [1:0] c_mode = 0, c_kind = 0;
reg [16:0] c_cnt = 0;
reg        c_inf = 0;
reg [31:0] c_src = 0, c_mix = 0;
reg        c_dwe = 0;
reg [20:0] c_da = 0;
reg  [7:0] c_dval = 0;

wire eng_ready = (estate == E_IDLE) && !cmd_start && !cmd_run && !cmd_dir;

// the line buffers and the write buffer
reg [15:0] tag0, tag1, tag2;           // byte address 20:5
reg        v0, v1, v2;
reg        wc_v;
reg [17:0] wc_q = 0;                   // byte address 20:3
reg [63:0] wc_d = 0;
reg  [7:0] wc_be;
reg  [1:0] f_tgt, f_beat;              // the fill under way: its buffer and beat
reg [15:0] f_line;
reg        f_kill;                     // a CPU write hit the line being filled

// ---------------------------------------------------------------------------------------------
// the current byte

wire        dir    = (estate == E_DIR);
wire [20:0] d_addr = dir ? d_a : da;
wire  [7:0] rop    = dir ? (d_we ? 8'hCC : 8'hAA) : (rmix[0] ? i_rfg : i_rbg);
wire        useP   = (rop[7:4] != rop[3:0]);
wire        useS   = ({rop[7], rop[6], rop[3], rop[2]} != {rop[5], rop[4], rop[1], rop[0]});
wire        useD   = ({rop[7], rop[5], rop[3], rop[1]} != {rop[6], rop[4], rop[2], rop[0]});
wire        needP  = !dir && useP;
wire        needS  = !dir && useS && (rkind != 2'd1);
wire        needD  = dir ? !d_we : useD;
wire        wr     = dir ? d_we : 1'b1;

wire        hitP   = v0 && (tag0 == pa_cur[20:5]);
wire        hitS   = v1 && (tag1 == sa_cur[20:5]);
wire        hitD   = v2 && (tag2 == d_addr[20:5]);
wire        wc_ok  = !wr || !wc_v || (wc_q == d_addr[20:3]);

wire        active = (estate == E_RUN) || dir;
wire        go     = active && (mstate == M_IDLE) && (!needP || hitP) && (!needS || hitS) &&
                     (!needD || hitD) && wc_ok;

wire  [7:0] p_byte, s_mem, d_byte;
wire  [7:0] s_byte = dir ? d_val : (rkind == 2'd1) ? rsrc[7:0] : s_mem;

reg   [7:0] out;
integer ob;
always @(*) begin
    for (ob = 0; ob < 8; ob = ob + 1)
        out[ob] = rop[{p_byte[ob], s_byte[ob], d_byte[ob]}];
end

// buffer writes: a fill beat, or the engine's byte where a buffer holds its line
wire        fill_beat = (mstate == M_RDATA) && m_dout_ready;
wire        upd0 = go && wr && v0 && (tag0 == d_addr[20:5]);
wire        upd1 = go && wr && v1 && (tag1 == d_addr[20:5]);
wire        upd2 = go && wr && v2 && (tag2 == d_addr[20:5]);

w32_line line0 (.clk(clk), .fill_we(fill_beat && f_tgt == 2'd0), .fill_i(f_beat), .fill_d(m_dout),
                .byte_we(upd0), .byte_a(d_addr[4:0]), .byte_d(out),
                .rd_a(pa_cur[4:0]), .rd_q(p_byte));
w32_line line1 (.clk(clk), .fill_we(fill_beat && f_tgt == 2'd1), .fill_i(f_beat), .fill_d(m_dout),
                .byte_we(upd1), .byte_a(d_addr[4:0]), .byte_d(out),
                .rd_a(sa_cur[4:0]), .rd_q(s_mem));
w32_line line2 (.clk(clk), .fill_we(fill_beat && f_tgt == 2'd2), .fill_i(f_beat), .fill_d(m_dout),
                .byte_we(upd2), .byte_a(d_addr[4:0]), .byte_d(out),
                .rd_a(d_addr[4:0]), .rd_q(d_byte));

// ---------------------------------------------------------------------------------------------
// the X/Y steps (et4000w32_incx/decx/incy/decy) for the byte the engine does this clock

function automatic [20:0] wxv(input [2:0] c);   // et4000w32_wrap_x
    case (c)
        3'd2: wxv = 21'd3;   3'd3: wxv = 21'd7;   3'd4: wxv = 21'd15;
        3'd5: wxv = 21'd31;  3'd6: wxv = 21'd63;  3'd7: wxv = 21'h1FFFFF;
        default: wxv = 21'd0;
    endcase
endfunction

wire [2:0] pcx = i_pw[2:0], pcy = i_pw[6:4], scx = i_sw[2:0], scy = i_sw[6:4];
// pattern_x / source_x wrap at max_x (4..64) for codes 2..6; otherwise they run on
wire [20:0] pxm = (pcx >= 3'd2 && pcx <= 3'd6) ? wxv(pcx) : 21'h1FFFFF;
wire [20:0] sxm = (scx >= 3'd2 && scx <= 3'd6) ? wxv(scx) : 21'h1FFFFF;
wire signed [5:0] p_wy = 6'sd1 <<< pcy[1:0];   // wrap_y for codes 0..3
wire signed [5:0] s_wy = 6'sd1 <<< scy[1:0];
// decy's reset: back + wrap_x * (wrap_y - 1)
wire [20:0] p_decoff = (wxv(pcx) << pcy[1:0]) - wxv(pcx);
wire [20:0] s_decoff = (wxv(scx) << scy[1:0]) - wxv(scx);

wire        dec_x = i_xy[0], dec_y = i_xy[1];
wire [20:0] po1 = {5'd0, i_po} + 21'd1;
wire [20:0] so1 = {5'd0, i_so} + 21'd1;
wire [20:0] do1 = {5'd0, i_do} + 21'd1;

wire [20:0] da_x = dec_x ? da - 21'd1 : da + 21'd1;
wire [20:0] px_x = (dec_x ? px - 21'd1 : px + 21'd1) & pxm;
wire [20:0] sx_x = (dec_x ? sx - 21'd1 : sx + 21'd1) & sxm;

wire        row_end = (rmode == RM_X) ? (rcnt == 17'd1) : (xc == 16'd0);

reg  [20:0] pa_y, sa_y;
reg  signed [5:0] py_y, sy_y;
always @(*) begin
    pa_y = dec_y ? pa - po1 : pa + po1;
    py_y = dec_y ? py - 6'sd1 : py + 6'sd1;
    if (!dec_y && !i_pw[6] && !pfree && py_y == p_wy) begin
        py_y = 6'sd0;
        pa_y = pback;
    end else if (dec_y && !i_pw[6] && py_y < 6'sd0) begin
        py_y = p_wy - 6'sd1;
        pa_y = pback + p_decoff;
    end
    sa_y = dec_y ? sa - so1 : sa + so1;
    sy_y = dec_y ? sy - 6'sd1 : sy + 6'sd1;
    if (!dec_y && !i_sw[6] && !sfree && sy_y == s_wy) begin
        sy_y = 6'sd0;
        sa_y = sback;
    end else if (dec_y && !i_sw[6] && sy_y < 6'sd0) begin
        sy_y = s_wy - 6'sd1;
        sa_y = sback + s_decoff;
    end
end
wire [20:0] dback_y = dec_y ? dback - do1 : dback + do1;

// how the run ends after this byte
wire blk_end = row_end && ((rmode == RM_Y) ? (rcnt == 17'd1) : (yc == 16'd0));
wire stop    = blk_end ||
               ((rmode == RM_G) && ((row_end && rkind != 2'd0) || (!rinf && rcnt == 17'd1)));

// ---------------------------------------------------------------------------------------------
// the block start (et4000w32_blit_start), from the queued registers

reg  [20:0] st_px, st_pa, st_pback, st_sx, st_sa, st_sback;
reg  signed [5:0] st_py, st_sy;
reg  [20:0] st_diff;
always @(*) begin
    // pattern
    if (q_pw[2:0] >= 3'd2) begin
        st_px = q_pa[20:0] & wxv(q_pw[2:0]);
        st_pa = q_pa[20:0] & ~wxv(q_pw[2:0]);
    end else begin
        st_px = 21'd0;
        st_pa = q_pa[20:0];
    end
    st_pback = st_pa;
    st_py    = 6'sd0;
    if (!q_pw[6]) begin
        // pattern_y = (addr / (wrap_x + 1)) & (wrap_y - 1); back &= ~((wrap_x+1)*wrap_y - 1)
        case (q_pw[2:0])
            3'd2: st_py = {3'd0, st_pa[4:2]};
            3'd3: st_py = {3'd0, st_pa[5:3]};
            3'd4: st_py = {3'd0, st_pa[6:4]};
            3'd5: st_py = {3'd0, st_pa[7:5]};
            3'd6: st_py = {3'd0, st_pa[8:6]};
            3'd7: st_py = {3'd0, st_pa[9:7]};
            default: st_py = {3'd0, st_pa[2:0]};
        endcase
        st_py = st_py & ((6'sd1 <<< q_pw[5:4]) - 6'sd1);
        case (q_pw[2:0])
            3'd2: st_pback = st_pa & ~((21'd4  << q_pw[5:4]) - 21'd1);
            3'd3: st_pback = st_pa & ~((21'd8  << q_pw[5:4]) - 21'd1);
            3'd4: st_pback = st_pa & ~((21'd16 << q_pw[5:4]) - 21'd1);
            3'd5: st_pback = st_pa & ~((21'd32 << q_pw[5:4]) - 21'd1);
            3'd6: st_pback = st_pa & ~((21'd64 << q_pw[5:4]) - 21'd1);
            3'd7: st_pback = 21'd0;
            default: st_pback = st_pa & ~((21'd1 << q_pw[5:4]) - 21'd1);
        endcase
    end
    // 86Box's PATINVERT case: an 8 or 16 byte wide pattern, routing 0, foreground ROP 5Ah
    st_diff = st_pa - st_pback;
    if ((q_pw[2:0] == 3'd3 || q_pw[2:0] == 3'd4) && !(q_rt & 8'h37) && q_rfg == 8'h5A &&
        q_cy != 16'd0 && st_py > 6'sd0) begin
        if (st_pa == st_pback)
            st_py = 6'sd0;
        else if (q_pw[2:0] == 3'd3)
            st_py = {3'd0, st_diff[6:4]};
        else
            st_py = {3'd0, st_diff[7:5]};
    end
    // source
    if (q_sw[2:0] >= 3'd2) begin
        st_sx = q_sa[20:0] & wxv(q_sw[2:0]);
        st_sa = q_sa[20:0] & ~wxv(q_sw[2:0]);
    end else begin
        st_sx = 21'd0;
        st_sa = q_sa[20:0];
    end
    st_sback = st_sa;
    st_sy    = 6'sd0;
    if (!q_sw[6]) begin
        case (q_sw[2:0])
            3'd2: st_sy = {3'd0, st_sa[4:2]};
            3'd3: st_sy = {3'd0, st_sa[5:3]};
            3'd4: st_sy = {3'd0, st_sa[6:4]};
            3'd5: st_sy = {3'd0, st_sa[7:5]};
            3'd6: st_sy = {3'd0, st_sa[8:6]};
            3'd7: st_sy = {3'd0, st_sa[9:7]};
            default: st_sy = {3'd0, st_sa[2:0]};
        endcase
        st_sy = st_sy & ((6'sd1 <<< q_sw[5:4]) - 6'sd1);
        case (q_sw[2:0])
            3'd2: st_sback = st_sa & ~((21'd4  << q_sw[5:4]) - 21'd1);
            3'd3: st_sback = st_sa & ~((21'd8  << q_sw[5:4]) - 21'd1);
            3'd4: st_sback = st_sa & ~((21'd16 << q_sw[5:4]) - 21'd1);
            3'd5: st_sback = st_sa & ~((21'd32 << q_sw[5:4]) - 21'd1);
            3'd6: st_sback = st_sa & ~((21'd64 << q_sw[5:4]) - 21'd1);
            3'd7: st_sback = 21'd0;
            default: st_sback = st_sa & ~((21'd1 << q_sw[5:4]) - 21'd1);
        endcase
    end
end

// ---------------------------------------------------------------------------------------------
// the engine and its memory port

// a CPU framebuffer write's line
wire        cw_fb   = cpu_wr && (cpu_wr_addr[28:18] == FB_Q);
wire [15:0] cw_line = cpu_wr_addr[17:2];

// what a stalled byte needs from memory
wire        need_flush = wc_v && (wr && !wc_ok);
wire        missP = needP && !hitP;
wire        missS = needS && !hitS;
wire        missD = needD && !hitD;
wire [15:0] miss_line = missP ? pa_cur[20:5] : missS ? sa_cur[20:5] : d_addr[20:5];
wire  [1:0] miss_tgt  = missP ? 2'd0 : missS ? 2'd1 : 2'd2;

always @(posedge clk) begin
    if (reset) begin
        estate <= E_IDLE;
        mstate <= M_IDLE;
        m_we   <= 1'b0;
        m_rd   <= 1'b0;
        v0 <= 1'b0; v1 <= 1'b0; v2 <= 1'b0;
        wc_v   <= 1'b0;
        wc_be  <= 8'd0;
        xyst   <= 1'b0;
        sso    <= 1'b0;
        f_kill <= 1'b0;
        starts <= 4'd0;
        tag0 <= 16'd0; tag1 <= 16'd0; tag2 <= 16'd0;
        f_beat <= 2'd0; f_tgt <= 2'd0; f_line <= 16'd0;
        i_pa <= 32'd0; i_sa <= 32'd0; i_da <= 32'd0;
        i_po <= 16'd0; i_so <= 16'd0; i_do <= 16'd0; i_cx <= 16'd0; i_cy <= 16'd0;
        i_vbus <= 2'd0; i_xy <= 2'd0; i_rl <= 2'd0;
        i_pw <= 8'd0; i_sw <= 8'd0; i_rt <= 8'd0; i_rbg <= 8'd0; i_rfg <= 8'd0;
    end else begin
        // ---- CPU framebuffer writes: drop the buffers holding their lines
        if (cw_fb) begin
            if (tag0 == cw_line) v0 <= 1'b0;
            if (tag1 == cw_line) v1 <= 1'b0;
            if (tag2 == cw_line) v2 <= 1'b0;
            if (mstate == M_RD || mstate == M_RDATA)
                if (f_line == cw_line) f_kill <= 1'b1;
        end

        // ---- the memory port
        case (mstate)
            M_WR:
                if (!m_busy) begin
                    m_we   <= 1'b0;
                    wc_v   <= 1'b0;
                    wc_be  <= 8'd0;
                    mstate <= M_IDLE;
                end
            M_RD:
                if (!m_busy) begin
                    m_rd   <= 1'b0;
                    f_beat <= 2'd0;
                    mstate <= M_RDATA;
                end
            M_RDATA:
                if (m_dout_ready) begin
                    f_beat <= f_beat + 2'd1;
                    if (f_beat == 2'd3) begin
                        case (f_tgt)
                            2'd0: begin tag0 <= f_line; v0 <= !f_kill && !(cw_fb && cw_line == f_line); end
                            2'd1: begin tag1 <= f_line; v1 <= !f_kill && !(cw_fb && cw_line == f_line); end
                            default: begin tag2 <= f_line; v2 <= !f_kill && !(cw_fb && cw_line == f_line); end
                        endcase
                        mstate <= M_IDLE;
                    end
                end
            default: begin   // M_IDLE
                if ((active && !go && (need_flush ||
                                       ((missP || missS || missD) && wc_v && wc_q[17:2] == miss_line))) ||
                    (estate == E_IDLE && wc_v)) begin
                    // the write buffer out first (a byte for another qword, or it holds part of
                    // the line about to be read, or the engine is idle)
                    m_addr     <= {FB_Q, wc_q};
                    m_din      <= wc_d;
                    m_be       <= wc_be;
                    m_burstcnt <= 8'd1;
                    m_we       <= 1'b1;
                    mstate     <= M_WR;
                end else if (active && !go && (missP || missS || missD)) begin
                    m_addr     <= {FB_Q, miss_line, 2'b00};
                    m_burstcnt <= 8'd4;
                    m_rd       <= 1'b1;
                    f_tgt      <= miss_tgt;
                    f_line     <= miss_line;
                    f_kill     <= 1'b0;
                    case (miss_tgt)
                        2'd0: v0 <= 1'b0;
                        2'd1: v1 <= 1'b0;
                        default: v2 <= 1'b0;
                    endcase
                    mstate     <= M_RD;
                end
            end
        endcase

        // ---- the byte: the write buffer (the line buffers are written above, by upd*)
        if (go && wr) begin
            if (!wc_v) begin
                wc_v  <= 1'b1;
                wc_q  <= d_addr[20:3];
                wc_be <= 8'd1 << d_addr[2:0];
            end else
                wc_be[d_addr[2:0]] <= 1'b1;
            wc_d[8 * d_addr[2:0] +: 8] <= out;
        end

        // ---- the engine
        case (estate)
            E_IDLE:
                if (cmd_start)
                    estate <= E_START;
                else if (cmd_run) begin
                    rmode  <= c_mode;
                    rkind  <= c_kind;
                    rcnt   <= c_cnt;
                    rrel   <= c_cnt[15:0];
                    rinf   <= c_inf;
                    rsrc   <= c_src;
                    rmix   <= c_mix;
                    estate <= E_RUN;
                end else if (cmd_dir) begin
                    d_we   <= c_dwe;
                    d_a    <= c_da;
                    d_val  <= c_dval;
                    estate <= E_DIR;
                end
            E_START: begin
                starts <= starts + 4'd1;
                i_pa <= q_pa; i_sa <= q_sa; i_da <= q_da;
                i_po <= q_po; i_so <= q_so; i_do <= q_do; i_cx <= q_cx; i_cy <= q_cy;
                i_vbus <= q_vbus; i_xy <= q_xy; i_rl <= q_rl;
                i_pw <= q_pw; i_sw <= q_sw; i_rt <= q_rt; i_rbg <= q_rbg; i_rfg <= q_rfg;
                xc    <= q_cx;
                yc    <= q_cy;
                da    <= q_da[20:0];
                dback <= q_da[20:0];
                pa    <= st_pa;  px <= st_px;  pxb <= st_px;  pback <= st_pback;  py <= st_py;
                sa    <= st_sa;  sx <= st_sx;  sxb <= st_sx;  sback <= st_sback;  sy <= st_sy;
                pfree <= !q_pw[6] && (st_py >= (6'sd1 <<< q_pw[5:4]));
                sfree <= !q_sw[6] && (st_sy >= (6'sd1 <<< q_sw[5:4]));
                xyst  <= 1'b1;
                sso   <= !(|q_rt[2:0]) || q_rt[2];
                if (mstate == M_IDLE) begin   // a fresh look at video memory for each block
                    v0 <= 1'b0; v1 <= 1'b0; v2 <= 1'b0;
                end else
                    f_kill <= 1'b1;
                estate <= E_START2;
            end
            E_START2: begin
                if (mstate == M_IDLE) begin
                    v0 <= 1'b0; v1 <= 1'b0; v2 <= 1'b0;
                end
                pa_cur <= pa + px;
                sa_cur <= sa + sx;
                estate <= E_IDLE;
            end
            E_DIR:
                if (go) begin
                    d_res  <= d_byte;
                    estate <= E_IDLE;
                end
            E_RUN:
                if (go) begin
                    rmix <= {1'b1, rmix[31:1]};
                    rsrc <= {8'd0, rsrc[31:8]};
                    if (row_end) begin
                        da     <= dback_y;
                        dback  <= dback_y;
                        px     <= pxb;
                        sx     <= sxb;
                        pa     <= pa_y;
                        sa     <= sa_y;
                        py     <= py_y;
                        sy     <= sy_y;
                        pa_cur <= pa_y + pxb;
                        sa_cur <= sa_y + sxb;
                        case (rmode)
                            RM_X: begin
                                rcnt <= {1'b0, rrel};
                                yc   <= yc - 16'd1;
                            end
                            RM_Y: begin
                                xc   <= i_cx;
                                rcnt <= rcnt - 17'd1;
                            end
                            default: begin
                                xc   <= i_cx;
                                yc   <= yc - 16'd1;
                                rcnt <= rcnt - 17'd1;
                            end
                        endcase
                    end else begin
                        da     <= da_x;
                        px     <= px_x;
                        sx     <= sx_x;
                        pa_cur <= pa + px_x;
                        sa_cur <= sa + sx_x;
                        case (rmode)
                            RM_X:    rcnt <= rcnt - 17'd1;
                            RM_Y:    xc   <= xc - 16'd1;
                            default: begin
                                xc   <= xc - 16'd1;
                                rcnt <= rcnt - 17'd1;
                            end
                        endcase
                    end
                    if (blk_end) begin
                        xyst <= 1'b0;
                        if (!(|i_rt[2:0]) || i_rt[2]) sso <= 1'b0;
                    end
                    if (stop)
                        estate <= E_IDLE;
                end
            default: estate <= E_IDLE;
        endcase
    end
end

assign busy   = (estate != E_IDLE) || (mstate != M_IDLE) || wc_v || cmd_start || cmd_run || cmd_dir;
assign status = {4'd0, sso, xyst, busy, 1'b0};

// ---------------------------------------------------------------------------------------------
// the CPU's access, a byte lane at a time

localparam [2:0] P_IDLE = 3'd0, P_LANE = 3'd1, P_START = 3'd2, P_STARTW = 3'd3, P_FEED = 3'd4,
                 P_DIRECT = 3'd5, P_DONE = 3'd6;

reg  [2:0] pstate;
reg [14:2] r_addr;
reg  [3:0] r_be;
reg [31:0] r_din;
reg        r_we;
reg [31:0] rdata;
reg  [1:0] r_lane;
reg  [7:0] r_byte;
reg        r_impl;                     // the start came from an aperture write

wire  [1:0] lane  = r_be[0] ? 2'd0 : r_be[1] ? 2'd1 : r_be[2] ? 2'd2 : 2'd3;
wire [14:0] off   = {r_addr, lane};
wire  [7:0] wbyte = r_din[8 * lane +: 8];
wire  [7:0] ridx  = off[7:0];
wire        regp  = (off[14:13] == 2'd3);
wire [31:0] bsel  = (off[14:13] == 2'd0) ? base0 : (off[14:13] == 2'd1) ? base1 : base2;
wire [31:0] va    = bsel + {19'd0, off[12:0]};
wire        acl_ap = mctrl[off[14:13]];

// the vbus width (et4000w32_vbus) and this byte's CPU data
wire  [2:0] vb_n  = (i_vbus == 2'd0) ? 3'd1 : (i_vbus == 2'd1) ? 3'd2 : 3'd4;
reg  [31:0] cin_n;
always @(*) begin
    cin_n = cin;
    cin_n[8 * cnum[1:0] +: 8] = r_byte;
end
wire  [2:0] cnum_n = cnum + 3'd1;

// the register page's reads
reg [7:0] reg_q;
always @(*) begin
    case (ridx)
        8'h00: reg_q = base0[7:0];    8'h01: reg_q = base0[15:8];
        8'h02: reg_q = base0[23:16];  8'h03: reg_q = base0[31:24];
        8'h04: reg_q = base1[7:0];    8'h05: reg_q = base1[15:8];
        8'h06: reg_q = base1[23:16];  8'h07: reg_q = base1[31:24];
        8'h08: reg_q = base2[7:0];    8'h09: reg_q = base2[15:8];
        8'h0A: reg_q = base2[23:16];  8'h0B: reg_q = base2[31:24];
        8'h13: reg_q = mctrl;
        8'h36: reg_q = status;
        8'h80: reg_q = i_pa[7:0];     8'h81: reg_q = i_pa[15:8];
        8'h82: reg_q = i_pa[23:16];   8'h83: reg_q = i_pa[31:24];
        8'h84: reg_q = i_sa[7:0];     8'h85: reg_q = i_sa[15:8];
        8'h86: reg_q = i_sa[23:16];   8'h87: reg_q = i_sa[31:24];
        8'h88: reg_q = i_po[7:0];     8'h89: reg_q = i_po[15:8];
        8'h8A: reg_q = i_so[7:0];     8'h8B: reg_q = i_so[15:8];
        8'h8C: reg_q = i_do[7:0];     8'h8D: reg_q = i_do[15:8];
        8'h8E: reg_q = {6'd0, i_vbus};
        8'h8F: reg_q = {6'd0, i_xy};
        8'h90: reg_q = i_pw;
        8'h92: reg_q = i_sw;
        8'h98: reg_q = i_cx[7:0];     8'h99: reg_q = i_cx[15:8];
        8'h9A: reg_q = i_cy[7:0];     8'h9B: reg_q = i_cy[15:8];
        8'h9C: reg_q = i_rt;
        8'h9D: reg_q = {6'd0, i_rl};
        8'h9E: reg_q = i_rbg;
        8'h9F: reg_q = i_rfg;
        8'hA0: reg_q = i_da[7:0];     8'hA1: reg_q = i_da[15:8];
        8'hA2: reg_q = i_da[23:16];   8'hA3: reg_q = i_da[31:24];
        default: reg_q = 8'hFF;
    endcase
end

always @(posedge clk) begin
    done      <= 1'b0;
    cmd_start <= 1'b0;
    cmd_run   <= 1'b0;
    cmd_dir   <= 1'b0;
    if (reset) begin
        pstate <= P_IDLE;
        base0 <= 32'd0; base1 <= 32'd0; base2 <= 32'd0;
        mctrl <= 8'd0;
        q_pa <= 32'd0; q_sa <= 32'd0; q_da <= 32'd0;
        q_po <= 16'd0; q_so <= 16'd0; q_do <= 16'd0; q_cx <= 16'd0; q_cy <= 16'd0;
        q_vbus <= 2'd0; q_xy <= 2'd0; q_rl <= 2'd0;
        q_pw <= 8'd0; q_sw <= 8'd0; q_rt <= 8'd0; q_rbg <= 8'd0; q_rfg <= 8'd0;
        cin  <= 32'd0;
        cnum <= 3'd0;
    end else begin
        case (pstate)
            P_IDLE:
                if (req) begin
                    r_addr <= req_addr[14:2];
                    r_be   <= req_be;
                    r_din  <= req_din;
                    r_we   <= req_we;
                    rdata  <= 32'hFFFF_FFFF;
                    pstate <= P_LANE;
                end
            P_LANE:
                if (r_be == 4'd0)
                    pstate <= P_DONE;
                else if (regp) begin
                    if (!r_we) begin
                        rdata[8 * lane +: 8] <= reg_q;
                        r_be[lane] <= 1'b0;
                    end else if (ridx != 8'hA3 || eng_ready) begin
                        r_be[lane] <= 1'b0;
                        case (ridx)
                            8'h00: base0[7:0]   <= wbyte;  8'h01: base0[15:8]  <= wbyte;
                            8'h02: base0[23:16] <= wbyte;  8'h03: base0[31:24] <= wbyte;
                            8'h04: base1[7:0]   <= wbyte;  8'h05: base1[15:8]  <= wbyte;
                            8'h06: base1[23:16] <= wbyte;  8'h07: base1[31:24] <= wbyte;
                            8'h08: base2[7:0]   <= wbyte;  8'h09: base2[15:8]  <= wbyte;
                            8'h0A: base2[23:16] <= wbyte;  8'h0B: base2[31:24] <= wbyte;
                            8'h13: mctrl <= wbyte;
                            8'h80: q_pa[7:0]   <= wbyte;   8'h81: q_pa[15:8]  <= wbyte;
                            8'h82: q_pa[23:16] <= wbyte;   8'h83: q_pa[31:24] <= wbyte;
                            8'h84: q_sa[7:0]   <= wbyte;   8'h85: q_sa[15:8]  <= wbyte;
                            8'h86: q_sa[23:16] <= wbyte;   8'h87: q_sa[31:24] <= wbyte;
                            8'h88: q_po[7:0]   <= wbyte;   8'h89: q_po[15:8]  <= wbyte;
                            8'h8A: q_so[7:0]   <= wbyte;   8'h8B: q_so[15:8]  <= wbyte;
                            8'h8C: q_do[7:0]   <= wbyte;   8'h8D: q_do[15:8]  <= wbyte;
                            8'h8E: q_vbus <= wbyte[1:0];
                            8'h8F: q_xy   <= wbyte[1:0];
                            8'h90: q_pw   <= wbyte & 8'h77;
                            8'h92: q_sw   <= wbyte & 8'h77;
                            8'h98: q_cx[7:0]  <= wbyte;    8'h99: q_cx[15:8] <= wbyte;
                            8'h9A: q_cy[7:0]  <= wbyte;    8'h9B: q_cy[15:8] <= wbyte;
                            8'h9C: q_rt  <= wbyte & 8'hB7;
                            8'h9D: q_rl  <= wbyte[1:0];
                            8'h9E: q_rbg <= wbyte;
                            8'h9F: q_rfg <= wbyte;
                            8'hA0: q_da[7:0]   <= wbyte;   8'hA1: q_da[15:8]  <= wbyte;
                            8'hA2: q_da[23:16] <= wbyte;
                            8'hA3: begin
                                q_da[31:24] <= wbyte;
                                r_impl <= 1'b0;
                                pstate <= P_START;
                            end
                            default: ;
                        endcase
                    end
                end else if (acl_ap) begin
                    if (!r_we) begin
                        rdata[8 * lane +: 8] <= 8'hFF;
                        r_be[lane] <= 1'b0;
                    end else if (eng_ready) begin
                        r_be[lane] <= 1'b0;
                        r_byte <= wbyte;
                        if (!xyst) begin
                            // a block starts at this byte (et4000w32p_accel_write_mmu)
                            q_da   <= va;
                            r_impl <= 1'b1;
                            pstate <= P_START;
                        end else
                            pstate <= P_FEED;
                    end
                end else if (va[31:21] != 11'd0) begin
                    // beyond the 2 MB: dropped, FFh
                    rdata[8 * lane +: 8] <= 8'hFF;
                    r_be[lane] <= 1'b0;
                end else if (eng_ready) begin
                    r_be[lane] <= 1'b0;
                    r_lane  <= lane;
                    cmd_dir <= 1'b1;
                    c_dwe   <= r_we;
                    c_da    <= va[20:0];
                    c_dval  <= wbyte;
                    pstate  <= P_DIRECT;
                end
            P_START: begin
                cmd_start <= 1'b1;
                cnum      <= 3'd0;
                pstate    <= P_STARTW;
            end
            P_STARTW:
                if (eng_ready) begin
                    if (!(|(q_rt & 8'h37))) begin
                        // routing 0: the whole block now
                        cmd_run <= 1'b1;
                        c_mode  <= RM_G;
                        c_kind  <= 2'd0;
                        c_inf   <= 1'b1;
                        c_cnt   <= 17'd0;
                        c_mix   <= 32'hFFFF_FFFF;
                    end
                    pstate <= r_impl ? P_FEED : P_LANE;
                end
            P_FEED:
                if (i_rt[2:0] == 3'd0)
                    pstate <= P_LANE;
                else if (eng_ready) begin
                    // the CPU's byte for the block (et4000w32p_accel_write_mmu)
                    cin <= cin_n;
                    if (cnum_n == vb_n) begin
                        cnum <= 3'd0;
                        if (i_rt[2:0] == 3'd2) begin            // mix data
                            cmd_run <= 1'b1;
                            c_mode  <= RM_G;
                            c_kind  <= 2'd2;
                            c_inf   <= 1'b0;
                            c_cnt   <= {11'd0, vb_n, 3'd0};
                            c_mix   <= cin_n;
                        end else if (i_rt[2:0] == 3'd1) begin   // source data
                            cmd_run <= 1'b1;
                            c_mode  <= RM_G;
                            c_kind  <= 2'd1;
                            c_inf   <= 1'b0;
                            c_cnt   <= {14'd0, vb_n};
                            c_src   <= cin_n;
                            c_mix   <= 32'hFFFF_FFFF;
                        end
                    end else
                        cnum <= cnum_n;
                    if (vb_n == 3'd1 && i_rt[2:0] == 3'd4) begin    // the X count
                        cmd_run <= 1'b1;
                        c_mode  <= RM_X;
                        c_kind  <= 2'd0;
                        c_inf   <= 1'b0;
                        c_cnt   <= {1'b0, ({8'd0, r_byte} + 16'd1) | {q_cx[15:8], 8'd0}};
                        c_mix   <= 32'hFFFF_FFFF;
                    end else if (vb_n == 3'd1 && i_rt[2:0] == 3'd5) begin   // the Y count
                        cmd_run <= 1'b1;
                        c_mode  <= RM_Y;
                        c_kind  <= 2'd0;
                        c_inf   <= 1'b0;
                        c_cnt   <= {1'b0, ({8'd0, r_byte} + 16'd1) | {q_cy[15:8], 8'd0}};
                        c_mix   <= 32'hFFFF_FFFF;
                    end
                    pstate <= P_LANE;
                end
            P_DIRECT:
                if (eng_ready) begin
                    if (!r_we) rdata[8 * r_lane +: 8] <= d_res;
                    pstate <= P_LANE;
                end
            P_DONE: begin
                done   <= 1'b1;
                dout   <= rdata;
                pstate <= P_IDLE;
            end
            default: pstate <= P_IDLE;
        endcase
    end
end

endmodule

// ---------------------------------------------------------------------------------------------
// a 32-byte line: eight byte lanes of 4 x 8 bits (distributed RAM), written a qword at a time
// (a fill beat) or a byte at a time, read a byte at a time (asynchronously)

module w32_line (
    input  wire        clk,
    input  wire        fill_we,
    input  wire  [1:0] fill_i,
    input  wire [63:0] fill_d,
    input  wire        byte_we,
    input  wire  [4:0] byte_a,
    input  wire  [7:0] byte_d,
    input  wire  [4:0] rd_a,
    output wire  [7:0] rd_q
);

wire [63:0] q;

genvar k;
generate
    for (k = 0; k < 8; k = k + 1) begin : lane
        reg  [7:0] mem [0:3];
        // (a ROP that does not use an operand still indexes with its byte: no X in simulation)
        initial begin mem[0] = 8'd0; mem[1] = 8'd0; mem[2] = 8'd0; mem[3] = 8'd0; end
        wire       we = fill_we || (byte_we && byte_a[2:0] == k);
        wire [1:0] wa = fill_we ? fill_i : byte_a[4:3];
        wire [7:0] wd = fill_we ? fill_d[8 * k +: 8] : byte_d;
        always @(posedge clk)
            if (we) mem[wa] <= wd;
        assign q[8 * k +: 8] = mem[rd_a[4:3]];
    end
endgenerate

assign rd_q = q[8 * rd_a[2:0] +: 8];

endmodule

`default_nettype wire

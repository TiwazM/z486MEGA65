----------------------------------------------------------------------------------------------------------
-- tb_pc_memwin: CORE/vhdl/pc_memwin.vhd (the PC memory window, the QNICE's side, with its two
-- cdc_stable crossings) against a model of pcmem_port.sv's rules on main_clk (66 MHz), with a
-- QNICE bus model (50 MHz: ce/we/address held while wait, the data taken when it drops).
--
-- Random accesses in both windows (reads and writes, words and bytes, some outside 64 MB, some
-- writes without the enable), main-side stalls before and after an access is on the port
-- (timeouts, cancels, late runs), main resets (the access under way dropped: "unknown") and
-- QNICE resets. Checks: no access waits longer than the timeout plus the crossing; each write
-- (its data is its number) runs at most once; done = ran once, with the right read data;
-- cancelled, refused, outside 64 MB, or ended at once while recovering = never ran; a timeout's
-- outcome (late / cancelled / unknown) matches what the model did.
-- Run: CORE/sim/run_pc_memwin.sh
----------------------------------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_pc_memwin is
   generic (G_SEED : positive := 1; G_ACCESSES : natural := 20000; G_TRACE_WORD : integer := -1);
end entity tb_pc_memwin;

architecture sim of tb_pc_memwin is

   constant C_QPER : time := 20 ns;
   constant C_MPER : time := 15.151 ns;
   constant C_WAIT_MAX : natural := 1023 + 40;   -- the timeout and the crossings, in QNICE clocks

   signal qclk, mclk   : std_logic := '0';
   signal qrst         : std_logic := '1';
   signal mrst         : std_logic := '0';
   signal sel_w, sel_b : std_logic := '0';
   signal addr         : std_logic_vector(27 downto 0) := (others => '0');
   signal wdata        : std_logic_vector(15 downto 0) := (others => '0');
   signal ce, we       : std_logic := '0';
   signal rdata        : std_logic_vector(15 downto 0);
   signal qwait        : std_logic;
   signal wr_en        : std_logic := '1';
   signal flags_clr    : std_logic := '0';
   signal flags        : std_logic_vector(4 downto 0);
   signal seq_o        : std_logic_vector(2 downto 0);
   signal recov        : std_logic;
   signal main_req     : std_logic_vector(47 downto 0);
   signal main_echo    : std_logic_vector(20 downto 0) := "000" & "10" & x"EEEE";

   -- the main side's model
   type t_mem is array (0 to 16383) of std_logic_vector(15 downto 0);   -- 32 KB, words
   signal mem          : t_mem := (others => x"0000");
   type t_cnt is array (0 to 65535) of natural;
   shared variable runs : t_cnt := (others => 0);    -- runs of the write with that data
   signal stall_before : boolean := false;           -- the model takes nothing to the port
   signal stall_after  : boolean := false;           -- the model holds an access on the port
   signal under_way    : std_logic := '0';
   signal port_at      : time := 0 ns;            -- when the model's last access went on the port

begin

   qclk <= not qclk after C_QPER / 2;
   mclk <= not mclk after C_MPER / 2;

   dut : entity work.pc_memwin
      port map (
         qnice_clk_i => qclk, qnice_rst_i => qrst, qnice_sel_w_i => sel_w, qnice_sel_b_i => sel_b,
         qnice_addr_i => addr, qnice_data_i => wdata, qnice_ce_i => ce, qnice_we_i => we,
         qnice_data_o => rdata, qnice_wait_o => qwait, qnice_wr_en_i => wr_en,
         qnice_flags_clr_i => flags_clr, qnice_flags_o => flags, qnice_seq_o => seq_o,
         qnice_recov_o => recov,
         main_clk_i => mclk, main_req_o => main_req, main_echo_i => main_echo
      );

   -- pcmem_port.sv's rules: every seq answered once; disarmed before it is on the port ->
   -- cancelled; out of reset: unknown if an access was on the port, else cancelled (unless the
   -- echo shows that seq). An access takes 3..12 clocks to get on the port and 2..6 on it.
   p_main : process (mclk)
      variable sync      : boolean := true;
      variable last_seq  : unsigned(2 downto 0) := "000";
      variable busy      : boolean := false;
      variable on_port   : boolean := false;
      variable cnt       : natural := 0;
      variable r         : std_logic_vector(47 downto 0);
      variable s1, s2    : positive := 7;
      variable x         : real;
      variable a         : natural;
      variable w         : std_logic_vector(15 downto 0);
      impure function rnd(n : natural) return natural is
      begin
         uniform(s1, s2, x);
         return natural(floor(x * real(n)));
      end function;
   begin
      if rising_edge(mclk) then
         if mrst = '1' then
            busy := false;
            on_port := false;
            sync := true;
         elsif sync then
            sync := false;
            last_seq := unsigned(main_req(47 downto 45));
            if under_way = '1' then
               main_echo <= main_req(47 downto 45) & "11" & x"EEEE";
            elsif main_echo(20 downto 18) /= main_req(47 downto 45) then
               main_echo <= main_req(47 downto 45) & "10" & x"EEEE";
            end if;
            under_way <= '0';
         elsif not busy then
            if unsigned(main_req(47 downto 45)) /= last_seq then
               last_seq := unsigned(main_req(47 downto 45));
               if main_req(44) = '1' then
                  r := main_req;
                  busy := true;
                  on_port := false;
                  cnt := 3 + rnd(10);
               else
                  main_echo <= main_req(47 downto 45) & "10" & x"EEEE";
               end if;
            end if;
         elsif not on_port then
            if main_req(44) = '0' and unsigned(main_req(47 downto 45)) = last_seq then
               main_echo <= std_logic_vector(last_seq) & "10" & x"EEEE";
               busy := false;
            elsif not stall_before then
               if cnt = 0 then
                  on_port := true;
                  port_at <= now;
                  under_way <= '1';
                  cnt := 2 + rnd(5);
               else
                  cnt := cnt - 1;
               end if;
            end if;
         elsif not stall_after then
            if cnt = 0 then
               a := to_integer(unsigned(r(30 downto 17)));   -- the word of the byte address
               if r(43) = '1' then
                  w := mem(a);
                  if r(42) = '1' then
                     if r(16) = '1' then w(15 downto 8) := r(15 downto 8); else w(7 downto 0) := r(7 downto 0); end if;
                  else
                     w := r(15 downto 0);
                  end if;
                  mem(a) <= w;
                  if G_TRACE_WORD = a then
                     report "model write word " & integer'image(a) & " <= " & to_hstring(w) &
                            " (data " & to_hstring(r(15 downto 0)) & ", byte " & std_logic'image(r(42)) & ")";
                  end if;
                  runs(to_integer(unsigned(r(15 downto 0)))) := runs(to_integer(unsigned(r(15 downto 0)))) + 1;
                  main_echo <= std_logic_vector(last_seq) & "01" & r(15 downto 0);
               else
                  main_echo <= std_logic_vector(last_seq) & "01" & mem(a);   -- the 16-bit half
               end if;
               under_way <= '0';
               busy := false;
            else
               cnt := cnt - 1;
            end if;
         end if;
      end if;
   end process p_main;

   -- main resets at random moments, also in the middle of an access (the access under way is
   -- dropped: "unknown"; a request not yet on the port: "cancelled")
   p_mreset : process
      variable s1, s2 : positive := G_SEED + 100;
      variable x      : real;
   begin
      wait for 5 us;
      loop
         uniform(s1, s2, x);
         wait for x * 400 us;
         wait until rising_edge(mclk);
         mrst <= '1';
         uniform(s1, s2, x);
         wait for (1.0 + x * 40.0) * C_MPER;
         wait until rising_edge(mclk);
         mrst <= '0';
      end loop;
   end process p_mreset;

   p_qnice : process
      variable s1, s2     : positive := G_SEED;
      variable x          : real;
      variable n_ok, n_to, n_rec, n_ref, n_out, n_late, n_canc, n_unk : natural := 0;
      variable n_rcanc, n_runk : natural := 0;   -- accesses a main reset cancelled / left unknown
      variable waited     : natural;
      variable is_b, is_w, oor : boolean;
      variable pa         : natural;     -- PC byte address
      variable d, got, expw : std_logic_vector(15 downto 0);
      variable id         : natural := 0;
      variable errors     : natural := 0;
      variable shadow     : t_mem := (others => x"0000");
      variable f          : std_logic_vector(4 downto 0);
      variable pending_id : integer := -1;   -- a timed-out write, its outcome still open
      variable pending_pa : natural;
      variable pending_b  : boolean;
      variable key        : natural;
      variable rst_mid    : boolean;
      variable to_at      : time;                -- a write's timeout

      impure function rnd(n : natural) return natural is
      begin
         uniform(s1, s2, x);
         return natural(floor(x * real(n)));
      end function;

      procedure err(msg : string) is
      begin
         errors := errors + 1;
         if errors <= 20 then
            report "FAIL: " & msg severity error;
         end if;
      end procedure;

      -- the write of data v at pa, as the model does it
      procedure shadow_write(pa : natural; b : boolean; v : std_logic_vector(15 downto 0)) is
         variable a : natural := (pa / 2) mod 16384;
      begin
         if b then
            if pa mod 2 = 1 then shadow(a)(15 downto 8) := v(7 downto 0);
            else shadow(a)(7 downto 0) := v(7 downto 0); end if;
         else
            shadow(a) := v;
         end if;
      end procedure;

      procedure access_one(win_b : boolean; window : natural; offs : natural; w : boolean;
                           v : std_logic_vector(15 downto 0); result : out std_logic_vector(15 downto 0);
                           cycles : out natural; rst_at : natural) is
         variable n : natural := 0;
      begin
         wait until rising_edge(qclk);
         sel_w <= '0'; sel_b <= '0';
         if win_b then sel_b <= '1'; else sel_w <= '1'; end if;
         addr  <= std_logic_vector(to_unsigned(window, 16)) & std_logic_vector(to_unsigned(offs, 12));
         wdata <= v;
         we    <= '1' when w else '0';
         ce    <= '1';
         loop
            wait until rising_edge(qclk);
            n := n + 1;
            if n = rst_at then                   -- the QNICE reset in the middle of it
               qrst <= '1';
               ce <= '0'; we <= '0';
               wait for 3 * C_QPER;
               qrst <= '0';
               exit;
            end if;
            exit when qwait = '0' or n > 3 * C_WAIT_MAX;
         end loop;
         result := rdata;
         cycles := n;
         ce <= '0'; we <= '0';
         wait until rising_edge(qclk);           -- an instruction fetch in between
      end procedure;

      procedure clear_flags is
      begin
         wait until falling_edge(qclk);
         flags_clr <= '1';
         wait until falling_edge(qclk);
         flags_clr <= '0';
      end procedure;

      -- the outcome of a timed-out write, once the recovery is over
      procedure settle is
         variable t : natural := 0;
         variable g : std_logic_vector(15 downto 0);
         variable c : natural;
         variable k2, o2 : natural;
         variable w2 : boolean;
      begin
         -- accesses while recovering end at once, do nothing (a write) and read EEEE
         for j in 1 to rnd(3) loop
            exit when recov = '0';
            k2 := 40000 + j;                         -- data no other write uses now
            runs(k2) := 0;
            o2 := rnd(4096);
            w2 := rnd(2) = 1;
            access_one(false, 0, o2, w2, std_logic_vector(to_unsigned(k2, 16)), g, c, 100000);
            if c <= 2 then
               n_rec := n_rec + 1;                   -- ended at once: nothing done
               if g /= x"EEEE" then err("a read while recovering not EEEE"); end if;
               if runs(k2) /= 0 then err("a write while recovering ran"); end if;
            elsif w2 and runs(k2) = 1 then
               shadow_write(2 * o2, false, std_logic_vector(to_unsigned(k2, 16)));  -- the recovery had ended
            end if;
         end loop;
         while recov = '1' and t < 20000 loop
            wait until rising_edge(qclk);
            t := t + 1;
         end loop;
         if recov = '1' then
            err("recovery never ends");
         end if;
         f := flags;
         if pending_id >= 0 then
            if f(1) = '1' then                          -- late: it ran
               n_late := n_late + 1;
               if runs(pending_id) /= 1 then err("late write ran " & integer'image(runs(pending_id)) & " times"); end if;
               -- it must have been on the port before the cancel could arrive (the crossing)
               if port_at > to_at + 300 ns then
                  err("a timed-out write went on the port " & time'image(port_at - to_at) & " after its timeout");
               end if;
               shadow_write(pending_pa, pending_b, std_logic_vector(to_unsigned(pending_id, 16)));
            elsif f(2) = '1' then
               n_canc := n_canc + 1;
               if runs(pending_id) /= 0 then err("cancelled write ran"); end if;
            elsif f(4) = '1' then
               n_unk := n_unk + 1;
               if runs(pending_id) > 1 then err("unknown write ran twice"); end if;
               if runs(pending_id) = 1 then
                  shadow_write(pending_pa, pending_b, std_logic_vector(to_unsigned(pending_id, 16)));
               end if;
            elsif f(0) = '1' and f(3 downto 1) = "000" and f(4) = '0' then
               null;   -- recovered silently (a QNICE reset came)
            end if;
         end if;
         pending_id := -1;
         clear_flags;
      end procedure;

   begin
      qrst <= '1';
      wait for 500 ns;
      qrst <= '0';
      wait for 2 us;
      settle;

      for k in 1 to G_ACCESSES loop
         -- episodes
         if rnd(400) = 0 then stall_before <= true; end if;
         if rnd(400) = 0 then stall_after <= true; end if;
         if (stall_before or stall_after) and rnd(6) = 0 then
            stall_before <= false; stall_after <= false;
         end if;

         is_b := rnd(2) = 1;
         oor  := rnd(50) = 0;
         is_w := rnd(2) = 1;
         pa   := rnd(32768);
         if not is_b then pa := pa - pa mod 2; end if;
         id   := (id + 1) mod 65536;
         d    := std_logic_vector(to_unsigned(id, 16));
         if is_b then d := d(7 downto 0) & d(7 downto 0); end if;
         wr_en <= '0' when rnd(30) = 0 else '1';
         key := to_integer(unsigned(d));
         runs(key) := 0;
         rst_mid := rnd(300) = 0;
         wait until rising_edge(qclk);
         if is_b then
            access_one(true, (pa / 4096) + (16384 * boolean'pos(oor)), pa mod 4096, is_w, d, got, waited,
                       1 + rnd(12) * boolean'pos(rst_mid) + 100000 * boolean'pos(not rst_mid));
         else
            access_one(false, (pa / 8192) + (8192 * boolean'pos(oor)), (pa mod 8192) / 2, is_w, d, got, waited,
                       1 + rnd(12) * boolean'pos(rst_mid) + 100000 * boolean'pos(not rst_mid));
         end if;
         if rst_mid then
            -- an access cut by the QNICE's reset: it ran at most once; then start over
            if is_w and runs(key) > 1 then err("write cut by a QNICE reset ran twice"); end if;
            settle;
            for i in 0 to 16383 loop shadow(i) := mem(i); end loop;
            next;
         end if;
         if waited > C_WAIT_MAX then
            err("an access waited " & integer'image(waited) & " QNICE clocks");
         end if;
         f := flags;
         if G_TRACE_WORD = (pa / 2) mod 16384 and not oor then
            report "access " & integer'image(k) & " pa " & integer'image(pa) & " write " & boolean'image(is_w) &
                   " byte " & boolean'image(is_b) & " data " & to_hstring(d) & " got " & to_hstring(got) &
                   " flags " & to_string(f) & " waited " & integer'image(waited) & " recov " & std_logic'image(recov) &
                   " cut " & boolean'image(rst_mid) & " wr_en " & std_logic'image(wr_en);
         end if;
         if oor then
            n_out := n_out + 1;
            if got /= x"EEEE" and not is_w then err("outside 64 MB read not EEEE"); end if;
            if is_w and runs(key) /= 0 then err("outside 64 MB write ran"); end if;
         elsif f(0) = '1' then                           -- timed out
            n_to := n_to + 1;
            if got /= x"EEEE" and not is_w then err("timed-out read not EEEE"); end if;
            if is_w then pending_id := key; pending_pa := pa; pending_b := is_b; to_at := now; end if;
            -- the stall lasts on: a request the timeout disarmed must not go on the port after it
            wait for 2 us;
            stall_before <= false; stall_after <= false;
            settle;
         elsif waited <= 2 and recov = '1' then
            n_rec := n_rec + 1;                          -- ended at once: recovering
            if is_w and runs(key) /= 0 then err("a write while recovering ran"); end if;
         elsif is_w and wr_en = '0' and f(3) = '0' and f(2) = '0' and f(4) = '0' then
            err("a write without the enable was not refused");
         elsif is_w and f(3) = '1' then
            n_ref := n_ref + 1;
            if wr_en = '1' then err("a write with the enable was refused"); end if;
            if runs(key) /= 0 then err("a refused write ran"); end if;
            clear_flags;
         elsif f(4) = '1' or f(2) = '1' then
            -- a main reset cancelled it, or it was on the port (unknown)
            if f(4) = '1' then n_runk := n_runk + 1; else n_rcanc := n_rcanc + 1; end if;
            if not is_w and got /= x"EEEE" then err("a reset access's read not EEEE"); end if;
            if is_w and runs(key) > 1 then err("write ran twice"); end if;
            if is_w and runs(key) = 1 then shadow_write(pa, is_b, d); end if;
            clear_flags;
         else
            n_ok := n_ok + 1;
            if is_w then
               if runs(key) /= 1 then err("done write ran " & integer'image(runs(key)) & " times"); end if;
               shadow_write(pa, is_b, d);
            else
               expw := shadow((pa / 2) mod 16384);
               if is_b then
                  if pa mod 2 = 1 then expw := x"00" & expw(15 downto 8); else expw := x"00" & expw(7 downto 0); end if;
               end if;
               if got /= expw then
                  err("read " & to_hstring(got) & " expected " & to_hstring(expw) & " at " &
                      integer'image(pa) & " byte " & boolean'image(is_b));
               end if;
            end if;
         end if;

         -- a QNICE reset between accesses
         if rnd(1500) = 0 then
            wait until rising_edge(qclk);
            qrst <= '1';
            wait for (1 + rnd(10)) * C_QPER;
            qrst <= '0';
            settle;
            for i in 0 to 16383 loop shadow(i) := mem(i); end loop;
         end if;
      end loop;

      report "accesses: " & integer'image(n_ok) & " done, " & integer'image(n_to) & " timed out (" &
             integer'image(n_late) & " late, " & integer'image(n_canc) & " cancelled, " &
             integer'image(n_unk) & " unknown), " & integer'image(n_rec) & " while recovering, " &
             integer'image(n_ref) & " refused, " & integer'image(n_out) & " outside 64 MB; main resets: " &
             integer'image(n_rcanc) & " cancelled, " & integer'image(n_runk) & " unknown";
      if errors = 0 and n_ok > G_ACCESSES / 2 and n_to > 0 then
         report "tb_pc_memwin PASS";
      else
         report "tb_pc_memwin FAIL (" & integer'image(errors) & " errors)" severity error;
      end if;
      std.env.finish;
   end process p_qnice;

end architecture sim;

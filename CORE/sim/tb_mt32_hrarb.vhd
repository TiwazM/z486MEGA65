-- Bench for CORE/vhdl/mt32_hrarb.vhd: a PC master (random read and write bursts, reads back to
-- back without waiting for their data), an MT-32 master (random single reads) and a HyperRAM
-- slave (random waits, reads answered in order after a random delay). Every word holds a
-- function of its address, so a word routed to the wrong master, lost or doubled fails; the
-- slave also fails a command that cuts into a write burst. Prints "PASS" or "FAIL ...".
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_mt32_hrarb is
   generic (G_OPS : integer := 4000; G_SEED : integer := 1);
end entity;

architecture sim of tb_mt32_hrarb is
   constant AW : integer := 20;
   constant DW : integer := 64;

   signal clk : std_logic := '0';
   signal rst : std_logic := '1';

   signal s_write, s_read, s_rdv, s_wait : std_logic := '0';
   signal s_addr  : std_logic_vector(AW - 1 downto 0) := (others => '0');
   signal s_wdata, s_rdata : std_logic_vector(DW - 1 downto 0) := (others => '0');
   signal s_burst : std_logic_vector(7 downto 0) := x"01";

   signal mt_req, mt_acc, mt_val : std_logic := '0';
   signal mt_addr : std_logic_vector(AW - 1 downto 0) := (others => '0');
   signal mt_data : std_logic_vector(DW - 1 downto 0);

   signal m_write, m_read, m_rdv, m_wait : std_logic := '0';
   signal m_addr  : std_logic_vector(AW - 1 downto 0);
   signal m_wdata, m_rdata : std_logic_vector(DW - 1 downto 0) := (others => '0');
   signal m_be    : std_logic_vector(DW / 8 - 1 downto 0);
   signal m_burst : std_logic_vector(7 downto 0);

   signal done_pc, done_mt : boolean := false;

   function f(a : unsigned) return std_logic_vector is
      variable x : unsigned(63 downto 0);
   begin
      x := resize(resize(a, 64) * unsigned'(x"9E3779B1"), 64) + unsigned'(x"0123456789ABCDEF");
      return std_logic_vector(x xor shift_left(resize(a, 64), 40));
   end function;

   -- a small LCG per process
   procedure rnd(variable s : inout unsigned(31 downto 0); variable r : out integer; n : integer) is
   begin
      s := resize(s * to_unsigned(1103515245, 32) + 12345, 32);
      r := to_integer(s(30 downto 16)) mod n;
   end procedure;

   -- the PC's expected read addresses, in order
   type aq_t is array (0 to 4095) of unsigned(AW - 1 downto 0);
   shared variable pc_exp : aq_t;
   shared variable pc_wp, pc_rp : integer := 0;
   shared variable nerr : integer := 0;
begin
   clk <= not clk after 5 ns when not (done_pc and done_mt) else '0';

   dut : entity work.mt32_hrarb
      port map (
         clk_i => clk, rst_i => rst,
         s_write_i => s_write, s_read_i => s_read, s_address_i => s_addr,
         s_writedata_i => s_wdata, s_byteenable_i => x"FF", s_burstcount_i => s_burst,
         s_readdata_o => s_rdata, s_readdatavalid_o => s_rdv, s_waitrequest_o => s_wait,
         mt_req_i => mt_req, mt_addr_i => mt_addr, mt_accept_o => mt_acc,
         mt_valid_o => mt_val, mt_data_o => mt_data,
         m_write_o => m_write, m_read_o => m_read, m_address_o => m_addr,
         m_writedata_o => m_wdata, m_byteenable_o => m_be, m_burstcount_o => m_burst,
         m_readdata_i => m_rdata, m_readdatavalid_i => m_rdv, m_waitrequest_i => m_wait);

   -- the PC: random bursts at word addresses 0..1023
   p_pc : process
      variable sd : unsigned(31 downto 0) := to_unsigned(7919 * G_SEED + 1, 32);
      variable r, op, b, a, gap : integer;
   begin
      wait until rst = '0';
      for i in 1 to G_OPS loop
         rnd(sd, r, 100); op := r;
         rnd(sd, r, 4);   b  := r + 1;
         rnd(sd, r, 1020); a := r;
         if op < 55 then                                   -- a read burst
            for k in 0 to b - 1 loop
               pc_exp(pc_wp mod 4096) := to_unsigned(a + k, AW); pc_wp := pc_wp + 1;
            end loop;
            s_read <= '1'; s_addr <= std_logic_vector(to_unsigned(a, AW));
            s_burst <= std_logic_vector(to_unsigned(b, 8));
            loop wait until rising_edge(clk); exit when s_wait = '0'; end loop;
            s_read <= '0';
         else                                              -- a write burst, word by word
            for k in 0 to b - 1 loop
               s_write <= '1'; s_addr <= std_logic_vector(to_unsigned(a, AW));
               s_burst <= std_logic_vector(to_unsigned(b, 8));
               s_wdata <= f(to_unsigned(a + k, AW));
               loop wait until rising_edge(clk); exit when s_wait = '0'; end loop;
               s_write <= '0';
               rnd(sd, r, 3);
               for g in 1 to r loop wait until rising_edge(clk); end loop;  -- gaps inside a burst
            end loop;
         end if;
         rnd(sd, r, 4); gap := r;
         for g in 1 to gap loop wait until rising_edge(clk); end loop;
      end loop;
      -- wait for the last data
      for g in 1 to 2000 loop
         wait until rising_edge(clk);
         exit when pc_rp = pc_wp;
      end loop;
      if pc_rp /= pc_wp then
         report "FAIL: the PC is missing " & integer'image(pc_wp - pc_rp) & " words" severity note;
         nerr := nerr + 1;
      end if;
      done_pc <= true;
      wait;
   end process;

   -- the PC's data: in order, each one its address's word
   p_pc_rx : process (clk)
   begin
      if rising_edge(clk) and s_rdv = '1' then
         if pc_rp >= pc_wp then
            report "FAIL: a word for the PC that it did not ask for" severity note;
            nerr := nerr + 1;
         elsif s_rdata /= f(pc_exp(pc_rp mod 4096)) then
            report "FAIL: the PC got a wrong word" severity note;
            nerr := nerr + 1;
            pc_rp := pc_rp + 1;
         else
            pc_rp := pc_rp + 1;
         end if;
      end if;
   end process;

   -- the MT-32: single reads at word addresses 4096..4351
   p_mt : process
      variable sd : unsigned(31 downto 0) := to_unsigned(104729 * G_SEED + 3, 32);
      variable r, a, n : integer := 0;
   begin
      wait until rst = '0';
      while not done_pc loop
         rnd(sd, r, 40);
         for g in 1 to r loop wait until rising_edge(clk); end loop;
         rnd(sd, r, 256); a := 4096 + r;
         mt_req <= '1'; mt_addr <= std_logic_vector(to_unsigned(a, AW));
         loop wait until rising_edge(clk); exit when mt_acc = '1'; end loop;
         mt_req <= '0';
         loop wait until rising_edge(clk); exit when mt_val = '1'; end loop;
         if mt_data /= f(to_unsigned(a, AW)) then
            report "FAIL: the MT-32 got a wrong word" severity note;
            nerr := nerr + 1;
         end if;
         n := n + 1;
      end loop;
      report "MT-32 reads: " & integer'image(n) severity note;
      done_mt <= true;
      wait;
   end process;

   -- HyperRAM: random waits, reads in order after a delay, words one at a time
   p_slave : process
      variable sd : unsigned(31 downto 0) := to_unsigned(15485863 * G_SEED + 5, 32);
      variable r : integer;
      type rq_t is array (0 to 4095) of unsigned(AW - 1 downto 0);
      variable rq : rq_t;
      variable rq_wp, rq_rp : integer := 0;
      variable w_left : integer := 0;
      variable w_base, w_k : integer := 0;
      variable delay : integer := 0;
   begin
      wait until rst = '0';
      while not (done_pc and done_mt) loop
         rnd(sd, r, 100);
         if r < 30 then m_wait <= '1'; else m_wait <= '0'; end if;
         -- a word back?
         m_rdv <= '0';
         if rq_rp < rq_wp then
            if delay > 0 then
               delay := delay - 1;
            else
               rnd(sd, r, 100);
               if r < 70 then
                  m_rdv <= '1'; m_rdata <= f(rq(rq_rp mod 4096)); rq_rp := rq_rp + 1;
                  rnd(sd, r, 3); delay := r;
               end if;
            end if;
         else
            rnd(sd, r, 12); delay := r;
         end if;
         wait until rising_edge(clk);
         if m_wait = '0' then
            if m_read = '1' then
               if w_left > 0 then
                  report "FAIL: a read inside a write burst" severity note;
                  nerr := nerr + 1;
               end if;
               for k in 0 to to_integer(unsigned(m_burst)) - 1 loop
                  rq(rq_wp mod 4096) := unsigned(m_addr) + k; rq_wp := rq_wp + 1;
               end loop;
            elsif m_write = '1' then
               if w_left = 0 then
                  w_left := to_integer(unsigned(m_burst)); w_base := to_integer(unsigned(m_addr));
                  w_k := 0;
               end if;
               if m_wdata /= f(to_unsigned(w_base + w_k, AW)) then
                  report "FAIL: a write word wrong or out of place" severity note;
                  nerr := nerr + 1;
               end if;
               w_k := w_k + 1; w_left := w_left - 1;
            end if;
         end if;
      end loop;
      wait;
   end process;

   p_main : process
   begin
      wait for 40 ns; rst <= '0';
      wait until done_pc and done_mt;
      wait for 100 ns;
      if nerr = 0 then report "PASS" severity note;
      else report "FAILED: " & integer'image(nerr) severity note; end if;
      std.env.finish;
   end process;
end architecture;

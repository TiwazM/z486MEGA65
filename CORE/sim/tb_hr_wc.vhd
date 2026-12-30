-- CORE/sim/tb_hr_wc.vhd: z486's framebuffer stores and reads through the real HyperRAM path, one
-- a transaction (as before) and in 4-word bursts (main_memory.sv's write combining and read
-- buffer, tools/z486_sources.py WC_PATCHES, RB_PATCHES), 2026-12-29.
--
-- The path as mega65.vhd and the framework build it: mt32_hrarb (the PC first), avm_fifo (the
-- clock crossing, 16 entries), avm_decrease (64 -> 16 bits), avm_arbit_general (the scaler
-- first: G_PRIORITY_HIGH), hyperram_errata, hyperram_config and hyperram_ctrl (M2M's HyperRAM
-- controller, latency 4, variable). Under the controller a model of the chip at its DDR
-- interface (hb_*): words written as the controller takes them, reads answered two clocks into
-- its read state, RWDS high (twice the latency, a refresh) in one of 8 transactions.
--
-- The PC side (64 MHz) copies 256 KB through the framebuffer the way main_memory.sv sends it:
-- G_MODE 0: one 64-bit word with 4 of its bytes per CPU store and an idle clock after each
-- (FB_WRITE, then IDLE), as before; G_MODE 1: 8 stores (G_STORE clocks each) into the buffer,
-- then a burst of 4 words with all 32 bytes; G_MODE 2: reads, a 64-bit word read for each CPU
-- dword (FB_READ), G_STORE clocks of the CPU's own between them; G_MODE 3: a burst of 4 words
-- for the first dword of 32 bytes, the other 7 from the read buffer (2 clocks each, plus
-- G_STORE). Reads are compared with the chip. The scaler reads a 64-word burst every G_SCALER
-- HyperRAM clocks (347: 640x480 in 16 bit at 60 Hz, ~37 MB/s; 0 = none). At the end every byte
-- written is compared with the chip model. Prints the PC's rate and the scaler's longest wait.
--
-- Run: CORE/sim/run_hr_wc.sh

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

entity tb_hr_wc is
   generic (
      G_MODE    : integer := 1;
      G_STORE   : integer := 2;      -- the PC's clocks per store into the buffer (G_MODE 1)
      G_SCALER  : integer := 347;
      G_KB      : integer := 256
   );
end entity tb_hr_wc;

architecture sim of tb_hr_wc is

   constant C_MAIN_PERIOD : time := 15.625 ns;    -- 64 MHz
   constant C_HR_PERIOD   : time := 10 ns;        -- 100 MHz

   signal main_clk : std_logic := '0';
   signal hr_clk   : std_logic := '0';
   signal main_rst : std_logic := '1';
   signal hr_rst   : std_logic := '1';
   signal done     : boolean := false;

   -- the PC's port (into mt32_hrarb)
   signal pc_write      : std_logic := '0';
   signal pc_read       : std_logic := '0';
   signal pc_address    : std_logic_vector(19 downto 0) := (others => '0');
   signal pc_writedata  : std_logic_vector(63 downto 0) := (others => '0');
   signal pc_byteenable : std_logic_vector(7 downto 0) := (others => '0');
   signal pc_burstcount : std_logic_vector(7 downto 0) := x"01";
   signal pc_readdata   : std_logic_vector(63 downto 0);
   signal pc_rdv        : std_logic;
   signal pc_wait       : std_logic;

   signal arb_write, arb_read, arb_wait, arb_rdv : std_logic;
   signal arb_addr  : std_logic_vector(19 downto 0);
   signal arb_wdata, arb_rdata : std_logic_vector(63 downto 0);
   signal arb_be    : std_logic_vector(7 downto 0);
   signal arb_burst : std_logic_vector(7 downto 0);

   signal w_write, w_read, w_wait, w_rdv : std_logic;
   signal w_addr  : std_logic_vector(19 downto 0);
   signal w_wdata, w_rdata : std_logic_vector(63 downto 0);
   signal w_be    : std_logic_vector(7 downto 0);
   signal w_burst : std_logic_vector(7 downto 0);

   signal c_write, c_read, c_wait, c_rdv : std_logic;     -- the core's 16-bit port
   signal c_addr  : std_logic_vector(21 downto 0);
   signal c_wdata, c_rdata : std_logic_vector(15 downto 0);
   signal c_be    : std_logic_vector(1 downto 0);
   signal c_burst : std_logic_vector(7 downto 0);

   signal d_write, d_wait, d_rdv : std_logic;              -- the scaler
   signal d_read  : std_logic := '0';
   signal d_addr  : std_logic_vector(31 downto 0) := (others => '0');
   signal d_rdata : std_logic_vector(15 downto 0);
   signal d_burst : std_logic_vector(7 downto 0) := x"40";

   signal h_write, h_read, h_wait, h_rdv : std_logic;     -- into the HyperRAM controller
   signal h_addr  : std_logic_vector(31 downto 0);
   signal h_wdata, h_rdata : std_logic_vector(15 downto 0);
   signal h_be    : std_logic_vector(1 downto 0);
   signal h_burst : std_logic_vector(7 downto 0);

   signal e_write, e_read, e_wait, e_rdv : std_logic;     -- after the errata
   signal e_addr  : std_logic_vector(31 downto 0);
   signal e_wdata, e_rdata : std_logic_vector(15 downto 0);
   signal e_be    : std_logic_vector(1 downto 0);
   signal e_burst : std_logic_vector(7 downto 0);

   signal k_write, k_read, k_wait, k_rdv : std_logic;     -- after the configurator
   signal k_addr  : std_logic_vector(31 downto 0);
   signal k_wdata, k_rdata : std_logic_vector(15 downto 0);
   signal k_be    : std_logic_vector(1 downto 0);
   signal k_burst : std_logic_vector(7 downto 0);

   signal hb_rstn, hb_csn, hb_dq_oe, hb_rwds_oe, hb_read : std_logic;
   signal hb_ck   : std_logic_vector(1 downto 0);
   signal hb_dq_out : std_logic_vector(15 downto 0);
   signal hb_rwds_out : std_logic_vector(1 downto 0);
   signal hb_dq_in : std_logic_vector(15 downto 0) := (others => '0');
   signal hb_dq_ie : std_logic := '0';
   signal hb_rwds_in : std_logic := '0';
   signal count_long, count_short : unsigned(31 downto 0);

   -- the chip's memory: 16-bit words of the PC's test area (word address bits 17..0)
   type t_mem is array (0 to 2**18 - 1) of std_logic_vector(15 downto 0);
   shared variable chip : t_mem := (others => (others => '0'));
   shared variable expect : t_mem := (others => (others => '0'));
   signal read_errors : integer := 0;
   signal rd_clocks   : integer := 0;     -- the PC's clocks from a read's request to its last word
   signal rd_n        : integer := 0;

   signal scaler_on : boolean := false;
   signal scaler_maxwait : integer := 0;
   signal pc_t0, pc_t1 : time := 0 ns;
   signal pc_done : boolean := false;

begin

   main_clk <= not main_clk after C_MAIN_PERIOD / 2 when not done;
   hr_clk   <= not hr_clk   after C_HR_PERIOD / 2 when not done;

   i_hrarb : entity work.mt32_hrarb
      port map (
         clk_i => main_clk, rst_i => main_rst,
         s_write_i => pc_write, s_read_i => pc_read, s_address_i => pc_address,
         s_writedata_i => pc_writedata, s_byteenable_i => pc_byteenable, s_burstcount_i => pc_burstcount,
         s_readdata_o => pc_readdata, s_readdatavalid_o => pc_rdv, s_waitrequest_o => pc_wait,
         mt_req_i => '0', mt_addr_i => (others => '0'), mt_accept_o => open, mt_valid_o => open,
         mt_data_o => open,
         m_write_o => arb_write, m_read_o => arb_read, m_address_o => arb_addr,
         m_writedata_o => arb_wdata, m_byteenable_o => arb_be, m_burstcount_o => arb_burst,
         m_readdata_i => arb_rdata, m_readdatavalid_i => arb_rdv, m_waitrequest_i => arb_wait);

   i_fifo : entity work.avm_fifo
      generic map (G_WR_DEPTH => 16, G_RD_DEPTH => 16, G_FILL_SIZE => 1, G_ADDRESS_SIZE => 20,
                   G_DATA_SIZE => 64)
      port map (
         s_clk_i => main_clk, s_rst_i => main_rst,
         s_avm_waitrequest_o => arb_wait, s_avm_write_i => arb_write, s_avm_read_i => arb_read,
         s_avm_address_i => arb_addr, s_avm_writedata_i => arb_wdata, s_avm_byteenable_i => arb_be,
         s_avm_burstcount_i => arb_burst, s_avm_readdata_o => arb_rdata, s_avm_readdatavalid_o => arb_rdv,
         m_clk_i => hr_clk, m_rst_i => hr_rst,
         m_avm_waitrequest_i => w_wait, m_avm_write_o => w_write, m_avm_read_o => w_read,
         m_avm_address_o => w_addr, m_avm_writedata_o => w_wdata, m_avm_byteenable_o => w_be,
         m_avm_burstcount_o => w_burst, m_avm_readdata_i => w_rdata, m_avm_readdatavalid_i => w_rdv);

   i_decrease : entity work.avm_decrease
      generic map (G_SLAVE_ADDRESS_SIZE => 20, G_SLAVE_DATA_SIZE => 64,
                   G_MASTER_ADDRESS_SIZE => 22, G_MASTER_DATA_SIZE => 16)
      port map (
         clk_i => hr_clk, rst_i => hr_rst,
         s_avm_write_i => w_write, s_avm_read_i => w_read, s_avm_address_i => w_addr,
         s_avm_writedata_i => w_wdata, s_avm_byteenable_i => w_be, s_avm_burstcount_i => w_burst,
         s_avm_readdata_o => w_rdata, s_avm_readdatavalid_o => w_rdv, s_avm_waitrequest_o => w_wait,
         m_avm_write_o => c_write, m_avm_read_o => c_read, m_avm_address_o => c_addr,
         m_avm_writedata_o => c_wdata, m_avm_byteenable_o => c_be, m_avm_burstcount_o => c_burst,
         m_avm_readdata_i => c_rdata, m_avm_readdatavalid_i => c_rdv, m_avm_waitrequest_i => c_wait);

   -- slave 2: the scaler (first), slave 1: the core, slave 0: QNICE (idle)
   i_arbit : entity work.avm_arbit_general
      generic map (G_NUM_SLAVES => 3, G_PRIORITY_HIGH => true, G_FREQ_HZ => 100_000_000,
                   G_ADDRESS_SIZE => 32, G_DATA_SIZE => 16)
      port map (
         clk_i => hr_clk, rst_i => hr_rst,
         s_avm_write_i      => '0' & c_write & '0',
         s_avm_read_i       => d_read & c_read & '0',
         s_avm_address_i    => d_addr & ("0000000000" & c_addr) & x"00000000",
         s_avm_writedata_i  => x"0000" & c_wdata & x"0000",
         s_avm_byteenable_i => "11" & c_be & "00",
         s_avm_burstcount_i => d_burst & c_burst & x"01",
         s_avm_readdata_o(3*16-1 downto 2*16) => d_rdata,
         s_avm_readdata_o(2*16-1 downto 1*16) => c_rdata,
         s_avm_readdata_o(1*16-1 downto 0*16) => open,
         s_avm_readdatavalid_o(2) => d_rdv,
         s_avm_readdatavalid_o(1) => c_rdv,
         s_avm_readdatavalid_o(0) => open,
         s_avm_waitrequest_o(2) => d_wait,
         s_avm_waitrequest_o(1) => c_wait,
         s_avm_waitrequest_o(0) => open,
         m_avm_write_o => h_write, m_avm_read_o => h_read, m_avm_address_o => h_addr,
         m_avm_writedata_o => h_wdata, m_avm_byteenable_o => h_be, m_avm_burstcount_o => h_burst,
         m_avm_readdata_i => h_rdata, m_avm_readdatavalid_i => h_rdv, m_avm_waitrequest_i => h_wait);

   i_errata : entity work.hyperram_errata
      port map (
         clk_i => hr_clk, rst_i => hr_rst,
         s_avm_waitrequest_o => h_wait, s_avm_write_i => h_write, s_avm_read_i => h_read,
         s_avm_address_i => h_addr, s_avm_writedata_i => h_wdata, s_avm_byteenable_i => h_be,
         s_avm_burstcount_i => h_burst, s_avm_readdata_o => h_rdata, s_avm_readdatavalid_o => h_rdv,
         m_avm_waitrequest_i => e_wait, m_avm_write_o => e_write, m_avm_read_o => e_read,
         m_avm_address_o => e_addr, m_avm_writedata_o => e_wdata, m_avm_byteenable_o => e_be,
         m_avm_burstcount_o => e_burst, m_avm_readdata_i => e_rdata, m_avm_readdatavalid_i => e_rdv);

   i_config : entity work.hyperram_config
      generic map (G_LATENCY => 4)
      port map (
         clk_i => hr_clk, rst_i => hr_rst,
         s_avm_write_i => e_write, s_avm_read_i => e_read, s_avm_address_i => e_addr,
         s_avm_writedata_i => e_wdata, s_avm_byteenable_i => e_be, s_avm_burstcount_i => e_burst,
         s_avm_readdata_o => e_rdata, s_avm_readdatavalid_o => e_rdv, s_avm_waitrequest_o => e_wait,
         m_avm_write_o => k_write, m_avm_read_o => k_read, m_avm_address_o => k_addr,
         m_avm_writedata_o => k_wdata, m_avm_byteenable_o => k_be, m_avm_burstcount_o => k_burst,
         m_avm_readdata_i => k_rdata, m_avm_readdatavalid_i => k_rdv, m_avm_waitrequest_i => k_wait);

   i_ctrl : entity work.hyperram_ctrl
      generic map (G_LATENCY => 4)
      port map (
         clk_i => hr_clk, rst_i => hr_rst,
         avm_write_i => k_write, avm_read_i => k_read, avm_address_i => k_addr,
         avm_writedata_i => k_wdata, avm_byteenable_i => k_be, avm_burstcount_i => k_burst,
         avm_readdata_o => k_rdata, avm_readdatavalid_o => k_rdv, avm_waitrequest_o => k_wait,
         count_long_o => count_long, count_short_o => count_short,
         hb_rstn_o => hb_rstn, hb_csn_o => hb_csn, hb_ck_ddr_o => hb_ck,
         hb_dq_ddr_in_i => hb_dq_in, hb_dq_ddr_out_o => hb_dq_out, hb_dq_oe_o => hb_dq_oe,
         hb_dq_ie_i => hb_dq_ie, hb_rwds_ddr_out_o => hb_rwds_out, hb_rwds_oe_o => hb_rwds_oe,
         hb_rwds_in_i => hb_rwds_in, hb_read_o => hb_read);

   -- the chip at the controller's Avalon port: a beat is taken when write/read and not
   -- waitrequest; a burst's first beat carries its address and length
   p_chip : process (hr_clk)
      variable wleft : integer := 0;
      variable waddr : integer;
      variable rleft : integer := 0;
      variable raddr : integer;
      variable rwait : integer := 0;
      variable seed  : integer := 12345;
      variable w     : std_logic_vector(15 downto 0);
   begin
      if rising_edge(hr_clk) then
         hb_dq_ie <= '0';
         -- RWDS high (a refresh: twice the latency) in one transaction of 8
         seed := (seed * 75 + 74) mod 65537;
         hb_rwds_in <= '1' when seed mod 8 = 0 else '0';
         if k_write = '1' and k_wait = '0' then
            if wleft = 0 then
               waddr := to_integer(unsigned(k_addr(17 downto 0)));
               wleft := to_integer(unsigned(k_burst));
            end if;
            if k_addr(31) = '0' then         -- not a configuration register write
               w := chip(waddr mod 2**18);
               if k_be(0) = '1' then w(7 downto 0)  := k_wdata(7 downto 0);  end if;
               if k_be(1) = '1' then w(15 downto 8) := k_wdata(15 downto 8); end if;
               chip(waddr mod 2**18) := w;
            end if;
            waddr := waddr + 1;
            wleft := wleft - 1;
         end if;
         if k_read = '1' and k_wait = '0' then
            raddr := to_integer(unsigned(k_addr(17 downto 0)));
            rleft := to_integer(unsigned(k_burst));
            rwait := -1;
         end if;
         if rleft > 0 then
            if hb_read = '1' and rwait < 0 then
               rwait := 2;
            elsif rwait > 0 then
               rwait := rwait - 1;
            elsif rwait = 0 then
               hb_dq_in <= chip(raddr mod 2**18);
               hb_dq_ie <= '1';
               raddr := raddr + 1;
               rleft := rleft - 1;
            end if;
         end if;
      end if;
   end process p_chip;

   -- the scaler: a 64-word burst read every G_SCALER clocks, held until taken
   p_scaler : process (hr_clk)
      variable t : integer := 0;
      variable waiting : integer := 0;
      variable beats : integer := 0;
   begin
      if rising_edge(hr_clk) then
         if d_read = '1' and d_wait = '0' then
            d_read <= '0';
            if waiting > scaler_maxwait then scaler_maxwait <= waiting; end if;
            waiting := 0;
         elsif d_read = '1' then
            waiting := waiting + 1;
         end if;
         if scaler_on and G_SCALER > 0 then
            t := t + 1;
            if t >= G_SCALER then
               t := 0;
               d_read <= '1';
               d_addr <= std_logic_vector(to_unsigned(16#100000# + (beats mod 4096) * 64, 32));
               beats := beats + 1;
            end if;
         end if;
      end if;
   end process p_scaler;
   d_write <= '0';

   -- the PC: G_KB KB of REP MOVSD into the framebuffer (HyperRAM qword "10" & offset)
   p_pc : process
      variable seed : integer := 777;
      variable qw   : integer;
      variable data : std_logic_vector(63 downto 0);
      variable be   : std_logic_vector(7 downto 0);
      variable got  : std_logic_vector(63 downto 0);
      variable rt0  : time;
      function rnd(s : integer) return integer is
      begin
         return (s * 75 + 74) mod 65537;
      end function;
      impure function word64 return std_logic_vector is
         variable r : std_logic_vector(63 downto 0);
      begin
         for i in 0 to 3 loop
            seed := rnd(seed);
            r(16*i + 15 downto 16*i) := std_logic_vector(to_unsigned(seed mod 65536, 16));
         end loop;
         return r;
      end function;
      procedure check_read(q : integer; d : std_logic_vector(63 downto 0)) is
      begin
         for i in 0 to 3 loop
            if d(16*i + 15 downto 16*i) /= chip((q * 4 + i) mod 2**18) then
               read_errors <= read_errors + 1;
            end if;
         end loop;
      end procedure;
      procedure put_expect(q : integer; d : std_logic_vector(63 downto 0); be : std_logic_vector(7 downto 0)) is
         variable w : std_logic_vector(15 downto 0);
      begin
         for i in 0 to 3 loop
            w := expect((q * 4 + i) mod 2**18);
            if be(2*i) = '1' then w(7 downto 0) := d(16*i + 7 downto 16*i); end if;
            if be(2*i+1) = '1' then w(15 downto 8) := d(16*i + 15 downto 16*i + 8); end if;
            expect((q * 4 + i) mod 2**18) := w;
         end loop;
      end procedure;
   begin
      wait until main_rst = '0';
      if G_MODE >= 2 then                    -- something to read
         for i in 0 to G_KB * 512 - 1 loop
            seed := rnd(seed);
            chip(i mod 2**18) := std_logic_vector(to_unsigned(seed mod 65536, 16));
            expect(i mod 2**18) := chip(i mod 2**18);
         end loop;
      end if;
      wait for 200 us;                       -- the configurator's 150 us
      wait until rising_edge(main_clk);
      scaler_on <= true;
      wait for 20 us;
      wait until rising_edge(main_clk);
      pc_t0 <= now;
      qw := 0;
      while qw < G_KB * 1024 / 8 loop
         if G_MODE = 2 then
            -- each CPU dword a read of its own: G_STORE clocks, FB_READ, FB_READ_WAIT
            for half in 0 to 1 loop
               for i in 1 to G_STORE loop
                  wait until rising_edge(main_clk);
               end loop;
               rt0 := now;
               pc_read <= '1';
               pc_address <= "10" & std_logic_vector(to_unsigned(qw, 18));
               pc_burstcount <= x"01";
               loop
                  wait until rising_edge(main_clk);
                  exit when pc_wait = '0';
               end loop;
               pc_read <= '0';
               wait until rising_edge(main_clk) and pc_rdv = '1';
               got := pc_readdata;
               check_read(qw, got);
               rd_clocks <= rd_clocks + (now - rt0) / C_MAIN_PERIOD;
               rd_n <= rd_n + 1;
               wait until rising_edge(main_clk);
            end loop;
            qw := qw + 1;
         elsif G_MODE = 3 then
            -- a burst of 4 words for the block's first dword, then 7 dwords from the buffer
            for i in 1 to G_STORE loop
               wait until rising_edge(main_clk);
            end loop;
            rt0 := now;
            pc_read <= '1';
            pc_address <= "10" & std_logic_vector(to_unsigned(qw, 18));
            pc_burstcount <= x"04";
            loop
               wait until rising_edge(main_clk);
               exit when pc_wait = '0';
            end loop;
            pc_read <= '0';
            for beat in 0 to 3 loop
               wait until rising_edge(main_clk) and pc_rdv = '1';
               got := pc_readdata;
               check_read(qw + beat, got);
            end loop;
            rd_clocks <= rd_clocks + (now - rt0) / C_MAIN_PERIOD;
            rd_n <= rd_n + 1;
            wait until rising_edge(main_clk);
            for i in 1 to 7 * (G_STORE + 2) loop
               wait until rising_edge(main_clk);
            end loop;
            qw := qw + 4;
         elsif G_MODE = 0 then
            -- two stores per 64-bit word, each a write of its own, an idle clock after it
            for half in 0 to 1 loop
               data := word64;
               be := x"0F" when half = 0 else x"F0";
               pc_write <= '1';
               pc_address <= "10" & std_logic_vector(to_unsigned(qw, 18));
               pc_writedata <= data;
               pc_byteenable <= be;
               pc_burstcount <= x"01";
               loop
                  wait until rising_edge(main_clk);
                  exit when pc_wait = '0';
               end loop;
               put_expect(qw, data, be);
               pc_write <= '0';
               wait until rising_edge(main_clk);
            end loop;
            qw := qw + 1;
         else
            -- 8 stores into the buffer, then the 4 words as one burst
            for i in 1 to 8 * G_STORE loop
               wait until rising_edge(main_clk);
            end loop;
            for beat in 0 to 3 loop
               data := word64;
               pc_write <= '1';
               pc_address <= "10" & std_logic_vector(to_unsigned(qw, 18));   -- the burst's start
               pc_writedata <= data;
               pc_byteenable <= x"FF";
               pc_burstcount <= x"04";
               loop
                  wait until rising_edge(main_clk);
                  exit when pc_wait = '0';
               end loop;
               put_expect(qw + beat, data, x"FF");
            end loop;
            pc_write <= '0';
            wait until rising_edge(main_clk);
            qw := qw + 4;
         end if;
      end loop;
      -- a read behind the stores: it comes back after all of them are written
      pc_read <= '1';
      pc_address <= "10" & std_logic_vector(to_unsigned(0, 18));
      pc_burstcount <= x"01";
      loop
         wait until rising_edge(main_clk);
         exit when pc_wait = '0';
      end loop;
      pc_read <= '0';
      wait until rising_edge(main_clk) and pc_rdv = '1';
      pc_t1 <= now;
      pc_done <= true;
      wait;
   end process p_pc;

   p_main : process
      variable errors : integer := 0;
      variable mbs : real;
   begin
      wait for 100 ns;
      hr_rst <= '0';
      wait until rising_edge(main_clk);
      main_rst <= '0';
      wait until pc_done;
      wait for 2 us;
      for i in 0 to G_KB * 1024 / 2 - 1 loop
         if chip(i mod 2**18) /= expect(i mod 2**18) then
            if errors < 10 then
               report "word " & integer'image(i) & ": " & to_hstring(chip(i mod 2**18)) &
                      ", expected " & to_hstring(expect(i mod 2**18)) severity error;
            end if;
            errors := errors + 1;
         end if;
      end loop;
      mbs := real(G_KB * 1024) / (real((pc_t1 - pc_t0) / 1 ns) * 1.0e-9) / 1.0e6;
      report "mode " & integer'image(G_MODE) & " store " & integer'image(G_STORE) &
             " scaler " & integer'image(G_SCALER) & ": " & integer'image(G_KB) & " KB in " &
             time'image(pc_t1 - pc_t0) & " = " & integer'image(integer(mbs * 10.0)) &
             "/10 MB/s; HyperRAM transactions with long latency " & integer'image(to_integer(count_long)) &
             ", short " & integer'image(to_integer(count_short)) &
             "; the scaler's longest wait " & integer'image(scaler_maxwait) & " clocks";
      if rd_n > 0 then
         report "reads: " & integer'image(rd_n) & " transactions, " &
                integer'image(rd_clocks / rd_n) & " PC clocks each from request to last word; " &
                integer'image(read_errors) & " read words wrong";
      end if;
      if errors = 0 and read_errors = 0 then
         report "PASS";
      else
         report "FAIL: " & integer'image(errors) & " words differ" severity error;
      end if;
      done <= true;
      wait;
   end process p_main;

end architecture sim;

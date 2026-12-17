----------------------------------------------------------------------------------
-- z486 for MEGA65: the MT-32's reads among z486's HyperRAM traffic (main clock)
--
-- z486's MiSTer DDR3 port (an Avalon master: bursts, reads in flight back to back, the
-- data in order) keeps its way into HyperRAM; the MT-32 (mt32_z486.sv: the CM-32L's sound
-- effects, the PCM ROM's second half, at HyperRAM 0x600000) slips single 64-bit reads in
-- between:
--
--   * a waiting MT-32 read holds back the PC's next command (never a write burst's later
--     beats: a burst once begun runs to its end), and goes out once none of the PC's read
--     data is outstanding;
--   * so the next word back is the MT-32's, and while it is outstanding the PC waits too:
--     the one word routed to the MT-32 is unambiguous, everything else is the PC's as
--     before.
--
-- The PC loses at most one HyperRAM read time (~0.3-1 us) a time, and only on a miss in
-- the MT-32's line cache (sound effects, rare). With mt_req_i at 0 the path is the PC's
-- unchanged: m_* = s_*, s_waitrequest_o = m_waitrequest_i.
--
-- Bench: CORE/sim/tb_mt32_hrarb.vhd (run_mt32_hrarb.sh, nvc).
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mt32_hrarb is
   generic (
      G_ADDRESS_SIZE : integer := 20;
      G_DATA_SIZE    : integer := 64
   );
   port (
      clk_i               : in  std_logic;
      rst_i               : in  std_logic;

      -- the PC (z486's DDR3 port, already mapped into HyperRAM)
      s_write_i           : in  std_logic;
      s_read_i            : in  std_logic;
      s_address_i         : in  std_logic_vector(G_ADDRESS_SIZE - 1 downto 0);
      s_writedata_i       : in  std_logic_vector(G_DATA_SIZE - 1 downto 0);
      s_byteenable_i      : in  std_logic_vector(G_DATA_SIZE / 8 - 1 downto 0);
      s_burstcount_i      : in  std_logic_vector(7 downto 0);
      s_readdata_o        : out std_logic_vector(G_DATA_SIZE - 1 downto 0);
      s_readdatavalid_o   : out std_logic;
      s_waitrequest_o     : out std_logic;

      -- the MT-32: one read of one word at a time; mt_req_i held until mt_accept_o
      mt_req_i            : in  std_logic;
      mt_addr_i           : in  std_logic_vector(G_ADDRESS_SIZE - 1 downto 0);
      mt_accept_o         : out std_logic;   -- the read went out (a pulse)
      mt_valid_o          : out std_logic;   -- its word is on mt_data_o (a pulse)
      mt_data_o           : out std_logic_vector(G_DATA_SIZE - 1 downto 0);

      -- HyperRAM's side (avm_fifo)
      m_write_o           : out std_logic;
      m_read_o            : out std_logic;
      m_address_o         : out std_logic_vector(G_ADDRESS_SIZE - 1 downto 0);
      m_writedata_o       : out std_logic_vector(G_DATA_SIZE - 1 downto 0);
      m_byteenable_o      : out std_logic_vector(G_DATA_SIZE / 8 - 1 downto 0);
      m_burstcount_o      : out std_logic_vector(7 downto 0);
      m_readdata_i        : in  std_logic_vector(G_DATA_SIZE - 1 downto 0);
      m_readdatavalid_i   : in  std_logic;
      m_waitrequest_i     : in  std_logic
   );
end entity mt32_hrarb;

architecture synthesis of mt32_hrarb is

   signal z_out    : unsigned(9 downto 0) := (others => '0');  -- the PC's read words outstanding
   signal w_left   : unsigned(7 downto 0) := (others => '0');  -- words left of its write burst
   signal mt_busy  : std_logic := '0';                         -- the MT-32's word not back yet

   signal block_s  : std_logic;
   signal mt_issue : std_logic;
   signal mt_word  : std_logic;
   signal s_rd_go  : std_logic;
   signal s_wr_go  : std_logic;
   signal s_wait   : std_logic;
   signal s_valid  : std_logic;

begin

   -- the PC waits while the MT-32's read waits (unless a write burst is under way) or is out
   block_s  <= mt_busy or (mt_req_i and (w_left ?= 0));
   mt_issue <= mt_req_i and not mt_busy and (z_out ?= 0) and (w_left ?= 0);

   m_read_o       <= mt_issue or (s_read_i and not block_s);
   m_write_o      <= s_write_i and not block_s;
   m_address_o    <= mt_addr_i when mt_issue = '1' else s_address_i;
   m_burstcount_o <= x"01"     when mt_issue = '1' else s_burstcount_i;
   m_writedata_o  <= s_writedata_i;
   m_byteenable_o <= s_byteenable_i;

   s_wait          <= m_waitrequest_i or block_s;
   s_waitrequest_o <= s_wait;
   s_rd_go         <= s_read_i  and not s_wait;
   s_wr_go         <= s_write_i and not s_wait;

   -- the MT-32's word: the first back after its read (the PC had none out and sent none since)
   mt_word           <= mt_busy and (z_out ?= 0) and m_readdatavalid_i;
   s_valid           <= m_readdatavalid_i and not mt_word;
   s_readdata_o      <= m_readdata_i;
   s_readdatavalid_o <= s_valid;
   mt_data_o         <= m_readdata_i;
   mt_valid_o        <= mt_word;
   mt_accept_o       <= mt_issue and not m_waitrequest_i;

   p_count : process (clk_i)
   begin
      if rising_edge(clk_i) then
         -- the PC's read words outstanding
         if s_rd_go = '1' and s_valid = '1' then
            z_out <= z_out + unsigned(s_burstcount_i) - 1;
         elsif s_rd_go = '1' then
            z_out <= z_out + unsigned(s_burstcount_i);
         elsif s_valid = '1' then
            z_out <= z_out - 1;
         end if;

         -- a write burst: its first word carries the count
         if s_wr_go = '1' then
            if w_left = 0 then
               w_left <= unsigned(s_burstcount_i) - 1;
            else
               w_left <= w_left - 1;
            end if;
         end if;

         if mt_issue = '1' and m_waitrequest_i = '0' then
            mt_busy <= '1';
         elsif mt_word = '1' then
            mt_busy <= '0';
         end if;

         if rst_i = '1' then
            z_out   <= (others => '0');
            w_left  <= (others => '0');
            mt_busy <= '0';
         end if;
      end if;
   end process p_count;

end architecture synthesis;

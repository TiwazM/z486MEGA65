-- CORE/sim/axi_fifo_sim.vhd: a simulation stand-in for M2M's axi_fifo (M2M/vhdl/memory/axi_fifo.vhd,
-- Xilinx's xpm_fifo_axis inside, which nvc does not have): the same ports, a first-word-fall-
-- through FIFO across two clocks, each side seeing the other's pointer through two flip-flops
-- (as xpm's CDC_SYNC_STAGES => 2). For CORE/sim/tb_hr_wc.vhd.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity axi_fifo is
   generic (
      G_DEPTH     : natural;
      G_FILL_SIZE : natural;
      G_DATA_SIZE : natural;
      G_USER_SIZE : natural
   );
   port (
      s_aclk_i        : in  std_logic;
      s_aresetn_i     : in  std_logic;
      s_axis_tready_o : out std_logic;
      s_axis_tvalid_i : in  std_logic;
      s_axis_tdata_i  : in  std_logic_vector(G_DATA_SIZE-1 downto 0);
      s_axis_tkeep_i  : in  std_logic_vector(G_DATA_SIZE/8-1 downto 0);
      s_axis_tlast_i  : in  std_logic;
      s_axis_tuser_i  : in  std_logic_vector(G_USER_SIZE-1 downto 0);
      s_fill_o        : out std_logic_vector(G_FILL_SIZE-1 downto 0);
      m_aclk_i        : in  std_logic;
      m_axis_tready_i : in  std_logic;
      m_axis_tvalid_o : out std_logic;
      m_axis_tdata_o  : out std_logic_vector(G_DATA_SIZE-1 downto 0);
      m_axis_tkeep_o  : out std_logic_vector(G_DATA_SIZE/8-1 downto 0);
      m_axis_tlast_o  : out std_logic;
      m_axis_tuser_o  : out std_logic_vector(G_USER_SIZE-1 downto 0);
      m_fill_o        : out std_logic_vector(G_FILL_SIZE-1 downto 0)
   );
end entity axi_fifo;

architecture sim of axi_fifo is
   type t_mem is array (0 to G_DEPTH-1) of std_logic_vector(G_DATA_SIZE+G_USER_SIZE-1 downto 0);
   signal mem    : t_mem;
   signal wptr   : natural range 0 to 2*G_DEPTH-1 := 0;
   signal rptr   : natural range 0 to 2*G_DEPTH-1 := 0;
   signal wptr_1, wptr_2 : natural range 0 to 2*G_DEPTH-1 := 0;   -- in m_aclk
   signal rptr_1, rptr_2 : natural range 0 to 2*G_DEPTH-1 := 0;   -- in s_aclk
   signal ready, valid : std_logic;
begin
   ready <= '1' when (wptr - rptr_2 + 2*G_DEPTH) mod (2*G_DEPTH) < G_DEPTH and s_aresetn_i = '1' else '0';
   valid <= '1' when rptr /= wptr_2 else '0';
   s_axis_tready_o <= ready;
   m_axis_tvalid_o <= valid;
   m_axis_tdata_o  <= mem(rptr mod G_DEPTH)(G_DATA_SIZE+G_USER_SIZE-1 downto G_USER_SIZE);
   m_axis_tuser_o  <= mem(rptr mod G_DEPTH)(G_USER_SIZE-1 downto 0);
   m_axis_tkeep_o  <= (others => '1');
   m_axis_tlast_o  <= '1';
   s_fill_o        <= (others => '0');
   m_fill_o        <= (others => '0');

   p_s : process (s_aclk_i)
   begin
      if rising_edge(s_aclk_i) then
         rptr_1 <= rptr;
         rptr_2 <= rptr_1;
         if s_aresetn_i = '0' then
            wptr <= 0;
         elsif s_axis_tvalid_i = '1' and ready = '1' then
            mem(wptr mod G_DEPTH) <= s_axis_tdata_i & s_axis_tuser_i;
            wptr <= (wptr + 1) mod (2*G_DEPTH);
         end if;
      end if;
   end process p_s;

   p_m : process (m_aclk_i)
   begin
      if rising_edge(m_aclk_i) then
         wptr_1 <= wptr;
         wptr_2 <= wptr_1;
         if s_aresetn_i = '0' then
            rptr <= 0;
            wptr_1 <= 0;
            wptr_2 <= 0;
         elsif valid = '1' and m_axis_tready_i = '1' then
            rptr <= (rptr + 1) mod (2*G_DEPTH);
         end if;
      end if;
   end process p_m;
end architecture sim;

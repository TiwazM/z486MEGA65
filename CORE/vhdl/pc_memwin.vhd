----------------------------------------------------------------------------------------------------------
-- z486MEGA65: the PC memory window, the QNICE's side (2027-01-02)
--
-- Two QNICE devices read and write the PC's memory (the SDRAM) while the PC runs, for qmon.py's
-- "mem" commands through the Shell's D and P serial commands (no firmware code of its own):
--   C_DEV_PC_MEM  (0x0107)  words: PC byte address = window x 8 KB + offset x 2 (a word's low
--                           byte is the lower address); windows 0x0000-0x1FFF (64 MB)
--   C_DEV_PC_MEMB (0x0108)  bytes: PC byte address = window x 4 KB + offset, the byte in bits
--                           7..0 (reads: 15..8 = 0); windows 0x0000-0x3FFF; writes only that byte
-- Outside 64 MB a read gives EEEE and a write does nothing, without a request. A write needs
-- wr_en_i (C_DEV_PC_CTL 0x005E bit 0); without it, it does nothing ("refused").
--
-- Each access holds the QNICE (wait_o) until the PC's side has done it (ce must drop between two
-- accesses, as between two instructions; the MT-32 ROM writes rely on it too): one request at a time,
-- sent to main_clk in one cdc_stable word {seq, armed, write, byte, address, data}, answered by
-- an echo {seq, status, data} (pcmem_port.sv, z486_mega65.sv: the SDRAM's port 1, after the ISA
-- DMA). The rules that keep a request from running twice or late:
--   * A request goes out only when the echo shows the current seq (the PC's side has answered
--     everything before it), with seq + 1: an echo can never already carry the new seq.
--   * The PC's side answers every seq it sees exactly once: armed -> do it, echo "done";
--     not armed -> echo "cancelled". Out of its reset it echoes "cancelled", or "unknown" if an
--     access was under way when the reset came (the SDRAM is reset with it: a write may or may
--     not have landed), unless the echo already shows that seq.
--   * No answer within C_TIMEOUT QNICE clocks (about 20 us; an access takes under 2 us): the
--     access ends with EEEE, the request is disarmed (same seq: a cancel), and until the echo
--     shows the seq every access ends at once with EEEE, without a request ("recovering"). The
--     echo then says what became of it: "done" = it ran after all (within the cancel's trip,
--     about 100 ns, flag "late"), "cancelled", or "unknown".
--   * The QNICE's reset: seq = the echo's seq + 2, disarmed, recovering silently: an access the
--     PC's side was doing keeps seq + 1 and finishes, and the new seq is then cancelled.
-- Sticky flags (C_DEV_PC_CTL 0x005E, cleared by writing it): timeout, late, cancelled,
-- refused, unknown.
----------------------------------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity pc_memwin is
   port (
      qnice_clk_i       : in  std_logic;
      qnice_rst_i       : in  std_logic;
      qnice_sel_w_i     : in  std_logic;                      -- C_DEV_PC_MEM is addressed
      qnice_sel_b_i     : in  std_logic;                      -- C_DEV_PC_MEMB is addressed
      qnice_addr_i      : in  std_logic_vector(27 downto 0);  -- window & offset
      qnice_data_i      : in  std_logic_vector(15 downto 0);
      qnice_ce_i        : in  std_logic;
      qnice_we_i        : in  std_logic;
      qnice_data_o      : out std_logic_vector(15 downto 0);
      qnice_wait_o      : out std_logic;
      qnice_wr_en_i     : in  std_logic;                      -- writes allowed
      qnice_flags_clr_i : in  std_logic;                      -- a clock: clear the flags
      qnice_flags_o     : out std_logic_vector(4 downto 0);   -- unknown, refused, cancelled, late, timeout
      qnice_seq_o       : out std_logic_vector(2 downto 0);
      qnice_recov_o     : out std_logic;                      -- recovering (accesses end at once)

      main_clk_i        : in  std_logic;
      -- {seq(2:0), armed, write, byte, address(25:0), data(15:0)} on main_clk (pcmem_port.sv)
      main_req_o        : out std_logic_vector(47 downto 0);
      -- {seq(2:0), status(1:0), data(15:0)} from pcmem_port.sv, a main_clk register
      main_echo_i       : in  std_logic_vector(20 downto 0)
   );
end entity pc_memwin;

architecture synthesis of pc_memwin is

   constant C_TIMEOUT    : natural := 1023;
   constant C_ST_DONE    : std_logic_vector(1 downto 0) := "01";
   constant C_ST_CANCEL  : std_logic_vector(1 downto 0) := "10";
   constant C_ST_UNKNOWN : std_logic_vector(1 downto 0) := "11";

   signal req          : std_logic_vector(47 downto 0) := (others => '0');
   signal echo         : std_logic_vector(20 downto 0);
   signal seq          : unsigned(2 downto 0) := "000";
   signal busy         : std_logic := '0';
   signal done         : std_logic := '0';
   signal recovering   : std_logic := '0';
   signal silent       : std_logic := '0';    -- recovering from the QNICE's reset: no flags
   signal timer        : natural range 0 to C_TIMEOUT := 0;
   signal rdata        : std_logic_vector(15 downto 0) := x"EEEE";
   signal byte_odd     : std_logic := '0';    -- a byte read at an odd address: the half's high byte
   signal byte_rd      : std_logic := '0';
   signal flags        : std_logic_vector(4 downto 0) := (others => '0');

   signal sel          : std_logic;
   signal in_range     : std_logic;
   signal pc_addr      : std_logic_vector(25 downto 0);
   signal echo_seq     : unsigned(2 downto 0);
   signal echo_st      : std_logic_vector(1 downto 0);
   signal caught_up    : std_logic;

begin

   sel      <= qnice_sel_w_i or qnice_sel_b_i;
   in_range <= '1' when (qnice_sel_w_i = '1' and qnice_addr_i(27 downto 25) = "000") or
                        (qnice_sel_b_i = '1' and qnice_addr_i(27 downto 26) = "00") else '0';
   pc_addr  <= qnice_addr_i(24 downto 0) & '0' when qnice_sel_w_i = '1' else
               qnice_addr_i(25 downto 0);

   -- to_01: cdc_stable's output registers start at 0 on the FPGA but 'U' in a simulation, where
   -- the reset's "echo + 2" and the PC side's echo would pass the 'U' back and forth for good
   echo_seq  <= to_01(unsigned(echo(20 downto 18)));
   echo_st   <= std_logic_vector(to_01(unsigned(echo(17 downto 16))));
   caught_up <= '1' when echo_seq = seq else '0';

   -- held until the access is done (the MT-32 ROM writes' pattern, mega65.vhd)
   qnice_wait_o  <= qnice_ce_i and sel and not done;
   qnice_data_o  <= rdata;
   qnice_flags_o <= flags;
   qnice_seq_o   <= std_logic_vector(seq);
   qnice_recov_o <= recovering;

   p_qnice : process (qnice_clk_i)
      variable v_data : std_logic_vector(15 downto 0);
   begin
      if falling_edge(qnice_clk_i) then
         if qnice_flags_clr_i = '1' then
            flags <= (others => '0');
         end if;

         -- the PC's side has answered the seq a timeout or the reset left behind
         if recovering = '1' and busy = '0' and caught_up = '1' then
            recovering <= '0';
            silent     <= '0';
            if silent = '0' then
               case echo_st is
                  when C_ST_DONE    => flags(1) <= '1';   -- late: it ran after all
                  when C_ST_CANCEL  => flags(2) <= '1';
                  when C_ST_UNKNOWN => flags(4) <= '1';
                  when others       => null;
               end case;
            end if;
         end if;

         if qnice_ce_i = '1' and sel = '1' then
            if done = '0' then
               if busy = '0' then
                  if in_range = '0' or recovering = '1' or caught_up = '0' then
                     rdata <= x"EEEE";
                     done  <= '1';
                     if caught_up = '0' and recovering = '0' then
                        recovering <= '1';               -- never: the rules keep them equal
                     end if;
                  elsif qnice_we_i = '1' and qnice_wr_en_i = '0' then
                     flags(3) <= '1';                    -- refused
                     done     <= '1';
                  else
                     -- a byte write carries the byte in both halves (pcmem_port.sv writes
                     -- din = the data twice, with one byte enable)
                     v_data := qnice_data_i;
                     if qnice_sel_b_i = '1' then
                        v_data := qnice_data_i(7 downto 0) & qnice_data_i(7 downto 0);
                     end if;
                     seq      <= seq + 1;
                     req      <= std_logic_vector(seq + 1) & '1' & qnice_we_i & qnice_sel_b_i &
                                 pc_addr & v_data;
                     byte_rd  <= qnice_sel_b_i;
                     byte_odd <= pc_addr(0);
                     busy    <= '1';
                     timer   <= 0;
                  end if;
               else
                  if caught_up = '1' then                -- answered (echo_seq = the new seq)
                     busy <= '0';
                     done <= '1';
                     if echo_st = C_ST_DONE then
                        if byte_rd = '1' and byte_odd = '1' then  -- the echo carries the half
                           rdata <= x"00" & echo(15 downto 8);
                        elsif byte_rd = '1' then
                           rdata <= x"00" & echo(7 downto 0);
                        else
                           rdata <= echo(15 downto 0);
                        end if;
                     else
                        rdata <= x"EEEE";
                        if echo_st = C_ST_UNKNOWN then
                           flags(4) <= '1';
                        else
                           flags(2) <= '1';
                        end if;
                     end if;
                  elsif timer = C_TIMEOUT then
                     busy        <= '0';
                     done        <= '1';
                     rdata       <= x"EEEE";
                     flags(0)    <= '1';                 -- timeout
                     req(44)     <= '0';                 -- disarmed: a cancel, same seq
                     recovering  <= '1';
                  else
                     timer <= timer + 1;
                  end if;
               end if;
            end if;
         else
            done <= '0';
         end if;

         if qnice_rst_i = '1' then
            seq        <= echo_seq + 2;
            req(47 downto 45) <= std_logic_vector(echo_seq + 2);
            req(44)    <= '0';
            busy       <= '0';
            done       <= '0';
            recovering <= '1';
            silent     <= '1';
            flags      <= (others => '0');
         end if;
      end if;
   end process p_qnice;

   i_cdc_req : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 48,
         G_REGISTER_SRC => false
      )
      port map (
         src_clk_i  => qnice_clk_i,
         src_data_i => req,
         dst_clk_i  => main_clk_i,
         dst_data_o => main_req_o
      ); -- i_cdc_req

   i_cdc_echo : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 21,
         G_REGISTER_SRC => false
      )
      port map (
         src_clk_i  => main_clk_i,
         src_data_i => main_echo_i,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => echo
      ); -- i_cdc_echo

end architecture synthesis;

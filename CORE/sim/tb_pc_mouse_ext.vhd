-- tb_pc_mouse_ext: pc_mouse.vhd's motion and buttons from outside (ext_stb_i, ext_dx_i,
-- ext_dy_i, ext_btn_i; mega65.vhd's C_DEV_PC_CTL 0x0051/0x0052). The PC enables the mouse (F4),
-- then dx +10, dy -5 come from outside: a packet 28 0A FB (bit 5 is dy's sign, bit 3 always
-- set); then the left button: 09 00 00.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_pc_mouse_ext is
end entity tb_pc_mouse_ext;

architecture sim of tb_pc_mouse_ext is
   constant C_HZ : natural := 1_000_000;
   signal clk      : std_logic := '0';
   signal rst      : std_logic := '1';
   signal stb      : std_logic := '0';
   signal dx, dy   : std_logic_vector(7 downto 0) := x"00";
   signal ebtn     : std_logic_vector(2 downto 0) := "000";
   signal tx_valid : std_logic;
   signal tx_data  : std_logic_vector(7 downto 0);
   signal tx_ready : std_logic := '0';
   signal rx_valid : std_logic := '0';
   signal rx_data  : std_logic_vector(7 downto 0) := x"00";
   signal done     : boolean := false;
begin
   clk <= not clk after 500 ns when not done;

   i_mouse : entity work.pc_mouse
      generic map (G_CLK_HZ => C_HZ, G_QUIET_MS => 2, G_DETECT_MS => 5)
      port map (
         clk_i => clk, rst_i => rst,
         up_n_i => '1', down_n_i => '1', left_n_i => '1', right_n_i => '1', fire_n_i => '1',
         key_num_i => 0, key_pressed_n_i => '1',
         ext_stb_i => stb, ext_dx_i => dx, ext_dy_i => dy, ext_btn_i => ebtn,
         tx_valid_o => tx_valid, tx_data_o => tx_data, tx_ready_i => tx_ready,
         rx_valid_i => rx_valid, rx_data_i => rx_data);

   p_test : process
      procedure byte_out(exp : std_logic_vector(7 downto 0); what : string) is
         variable n : natural := 0;
      begin
         while tx_valid /= '1' loop
            wait until rising_edge(clk);
            n := n + 1;
            assert n < 200_000 report "FAIL: no byte for " & what severity failure;
         end loop;
         assert tx_data = exp report "FAIL: " & what & " = " & to_hstring(tx_data) &
            ", want " & to_hstring(exp) severity failure;
         report "ok " & what & " = " & to_hstring(tx_data);
         tx_ready <= '1';
         wait until rising_edge(clk);
         tx_ready <= '0';
         wait until rising_edge(clk);
      end procedure byte_out;
   begin
      wait for 5 us;
      wait until rising_edge(clk);
      rst <= '0';
      wait for 20 ms;                               -- past G_DETECT_MS: no 1351
      wait until rising_edge(clk);
      rx_data <= x"F4"; rx_valid <= '1';            -- the PC enables reporting
      wait until rising_edge(clk);
      rx_valid <= '0';
      byte_out(x"FA", "ack of F4");
      wait for 5 ms;                                -- past G_QUIET_MS
      wait until rising_edge(clk);
      dx <= x"0A"; dy <= x"FB"; stb <= '1';         -- +10 right, -5 (down)
      wait until rising_edge(clk);
      stb <= '0';
      byte_out(x"28", "packet 0 (y sign, bit 3)");
      byte_out(x"0A", "dx");
      byte_out(x"FB", "dy");
      wait for 20 ms;
      ebtn <= "001";                                -- the left button from outside
      byte_out(x"09", "packet 0 with the left button");
      byte_out(x"00", "dx 0");
      byte_out(x"00", "dy 0");
      report "PASS: all checks";
      done <= true;
      wait;
   end process p_test;
end architecture sim;

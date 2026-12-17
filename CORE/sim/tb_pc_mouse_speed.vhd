-- CORE/vhdl/pc_mouse.vhd: the menu's "Mouse speed" (speed_i). An Amiga mouse's quadrature
-- steps on H/HQ at each speed: the packets' x motion adds up to 1, 1.5, 2 and 3 times the
-- steps, in both directions; motion from outside (ext_*) stays count for count.
-- Run: ghdl -a --std=08 pc_mouse.vhd tb_pc_mouse_speed.vhd && ghdl -r --std=08 tb_pc_mouse_speed
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_pc_mouse_speed is
end entity tb_pc_mouse_speed;

architecture sim of tb_pc_mouse_speed is
   signal clk      : std_logic := '0';
   signal rst      : std_logic := '1';
   signal h, hq    : std_logic := '1';
   signal speed    : std_logic_vector(1 downto 0) := "00";
   signal ext_stb  : std_logic := '0';
   signal ext_dx   : std_logic_vector(7 downto 0) := x"00";
   signal tx_valid : std_logic;
   signal tx_data  : std_logic_vector(7 downto 0);
   signal rx_valid : std_logic := '0';
   signal rx_data  : std_logic_vector(7 downto 0) := x"00";
   signal sum      : integer := 0;
   signal idx      : natural range 0 to 2 := 0;
   signal b0       : std_logic_vector(7 downto 0) := x"00";
   signal done     : boolean := false;
   constant C_MS   : time := 64 * 20 ns;
begin
   clk <= not clk after 10 ns when not done;

   i_dut : entity work.pc_mouse
      generic map (G_CLK_HZ => 64_000, G_QUIET_MS => 5, G_DETECT_MS => 100)
      port map (
         clk_i => clk, rst_i => rst,
         up_n_i => '1', down_n_i => h, left_n_i => '1', right_n_i => hq, fire_n_i => '1',
         speed_i => speed,
         key_num_i => 0, key_pressed_n_i => '1',
         ext_stb_i => ext_stb, ext_dx_i => ext_dx,
         tx_valid_o => tx_valid, tx_data_o => tx_data, tx_ready_i => '1',
         rx_valid_i => rx_valid, rx_data_i => rx_data
      );

   p_rx : process (clk)
   begin
      if rising_edge(clk) then
         if tx_valid = '1' then
            if idx = 0 then
               if tx_data(3) = '1' and tx_data /= x"FA" then b0 <= tx_data; idx <= 1; end if;
            elsif idx = 1 then
               sum <= sum + to_integer(signed(b0(4) & tx_data));
               idx <= 2;
            else
               idx <= 0;
            end if;
         end if;
      end if;
   end process p_rx;

   p_main : process
      variable v_bad  : natural := 0;
      variable v_from : integer;
      procedure check (ok : boolean; what : string) is
      begin
         if ok then report "ok    " & what;
         else report "FAIL  " & what severity error; v_bad := v_bad + 1; end if;
      end procedure check;
      -- n quadrature steps, forwards (H leads) or backwards
      procedure steps (n : natural; fwd : boolean) is
      begin
         for i in 1 to n loop
            if fwd then
               if h = hq then h <= not h; else hq <= not hq; end if;
            else
               if h = hq then hq <= not hq; else h <= not h; end if;
            end if;
            wait for C_MS;
         end loop;
         wait for 60 * C_MS;
      end procedure steps;
   begin
      wait for 200 ns;
      rst <= '0';
      wait for 2 * C_MS;
      wait until rising_edge(clk);
      rx_data <= x"F4"; rx_valid <= '1';
      wait until rising_edge(clk);
      rx_valid <= '0';
      wait for 20 * C_MS;

      speed <= "00"; v_from := sum; steps(40, true);
      check(abs(sum - v_from) = 40, "1. speed 1: 40 steps, 40 counts (" & integer'image(sum - v_from) & ")");
      v_from := sum; steps(40, false);
      check(abs(sum - v_from) = 40, "2. speed 1, back: 40 counts (" & integer'image(sum - v_from) & ")");
      check(sum = 0, "3. there and back: at the start again");
      speed <= "01"; v_from := sum; steps(40, true);
      check(abs(sum - v_from) = 60, "4. speed 1.5: 40 steps, 60 counts (" & integer'image(sum - v_from) & ")");
      v_from := sum; steps(40, false);
      check(abs(sum - v_from) = 60, "5. speed 1.5, back: 60 counts (" & integer'image(sum - v_from) & ")");
      speed <= "10"; v_from := sum; steps(40, true);
      check(abs(sum - v_from) = 80, "6. speed 2: 80 counts (" & integer'image(sum - v_from) & ")");
      v_from := sum; steps(40, false);
      check(abs(sum - v_from) = 80, "7. speed 2, back: 80 counts (" & integer'image(sum - v_from) & ")");
      speed <= "11"; v_from := sum; steps(40, true);
      check(abs(sum - v_from) = 120, "8. speed 3: 120 counts (" & integer'image(sum - v_from) & ")");
      v_from := sum; steps(40, false);
      check(abs(sum - v_from) = 120, "9. speed 3, back: 120 counts (" & integer'image(sum - v_from) & ")");
      check(sum = 0, "10. all there and back: at the start again");
      -- motion from outside: count for count at any speed
      v_from := sum;
      wait until rising_edge(clk);
      ext_dx <= x"19"; ext_stb <= '1';
      wait until rising_edge(clk);
      ext_stb <= '0';
      wait for 60 * C_MS;
      check(sum - v_from = 25, "11. speed 3, 25 counts from outside: 25 (" & integer'image(sum - v_from) & ")");

      if v_bad = 0 then report "PASS"; else report "FAILED: " & integer'image(v_bad) severity error; end if;
      done <= true;
      wait;
   end process p_main;
end architecture sim;

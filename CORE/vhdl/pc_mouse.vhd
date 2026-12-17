----------------------------------------------------------------------------------
-- z486 for MEGA65
--
-- A mouse on the MEGA65's joystick port 1 as the PC's PS/2 mouse: a standard two-button PS/2
-- mouse (ID 00) to ps2_device.vhd and the PC's keyboard controller (ps2.v, an 8042). On MiSTer
-- the HPS plays the mouse; without one the BIOS's mouse functions (INT 15h C2xx, which
-- CuteMouse calls) wait for answers for good. So the mouse is always there, still when nothing
-- is plugged in.
--
-- The port: an Amiga mouse, or a USB mouse behind a mouSTer in Amiga mode, puts quadrature
-- pulses on the joystick lines: pin 1 (up) and pin 3 (left) are the vertical pair, pin 2
-- (down) and pin 4 (right) the horizontal one, pin 6 (fire) is the left button (MegaMac's
-- mac_mouse.vhd, with its directions, which were measured on the board). The framework hands
-- the lines over raw (M2M-UPSTREAM raw-joyports). The right button shorts pin 9 to ground,
-- which the MEGA65's paddle circuit cannot see (Megamiga, on an R3), so a held key stands in
-- for it: F13 (G_RMB_KEY), which the PC's keyboard does not use (on the R6 too: the right
-- button reads as an open line on a game port's pin 9, qmon.py joy, 2026-11-02). A mouSTer
-- (firmware 3.23.5313 on) with activepotlines=true drives pin 9 (right) and pin 5 (middle)
-- high while its buttons are up: a SID value of 0, open (255) while one is held (measured
-- 2026-11-07, clean 0 or 255). So a line that has read driven is a button from then on: open
-- = held (pin9_i, pin5_i); a plain Amiga mouse never drives them and has F13 only. Both lines
-- open for 2 s (the mouse unplugged, or a passive one plugged in) drop that until they read
-- driven again.
--
-- Or a Commodore 1351, or a mouSTer in its C64 mode (c1351): its position on the paddle lines
-- (POT X, POT Y; bits 6..1 of the SID's value, its x and y mod 64), the left button on pin 6,
-- the right one on pin 1 (up). The framework samples the paddles as a SID does (mouse_input.vhd)
-- and hands them over inverted, an open line 0. Lines that read mid-range (a SID value of
-- 4..251, as the MEGA65's mouse_input.vhdl takes a 1351's; a mouSTer's active button lines
-- read 0 or 255) for G_DETECT_MS make it a 1351, open for five times as long, or a step on
-- pins 2..4 (which a 1351 never moves), an Amiga mouse again; each new
-- reading (settled after the framework's per-bit crossing) moves it by the difference to the
-- last one, -32..31 an axis. flip_i reverses an axis (qmon.py c1351), should one run backwards.
-- A reading's counts go out one at a time, evenly over the time the reading before took to
-- come (p_smooth; at most ~16 ms, a reading every ~10 ms): at 40 packets a second (Windows)
-- a packet took two or three readings at once, 12 or 18 counts at a steady 6 a reading, and
-- the pointer juddered.
--
-- The controller's commands: FF reset (FA AA 00), FE resend, F6 defaults, F5 disable, F4
-- enable, F3 sample rate and E8 resolution (a byte follows), F2 identify (FA 00), F0 remote
-- mode, EA stream mode, EB read data (FA and a packet), E9 status (FA and three bytes), E6/E7
-- scaling, EE wrap mode (echoes until EC or FF), EC; anything else asks to resend (FE). A
-- command drops the queued bytes. Enabled in stream mode, the mouse sends a packet at the
-- sample rate (default 100 per second) whenever it moved or a button changed: buttons and
-- signs, then x and y (y counts upwards), at most +/-255 per packet.
--
-- After any byte from the PC the mouse sends no packets for G_QUIET_MS (the motion adds up
-- and goes out after). The Bochs BIOS's mouse functions (INT 15h C2xx) turn the mouse port
-- off, send a command and take the next byte as its answer, and turn the port back on only
-- when that was FA. A packet in between (CuteMouse sends F4, then F3 and its byte, each
-- in its own call, tens of ms apart) made them give up with the port off: the mouse stayed
-- dead (The 7th Guest at its start, seen in the debug log), or a packet was cut short and
-- the rest read one byte off (the pointer jumping from edge to edge).
--
-- Licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity pc_mouse is
   generic (
      G_CLK_HZ        : natural := 64_000_000;
      G_QUIET_MS      : natural := 300;            -- no packets this long after a PC byte
      G_RMB_KEY       : natural := 70;             -- F13 in M2M's key numbering
      G_DETECT_MS     : natural := 100             -- driven paddle lines this long: a 1351
   );
   port (
      clk_i           : in  std_logic;
      rst_i           : in  std_logic;

      -- joystick port 1, raw
      up_n_i          : in  std_logic;              -- pin 1: V
      down_n_i        : in  std_logic;              -- pin 2: H
      left_n_i        : in  std_logic;              -- pin 3: VQ
      right_n_i       : in  std_logic;              -- pin 4: HQ
      fire_n_i        : in  std_logic;              -- pin 6: the left button

      -- the port's paddle lines as the framework gives them (inverted), a 1351's x and y:
      -- POT X on pin 9, POT Y on pin 5 (mega65.vhd's main_m1351_x, _y)
      pot_x_i         : in  std_logic_vector(7 downto 0) := x"00";
      pot_y_i         : in  std_logic_vector(7 downto 0) := x"00";
      flip_i          : in  std_logic_vector(1 downto 0) := "00";  -- a 1351's y, x reversed
      -- the port's motion times 1 ("00"), 1.5, 2 or 3 ("11"): the menu's "Mouse speed". Not
      -- the motion from outside (ext_*), which stays count for count
      speed_i         : in  std_logic_vector(1 downto 0) := "00";
      c1351_o         : out std_logic;              -- a 1351 on the port
      -- pin 9 and pin 5 as the framework gives them (inverted), never swapped: an Amiga mouse's
      -- right and middle buttons where it drives the lines (a mouSTer's activepotlines)
      pin9_i          : in  std_logic_vector(7 downto 0) := x"00";
      pin5_i          : in  std_logic_vector(7 downto 0) := x"00";

      -- the MEGA65 keyboard scan, for the right button's key
      key_num_i       : in  integer range 0 to 79;
      key_pressed_n_i : in  std_logic;

      -- motion and buttons from outside (mega65.vhd, C_DEV_PC_CTL 0x0051/0x0052): a strobe
      -- adds dx and dy (counts, right and up +) to the motion, the buttons add to the port's
      ext_stb_i       : in  std_logic := '0';
      ext_dx_i        : in  std_logic_vector(7 downto 0) := x"00";
      ext_dy_i        : in  std_logic_vector(7 downto 0) := x"00";
      ext_btn_i       : in  std_logic_vector(2 downto 0) := "000";   -- middle, right, left
      tx_valid_o      : out std_logic;              -- to ps2_device
      tx_data_o       : out std_logic_vector(7 downto 0);
      tx_ready_i      : in  std_logic;
      rx_valid_i      : in  std_logic;              -- from ps2_device
      rx_data_i       : in  std_logic_vector(7 downto 0)
   );
end entity pc_mouse;

architecture synthesis of pc_mouse is

   -- the port: synchronisers, the last quadrature states, the motion not sent yet
   signal s1, s2     : std_logic_vector(4 downto 0) := (others => '1');
   signal hq, vq     : std_logic_vector(1 downto 0) := "11";
   signal acc_x      : signed(9 downto 0) := (others => '0');      -- right: +
   signal acc_y      : signed(9 downto 0) := (others => '0');      -- up: +
   signal half_x     : std_logic := '0';                           -- speed 1.5: every other
   signal half_y     : std_logic := '0';                           -- count is doubled
   signal rmb        : std_logic := '0';
   signal btn        : std_logic_vector(2 downto 0);                -- PS/2 order: middle, right, left
   signal btn_sent   : std_logic_vector(2 downto 0) := (others => '0');

   -- the bytes to ps2_device: one answer or packet at a time (a command drops what is left of
   -- the one before, a packet waits until nothing is left), at most 4 bytes, sent in order
   type t_bytes is array (0 to 3) of std_logic_vector(7 downto 0);
   signal ev         : t_bytes := (others => (others => '0'));
   signal ev_n       : unsigned(2 downto 0) := (others => '0');     -- its bytes
   signal ev_i       : unsigned(2 downto 0) := (others => '0');     -- the next one to go
   signal last_tx    : std_logic_vector(7 downto 0) := x"00";

   -- the mouse as the PC set it up
   signal enabled    : std_logic := '0';
   signal remote     : std_logic := '0';
   signal wrap       : std_logic := '0';
   signal scale2     : std_logic := '0';
   signal rate       : std_logic_vector(7 downto 0) := x"64";      -- samples per second
   signal res        : std_logic_vector(1 downto 0) := "10";       -- 4 counts per mm
   signal arg_cmd    : std_logic_vector(7 downto 0) := x"00";      -- F3, E8: waits for its byte

   -- the sample period in ms (1000 / rate), counted in 1 ms ticks
   constant C_MS     : natural := G_CLK_HZ / 1000;
   signal ms_cnt     : natural range 0 to C_MS - 1 := 0;
   signal period     : unsigned(6 downto 0) := to_unsigned(10, 7);
   signal since      : unsigned(6 downto 0) := (others => '0');
   signal quiet      : natural range 0 to G_QUIET_MS := 0;           -- ms left without packets

   -- a 1351 (p_1351): the paddle values, synchronised, settled, the last one taken; whether the
   -- lines read driven and for how long; the motion of each new reading
   signal px1, px2   : std_logic_vector(7 downto 0) := x"00";
   signal py1, py2   : std_logic_vector(7 downto 0) := x"00";
   signal pv_x, pv_y : std_logic_vector(7 downto 0) := x"00";
   signal settle     : natural range 0 to 15 := 0;
   signal driven     : std_logic := '0';
   signal drv_ms     : natural range 0 to G_DETECT_MS := 0;
   signal open_ms    : natural range 0 to 5 * G_DETECT_MS := 0;
   signal c1351      : std_logic := '0';
   signal p_stb      : std_logic := '0';
   signal p_dx, p_dy : signed(5 downto 0) := (others => '0');
   signal amiga_step : std_logic := '0';                           -- pins 2..4 moved

   -- a 1351's motion spread out (p_smooth): the counts of a reading go out one at a time, evenly
   -- over the ticks (~1 us) the reading before took to come, at most C_SPREAD; counts not out
   -- yet when the next reading comes go out with it
   constant C_TICK   : natural := maximum(1, G_CLK_HZ / 1_000_000);
   constant C_SPREAD : natural := 16383;
   signal tick_cnt   : natural range 0 to C_TICK - 1 := 0;
   signal gap        : unsigned(13 downto 0) := (others => '1');     -- ticks since the last reading
   signal per        : unsigned(13 downto 0) := (others => '1');     -- the last reading's spread
   signal r_x, r_y   : signed(7 downto 0) := (others => '0');        -- counts still to go out
   signal n_x, n_y   : unsigned(6 downto 0) := (others => '0');      -- ...as many at the reading
   signal f_x, f_y   : unsigned(14 downto 0) := (others => '0');     -- the even spread's fraction
   signal sm_x, sm_y : signed(5 downto 0) := (others => '0');        -- a count out this clock

   -- an Amiga mouse's active button lines (p_buttons): pin 9 and 5 synchronised and settled;
   -- whether each has read driven, and held open now; both open how long
   signal b9_1, b9_2 : std_logic_vector(7 downto 0) := x"00";
   signal b5_1, b5_2 : std_logic_vector(7 downto 0) := x"00";
   signal b_settle   : natural range 0 to 15 := 0;
   signal seen9      : std_logic := '0';
   signal seen5      : std_logic := '0';
   signal held9      : std_logic := '0';
   signal held5      : std_logic := '0';
   signal both_ms    : natural range 0 to 2000 := 0;

   -- +1 / -1 / 0 for a Gray-code step from p to n (00 -> 01 -> 11 -> 10 -> 00 counts up)
   function step(p, n : std_logic_vector(1 downto 0)) return integer is
   begin
      if p = n then return 0; end if;
      case std_logic_vector'(p & n) is
         when "0001" | "0111" | "1110" | "1000" => return 1;
         when "0100" | "1101" | "1011" | "0010" => return -1;
         when others => return 0;                           -- both lines changed: lost a step
      end case;
   end function step;

   function clamp(v : signed(9 downto 0)) return signed is
   begin
      if v > 255 then return to_signed(255, 10);
      elsif v < -255 then return to_signed(-255, 10);
      else return v;
      end if;
   end function clamp;

   -- v moved by d, kept within +/-511
   function sat(v : signed(9 downto 0); d : signed(5 downto 0)) return signed is
      variable t : signed(10 downto 0);
   begin
      t := resize(v, 11) + resize(d, 11);
      if t > 511 then return to_signed(511, 10);
      elsif t < -511 then return to_signed(-511, 10);
      else return t(9 downto 0);
      end if;
   end function sat;

   function sat8(v : signed(9 downto 0); d : std_logic_vector(7 downto 0)) return signed is
      variable t : signed(10 downto 0);
   begin
      t := resize(v, 11) + resize(signed(d), 11);
      if t > 511 then return to_signed(511, 10);
      elsif t < -511 then return to_signed(-511, 10);
      else return t(9 downto 0);
      end if;
   end function sat8;

   -- the port's motion d at the menu's speed s: times 1, 1.5 (d + d/2, the odd half every
   -- other time: h), 2 or 3
   function faster(d : signed(5 downto 0); s : std_logic_vector(1 downto 0); h : std_logic)
      return std_logic_vector is
      variable t, u : signed(7 downto 0);
   begin
      t := resize(d, 8);
      case s is
         when "01"   =>
            u := t;
            if h = '1' then u := u + 1; end if;
            return std_logic_vector(t + shift_right(u, 1));
         when "10"   => return std_logic_vector(shift_left(t, 1));
         when "11"   => return std_logic_vector(shift_left(t, 1) + t);
         when others => return std_logic_vector(t);
      end case;
   end function faster;

   function period_ms(r : std_logic_vector(7 downto 0)) return unsigned is
   begin
      case to_integer(unsigned(r)) is
         when 10     => return to_unsigned(100, 7);
         when 20     => return to_unsigned(50, 7);
         when 40     => return to_unsigned(25, 7);
         when 60     => return to_unsigned(16, 7);
         when 80     => return to_unsigned(12, 7);
         when 200    => return to_unsigned(5, 7);
         when others => return to_unsigned(10, 7);    -- 100, and anything odd
      end case;
   end function period_ms;

begin

   tx_valid_o <= '1' when ev_i /= ev_n else '0';
   tx_data_o  <= ev(to_integer(ev_i(1 downto 0)));

   -- middle: an Amiga mouse's pin 5; right: F13, a 1351's pin 1, or an Amiga mouse's pin 9
   btn     <= ((not c1351 and held5) or ext_btn_i(2)) &
              (rmb or (c1351 and not s2(0)) or (not c1351 and held9) or ext_btn_i(1)) &
              (not s2(4) or ext_btn_i(0));
   c1351_o <= c1351;

   -- A 1351: the paddle values settle (the framework crosses them bit by bit), a new one moves
   -- the mouse by the difference of bits 6..1 to the last one; the lines decide the mode
   p_1351 : process (clk_i)
      variable v_sx, v_sy : std_logic_vector(7 downto 0);
   begin
      if rising_edge(clk_i) then
         p_stb <= '0';
         px1 <= pot_x_i;
         px2 <= px1;
         py1 <= pot_y_i;
         py2 <= py1;
         if px1 /= px2 or py1 /= py2 then
            settle <= 0;
         elsif settle /= 15 then
            settle <= settle + 1;
         end if;

         if settle = 8 and (px2 /= pv_x or py2 /= pv_y) then
            pv_x  <= px2;
            pv_y  <= py2;
            v_sx  := not px2;                    -- the SID's values
            v_sy  := not py2;
            p_dx  <= signed(unsigned(v_sx(6 downto 1)) - unsigned(not pv_x(6 downto 1)));
            p_dy  <= signed(unsigned(v_sy(6 downto 1)) - unsigned(not pv_y(6 downto 1)));
            if flip_i(0) = '1' then
               p_dx <= signed(unsigned(not pv_x(6 downto 1)) - unsigned(v_sx(6 downto 1)));
            end if;
            if flip_i(1) = '1' then
               p_dy <= signed(unsigned(not pv_y(6 downto 1)) - unsigned(v_sy(6 downto 1)));
            end if;
            if (unsigned(v_sx) >= 4 and unsigned(v_sx) <= 251) or
               (unsigned(v_sy) >= 4 and unsigned(v_sy) <= 251) then
               driven <= '1';
               p_stb  <= c1351 and driven;       -- (not from or to open lines: no jump)
            else
               driven <= '0';
            end if;
         end if;

         if ms_cnt = C_MS - 1 then
            if driven = '1' then
               open_ms <= 0;
               if drv_ms /= G_DETECT_MS then
                  drv_ms <= drv_ms + 1;
               else
                  c1351 <= '1';
               end if;
            else
               drv_ms <= 0;
               if open_ms /= 5 * G_DETECT_MS then
                  open_ms <= open_ms + 1;
               else
                  c1351 <= '0';
               end if;
            end if;
         end if;

         if amiga_step = '1' then                 -- pins 2..4 moved: an Amiga mouse
            c1351  <= '0';
            drv_ms <= 0;
         end if;

         if rst_i = '1' then
            c1351  <= '0';
            drv_ms <= 0;
         end if;
      end if;
   end process p_1351;

   -- A 1351's motion, spread out: per axis a DDA hands out |r| counts over per ticks (a count
   -- a tick at most: n <= 127 < per)
   p_smooth : process (clk_i)
      variable v_rx, v_ry : signed(7 downto 0);
      variable v_fx, v_fy : unsigned(14 downto 0);
      variable v_sx, v_sy : signed(5 downto 0);
      variable v_ax, v_ay : signed(7 downto 0);

      function add_sat(r : signed(7 downto 0); d : signed(5 downto 0)) return signed is
         variable t : signed(8 downto 0);
      begin
         t := resize(r, 9) + resize(d, 9);
         if t > 127 then return to_signed(127, 8);
         elsif t < -127 then return to_signed(-127, 8);
         else return t(7 downto 0);
         end if;
      end function add_sat;
   begin
      if rising_edge(clk_i) then
         v_rx := r_x;
         v_ry := r_y;
         v_fx := f_x;
         v_fy := f_y;
         v_sx := (others => '0');
         v_sy := (others => '0');
         if tick_cnt = C_TICK - 1 then
            tick_cnt <= 0;
            if gap /= C_SPREAD then
               gap <= gap + 1;
            end if;
            if v_rx /= 0 then
               v_fx := v_fx + n_x;
               if v_fx >= per then
                  v_fx := v_fx - per;
                  if v_rx > 0 then
                     v_sx := to_signed(1, 6);
                     v_rx := v_rx - 1;
                  else
                     v_sx := to_signed(-1, 6);
                     v_rx := v_rx + 1;
                  end if;
               end if;
            end if;
            if v_ry /= 0 then
               v_fy := v_fy + n_y;
               if v_fy >= per then
                  v_fy := v_fy - per;
                  if v_ry > 0 then
                     v_sy := to_signed(1, 6);
                     v_ry := v_ry - 1;
                  else
                     v_sy := to_signed(-1, 6);
                     v_ry := v_ry + 1;
                  end if;
               end if;
            end if;
         else
            tick_cnt <= tick_cnt + 1;
         end if;

         if p_stb = '1' then                     -- a reading: its counts join what is left
            v_rx := add_sat(v_rx, p_dx);
            v_ry := add_sat(v_ry, p_dy);
            v_ax := abs(v_rx);
            v_ay := abs(v_ry);
            n_x  <= unsigned(v_ax(6 downto 0));
            n_y  <= unsigned(v_ay(6 downto 0));
            v_fx := (others => '0');
            v_fy := (others => '0');
            if gap < 256 then
               per <= to_unsigned(256, 14);
            else
               per <= gap;
            end if;
            gap  <= (others => '0');
         end if;

         r_x  <= v_rx;
         r_y  <= v_ry;
         f_x  <= v_fx;
         f_y  <= v_fy;
         sm_x <= v_sx;
         sm_y <= v_sy;

         if c1351 = '0' or rst_i = '1' then
            r_x  <= (others => '0');
            r_y  <= (others => '0');
            sm_x <= (others => '0');
            sm_y <= (others => '0');
         end if;
      end if;
   end process p_smooth;

   -- An Amiga mouse's right and middle buttons on pins 9 and 5 where it drives them (a mouSTer
   -- with activepotlines): SID value 63 or less = driven (up), 192 or more = open (held), once
   -- the line has read driven; both open for 2 s and the lines count as passive again
   p_buttons : process (clk_i)
      variable v_9, v_5 : unsigned(7 downto 0);
   begin
      if rising_edge(clk_i) then
         b9_1 <= pin9_i;
         b9_2 <= b9_1;
         b5_1 <= pin5_i;
         b5_2 <= b5_1;
         if b9_1 /= b9_2 or b5_1 /= b5_2 then
            b_settle <= 0;
         elsif b_settle /= 15 then
            b_settle <= b_settle + 1;
         end if;
         if b_settle = 8 then
            v_9 := unsigned(not b9_2);               -- the SID's values
            v_5 := unsigned(not b5_2);
            if v_9 <= 63 then
               seen9 <= '1';
               held9 <= '0';
            elsif v_9 >= 192 then
               held9 <= seen9;
            end if;
            if v_5 <= 63 then
               seen5 <= '1';
               held5 <= '0';
            elsif v_5 >= 192 then
               held5 <= seen5;
            end if;
         end if;
         if ms_cnt = C_MS - 1 then
            if held9 = '1' and held5 = '1' then
               if both_ms /= 2000 then
                  both_ms <= both_ms + 1;
               else
                  seen9 <= '0';                     -- unplugged, or a passive mouse now
                  seen5 <= '0';
                  held9 <= '0';
                  held5 <= '0';
               end if;
            else
               both_ms <= 0;
            end if;
         end if;
         if rst_i = '1' then
            seen9 <= '0';
            seen5 <= '0';
            held9 <= '0';
            held5 <= '0';
            both_ms <= 0;
         end if;
      end if;
   end process p_buttons;

   p_mouse : process (clk_i)
      variable v_b     : t_bytes;
      variable v_n     : natural range 0 to 4;
      variable v_flush : boolean;
      variable v_h     : std_logic_vector(1 downto 0);
      variable v_v     : std_logic_vector(1 downto 0);
      variable v_x     : signed(9 downto 0);
      variable v_y     : signed(9 downto 0);
      variable v_dx    : signed(5 downto 0);        -- the port's motion this clock
      variable v_dy    : signed(5 downto 0);
      variable v_defaults : boolean;

      procedure add(b : std_logic_vector(7 downto 0)) is
      begin
         v_b(v_n) := b;
         v_n      := v_n + 1;
      end procedure add;

      -- a packet of the motion so far (at most +/-255 an axis; the rest waits for the next)
      procedure packet is
         variable v_px, v_py : signed(9 downto 0);
      begin
         v_px := clamp(v_x);
         v_py := clamp(v_y);
         add("00" & std_logic_vector(v_py(9 downto 9)) & std_logic_vector(v_px(9 downto 9)) &
             '1' & btn);
         add(std_logic_vector(v_px(7 downto 0)));
         add(std_logic_vector(v_py(7 downto 0)));
         v_x := v_x - v_px;
         v_y := v_y - v_py;
         btn_sent <= btn;
      end procedure packet;

   begin
      if rising_edge(clk_i) then
         v_b        := (others => x"00");
         v_n        := 0;
         v_flush    := false;
         v_defaults := false;

         -- The port: count the quadrature steps (MegaMac's directions; y turned to count up)
         s1  <= fire_n_i & right_n_i & left_n_i & down_n_i & up_n_i;
         s2  <= s1;
         amiga_step <= '0';
         if s2(3 downto 1) /= s1(3 downto 1) then    -- pins 4, 3, 2 moved: an Amiga mouse
            amiga_step <= '1';
         end if;
         v_h := s2(1) & s2(3);                -- H, HQ
         v_v := s2(0) & s2(2);                -- V, VQ
         v_x := acc_x;
         v_y := acc_y;
         v_dx := (others => '0');
         v_dy := (others => '0');
         if c1351 = '0' then
            if step(hq, v_h) = 1 then v_dx := to_signed(-1, 6);
            elsif step(hq, v_h) = -1 then v_dx := to_signed(1, 6); end if;
            if step(vq, v_v) = 1 then v_dy := to_signed(1, 6);
            elsif step(vq, v_v) = -1 then v_dy := to_signed(-1, 6); end if;
         else                                    -- a 1351: its motion, spread out (p_smooth)
            v_dx := sm_x;
            v_dy := sm_y;
         end if;
         v_x := sat8(v_x, faster(v_dx, speed_i, half_x));   -- at the menu's speed
         v_y := sat8(v_y, faster(v_dy, speed_i, half_y));
         if v_dx /= 0 then half_x <= not half_x; end if;
         if v_dy /= 0 then half_y <= not half_y; end if;
         if ext_stb_i = '1' then               -- motion from outside
            v_x := sat8(v_x, ext_dx_i);
            v_y := sat8(v_y, ext_dy_i);
         end if;
         hq <= v_h;
         vq <= v_v;

         -- The right button's key
         if key_num_i = G_RMB_KEY then
            rmb <= not key_pressed_n_i;
         end if;

         -- 1 ms ticks for the sample period
         if ms_cnt = C_MS - 1 then
            ms_cnt <= 0;
            if since /= 127 then
               since <= since + 1;
            end if;
            if quiet /= 0 then
               quiet <= quiet - 1;
            end if;
         else
            ms_cnt <= ms_cnt + 1;
         end if;

         -- The device took a byte
         if ev_i /= ev_n and tx_ready_i = '1' then
            last_tx <= ev(to_integer(ev_i(1 downto 0)));
            ev_i    <= ev_i + 1;
         end if;

         if rx_valid_i = '1' then
            -- A command: it drops the queued bytes, and the packets wait
            v_flush := true;
            quiet   <= G_QUIET_MS;
            if wrap = '1' and rx_data_i /= x"EC" and rx_data_i /= x"FF" then
               add(rx_data_i);                   -- wrap mode: the echo
            elsif arg_cmd /= x"00" and unsigned(rx_data_i) < 16#E6# then
               add(x"FA");
               if arg_cmd = x"F3" then
                  rate   <= rx_data_i;
                  period <= period_ms(rx_data_i);
               else
                  res <= rx_data_i(1 downto 0);
               end if;
               arg_cmd <= x"00";
            else
               arg_cmd <= x"00";
               case rx_data_i is
                  when x"FF" =>                  -- reset: self-test passed, ID 00
                     add(x"FA");
                     add(x"AA");
                     add(x"00");
                     v_defaults := true;
                     remote     <= '0';
                     wrap       <= '0';
                  when x"FE" =>                  -- resend
                     add(last_tx);
                  when x"F6" | x"F5" =>          -- defaults; reporting off
                     add(x"FA");
                     v_defaults := true;
                  when x"F4" =>                  -- reporting on
                     add(x"FA");
                     enabled <= '1';
                     v_x := (others => '0');
                     v_y := (others => '0');
                  when x"F3" | x"E8" =>          -- a byte follows
                     add(x"FA");
                     arg_cmd <= rx_data_i;
                  when x"F2" =>                  -- identify: a standard PS/2 mouse
                     add(x"FA");
                     add(x"00");
                  when x"F0" =>                  -- remote mode
                     add(x"FA");
                     remote <= '1';
                  when x"EA" =>                  -- stream mode
                     add(x"FA");
                     remote <= '0';
                  when x"EB" =>                  -- read data
                     add(x"FA");
                     packet;
                  when x"E9" =>                  -- status: mode, reporting, scaling, buttons
                     add(x"FA");
                     add('0' & remote & enabled & scale2 & '0' & btn(0) & btn(2) & btn(1));
                     add("000000" & res);
                     add(rate);
                  when x"E7" =>                  -- scaling 2:1
                     add(x"FA");
                     scale2 <= '1';
                  when x"E6" =>                  -- scaling 1:1
                     add(x"FA");
                     scale2 <= '0';
                  when x"EE" =>                  -- wrap mode
                     add(x"FA");
                     wrap <= '1';
                  when x"EC" =>                  -- wrap mode off
                     add(x"FA");
                     wrap <= '0';
                  when others =>
                     add(x"FE");
               end case;
            end if;
            if v_defaults then
               enabled <= '0';
               scale2  <= '0';
               rate    <= x"64";
               period  <= to_unsigned(10, 7);
               res     <= "10";
               v_x     := (others => '0');
               v_y     := (others => '0');
            end if;

         elsif enabled = '1' and remote = '0' and wrap = '0' and ev_i = ev_n and since >= period and
               quiet = 0 and
               (v_x /= 0 or v_y /= 0 or btn /= btn_sent) then
            -- A packet at the sample rate, when there is news
            packet;
            since <= (others => '0');
         end if;

         acc_x <= v_x;
         acc_y <= v_y;

         -- The answer or packet (a command drops the rest of the one before)
         if v_flush or v_n /= 0 then
            ev   <= v_b;
            ev_n <= to_unsigned(v_n, 3);
            ev_i <= (others => '0');
         end if;

         if rst_i = '1' then
            ev_n     <= (others => '0');
            ev_i     <= (others => '0');
            enabled  <= '0';
            remote   <= '0';
            wrap     <= '0';
            arg_cmd  <= x"00";
            acc_x    <= (others => '0');
            acc_y    <= (others => '0');
            btn_sent <= (others => '0');
         end if;
      end if;
   end process p_mouse;

end architecture synthesis;

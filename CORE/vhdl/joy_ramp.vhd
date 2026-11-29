----------------------------------------------------------------------------------------------------
-- z486 for MEGA65: the joystick ramp (the menu's "Axes": Ramp 0.35 s / Ramp 0.7 s)
--
-- A digital stick gives the PC's game port three positions per axis: one end, centre and the
-- other end (28, 579 and 1127 us in Timed mode). With the ramp a held direction moves the axis
-- from where it is towards that end, in 0.35 or 0.7 s from centre to the end, and a released
-- one back to centre faster, in 0.1 s from the end ("Back to centre": Fast), or at once. Moving
-- towards centre, also when the stick is turned to the other side, goes at that return speed
-- as far as centre, then outwards at the ramp's: no jump. Centre is exactly 0 and the ends are
-- the game port's own (-128 and +127: the digital stick's 0 and 255 in joystick.v), so a
-- game's calibration finds the same three points as without the ramp; between them the axis
-- has the values a real analog stick passes through. For flight games steered with a digital
-- stick (Wing Commander III, TIE Fighter): a short tap turns a little, a held one fully.
--
-- The position is 16 bits per axis; the game port's analog input (z486_MiSTer joystick.v's
-- ana_1, signed, {y, x}) is its upper byte. Per millisecond tick it moves 32768 / 350 = 94
-- (the end after 349 ms) or 32768 / 700 = 47 (698 ms) outwards, 32768 / 100 = 328 (100 ms)
-- back. Off (enable_i 0, the menu's "Digital"): both axes at centre.
----------------------------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity joy_ramp is
   port (
      clk_i    : in  std_logic;
      tick_i   : in  std_logic;                        -- one clock per millisecond
      enable_i : in  std_logic;                        -- the ramp on (off: both axes at centre)
      slow_i   : in  std_logic;                        -- 0.7 s to the end instead of 0.35 s
      snap_i   : in  std_logic;                        -- back to centre at once
      up_i     : in  std_logic;                        -- the stick (active high, debounced)
      down_i   : in  std_logic;
      left_i   : in  std_logic;
      right_i  : in  std_logic;
      ana_o    : out std_logic_vector(15 downto 0)     -- {y, x}, signed: -128 up/left, +127
   );                                                  -- down/right
end entity joy_ramp;

architecture synthesis of joy_ramp is

   constant C_OUT_FAST : integer := 94;
   constant C_OUT_SLOW : integer := 47;
   constant C_BACK     : integer := 328;

   signal pos_x : signed(15 downto 0) := (others => '0');
   signal pos_y : signed(15 downto 0) := (others => '0');

   -- One tick of an axis whose stick points to minus_i, plus_i (both or none: centre)
   function step(pos : signed(15 downto 0); minus_i, plus_i : std_logic; outw : integer;
                 snap : std_logic) return signed is
      variable p : integer range -32768 to 32767;
      variable t : integer range -1 to 1;
   begin
      p := to_integer(pos);
      if minus_i = '1' and plus_i = '0' then
         t := -1;
      elsif plus_i = '1' and minus_i = '0' then
         t := 1;
      else
         t := 0;
      end if;
      if (t >= 0 and p < 0) or (t <= 0 and p > 0) then
         -- towards centre, as far as centre
         if snap = '1' then
            p := 0;
         elsif p > 0 then
            if p > C_BACK then
               p := p - C_BACK;
            else
               p := 0;
            end if;
         else
            if p < -C_BACK then
               p := p + C_BACK;
            else
               p := 0;
            end if;
         end if;
      elsif t = 1 then
         if p > 32767 - outw then
            p := 32767;
         else
            p := p + outw;
         end if;
      elsif t = -1 then
         if p < -32768 + outw then
            p := -32768;
         else
            p := p - outw;
         end if;
      end if;
      return to_signed(p, 16);
   end function step;

begin

   p_ramp : process (clk_i)
      variable v_outw : integer range 0 to 127;
   begin
      if rising_edge(clk_i) then
         if enable_i = '0' then
            pos_x <= (others => '0');
            pos_y <= (others => '0');
         elsif tick_i = '1' then
            if slow_i = '1' then
               v_outw := C_OUT_SLOW;
            else
               v_outw := C_OUT_FAST;
            end if;
            pos_x <= step(pos_x, left_i, right_i, v_outw, snap_i);
            pos_y <= step(pos_y, up_i, down_i, v_outw, snap_i);
         end if;
      end if;
   end process p_ramp;

   ana_o <= std_logic_vector(pos_y(15 downto 8)) & std_logic_vector(pos_x(15 downto 8));

end architecture synthesis;

----------------------------------------------------------------------------------
-- MiSTer2MEGA65 Framework
--
-- Post-scale CRT emulation (M2M-UPSTREAM crt-post, z486 for MEGA65; 2026-11-15, the MEGA65
-- core's look since 2026-12-18)
--
-- The MEGA65 core's CRT emulation (mega65-core by the MEGA65 team: the VIC-IV's horizontal
-- filter in viciv.vhdl and its PAL emulation in pal_simulation.vhdl), reimplemented for a
-- scaled picture. Between ascal and the on-screen menu, one output pixel per clock:
--
--   1. Horizontal filter (soft_i): the average of this pixel and the ones before it, four in
--      the VGA's doubled modes (tv_i: 320x200 and 320x240 games, as the VIC-IV filters the
--      C64's pixels), two otherwise (text, 640x480 and up keep their strokes).
--   2. Scanlines (sl_i): the upper half of each of the PC's lines at full brightness, the lower
--      half at half, as the MEGA65 draws every second output line at 128 of 255. The MEGA65
--      draws each line on exactly two output lines; here a PC line covers 2 to 5 HDMI lines,
--      placed by ascal's line position (vfrac_i, vodd_i): an HDMI line is darkened by the share
--      of its height that lies in a lower half (01: smooth), or fully when its centre lies in
--      one (10: the MEGA65's rule, uneven where the scale is not a whole number). With tv_i the
--      unit is a pair of the VGA's lines (320x200 doubled to 400: 200 scanlines). None where an
--      HDMI line is more than half a unit high (fewer than two HDMI lines a unit: 600 or 768
--      lines on 1024, text on 720p), as the MEGA65 has none in its 400-line mode.
--   3. With the scanlines, every second HDMI column a little darker: 240 of 255, or 224 with
--      mask_i /= 00 (the MEGA65's SHDEMU, its simulated shadow mask).
--   4. Brightness (gain_i, 2026-12-31): with the scanlines, the result times 1.25 (01) or 1.5
--      (10, 11), at most 255. Steps 2 and 3 leave about 73 % of the picture's light (68 % with
--      the mask), and an LCD has no CRT glow to make up for it: dark game scenes went nearly
--      black. 00: the MEGA65's look as it is.
--
-- The MEGA65's table: even columns 255 / 128 (bright / dark line), odd 240 / 112, with SHDEMU
-- 224 / 96; the pixel times that / 256 (prod / 256; with gain_i (prod + prod / 4) / 256 or
-- (prod + prod / 2) / 256, each division rounding down).
--
-- A line's darkening is worked out at its start (its overlap with the dark halves over four
-- clocks, then an 8-step division by the line's height, measured as the step of vfrac_i from
-- the line before: ready 13 clocks after the line's first pixel), so the pixels wait C_DLY
-- clocks.
-- Latency C_DLY + 4 clocks; syncs and display enable are delayed alike. sl_i 00 and soft_i 0:
-- the picture unchanged.
--
-- done by the z486MEGA65 project in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity crt_post is
   generic (
      G_XBITS  : natural := 11                         -- not used (the old line buffers)
   );
   port (
      clk_i    : in  std_logic;

      -- settings (clk_i's domain)
      sl_i     : in  std_logic_vector(1 downto 0);     -- scanlines: 00 off, 01 smooth,
                                                       -- 10 the MEGA65's rule, 11 smooth
      mask_i   : in  std_logic_vector(1 downto 0);     -- /= 00: SHDEMU (odd columns 224)
      gain_i   : in  std_logic_vector(1 downto 0) := "00";  -- brightness: 00 x1, 01 x1.25,
                                                       -- 10 and 11 x1.5 (with the scanlines)
      soft_i   : in  std_logic := '0';                 -- the horizontal filter
      tv_i     : in  std_logic := '0';                 -- scanlines a pair of input lines
                                                       -- high, the 4-pixel filter

      -- ascal's output; vfrac_i is constant over a line
      vfrac_i  : in  unsigned(11 downto 0);
      vodd_i   : in  std_logic := '0';                 -- the upper input line's lowest bit
      r_i      : in  unsigned(7 downto 0);
      g_i      : in  unsigned(7 downto 0);
      b_i      : in  unsigned(7 downto 0);
      hs_i     : in  std_logic;
      vs_i     : in  std_logic;
      de_i     : in  std_logic;

      r_o      : out unsigned(7 downto 0);
      g_o      : out unsigned(7 downto 0);
      b_o      : out unsigned(7 downto 0);
      hs_o     : out std_logic;
      vs_o     : out std_logic;
      de_o     : out std_logic
   );
end entity crt_post;

architecture synthesis of crt_post is

   constant C_DLY : natural := 15;                     -- the pixels' wait for the line's value

   type t_rgb is array (0 to 2) of unsigned(7 downto 0);
   type t_px is record
      c          : t_rgb;
      hs, vs, de : std_logic;
   end record;
   constant C_PX0 : t_px := ((others => (others => '0')), '0', '0', '0');
   type t_dly is array (0 to C_DLY - 1) of t_px;
   type t_taps is array (1 to 3) of t_rgb;

   -- 1: in
   signal px1        : t_px := C_PX0;
   signal de_d, vs_d : std_logic := '0';
   signal dly        : t_dly := (others => C_PX0);

   -- the line's darkening
   signal vfrac_last : unsigned(11 downto 0) := (others => '0');
   signal step       : unsigned(12 downto 0) := to_unsigned(4096, 13);  -- an HDMI line, 4096 = 1
   signal first_line : std_logic := '1';
   signal l_go       : std_logic := '0';
   signal l_q        : unsigned(11 downto 0) := (others => '0');   -- place in the unit, 0 = top
   signal l_s        : unsigned(12 downto 0) := (others => '0');   -- the line's height in it
   signal c_go1, c_go2, c_go3 : std_logic := '0';
   signal c_lo, c_hi : signed(14 downto 0) := (others => '0');     -- the line's top and bottom
   signal c_mlo      : signed(14 downto 0) := (others => '0');
   signal c_mhi      : signed(14 downto 0) := (others => '0');
   signal c_ov1      : unsigned(12 downto 0) := (others => '0');   -- in [-2048, 0)
   signal c_ov2      : unsigned(12 downto 0) := (others => '0');   -- in [2048, 4096)
   signal c_s1, c_s2, c_s3 : unsigned(12 downto 0) := (others => '0');
   signal d_run      : std_logic := '0';
   signal d_cnt      : unsigned(3 downto 0) := (others => '0');
   signal d_rem      : unsigned(12 downto 0) := (others => '0');
   signal d_quo      : unsigned(7 downto 0) := (others => '0');
   signal d_div      : unsigned(12 downto 0) := (others => '0');
   signal line_on    : std_logic := '0';                           -- the line has scanlines
   signal line_dark  : unsigned(7 downto 0) := (others => '0');    -- 0..255: its dark share

   -- 2: the filter
   signal taps       : t_taps := (others => (others => (others => '0')));
   signal px2        : t_px := C_PX0;

   -- 3: scanlines and mask (the multiplies in DSPs), 4: out
   type t_prod is array (0 to 2) of unsigned(15 downto 0);
   signal x_odd      : std_logic := '0';
   signal prod3      : t_prod := (others => (others => '0'));
   signal px3        : t_px := C_PX0;
   signal on3        : std_logic := '0';
   signal px4        : t_px := C_PX0;

   attribute use_dsp : string;
   attribute use_dsp of prod3 : signal is "yes";

begin

   p_line : process (clk_i)
      variable st        : unsigned(12 downto 0);
      variable q14       : unsigned(13 downto 0);
      variable d2        : signed(14 downto 0);
      variable dark      : unsigned(12 downto 0);
      variable r2        : unsigned(13 downto 0);
   begin
      if rising_edge(clk_i) then
         de_d <= de_i;
         vs_d <= vs_i;
         l_go <= '0';
         if vs_i = '1' and vs_d = '0' then
            first_line <= '1';
         end if;

         -- a line starts: its place in the PC's line and its height (the step from the line
         -- before; the first line of a frame keeps the last frame's)
         if de_i = '1' and de_d = '0' then
            st := step;
            if first_line = '0' then
               st := resize(vfrac_i - vfrac_last, 13);
               if st = 0 then
                  st := to_unsigned(4096, 13);   -- the same place: one HDMI line a PC line
               end if;
               step <= st;
            end if;
            first_line <= '0';
            vfrac_last <= vfrac_i;
            if tv_i = '1' then                   -- the unit: a pair of the VGA's lines
               q14 := ('0' & vodd_i & vfrac_i) + 2048;
               l_q <= q14(12 downto 1);
               l_s <= '0' & st(12 downto 1);
            else
               l_q <= vfrac_i + 2048;
               l_s <= st;
            end if;
            l_go <= '1';
         end if;

         -- its dark share: the part of [q - s/2, q + s/2) that lies in a lower half ([-2048, 0)
         -- and [2048, 4096) are the ones it can reach), over four clocks, then / s by an 8-step
         -- division
         c_go1 <= '0';
         c_go2 <= '0';
         c_go3 <= '0';
         if l_go = '1' then
            d_run <= '0';
            if sl_i = "00" or l_s > 2048 then
               line_on   <= '0';
               line_dark <= (others => '0');
            elsif sl_i = "10" then
               line_on   <= '1';
               line_dark <= (others => l_q(11));
            else
               line_on <= '1';
               c_lo  <= signed(resize(l_q, 15)) - signed(resize(l_s(12 downto 1), 15));
               c_hi  <= signed(resize(l_q, 15)) + signed(resize(l_s - l_s(12 downto 1), 15));
               c_s1  <= l_s;
               c_go1 <= '1';
            end if;
         end if;
         if c_go1 = '1' then
            c_ov1 <= (others => '0');
            if c_lo < 0 then
               c_ov1 <= unsigned(resize(-c_lo, 13));
            end if;
            c_mlo <= to_signed(2048, 15);
            if c_lo > 2048 then
               c_mlo <= c_lo;
            end if;
            c_mhi <= c_hi;
            if c_hi > 4096 then
               c_mhi <= to_signed(4096, 15);
            end if;
            c_s2  <= c_s1;
            c_go2 <= '1';
         end if;
         if c_go2 = '1' then
            d2 := c_mhi - c_mlo;
            c_ov2 <= (others => '0');
            if d2 > 0 then
               c_ov2 <= unsigned(resize(d2, 13));
            end if;
            c_s3  <= c_s2;
            c_go3 <= '1';
         end if;
         if c_go3 = '1' then
            dark := c_ov1 + c_ov2;
            if dark >= c_s3 then
               line_dark <= (others => '1');
            else
               d_rem <= dark;
               d_div <= c_s3;
               d_quo <= (others => '0');
               d_cnt <= (others => '0');
               d_run <= '1';
            end if;
         elsif d_run = '1' then
            r2 := d_rem & '0';
            if r2 >= d_div then
               d_rem <= resize(r2 - d_div, 13);
               d_quo <= d_quo(6 downto 0) & '1';
            else
               d_rem <= r2(12 downto 0);
               d_quo <= d_quo(6 downto 0) & '0';
            end if;
            d_cnt <= d_cnt + 1;
            if d_cnt = 7 then
               d_run <= '0';
               if r2 >= d_div then
                  line_dark <= d_quo(6 downto 0) & '1';
               else
                  line_dark <= d_quo(6 downto 0) & '0';
               end if;
            end if;
         end if;
      end if;
   end process p_line;

   p_px : process (clk_i)
      variable sum4         : unsigned(9 downto 0);
      variable sum2         : unsigned(8 downto 0);
      variable bright, lum  : unsigned(7 downto 0);
      variable lit          : unsigned(16 downto 0);
   begin
      if rising_edge(clk_i) then
         -- 1: in, then the wait for the line's darkening
         px1 <= ((r_i, g_i, b_i), hs_i, vs_i, de_i);
         dly <= px1 & dly(0 to C_DLY - 2);

         -- 2: the horizontal filter
         taps(1) <= dly(C_DLY - 1).c;
         taps(2) <= taps(1);
         taps(3) <= taps(2);
         px2 <= dly(C_DLY - 1);
         if soft_i = '1' then
            for i in 0 to 2 loop
               sum4 := resize(dly(C_DLY - 1).c(i), 10) + taps(1)(i) + taps(2)(i) + taps(3)(i);
               sum2 := resize(dly(C_DLY - 1).c(i), 9) + taps(1)(i);
               if tv_i = '1' then
                  px2.c(i) <= sum4(9 downto 2);
               else
                  px2.c(i) <= sum2(8 downto 1);
               end if;
            end loop;
         end if;

         -- 3: scanlines and the column mask (pal_simulation.vhdl's table)
         if px2.de = '1' then
            x_odd <= not x_odd;
         else
            x_odd <= '0';
         end if;
         if x_odd = '0' then
            bright := to_unsigned(255, 8);
         elsif mask_i /= "00" then
            bright := to_unsigned(224, 8);
         else
            bright := to_unsigned(240, 8);
         end if;
         lum := bright - ('0' & line_dark(7 downto 1));
         for i in 0 to 2 loop
            prod3(i) <= px2.c(i) * lum;
         end loop;
         px3 <= px2;
         on3 <= line_on;

         -- 4: the brightness, out
         px4 <= px3;
         if on3 = '1' then
            for i in 0 to 2 loop
               case gain_i is
                  when "00"   => lit := resize(prod3(i), 17);
                  when "01"   => lit := resize(prod3(i), 17) + prod3(i)(15 downto 2);
                  when others => lit := resize(prod3(i), 17) + prod3(i)(15 downto 1);
               end case;
               if lit(16) = '1' then
                  px4.c(i) <= (others => '1');
               else
                  px4.c(i) <= lit(15 downto 8);
               end if;
            end loop;
         end if;
      end if;
   end process p_px;

   r_o  <= px4.c(0);
   g_o  <= px4.c(1);
   b_o  <= px4.c(2);
   hs_o <= px4.hs;
   vs_o <= px4.vs;
   de_o <= px4.de;

end architecture synthesis;

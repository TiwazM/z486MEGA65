----------------------------------------------------------------------------------
-- z486 for MEGA65
--
-- Testbench for ascal's hardware cursor (M2M/vhdl/av_pipeline/ascal.vhd, M2M-UPSTREAM
-- w32-sprite): ascal in framebuffer mode shows a G_W x G_H framebuffer 1:1 (nearest) at
-- G_BPP bits a pixel, with the ET4000/W32i's sprite over it when G_SPR = 1. The testbench
-- writes the sprite's image RAM (as w32_sprite.sv does) and its registers with a toggle.
--
-- The memory holds byte f(a) = (7a + 13 (a / 256) + 5 (a / 4096)) mod 256 at every address; the
-- 8-bit palette is (i, 255 - i, 3i mod 256). The sprite image's byte b is
-- (37b + 11 (b / 16) + 5) mod 256 (every code, every row different).
--
-- Writes output frame 3 to build/ascal_spr_<G_RUN>.txt, one line per output line, a pixel as six
-- hex digits RRGGBB. run_ascal_spr.sh runs each case without and with the sprite and checks
-- the difference against ascal_spr_check.py (86Box's rules).
--
-- Licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_ascal_spr is
   generic (
      G_W      : natural := 160;     -- the framebuffer's pixels
      G_H      : natural := 100;
      G_BPP    : natural := 8;       -- 8, 16 (565), 24
      G_BASE   : natural := 16#40000#;
      G_SPR    : natural := 0;       -- 1: the sprite on
      G_S128   : natural := 0;
      G_X      : natural := 37;      -- framebuffer bytes
      G_Y      : natural := 11;
      G_XOFF   : natural := 5;
      G_YOFF   : natural := 3;
      G_DBL    : natural := 0;
      G_RUN    : natural := 0
   );
end entity tb_ascal_spr;

architecture sim of tb_ascal_spr is

   constant C_DW   : natural := 128;
   constant C_AW   : natural := 19;
   constant C_MEMW : natural := 65536;
   constant C_BYTES : natural := G_BPP / 8;
   constant C_OW   : natural := G_W;
   constant C_OH   : natural := G_H;

   function fmt return unsigned is
   begin
      if G_BPP = 8 then
         return "010011";
      elsif G_BPP = 16 then
         return "010100";
      end if;
      return "010101";
   end function fmt;
   constant C_FMT : unsigned(5 downto 0) := fmt;   -- (xsim leaves a function call in a port map
                                                   -- at the port's default)

   signal i_clk, o_clk, avl_clk, spr_clk : std_logic := '0';
   signal reset_na : std_logic := '0';

   signal o_r, o_g, o_b : unsigned(7 downto 0);
   signal o_hs, o_vs, o_de : std_logic;

   signal avl_waitrequest   : std_logic := '1';
   signal avl_readdata      : std_logic_vector(C_DW-1 downto 0) := (others => '0');
   signal avl_readdatavalid : std_logic := '0';
   signal avl_burstcount    : std_logic_vector(7 downto 0);
   signal avl_writedata     : std_logic_vector(C_DW-1 downto 0);
   signal avl_address       : std_logic_vector(C_AW-1 downto 0);
   signal avl_write         : std_logic;
   signal avl_read          : std_logic;
   signal avl_byteenable    : std_logic_vector(C_DW/8-1 downto 0);

   signal pal_a   : unsigned(7 downto 0) := (others => '0');
   signal pal_dw  : unsigned(23 downto 0) := (others => '0');
   signal pal_wr  : std_logic := '0';
   signal spr_wr  : std_logic := '0';
   signal spr_a   : unsigned(8 downto 0) := (others => '0');
   signal spr_dw  : unsigned(63 downto 0) := (others => '0');
   signal spr_regs : unsigned(41 downto 0) := (others => '0');
   signal spr_tog : std_logic := '0';

begin

   i_clk   <= not i_clk   after 20 ns;      -- 25 MHz
   o_clk   <= not o_clk   after 5.5555 ns;  -- 90 MHz
   avl_clk <= not avl_clk after 5 ns;       -- 100 MHz
   spr_clk <= not spr_clk after 7.5 ns;     -- 66 MHz (main_clk)

   p_reset : process
   begin
      reset_na <= '0';
      wait for 1 us;
      reset_na <= '1';
      wait;
   end process p_reset;

   -- the palette, the sprite's image and its registers (spr_clk)
   p_setup : process
      variable b : natural;
      variable q : unsigned(63 downto 0);
   begin
      wait until rising_edge(spr_clk);
      for i in 0 to 255 loop
         pal_a  <= to_unsigned(i, 8);
         pal_dw <= to_unsigned(i, 8) & to_unsigned(255 - i, 8) & to_unsigned((3 * i) mod 256, 8);
         pal_wr <= '1';
         wait until rising_edge(spr_clk);
      end loop;
      pal_wr <= '0';
      for a in 0 to 511 loop
         for k in 0 to 7 loop
            b := 8 * a + k;
            q(8 * k + 7 downto 8 * k) := to_unsigned((37 * b + 11 * (b / 16) + 5) mod 256, 8);
         end loop;
         spr_a  <= to_unsigned(a, 9);
         spr_dw <= q;
         spr_wr <= '1';
         wait until rising_edge(spr_clk);
      end loop;
      spr_wr <= '0';
      spr_regs <= to_unsigned(G_SPR, 1) & to_unsigned(G_S128, 1) & to_unsigned(G_X, 12) &
                  to_unsigned(G_Y, 11) & to_unsigned(G_XOFF, 7) & to_unsigned(G_YOFF, 7) &
                  to_unsigned(C_BYTES, 2) & to_unsigned(G_DBL, 1);
      wait until rising_edge(spr_clk);
      spr_tog <= '1';
      wait;
   end process p_setup;

   i_ascal : entity work.ascal
      generic map (
         MASK => x"07", RAMBASE => (others => '0'), RAMSIZE => to_unsigned(2**18, 32),
         INTER => true, HEADER => false, DOWNSCALE => false, DOWNSCALE_NN => true,
         BYTESWAP => true, ADAPTIVE => true, PALETTE => true, PALETTE2 => true, FRAC => 6,
         OHRES => 2048, IHRES => 1024, N_DW => C_DW, N_AW => C_AW, N_BURST => 128,
         SPRITE => true
      )
      port map (
         i_r => x"00", i_g => x"00", i_b => x"00", i_hs => '0', i_vs => '0', i_fl => '0',
         i_de => '0', i_ce => '0', i_clk => i_clk,
         o_r => o_r, o_g => o_g, o_b => o_b, o_hs => o_hs, o_vs => o_vs, o_de => o_de,
         o_vbl => open, o_brd => open, o_vline_frac => open, o_vline_odd => open, o_ce => '1',
         o_clk => o_clk,
         o_border => x"000000",
         o_fb_ena => '1', o_fb_hsize => G_W, o_fb_vsize => G_H, o_fb_format => C_FMT,
         o_fb_base => to_unsigned(G_BASE, 32), o_fb_stride => to_unsigned(G_W * C_BYTES, 14),
         pal1_clk => '0', pal1_dw => (others => '0'), pal1_dr => open, pal1_a => (others => '0'),
         pal1_wr => '0', pal_n => '1',
         pal2_clk => spr_clk, pal2_dw => pal_dw, pal2_dr => open, pal2_a => pal_a,
         pal2_wr => pal_wr,
         spr_clk => spr_clk, spr_wr => spr_wr, spr_a => spr_a, spr_dw => spr_dw,
         spr_regs => spr_regs, spr_tog => spr_tog,
         o_lltune => open,
         iauto => '1', himin => 0, himax => 0, vimin => 0, vimax => 0,
         i_hdmax => open, i_vdmax => open, i_interlaced => open,
         run => '1', freeze => '0', mode => to_unsigned(8, 5),
         htotal => C_OW + 72, hsstart => C_OW + 20, hsend => C_OW + 36, hdisp => C_OW,
         hmin => 0, hmax => C_OW - 1,
         vtotal => C_OH + 48, vsstart => C_OH + 35, vsend => C_OH + 39, vdisp => C_OH + 32,
         vmin => 16, vmax => C_OH + 15,
         format => "01",
         poly_clk => '0', poly_dw => (others => '0'), poly_a => (others => '0'), poly_wr => '0',
         avl_clk => avl_clk, avl_waitrequest => avl_waitrequest, avl_readdata => avl_readdata,
         avl_readdatavalid => avl_readdatavalid, avl_burstcount => avl_burstcount,
         avl_writedata => avl_writedata, avl_address => avl_address, avl_write => avl_write,
         avl_read => avl_read, avl_byteenable => avl_byteenable,
         reset_na => reset_na
      );

   -- the memory: one read burst at a time, f(a) at every byte
   p_mem : process (avl_clk)
      type t_st is (S_IDLE, S_RLAT, S_RDAT);
      variable st   : t_st := S_IDLE;
      variable adr  : natural range 0 to C_MEMW-1;
      variable left : natural range 0 to 255;
      variable cnt  : natural;
      variable w    : std_logic_vector(C_DW-1 downto 0);
      variable a    : natural;
   begin
      if rising_edge(avl_clk) then
         avl_readdatavalid <= '0';
         avl_waitrequest   <= '1';
         case st is
            when S_IDLE =>
               if avl_waitrequest = '0' and avl_read = '1' then
                  adr  := to_integer(unsigned(avl_address)) mod C_MEMW;
                  left := to_integer(unsigned(avl_burstcount));
                  cnt  := 2;
                  st   := S_RLAT;
               else
                  avl_waitrequest <= '0';
               end if;
            when S_RLAT =>
               if cnt <= 1 then
                  st := S_RDAT;
               else
                  cnt := cnt - 1;
               end if;
            when S_RDAT =>
               for k in 0 to C_DW/8-1 loop
                  a := 16 * adr + k;
                  w(8 * k + 7 downto 8 * k) :=
                     std_logic_vector(to_unsigned((7 * a + 13 * (a / 256) + 5 * (a / 4096)) mod 256, 8));
               end loop;
               avl_readdata      <= w;
               avl_readdatavalid <= '1';
               adr  := (adr + 1) mod C_MEMW;
               left := left - 1;
               if left = 0 then
                  st := S_IDLE;
                  avl_waitrequest <= '0';
               end if;
         end case;
         if reset_na = '0' then
            st := S_IDLE;
            avl_readdatavalid <= '0';
            avl_waitrequest   <= '0';
         end if;
      end if;
   end process p_mem;

   -- output frame 3
   p_out : process (o_clk)
      file     f_txt  : text;
      variable opened : boolean := false;
      variable l      : line;
      variable frame  : integer := -1;
      variable vs_d   : std_logic := '0';
      variable de_d   : std_logic := '0';
      constant C_HEX  : string(1 to 16) := "0123456789ABCDEF";
      variable v      : natural;
   begin
      if rising_edge(o_clk) then
         if not opened then
            file_open(f_txt, "ascal_spr_" & integer'image(G_RUN) & ".txt", write_mode);
            opened := true;
         end if;
         if o_vs = '1' and vs_d = '0' then
            frame := frame + 1;
            if frame = 4 then
               file_close(f_txt);
               report "tb_ascal_spr: done, run " & integer'image(G_RUN) severity note;
               std.env.finish;
            end if;
         end if;
         if frame = 3 then
            if o_de = '1' then
               v := to_integer(o_r) * 65536 + to_integer(o_g) * 256 + to_integer(o_b);
               for k in 5 downto 0 loop
                  write(l, C_HEX(((v / 16**k) mod 16) + 1));
               end loop;
               write(l, ' ');
            elsif de_d = '1' then
               writeline(f_txt, l);
            end if;
         end if;
         vs_d := o_vs;
         de_d := o_de;
      end if;
   end process p_out;

end architecture sim;

----------------------------------------------------------------------------------
-- z486 for MEGA65
--
-- MEGA65 main file that contains the whole machine
--
-- * clk.vhd: the PC's 64 MHz clock (also the video clock) and the 24.556 MHz audio clock
-- * CORE/sv/z486_mega65.sv: z486_MiSTer's system.sv and SDRAM backend: CPU, chipset,
--   VGA/ET4000, OPL3/SB, IDE, floppy; system RAM in the R6's 64 MB SDRAM
-- * z486's MiSTer DDR3 port (the boot image and the SVGA framebuffer) in HyperRAM: an address
--   map, a clock crossing (avm_fifo) and a 64 -> 16 bit width reduction (avm_decrease)
-- * the SVGA framebuffer shown by ascal from HyperRAM (M2M-UPSTREAM rtg-framebuffer)
-- * the MEGA65 keyboard as a PS/2 keyboard (pc_keyboard.vhd, ps2_device.vhd)
-- * a mouse on joystick port 1 (an Amiga mouse, or a mouSTer in Amiga mode, F13 the right
--   button; or a 1351, or a mouSTer in C64 mode, with both buttons) as a PS/2 mouse
--   (pc_mouse.vhd, ps2_device.vhd)
-- * the management bus in hardware (pc_mgmt.vhd: CMOS, floppy, hard disk; pc_cdrom.vhd: the
--   CD-ROM drive) and the disks from image files on the SD card (disk_sd.vhd, through the SD
--   host controller's engine port): floppy drives A: and B:, the hard disk on the first IDE
--   channel, the CD-ROM drive (an ISO image) on the second
--
-- Not wired yet: joysticks.
--
-- The entity is the Megamiga fork's MEGA65_Core (M2M-UPSTREAM exceptions: floppy, SDRAM,
-- PMOD, Ethernet pins and the SD engine port are routed into the core), as in pc10-iii.
--
-- Based on the MiSTer2MEGA65 template (sy2002 and MJoergen, 2022), Megamiga's and pc10-iii's
-- mega65.vhd (Johan Smolinski); licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library xpm;
use xpm.vcomponents.all;

library work;
use work.globals.all;
use work.types_pkg.all;
use work.video_modes_pkg.all;

entity MEGA65_Core is
generic (
   G_BOARD : string                                         -- Which platform are we running on.
);
port (
   --------------------------------------------------------------------------------------------------------
   -- QNICE Clock Domain
   --------------------------------------------------------------------------------------------------------

   -- Get QNICE clock from the framework: for the vdrives as well as for RAMs and ROMs
   qnice_clk_i             : in  std_logic;
   qnice_rst_i             : in  std_logic;

   -- Video and audio mode control
   qnice_dvi_o             : out std_logic;              -- 0=HDMI (with sound), 1=DVI (no sound)
   qnice_video_mode_o      : out video_mode_type;        -- Defined in video_modes_pkg.vhd
   qnice_osm_cfg_scaling_o : out std_logic_vector(8 downto 0);
   qnice_scandoubler_o     : out std_logic;              -- 0 = no scandoubler, 1 = scandoubler
   qnice_audio_mute_o      : out std_logic;
   qnice_audio_filter_o    : out std_logic;
   qnice_zoom_crop_o       : out std_logic;
   qnice_ascal_mode_o      : out std_logic_vector(1 downto 0);
   qnice_ascal_polyphase_o : out std_logic;
   qnice_ascal_triplebuf_o : out std_logic;
   qnice_scanlines_o       : out std_logic_vector(1 downto 0);  -- 00 off, 01 smooth, 10 the
                                                                -- MEGA65's rule (crt_post.vhd)
   -- M2M-UPSTREAM crt-post: bits 1..0 the MEGA65's shadow mask (/= 00), bits 3..2 the
   -- brightness (00 x1, 01 x1.25, 10 x1.5),
   -- bit 4 the horizontal filter, bit 5 scanlines a pair of the VGA's lines high
   qnice_crt_o             : out std_logic_vector(5 downto 0);
   -- M2M-UPSTREAM native: bit 24 = the picture unscaled in a 23..12 x 11..0 window
   qnice_native_o          : out std_logic_vector(24 downto 0);
   qnice_retro15kHz_o      : out std_logic;              -- 0 = normal frequency, 1 = retro 15 kHz frequency
   qnice_csync_o           : out std_logic;              -- 0 = normal HS/VS, 1 = Composite Sync

   -- Flip joystick ports
   qnice_flip_joyports_o   : out std_logic;

   -- On-Screen-Menu selections
   qnice_osm_control_i     : in  std_logic_vector(255 downto 0);

   -- QNICE general purpose register
   qnice_gp_reg_i          : in  std_logic_vector(255 downto 0);

   -- Core-specific devices
   qnice_dev_id_i          : in  std_logic_vector(15 downto 0);
   qnice_dev_addr_i        : in  std_logic_vector(27 downto 0);
   qnice_dev_data_i        : in  std_logic_vector(15 downto 0);
   qnice_dev_data_o        : out std_logic_vector(15 downto 0);
   qnice_dev_ce_i          : in  std_logic;
   qnice_dev_we_i          : in  std_logic;
   qnice_dev_wait_o        : out std_logic;

   --------------------------------------------------------------------------------------------------------
   -- HyperRAM Clock Domain
   --------------------------------------------------------------------------------------------------------

   hr_clk_i                : in  std_logic;
   hr_rst_i                : in  std_logic;
   hr_core_write_o         : out std_logic;
   hr_core_read_o          : out std_logic;
   hr_core_address_o       : out std_logic_vector(31 downto 0);
   hr_core_writedata_o     : out std_logic_vector(15 downto 0);
   hr_core_byteenable_o    : out std_logic_vector( 1 downto 0);
   hr_core_burstcount_o    : out std_logic_vector( 7 downto 0);
   hr_core_readdata_i      : in  std_logic_vector(15 downto 0);
   hr_core_readdatavalid_i : in  std_logic;
   hr_core_waitrequest_i   : in  std_logic;
   hr_high_i               : in  std_logic;  -- Core is too fast
   hr_low_i                : in  std_logic;  -- Core is too slow

   --------------------------------------------------------------------------------------------------------
   -- Video Clock Domain
   --------------------------------------------------------------------------------------------------------

   video_clk_o             : out std_logic;
   video_rst_o             : out std_logic;
   video_ce_o              : out std_logic;
   video_ce_ovl_o          : out std_logic;
   video_red_o             : out std_logic_vector(7 downto 0);
   video_green_o           : out std_logic_vector(7 downto 0);
   video_blue_o            : out std_logic_vector(7 downto 0);
   video_vs_o              : out std_logic;
   video_hs_o              : out std_logic;
   video_hblank_o          : out std_logic;
   video_vblank_o          : out std_logic;
   video_fl_o              : out std_logic;  -- interlace field flag for ascal weave deinterlacing
   -- M2M-UPSTREAM vga-polarity: the VGA connector's sync polarity as the PC's VGA sets it
   -- (bit 0 HSYNC, bit 1 VSYNC; 1 = negative). video_hs_o/video_vs_o stay active-high.
   video_vga_pol_o         : out std_logic_vector(1 downto 0);

   -- M2M-UPSTREAM rtg-framebuffer (Megamiga 2026-10-09): the RTG graphics card - ascal shows
   -- the framebuffer in HyperRAM instead of the Amiga picture while fb_ena_o = '1' (HDMI only:
   -- the analog output keeps the Amiga picture). Core clock domain, slowly changing.
   fb_ena_o                : out std_logic;
   fb_hsize_o              : out std_logic_vector(11 downto 0);
   fb_vsize_o              : out std_logic_vector(11 downto 0);
   fb_format_o             : out std_logic_vector( 5 downto 0);
   fb_base_o               : out std_logic_vector(31 downto 0);  -- HyperRAM byte address
   fb_stride_o             : out std_logic_vector(13 downto 0);
   fb_pal_clk_o            : out std_logic;
   fb_pal_a_o              : out std_logic_vector( 7 downto 0);
   fb_pal_dw_o             : out std_logic_vector(23 downto 0);
   fb_pal_wr_o             : out std_logic;
   -- M2M-UPSTREAM w32-sprite: the ET4000/W32i's hardware cursor over the framebuffer picture
   -- (z486_mega65.sv's w32_sprite, ascal's spr_*), fb_pal_clk_o's domain: the image RAM's writes
   -- and the register bundle, stable whenever fb_spr_tog_o changes
   fb_spr_wr_o             : out std_logic;
   fb_spr_a_o              : out std_logic_vector( 8 downto 0);
   fb_spr_dw_o             : out std_logic_vector(63 downto 0);
   fb_spr_regs_o           : out std_logic_vector(41 downto 0);
   fb_spr_tog_o            : out std_logic;
   -- M2M-UPSTREAM scaler-16bpp: the scaler keeps the core picture at 16bpp 565 instead of
   -- 24bpp (z486_mega65.sv: pictures wider than 720 pixels, for the HyperRAM's bandwidth).
   -- Core clock domain (= the video clock), slowly changing.
   video_16bpp_o           : out std_logic;
   fb_pal_dr_i             : in  std_logic_vector(23 downto 0) := (others => '0');

   --------------------------------------------------------------------------------------------------------
   -- Core Clock Domain
   --------------------------------------------------------------------------------------------------------

   clk_i                   : in  std_logic;              -- 100 MHz clock

   -- Share clock and reset with the framework
   main_clk_o              : out std_logic;              -- the PC's 28.63636 MHz clock
   main_rst_o              : out std_logic;              -- CORE's reset, synchronized

   -- M2M's reset manager provides 2 signals:
   --    m2m:   Reset the whole machine: Core and Framework
   --    core:  Only reset the core
   main_reset_m2m_i        : in  std_logic;
   main_reset_core_i       : in  std_logic;

   main_pause_core_i       : in  std_logic;

   -- On-Screen-Menu selections
   main_osm_control_i      : in  std_logic_vector(255 downto 0);

   -- QNICE general purpose register converted to main clock domain
   main_qnice_gp_reg_i     : in  std_logic_vector(255 downto 0);

   -- Audio output (Signed PCM)
   main_audio_left_o       : out signed(15 downto 0);
   main_audio_right_o      : out signed(15 downto 0);

   -- M2M Keyboard interface (incl. power led and drive led)
   main_kb_key_num_i       : in  integer range 0 to 79;  -- cycles through all MEGA65 keys
   main_kb_key_pressed_n_i : in  std_logic;              -- low active: debounced feedback: is kb_key_num_i pressed right now?
   main_kb_key_raw_n_i     : in  std_logic;              -- the same, also while the OSM is open (M2M osm-hotkey)
   main_power_led_o        : out std_logic;
   main_power_led_col_o    : out std_logic_vector(23 downto 0);
   main_drive_led_o        : out std_logic;
   main_drive_led_col_o    : out std_logic_vector(23 downto 0);

   -- OSM-open key selection (issue #8): the core decodes the "OSM: %s" radio and
   -- tells the framework's m2m_keyb which key(s) drive the menu-open bit
   -- (qnice_keys bit 7). Threaded core->framework->m2m_keyb, exactly like video_fl_o.
   osm_key_a_o             : out integer range 0 to 79;
   osm_key_b_o             : out integer range 0 to 79;
   osm_combo_o             : out std_logic;
   -- Megamiga (M2M-UPSTREAM osm-hotkey): '1' = the menu key must not open the menu now
   -- (CTRL+MEGA are held: CTRL+MEGA+HELP is the cartridge's freeze button)
   osm_block_o             : out std_logic;

   -- Joysticks and paddles input
   main_joy_1_up_n_i       : in  std_logic;
   main_joy_1_down_n_i     : in  std_logic;
   main_joy_1_left_n_i     : in  std_logic;
   main_joy_1_right_n_i    : in  std_logic;
   main_joy_1_fire_n_i     : in  std_logic;
   main_joy_1_up_n_o       : out std_logic;
   main_joy_1_down_n_o     : out std_logic;
   main_joy_1_left_n_o     : out std_logic;
   main_joy_1_right_n_o    : out std_logic;
   main_joy_1_fire_n_o     : out std_logic;
   main_joy_2_up_n_i       : in  std_logic;
   main_joy_2_down_n_i     : in  std_logic;
   main_joy_2_left_n_i     : in  std_logic;
   main_joy_2_right_n_i    : in  std_logic;
   main_joy_2_fire_n_i     : in  std_logic;
   main_joy_2_up_n_o       : out std_logic;
   main_joy_2_down_n_o     : out std_logic;
   main_joy_2_left_n_o     : out std_logic;
   main_joy_2_right_n_o    : out std_logic;
   main_joy_2_fire_n_o     : out std_logic;

   main_pot1_x_i           : in  std_logic_vector(7 downto 0);
   main_pot1_y_i           : in  std_logic_vector(7 downto 0);
   main_pot2_x_i           : in  std_logic_vector(7 downto 0);
   main_pot2_y_i           : in  std_logic_vector(7 downto 0);
   main_rtc_i              : in  std_logic_vector(64 downto 0);

   -- CBM-488/IEC serial port
   iec_reset_n_o           : out std_logic;
   iec_atn_n_o             : out std_logic;
   iec_clk_en_o            : out std_logic;
   iec_clk_n_i             : in  std_logic;
   iec_clk_n_o             : out std_logic;
   iec_data_en_o           : out std_logic;
   iec_data_n_i            : in  std_logic;
   iec_data_n_o            : out std_logic;
   iec_srq_en_o            : out std_logic;
   iec_srq_n_i             : in  std_logic;
   iec_srq_n_o             : out std_logic;

   -- MEGA65 internal floppy drive (Hardware Floppy feature): the 34-pin
   -- connector, threaded as plain wires from the board tops (M2M-UPSTREAM
   -- floppy-pins; the C64MEGA65 issue-#90 pattern). All active low. Drive B
   -- (f_motorb/f_selectb) stays tied '1' at the top level; the WRITE pins
   -- f_wdata/f_wgate are driven by physical_fdd_writer since WIP-V2-A9.
   f_wdata_o               : out std_logic;
   f_wgate_o               : out std_logic;
   f_motora_o              : out std_logic;
   f_selecta_o             : out std_logic;
   f_side1_o               : out std_logic;
   f_stepdir_o             : out std_logic;
   f_step_o                : out std_logic;
   f_density_o             : out std_logic;
   f_index_i               : in  std_logic;
   f_track0_i              : in  std_logic;
   f_writeprotect_i        : in  std_logic;
   f_rdata_i               : in  std_logic;
   f_diskchanged_i         : in  std_logic;

   -- SDRAM (R4/R5/R6 only: IS42S16320F, 32M x 16): the 8 MB Zorro II Fast RAM,
   -- threaded as plain wires from the board tops (M2M-UPSTREAM sdram-pins, the
   -- floppy-pins pattern). The R3 top has no SDRAM and leaves these unconnected;
   -- the R3 build then also ignores the Fast RAM menu bit (see C_HAS_SDRAM).
   sdram_clk_o             : out   std_logic;
   sdram_cke_o             : out   std_logic;
   sdram_ras_n_o           : out   std_logic;
   sdram_cas_n_o           : out   std_logic;
   sdram_we_n_o            : out   std_logic;
   sdram_cs_n_o            : out   std_logic;
   sdram_ba_o              : out   std_logic_vector(1 downto 0);
   sdram_a_o               : out   std_logic_vector(12 downto 0);
   sdram_dqml_o            : out   std_logic;
   sdram_dqmh_o            : out   std_logic;
   sdram_dq_io             : inout std_logic_vector(15 downto 0);

   -- PMOD headers (R4/R5/R6 only): the Amiga serial port on PMOD1, threaded as
   -- plain wires from the board tops (M2M-UPSTREAM pmod-pins, the floppy-pins
   -- pattern). All pins stay high-Z and both headers unpowered unless the
   -- "Serial port on PMOD" menu item is on. The R3 top leaves these unconnected.
   p1lo_io                 : inout std_logic_vector(3 downto 0);
   p1hi_io                 : inout std_logic_vector(3 downto 0);
   p2lo_io                 : inout std_logic_vector(3 downto 0);
   p2hi_io                 : inout std_logic_vector(3 downto 0);
   pmod1_en_o              : out   std_logic;
   pmod2_en_o              : out   std_logic;

   -- Ethernet PHY KSZ8081 (R4/R5/R6 only): the network card (eth_card.vhd), threaded as plain
   -- wires from the board tops (M2M-UPSTREAM eth-pins, the floppy-pins pattern). The R3 top
   -- leaves these unconnected.
   eth_clock_o             : out   std_logic;
   eth_led2_o              : out   std_logic;
   eth_mdc_o               : out   std_logic;
   eth_mdio_io             : inout std_logic;
   eth_reset_o             : out   std_logic;
   eth_rxd_i               : in    std_logic_vector(1 downto 0) := "00";
   eth_rxdv_i              : in    std_logic := '0';
   eth_rxer_i              : in    std_logic := '0';
   eth_txd_o               : out   std_logic_vector(1 downto 0);
   eth_txen_o              : out   std_logic;

   -- The engine port of the SD host controller (M2M-UPSTREAM sd-host, sdhost_pkg; QNICE
   -- clock domain): the IDE board's sector engine streams HDF sectors through it
   sd_eng_i                : in    std_logic_vector(63 downto 0) := (others => '0');
   sd_eng_o                : out   std_logic_vector(75 downto 0);

   -- C64 Expansion Port (aka Cartridge Port)
   cart_en_o               : out std_logic;  -- Enable port, active high
   cart_phi2_o             : out std_logic;
   cart_dotclock_o         : out std_logic;
   cart_dma_i              : in  std_logic;
   cart_reset_oe_o         : out std_logic;
   cart_reset_i            : in  std_logic;
   cart_reset_o            : out std_logic;
   cart_game_oe_o          : out std_logic;
   cart_game_i             : in  std_logic;
   cart_game_o             : out std_logic;
   cart_exrom_oe_o         : out std_logic;
   cart_exrom_i            : in  std_logic;
   cart_exrom_o            : out std_logic;
   cart_nmi_oe_o           : out std_logic;
   cart_nmi_i              : in  std_logic;
   cart_nmi_o              : out std_logic;
   cart_irq_oe_o           : out std_logic;
   cart_irq_i              : in  std_logic;
   cart_irq_o              : out std_logic;
   cart_roml_oe_o          : out std_logic;
   cart_roml_i             : in  std_logic;
   cart_roml_o             : out std_logic;
   cart_romh_oe_o          : out std_logic;
   cart_romh_i             : in  std_logic;
   cart_romh_o             : out std_logic;
   cart_ctrl_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_ba_i               : in  std_logic;
   cart_rw_i               : in  std_logic;
   cart_io1_i              : in  std_logic;
   cart_io2_i              : in  std_logic;
   cart_ba_o               : out std_logic;
   cart_rw_o               : out std_logic;
   cart_io1_o              : out std_logic;
   cart_io2_o              : out std_logic;
   cart_addr_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_a_i                : in  unsigned(15 downto 0);
   cart_a_o                : out unsigned(15 downto 0);
   cart_data_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_d_i                : in  unsigned( 7 downto 0);
   cart_d_o                : out unsigned( 7 downto 0)
);
end entity MEGA65_Core;

architecture synthesis of MEGA65_Core is

---------------------------------------------------------------------------------------------
-- OSM menu bits (= line numbers of OPTM_ITEMS in config.vhd; keep single-line, make_rom.sh
-- scrapes them into osm_const.asm as PC_OSM_*)
---------------------------------------------------------------------------------------------

constant C_MENU_FDD_A          : natural := 2;   -- manual load 0 (m2m-rom.asm DISK_PREP)
constant C_MENU_FDD_B          : natural := 3;   -- manual load 1
constant C_MENU_INT_OFF       : natural := 7;   -- the internal floppy drive idle (the default),
constant C_MENU_INT_SND       : natural := 8;   -- drive sounds (only with real speed),
constant C_MENU_INT_A         : natural := 9;   -- the PC's A:,
constant C_MENU_INT_B         : natural := 10;  -- or its B:
constant C_MENU_HDD            : natural := 13;  -- manual load 2
constant C_MENU_CD            : natural := 14;  -- manual load 3
constant C_MENU_REAL_SPEED    : natural := 15;  -- the floppy images at a real drive's speed
constant C_MENU_BOOT_CD       : natural := 20;  -- boot: CD-ROM, then hard disk (19: floppy, then
constant C_MENU_BOOT_HDD      : natural := 21;  -- hard disk, the default); hard disk only
constant C_MENU_HDMI_720P     : natural := 28;
constant C_MENU_HDMI_640      : natural := 29;  -- 640x480 60 Hz
constant C_MENU_HDMI_480P     : natural := 30;
constant C_MENU_HDMI_576P     : natural := 31;  -- 576p 50 Hz (720x576, 4:3)
constant C_MENU_HDMI_800      : natural := 32;
constant C_MENU_HDMI_1024     : natural := 33;
constant C_MENU_HDMI_960      : natural := 34;  -- M2M-UPSTREAM sxga-mode: 1280x960
constant C_MENU_HDMI_1280     : natural := 35;  -- M2M-UPSTREAM sxga-mode
constant C_MENU_HDMI_NATIVE   : natural := 36;  -- M2M-UPSTREAM native: the PC's own resolution
constant C_MENU_FLT_SMOOTH    : natural := 43;  -- (42: Sharp, the default)
constant C_MENU_FLT_PIXELS    : natural := 44;
constant C_MENU_CRT_M65       : natural := 51;  -- CRT: the MEGA65 core's look (50: off, the default)
constant C_MENU_CRT_MASK      : natural := 52;  -- CRT: the MEGA65's look with its shadow mask
constant C_MENU_CRT_B25       : natural := 57;  -- CRT brightness: x1.25 (56: normal, the default)
constant C_MENU_CRT_B50       : natural := 58;  -- CRT brightness: x1.5
constant C_MENU_CRT_PAIRS     : natural := 63;  -- CRT: SVGA scanlines in pairs (62: single, the default)
constant C_MENU_RF_ORIG       : natural := 70;  -- the VGA's own refresh (69: 60 Hz, the default)
constant C_MENU_JOY_P5        : natural := 77;  -- the game port's fire 2 on pin 5 (76: pin 9)
constant C_MENU_JOY_OFF       : natural := 78;  -- no joystick on the game port (201h reads FFh)
constant C_MENU_JOY_COUNT     : natural := 83;  -- the game port counts reads (82: timed, the default)
constant C_MENU_JOY_RAMP      : natural := 88;  -- the axes from the ramp, 0.35 s (87: Digital, the default)
constant C_MENU_JOY_RAMP_SLOW : natural := 89;  -- the axes from the ramp, 0.7 s
constant C_MENU_JOY_SNAP      : natural := 91;  -- with a ramp: back to centre at once (default off)
constant C_MENU_MOUSE_15      : natural := 98;  -- Mouse speed: 1.5 times (97: 1, the default)
constant C_MENU_MOUSE_2       : natural := 99;  -- Mouse speed: 2 times
constant C_MENU_MOUSE_3       : natural := 100; -- Mouse speed: 3 times
constant C_MENU_SND_SB        : natural := 106; -- Sound: the SB16 alone (no MT-32)
constant C_MENU_SND_MT32      : natural := 107; -- Sound: the MT-32 alone (108: both, the default)
constant C_MENU_SB_MIXRST     : natural := 109; -- momentary: the SB16 mixer to its reset levels
constant C_MENU_MT32M_CM      : natural := 113; -- MT-32 model: the CM-32L (112: the MT-32, the default)
constant C_MENU_MT32O_AUTH    : natural := 118; -- MT-32 output: the real DAC's bit order (117: clean, the default)
constant C_MENU_MT32V_FULL    : natural := 122; -- MT-32 volume: full (123: -6 dB, the default)
constant C_MENU_MT32V_12      : natural := 124; -- MT-32 volume: -12 dB
constant C_MENU_NET           : natural := 127; -- the NE2000 and the Ethernet port (default off)
constant C_MENU_W32           : natural := 128; -- the VGA is an ET4000/W32i (default on; CORE/sv/w32)
constant C_MENU_RESET         : natural := 131; -- momentary: m2m-rom.asm resets through the CSR

-- The internal floppy drive as a PC drive writes (fdd_phys.vhd); false: a read-only build
constant C_FDD_WRITE          : boolean := true;

-- The R6's SDRAM (IS42S16320F, 32M x 16): z486's 64 MB size code
constant C_RAM_SIZE           : std_logic_vector(1 downto 0) := "10";

---------------------------------------------------------------------------------------------
-- Clocks and resets
---------------------------------------------------------------------------------------------

signal main_clk               : std_logic;
signal main_rst               : std_logic;
signal video_clk              : std_logic;
signal video_rst              : std_logic;
signal audio_clk              : std_logic;
signal mt32_clk               : std_logic;   -- 47.143 MHz: the MT-32's CPU (clk.vhd CLKOUT3)
signal main_pc_reset          : std_logic;
signal main_pc_reset_d        : std_logic := '0';
signal main_led_hd            : natural range 0 to CORE_CLK_SPEED / 25 := 0;   -- drive LED hold
signal main_led_fd            : natural range 0 to CORE_CLK_SPEED / 25 := 0;
signal main_led_req_d         : std_logic := '0';                  -- main_disk_req a clock ago
signal main_rtc_sync          : std_logic := '0';   -- the PC restarts: its CMOS time again
signal main_hr_rst            : std_logic;
signal main_cpu_slow          : std_logic := '0';
signal main_mt32_vol          : std_logic_vector(1 downto 0);    -- the menu's MT-32 volume: dB / 6
signal main_mixrst_d          : std_logic := '0';                -- "Reset mixer levels" a clock ago
signal main_sb_mixrst         : std_logic := '0';                -- its rising edge: one clock
-- The MT-32's ROMs from QNICE (C_DEV_PC_MT32): one word per write through an async FIFO into
-- main_clk ({crom, address, data}), then CTL 0x0056 bit 0 (they are in)
signal qnice_mt32_push        : std_logic := '0';
signal qnice_mt32_done        : std_logic := '0';   -- this write is in the FIFO
signal qnice_mt32_din         : std_logic_vector(35 downto 0) := (others => '0');
signal qnice_mt32_full        : std_logic;
signal qnice_mt32_sel         : std_logic;
signal qnice_mt32_ok          : std_logic := '0';
signal main_mt32_ok           : std_logic;
signal qnice_mt32_cm          : std_logic := '0';   -- CTL 0x0056 bit 1: the CM-32L
signal main_mt32_cm           : std_logic;
signal qnice_mt32_sfx         : std_logic := '0';   -- CTL 0x0056 bit 2: its effects in HyperRAM
signal main_mt32_sfx          : std_logic;
-- the MT-32's HyperRAM reads (the CM-32L's sound effects, mt32_hrarb.vhd; main_clk)
signal main_mt32_hr_req       : std_logic;
signal main_mt32_hr_addr      : std_logic_vector(19 downto 0);
signal main_mt32_hr_acc       : std_logic;
signal main_mt32_hr_val       : std_logic;
signal main_mt32_hr_data      : std_logic_vector(63 downto 0);
signal mt32_diag              : std_logic_vector(31 downto 0);   -- frames repeated, ticks dropped
signal qnice_mt32_diag        : std_logic_vector(31 downto 0);
signal main_mt32_dout         : std_logic_vector(35 downto 0);
signal main_mt32_empty        : std_logic;
signal main_mt32_ready        : std_logic;
signal main_mt32_take         : std_logic;
-- The Ethernet port (eth_port.vhd) behind the NE2000 (ne2000_z486.sv in system.sv): its
-- streams and its clock (eth_clk50, its own MMCM)
signal eth_clk50              : std_logic;
signal eth_rst50              : std_logic;
signal eth_mac                : std_logic_vector(47 downto 0);   -- from the DNA, quasi-static
signal eth_link               : std_logic_vector(2 downto 0);
signal eth_mdio_out           : std_logic;
signal eth_mdio_oe            : std_logic;
signal eth_rx_start           : std_logic;
signal eth_rx_valid           : std_logic;
signal eth_rx_byte            : std_logic_vector(7 downto 0);
signal eth_rx_end             : std_logic;
signal eth_rx_ok              : std_logic;
signal eth_tx_start           : std_logic;
signal eth_tx_len             : std_logic_vector(10 downto 0);
signal eth_tx_addr_u          : unsigned(10 downto 0);
signal eth_tx_addr            : std_logic_vector(10 downto 0);
signal eth_tx_data            : std_logic_vector(7 downto 0);
signal eth_tx_busy            : std_logic;
signal main_joy_dig           : std_logic_vector(7 downto 0);    -- the game port's joystick
signal main_joy_ana           : std_logic_vector(15 downto 0);   -- its axes from the ramp, {y, x}
signal main_joy_ramp_on       : std_logic;
signal main_joy_dirs          : std_logic_vector(3 downto 0);
signal main_joy_b2            : std_logic := '0';
signal main_joy_b3            : std_logic := '0';
-- port 2's fire and directions (4: fire, 3: up, 2: down, 1: left, 0: right; '1' = pressed),
-- debounced in p_main_joy: a line's new state counts once it has held C_JOY_DEB_MS ms
constant C_JOY_DEB_MS         : natural := 5;
type t_joy_cnt is array (0 to 4) of natural range 0 to C_JOY_DEB_MS - 1;
signal main_joy_ms_div        : natural range 0 to CORE_CLK_SPEED / 1000 - 1 := 0;
signal main_joy_ms            : std_logic := '0';
signal main_joy_raw           : std_logic_vector(4 downto 0) := (others => '0');
signal main_joy_deb           : std_logic_vector(4 downto 0) := (others => '0');
signal main_joy_cnt           : t_joy_cnt := (others => 0);
signal main_ddram_rst         : std_logic;
signal main_pc_roms_ok        : std_logic_vector(1 downto 0);
signal qnice_pc_roms_ok       : std_logic_vector(1 downto 0) := "00";

-- The SDRAM clock (clk.vhd) and its phase, set from QNICE (C_DEV_PC_CTL, address 1)
signal main_sdram_clk         : std_logic;
signal qnice_sdram_ps_target  : std_logic_vector(15 downto 0) := (others => '0');
signal qnice_l2_on            : std_logic_vector(1 downto 0) := "11";  -- 0: the L2 (guest_l2.sv), 1: z486's L1
signal qnice_fast_off         : std_logic_vector(7 downto 0) := x"00"; -- z486's fast paths off, one per bit
signal main_fast_off          : std_logic_vector(7 downto 0);
signal qnice_wc_off           : std_logic_vector(0 downto 0) := "0"; -- framebuffer stores one by one (main_memory.sv)
signal main_wc_off            : std_logic_vector(0 downto 0);
signal qnice_rb_off           : std_logic_vector(0 downto 0) := "0"; -- framebuffer reads one by one (main_memory.sv)
signal main_rb_off            : std_logic_vector(0 downto 0);
-- the PC memory window (pc_memwin.vhd, z486_mega65.sv's pcmem_port.sv; qmon.py mem)
signal qnice_memwin_sel_w     : std_logic;
signal qnice_memwin_sel_b     : std_logic;
signal qnice_memwin_data      : std_logic_vector(15 downto 0);
signal qnice_memwin_wait      : std_logic;
signal qnice_memwin_wr_en     : std_logic := '0';                -- C_DEV_PC_CTL 0x005E bit 0
signal qnice_memwin_clr       : std_logic := '0';                -- a write to 0x005E (a clock)
signal qnice_memwin_flags     : std_logic_vector(4 downto 0);
signal qnice_memwin_seq       : std_logic_vector(2 downto 0);
signal qnice_memwin_recov     : std_logic;
signal main_memwin_req        : std_logic_vector(47 downto 0);
signal main_memwin_echo       : std_logic_vector(20 downto 0);
signal main_fb_rd             : std_logic;                      -- a CPU read of the framebuffer (a clock)
signal main_rb_fill           : std_logic;                      -- a read-buffer burst (a clock)
signal main_vram_rd_cnt       : unsigned(31 downto 0) := (others => '0');
signal main_vram_fill_cnt     : unsigned(31 downto 0) := (others => '0');
signal main_dbg_vram          : std_logic_vector(63 downto 0) := (others => '0');
signal qnice_dbg_vram         : std_logic_vector(63 downto 0);
signal main_l2_on             : std_logic_vector(1 downto 0);
signal qnice_hr_gap           : std_logic_vector(7 downto 0) := x"1D";  -- pc_mgmt's hr_gap_i (C_DEV_PC_CTL 0x0053)
signal main_hr_gap            : std_logic_vector(7 downto 0);
signal main_l2_hits           : std_logic_vector(31 downto 0);
signal main_l2_misses         : std_logic_vector(31 downto 0);
signal sdram_ps_pos           : std_logic_vector(15 downto 0);  -- clk_i
signal qnice_sdram_ps_pos     : std_logic_vector(15 downto 0);
signal qnice_xadc             : std_logic_vector(15 downto 0);   -- xadc_mon.vhd's value

---------------------------------------------------------------------------------------------
-- Debug (C_DEV_PC_CTL): the PC's boot and POST state, CS:EIP, and a log of its debug port
---------------------------------------------------------------------------------------------

signal main_dbg_boot_stage    : std_logic_vector(2 downto 0);
signal main_dbg_bios_loaded   : std_logic;
signal main_dbg_vga_checked   : std_logic;
signal main_dbg_vga_bad       : std_logic;
signal main_dbg_first_instr   : std_logic;
signal main_dbg_post_code     : std_logic_vector(7 downto 0);
signal main_vga_dbl           : std_logic;                       -- the VGA repeats each row
signal qnice_vga_dbl          : std_logic_vector(1 downto 0);    -- 0: main_vga_dbl, 1: main_fb_en
                                                                  -- (crt_post's TV scanlines)
signal main_dbg_post_write    : std_logic;
signal main_dbg_cpu_pe        : std_logic;
signal main_dbg_cpu_cs        : std_logic_vector(15 downto 0);
signal main_dbg_cpu_eip       : std_logic_vector(31 downto 0);
signal main_dbg_log_byte      : std_logic_vector(7 downto 0);
signal main_dbg_log_we        : std_logic;
signal main_dbg_mem_busy      : std_logic;
signal main_dbg_io_rd         : std_logic_vector(23 downto 0);   -- the last I/O read: port, byte
signal main_dbg_io_wr         : std_logic_vector(23 downto 0);   -- the last I/O write
signal main_vga_pol           : std_logic_vector(1 downto 0) := "00";  -- VSYNC, HSYNC negative
signal main_dbg_sb_req        : std_logic_vector(1 downto 0);    -- the SB's DMA requests
signal main_dbg_sb_irq        : std_logic;
signal main_dbg_io_rd_stb     : std_logic;                       -- main_dbg_io_rd/wr are new
signal main_dbg_io_wr_stb     : std_logic;
signal main_dbg_sb_cmd_wait   : std_logic;                       -- a DSP DMA command held back
signal main_dbg_sb_smp_stb    : std_logic;                       -- a DSP DMA output sample:
signal main_dbg_sb_smp_dif    : std_logic_vector(15 downto 0);   -- its jump from the last one
signal main_dbg_sb_smp_pos    : std_logic_vector(15 downto 0);   -- its index in the block
signal main_dbg_sb_out_stb    : std_logic;                       -- the DSP's output changed:
signal main_dbg_sb_out_dif    : std_logic_vector(15 downto 0);   -- by how much,
signal main_dbg_sb_out_why    : std_logic_vector(1 downto 0);    -- for what
signal main_dbg_pic           : std_logic_vector(47 downto 0);   -- the PICs' IRR, ISR, IMR
signal main_dbg_irq           : std_logic_vector(15 downto 0);   -- the IRQ lines into them
signal mt32_dbg               : std_logic_vector(15 downto 0);   -- the MT-32's state (mt32_clk)
signal qnice_dbg_mt32         : std_logic_vector(15 downto 0);
signal main_dbg_w32           : std_logic_vector(31 downto 0);   -- the W32i: CR30, CR36, depth, window
signal qnice_dbg_w32          : std_logic_vector(31 downto 0);
signal main_dbg_ps2           : std_logic_vector(15 downto 0);   -- the 8042's state
signal main_dbg_ps2_fifo      : std_logic_vector(15 downto 0);   -- its FIFOs' bytes
signal main_dbg_inta_bad      : std_logic_vector(15 downto 0);   -- INTAs acknowledged otherwise
signal main_dbg_inta_last     : std_logic_vector(15 downto 0);   -- the last: CPU's, PIC's vector

-- The DMA and Sound Blaster I/O trace (p_main_iot)
signal main_iot_div           : natural range 0 to CORE_CLK_SPEED / 1_000_000 - 1 := 0;
signal main_iot_tick          : std_logic := '0';                -- a microsecond
signal main_iot_us            : unsigned(31 downto 0) := (others => '0');
signal main_iot_cnt           : unsigned(15 downto 0) := (others => '0');  -- entries written
signal main_iot_full          : std_logic := '0';                -- 1024 or more
signal main_iot_run           : std_logic := '1';
signal main_iot_we            : std_logic := '0';
signal main_iot_entry         : std_logic_vector(63 downto 0) := (others => '0');
signal main_iot_last_rd       : std_logic_vector(23 downto 0) := (others => '1');
signal main_iot_irq_d         : std_logic := '0';
signal main_iot_irq_p         : std_logic := '0';
signal main_iot_req_d         : std_logic_vector(1 downto 0) := "00";
signal main_iot_wait          : unsigned(15 downto 0) := (others => '0');  -- us the request is up
signal main_iot_stall         : unsigned(15 downto 0) := (others => '0');
signal main_iot_stall_req     : std_logic_vector(1 downto 0) := "00";
signal main_iot_stall_p       : std_logic := '0';
signal main_iot_freeze_p      : std_logic := '0';
signal main_iot_imr           : std_logic_vector(7 downto 0) := x"FF";  -- the last write to 21
signal main_iot_imr2          : std_logic_vector(7 downto 0) := x"FF";  -- and to A1
signal main_iot_gl_d          : std_logic_vector(15 downto 0) := (others => '0');  -- MPU mode:
signal main_iot_gl_p          : std_logic_vector(15 downto 0) := (others => '0');  -- IRQ changes
signal main_iot_cwait         : unsigned(15 downto 0) := (others => '0');  -- us a command waits
signal main_iot_cdef          : unsigned(15 downto 0) := (others => '0');
signal main_iot_cdef_p        : std_logic := '0';
signal main_iot_clong_p       : std_logic := '0';
signal main_iot_jump_p        : std_logic := '0';
signal main_iot_jump          : std_logic_vector(7 downto 0) := (others => '0');
signal main_iot_jpos          : std_logic_vector(15 downto 0) := (others => '0');
signal main_iot_ojump_p       : std_logic := '0';                 -- the DSP's output jumped:
signal main_iot_ojump         : std_logic_vector(7 downto 0) := (others => '0');  -- by this,
signal main_iot_owhy          : std_logic_vector(1 downto 0) := (others => '0');  -- for this
-- 7..0 changed: start again, 8: stop at a 1 ms wait, 9: stop now, 10: the Sound Blaster's
-- stalled-transfer fix off (sound_dsp.v's dma_take_starved), 11: stop when full, 19..12: the
-- smallest sample jump logged, in 256ths (default 0x40, a quarter of the full range), 20: the
-- PIC's vector hold from the first INTA off (pic_inta_bridge.sv's vector_hold), 22..21: a 1351
-- mouse's y and x reversed (pc_mouse.vhd's flip_i), 23: its x and y swapped (main_m1351_x),
-- 24: the Sound Blaster DSP's output stage off (z486_mega65.sv's sb_soft), 25: the trace
-- quiet: no DMA flip-flop clears (0Ch, D8h) or DMA status reads (08h, D0h), which a driver
-- polling its position writes and reads every few hundred microseconds, 26: the timer too,
-- 27: the MPU mode (its ports, the IRQ lines; not the timer's, keyboard's and mouse's IRQs)
signal main_iot_arm           : std_logic_vector(27 downto 0);
signal main_iot_arm_d         : std_logic_vector(27 downto 0) := (others => '0');
signal main_iot_stat          : std_logic_vector(17 downto 0);
signal qnice_iot_arm          : std_logic_vector(27 downto 0) := x"0040000";
signal qnice_iot_stat         : std_logic_vector(17 downto 0);
signal qnice_iot_q            : std_logic_vector(63 downto 0);

signal main_dbg_tick          : unsigned(19 downto 0) := (others => '0');
signal main_dbg_post_cnt      : unsigned(7 downto 0) := (others => '0');
signal main_dbg_log_cnt       : unsigned(15 downto 0) := (others => '0');
signal main_dbg_vs_cnt        : unsigned(15 downto 0) := (others => '0');
signal main_dbg_snap_cnt      : unsigned(15 downto 0) := (others => '0');
signal main_dbg_vs_d          : std_logic := '0';
signal main_dbg_post_last     : std_logic_vector(7 downto 0) := x"00";
signal main_dbg_post_new      : std_logic;
signal main_dbg_snap          : std_logic_vector(255 downto 0) := (others => '0');
signal qnice_dbg_snap         : std_logic_vector(255 downto 0);
signal main_dbg_snap2         : std_logic_vector(255 downto 0) := (others => '0');  -- PICs, 8042
signal qnice_dbg_snap2        : std_logic_vector(255 downto 0);
signal main_dbg_log_wr        : std_logic;
signal main_dbg_log_entry     : std_logic_vector(11 downto 0);
signal qnice_dbg_log_q        : std_logic_vector(11 downto 0);
-- the CD-ROM drive (pc_cdrom.vhd): its track table (C_DEV_PC_CDTOC), its audio and status
signal main_cd_tab_addr       : std_logic_vector(11 downto 0);
signal main_cd_tab_q          : std_logic_vector(15 downto 0);
signal main_cd_l              : std_logic_vector(15 downto 0);
signal main_cd_r              : std_logic_vector(15 downto 0);
signal main_cd_stat           : std_logic_vector(63 downto 0);
signal qnice_cd_stat          : std_logic_vector(63 downto 0);
signal qnice_cdtoc_q          : std_logic_vector(15 downto 0);
signal qnice_cdtoc_we         : std_logic;
-- the IDE trace (pc_mgmt.vhd, pc_cdrom.vhd): sequence number, milliseconds, the event
signal main_tr_we             : std_logic;
signal main_tr_d              : std_logic_vector(63 downto 0);
signal main_tr_seq            : unsigned(15 downto 0) := (others => '0');
signal main_tr_div            : unsigned(15 downto 0) := (others => '0');
signal main_tr_ms             : unsigned(15 downto 0) := (others => '0');
signal main_tr_entry          : std_logic_vector(95 downto 0);
signal qnice_tr_q             : std_logic_vector(95 downto 0);
-- Native: the PC's picture size (main clock: the frame being measured, the last frame, the one
-- that held for eight frames; QNICE: the HDMI mode and window for it)
signal main_nat_de_d          : std_logic := '0';
signal main_nat_vb_d          : std_logic := '0';
signal main_nat_cnt           : unsigned(11 downto 0) := (others => '0');
signal main_nat_wmax          : unsigned(11 downto 0) := (others => '0');
signal main_nat_lines         : unsigned(11 downto 0) := (others => '0');
signal main_nat_w             : unsigned(11 downto 0) := (others => '0');
signal main_nat_h             : unsigned(11 downto 0) := (others => '0');
signal main_nat_same          : natural range 0 to 7 := 0;
signal main_nat_size          : std_logic_vector(24 downto 0) := (others => '0');  -- 70 Hz, w, h
signal main_nat_per           : unsigned(20 downto 0) := (others => '0');          -- clocks this frame
signal main_nat_slow          : std_logic := '0';     -- this frame is longer than 1/65 s
signal main_nat_f             : std_logic := '0';     -- the last frame was shorter
signal qnice_nat_size         : std_logic_vector(24 downto 0);
signal qnice_nat_mode         : video_mode_type := C_VIDEO_HDMI_640_60;
signal qnice_hdmi_mode        : video_mode_type;   -- the HDMI mode (native's or the menu's)
signal qnice_crt_on           : std_logic;         -- the CRT menu: a mode, not native
signal qnice_nat_on           : std_logic := '0';
signal qnice_nat_w            : natural range 0 to 4095 := 640;
signal qnice_nat_h            : natural range 0 to 4095 := 480;

---------------------------------------------------------------------------------------------
-- The MEGA65 keyboard as a PS/2 keyboard (main clock)
---------------------------------------------------------------------------------------------

signal main_kbd_tx_valid      : std_logic;
signal main_kbd_tx_data       : std_logic_vector(7 downto 0);
signal main_kbd_tx_ready      : std_logic;
signal main_kbd_rx_valid      : std_logic;
signal main_kbd_rx_data       : std_logic_vector(7 downto 0);
signal main_dbg_kbd           : std_logic_vector(31 downto 0);   -- pc_keyboard.vhd's readout
-- Keys typed from outside (C_DEV_PC_CTL 0x0050): QNICE pushes set-2 bytes into
-- a FIFO; the keyboard's line takes them while the MEGA65 keyboard has been quiet for 2 ms
signal qnice_kin_push         : std_logic := '0';
signal qnice_kin_we_d         : std_logic := '0';
signal qnice_kin_byte         : std_logic_vector(7 downto 0) := (others => '0');
signal qnice_kin_count        : std_logic_vector(4 downto 0);
signal main_kin_empty         : std_logic;
signal main_kin_byte          : std_logic_vector(7 downto 0);
signal main_kin_take          : std_logic;
signal main_kin_grant         : std_logic := '0';
signal main_kin_quiet         : natural range 0 to CORE_CLK_SPEED / 500 := 0;
-- The mouse from outside (C_DEV_PC_CTL 0x0051 motion, 0x0052 buttons): QNICE pushes entries
-- (buttons 18..16, dy 15..8, dx 7..0) into a FIFO; pc_mouse.vhd adds them to the port's mouse
signal qnice_min_push         : std_logic := '0';
signal qnice_min_we_d         : std_logic := '0';
signal qnice_min_din          : std_logic_vector(23 downto 0) := (others => '0');
signal qnice_min_btn          : std_logic_vector(2 downto 0) := "000";
signal qnice_min_count        : std_logic_vector(4 downto 0);
signal main_min_empty         : std_logic;
signal main_min_dout          : std_logic_vector(23 downto 0);
signal main_min_take          : std_logic;
signal main_mouse_speed       : std_logic_vector(1 downto 0);            -- the menu's "Mouse speed"
signal main_mouse_ext_stb     : std_logic := '0';
signal main_mouse_ext_dx      : std_logic_vector(7 downto 0) := x"00";
signal main_mouse_ext_dy      : std_logic_vector(7 downto 0) := x"00";
signal main_mouse_ext_btn     : std_logic_vector(2 downto 0) := "000";
signal main_ps2k_valid        : std_logic;     -- into ps2_device: the keyboard's or the FIFO's
signal main_ps2k_data         : std_logic_vector(7 downto 0);
signal main_ps2k_ready        : std_logic;
signal main_kbd_dev_clk       : std_logic;     -- the keyboard's lines
signal main_kbd_dev_dat       : std_logic;
signal main_kbd_host_clk      : std_logic;     -- the 8042's lines
signal main_kbd_host_dat      : std_logic;
signal main_c1351             : std_logic;                       -- a 1351 on port 1
-- the paddle lines as a 1351's x and y (port 1) and the game port's fire 2 and 3 (port 2)
signal main_m1351_x           : std_logic_vector(7 downto 0);
signal main_m1351_y           : std_logic_vector(7 downto 0);
signal main_fire2_pot         : std_logic_vector(7 downto 0);
signal main_fire3_pot         : std_logic_vector(7 downto 0);
signal main_mouse_tx_valid    : std_logic;
signal main_mouse_tx_data     : std_logic_vector(7 downto 0);
signal main_mouse_tx_ready    : std_logic;
signal main_mouse_rx_valid    : std_logic;
signal main_mouse_rx_data     : std_logic_vector(7 downto 0);
signal main_mouse_dev_clk     : std_logic;
signal main_mouse_dev_dat     : std_logic;
signal main_mouse_host_clk    : std_logic;
signal main_mouse_host_dat    : std_logic;

---------------------------------------------------------------------------------------------
-- z486's MiSTer DDR3 port (main clock) and its way into HyperRAM (hr clock)
---------------------------------------------------------------------------------------------

signal main_ddram_busy        : std_logic;
signal main_ddram_burstcnt    : std_logic_vector(7 downto 0);
signal main_ddram_addr        : std_logic_vector(28 downto 0);  -- DDR3, 64-bit words
signal main_ddram_dout        : std_logic_vector(63 downto 0);
signal main_ddram_dout_ready  : std_logic;
signal main_ddram_rd          : std_logic;
signal main_ddram_din         : std_logic_vector(63 downto 0);
signal main_ddram_be          : std_logic_vector(7 downto 0);
signal main_ddram_we          : std_logic;
signal main_hr_addr           : std_logic_vector(19 downto 0);  -- HyperRAM, 64-bit words
signal main_arb_write         : std_logic;                      -- mt32_hrarb -> avm_fifo
signal main_arb_read          : std_logic;
signal main_arb_addr          : std_logic_vector(19 downto 0);
signal main_arb_wdata         : std_logic_vector(63 downto 0);
signal main_arb_be            : std_logic_vector(7 downto 0);
signal main_arb_burst         : std_logic_vector(7 downto 0);
signal main_arb_rdata         : std_logic_vector(63 downto 0);
signal main_arb_rdv           : std_logic;
signal main_arb_wait          : std_logic;

signal hr_wide_write          : std_logic;
signal hr_wide_read           : std_logic;
signal hr_wide_address        : std_logic_vector(19 downto 0);
signal hr_wide_writedata      : std_logic_vector(63 downto 0);
signal hr_wide_byteenable     : std_logic_vector(7 downto 0);
signal hr_wide_burstcount     : std_logic_vector(7 downto 0);
signal hr_wide_readdata       : std_logic_vector(63 downto 0);
signal hr_wide_readdatavalid  : std_logic;
signal hr_wide_waitrequest    : std_logic;
signal hr_core_address        : std_logic_vector(21 downto 0);  -- HyperRAM, 16-bit words

---------------------------------------------------------------------------------------------
-- The SVGA framebuffer descriptor (main clock) and the audio (audio clock)
---------------------------------------------------------------------------------------------

signal main_fb_en             : std_logic;
signal main_fb_format         : std_logic_vector(4 downto 0);
signal main_fb_base           : std_logic_vector(31 downto 0);  -- DDR3 byte address

signal audio_l                : std_logic_vector(15 downto 0);
signal audio_r                : std_logic_vector(15 downto 0);
signal main_audio             : std_logic_vector(31 downto 0);

---------------------------------------------------------------------------------------------
-- Drives: the management bus (pc_mgmt.vhd) and the disks from the SD card (disk_sd.vhd)
---------------------------------------------------------------------------------------------

signal main_fdd_request       : std_logic_vector(1 downto 0);
signal main_fdd_motor         : std_logic_vector(1 downto 0);    -- floppy.v: B:'s and A:'s motor
signal main_fdd_sel           : std_logic;                       -- the selected floppy drive
signal main_fdd_cyl           : std_logic_vector(15 downto 0);   -- B:'s and A:'s head cylinders
signal main_int_snd           : std_logic;                       -- the internal drive's Sounds
signal main_boot_cfg          : std_logic_vector(5 downto 0);    -- the menu's "Boot" (rtc.v bootcfg)

-- the internal floppy drive as a PC drive (fdd_phys.vhd): B: (bit 1) or A: (bit 0)
signal main_phys              : std_logic_vector(1 downto 0);
signal main_snd_sel_ok        : std_logic;
signal main_snd_sel_fast      : std_logic;
signal main_snd_idx_n         : std_logic;
signal main_snd_chg_n         : std_logic;
signal main_snd_motor         : std_logic;
signal main_snd_ready         : std_logic;
signal main_snd_cyl           : std_logic_vector(6 downto 0);
signal main_phys_recal        : std_logic;
signal main_phys_req          : std_logic;
signal main_phys_wr           : std_logic;
signal main_phys_fresh        : std_logic;
signal main_phys_c            : std_logic_vector(7 downto 0);
signal main_phys_h            : std_logic;
signal main_phys_r            : std_logic_vector(6 downto 0);
signal main_phys_done         : std_logic;
signal main_phys_err          : std_logic_vector(15 downto 0);
signal main_phys_rd           : std_logic_vector(7 downto 0);
signal main_phys_bad          : std_logic;
signal main_phys_we           : std_logic;
signal main_phys_fmt          : std_logic_vector(63 downto 0);   -- a FORMAT's ID (pc_mgmt)
signal main_phys_chg          : std_logic;
signal main_phys_wp           : std_logic;
signal main_phys_stat         : std_logic_vector(255 downto 0);
signal main_phys_snap         : std_logic_vector(255 downto 0) := (others => '0');
signal qnice_phys_snap        : std_logic_vector(255 downto 0);
signal main_ide0_request      : std_logic_vector(2 downto 0);
signal main_ide1_request      : std_logic_vector(2 downto 0);
signal main_mgmt_address      : std_logic_vector(15 downto 0);
signal main_mgmt_read         : std_logic;
signal main_mgmt_write        : std_logic;
signal main_mgmt_writedata    : std_logic_vector(15 downto 0);
signal main_mgmt_readdata     : std_logic_vector(15 downto 0);

signal main_disk_req          : std_logic;
signal main_disk_req_wr       : std_logic;
signal main_disk_req_unit     : std_logic_vector(1 downto 0);
signal main_disk_req_lba      : std_logic_vector(31 downto 0);
signal main_disk_req_cnt      : std_logic_vector(8 downto 0);
signal main_disk_req_fresh    : std_logic;
signal main_disk_buf_addr     : std_logic_vector(8 downto 0);
signal main_disk_buf_we       : std_logic;
signal main_disk_buf_wd       : std_logic_vector(7 downto 0);
signal main_disk_buf_rd       : std_logic_vector(7 downto 0);
signal main_disk_buf_bad      : std_logic;

signal qnice_disk_done        : std_logic;
signal qnice_disk_done_err    : std_logic;
signal qnice_disk_mnt         : std_logic_vector(159 downto 0);
signal qnice_disk_ce          : std_logic;
signal qnice_disk_data        : std_logic_vector(15 downto 0);
signal qnice_disk_wait        : std_logic;
signal qnice_disk_sel         : std_logic;
signal qnice_disk_unit        : std_logic_vector(1 downto 0);

component z486_mega65 is
   generic (
      CLK_HZ             : integer := 64_000_000
   );
   port (
      clk_sys            : in    std_logic;
      clk_audio          : in    std_logic;
      clk_sdram          : in    std_logic;
      clk_mt32           : in    std_logic;
      reset              : in    std_logic;
      video_ce           : out   std_logic;
      video_r            : out   std_logic_vector(7 downto 0);
      video_g            : out   std_logic_vector(7 downto 0);
      video_b            : out   std_logic_vector(7 downto 0);
      video_hs           : out   std_logic;
      video_vs           : out   std_logic;
      video_hblank       : out   std_logic;
      video_vblank       : out   std_logic;
      fb_en              : out   std_logic;
      fb_width           : out   std_logic_vector(11 downto 0);
      fb_height          : out   std_logic_vector(11 downto 0);
      fb_format          : out   std_logic_vector(4 downto 0);
      fb_base            : out   std_logic_vector(31 downto 0);
      fb_stride          : out   std_logic_vector(13 downto 0);
      fb_pal_a           : out   std_logic_vector(7 downto 0);
      fb_pal_d           : out   std_logic_vector(23 downto 0);
      fb_pal_wr          : out   std_logic;
      scaler_16bpp       : out   std_logic;
      ddram_busy         : in    std_logic;
      ddram_burstcnt     : out   std_logic_vector(7 downto 0);
      ddram_addr         : out   std_logic_vector(28 downto 0);
      ddram_dout         : in    std_logic_vector(63 downto 0);
      ddram_dout_ready   : in    std_logic;
      ddram_rd           : out   std_logic;
      ddram_din          : out   std_logic_vector(63 downto 0);
      ddram_be           : out   std_logic_vector(7 downto 0);
      ddram_we           : out   std_logic;
      sdram_clk          : out   std_logic;
      sdram_cke          : out   std_logic;
      sdram_a            : out   std_logic_vector(12 downto 0);
      sdram_ba           : out   std_logic_vector(1 downto 0);
      sdram_dq           : inout std_logic_vector(15 downto 0);
      sdram_dqml         : out   std_logic;
      sdram_dqmh         : out   std_logic;
      sdram_ncs          : out   std_logic;
      sdram_ncas         : out   std_logic;
      sdram_nras         : out   std_logic;
      sdram_nwe          : out   std_logic;
      audio_l            : out   std_logic_vector(15 downto 0);
      audio_r            : out   std_logic_vector(15 downto 0);
      mgmt_address       : in    std_logic_vector(15 downto 0);
      mgmt_read          : in    std_logic;
      mgmt_readdata      : out   std_logic_vector(15 downto 0);
      mgmt_write         : in    std_logic;
      mgmt_writedata     : in    std_logic_vector(15 downto 0);
      fdd_request        : out   std_logic_vector(1 downto 0);
      fdd_chg_en         : in    std_logic_vector(1 downto 0);
      fdd_chg            : in    std_logic_vector(1 downto 0);
      fdd_real_speed     : in    std_logic;
      fdd_wp             : in    std_logic_vector(1 downto 0);
      fdd_motor          : out   std_logic_vector(1 downto 0);
      fdd_sel            : out   std_logic;
      fdd_cyl            : out   std_logic_vector(15 downto 0);
      ide0_request       : out   std_logic_vector(2 downto 0);
      ide1_request       : out   std_logic_vector(2 downto 0);
      ps2_kbd_clk_in     : in    std_logic;
      ps2_kbd_data_in    : in    std_logic;
      ps2_kbd_clk_out    : out   std_logic;
      ps2_kbd_data_out   : out   std_logic;
      ps2_mouse_clk_in   : in    std_logic;
      ps2_mouse_data_in  : in    std_logic;
      ps2_mouse_clk_out  : out   std_logic;
      ps2_mouse_data_out : out   std_logic;
      joy_dig            : in    std_logic_vector(7 downto 0);
      joy_ana            : in    std_logic_vector(15 downto 0);
      joy_off            : in    std_logic;
      joy_count          : in    std_logic;
      sb_enable          : in    std_logic;
      mt32_enable        : in    std_logic;
      mt32_vol           : in    std_logic_vector(1 downto 0);
      mt32_clean         : in    std_logic;
      mt32_ld_valid      : in    std_logic;
      mt32_ld_ready      : out   std_logic;
      mt32_ld_crom       : in    std_logic;
      mt32_ld_addr       : in    std_logic_vector(18 downto 0);
      mt32_ld_data       : in    std_logic_vector(15 downto 0);
      mt32_roms_ok       : in    std_logic;
      mt32_cm            : in    std_logic;
      mt32_sfx           : in    std_logic;
      mt32_hr_req        : out   std_logic;
      mt32_hr_addr       : out   std_logic_vector(19 downto 0);
      mt32_hr_acc        : in    std_logic;
      mt32_hr_val        : in    std_logic;
      mt32_hr_data       : in    std_logic_vector(63 downto 0);
      ne2k_enable        : in    std_logic;
      ne2k_mac           : in    std_logic_vector(47 downto 0);
      w32_on             : in    std_logic;
      dbg_w32            : out   std_logic_vector(31 downto 0);
      spr_wr             : out   std_logic;
      spr_a              : out   std_logic_vector(8 downto 0);
      spr_dw             : out   std_logic_vector(63 downto 0);
      spr_regs           : out   std_logic_vector(41 downto 0);
      spr_tog            : out   std_logic;
      eth_clk50          : in    std_logic;
      eth_rst50          : in    std_logic;
      eth_rx_start       : in    std_logic;
      eth_rx_valid       : in    std_logic;
      eth_rx_byte        : in    std_logic_vector(7 downto 0);
      eth_rx_end         : in    std_logic;
      eth_rx_ok          : in    std_logic;
      eth_tx_start       : out   std_logic;
      eth_tx_len         : out   std_logic_vector(10 downto 0);
      eth_tx_addr        : in    std_logic_vector(10 downto 0);
      eth_tx_data        : out   std_logic_vector(7 downto 0);
      eth_tx_busy        : in    std_logic;
      cpu_slow           : in    std_logic;
      video_f60          : in    std_logic;
      boot_cfg           : in    std_logic_vector(5 downto 0);
      ram_size           : in    std_logic_vector(1 downto 0);
      l2_enable          : in    std_logic;
      cache_off          : in    std_logic;
      fast_off_sel       : in    std_logic_vector(7 downto 0);
      wc_off             : in    std_logic;
      rb_off             : in    std_logic;
      memwin_req         : in    std_logic_vector(47 downto 0);
      memwin_echo        : out   std_logic_vector(20 downto 0);
      dbg_fb_rd          : out   std_logic;
      dbg_rb_fill        : out   std_logic;
      sb_take_starved    : in    std_logic;
      sb_mixer_reset     : in    std_logic;
      l2_hits            : out   std_logic_vector(31 downto 0);
      l2_misses          : out   std_logic_vector(31 downto 0);
      dbg_boot_stage     : out   std_logic_vector(2 downto 0);
      dbg_bios_loaded    : out   std_logic;
      dbg_vga_sig_checked : out  std_logic;
      dbg_vga_sig_bad    : out   std_logic;
      dbg_first_instr    : out   std_logic;
      dbg_post_code      : out   std_logic_vector(7 downto 0);
      dbg_post_write     : out   std_logic;
      vga_dblscan        : out   std_logic;
      dbg_cpu_pe         : out   std_logic;
      dbg_cpu_cs         : out   std_logic_vector(15 downto 0);
      dbg_cpu_eip        : out   std_logic_vector(31 downto 0);
      dbg_log_byte       : out   std_logic_vector(7 downto 0);
      dbg_log_we         : out   std_logic;
      dbg_mem_busy       : out   std_logic;
      dbg_io_rd          : out   std_logic_vector(23 downto 0);
      dbg_io_wr          : out   std_logic_vector(23 downto 0);
      dbg_sb_req         : out   std_logic_vector(1 downto 0);
      dbg_sb_irq         : out   std_logic;
      dbg_io_rd_stb      : out   std_logic;
      dbg_io_wr_stb      : out   std_logic;
      dbg_sb_cmd_wait    : out   std_logic;
      dbg_sb_smp_stb     : out   std_logic;
      dbg_sb_smp_dif     : out   std_logic_vector(15 downto 0);
      dbg_sb_smp_pos     : out   std_logic_vector(15 downto 0);
      dbg_sb_out_stb     : out   std_logic;
      dbg_sb_out_dif     : out   std_logic_vector(15 downto 0);
      dbg_sb_out_why     : out   std_logic_vector(1 downto 0);
      sb_soft            : in    std_logic;
      inta_hold          : in    std_logic;
      dbg_pic            : out   std_logic_vector(47 downto 0);
      dbg_irq            : out   std_logic_vector(15 downto 0);
      dbg_mt32           : out   std_logic_vector(15 downto 0);
      dbg_mt32_diag      : out   std_logic_vector(31 downto 0);
      dbg_ps2            : out   std_logic_vector(15 downto 0);
      dbg_ps2_fifo       : out   std_logic_vector(15 downto 0);
      dbg_inta_bad       : out   std_logic_vector(15 downto 0);
      dbg_inta_last      : out   std_logic_vector(15 downto 0);
      cd_l               : in    std_logic_vector(15 downto 0);
      cd_r               : in    std_logic_vector(15 downto 0)
   );
end component z486_mega65;

begin

   ---------------------------------------------------------------------------------------------
   -- Tie-offs: everything the PC does not use (yet)
   ---------------------------------------------------------------------------------------------

   -- M2M-UPSTREAM interlace: progressive
   video_fl_o           <= '0';

   -- M2M-UPSTREAM osm-hotkey: the classic Help key opens the menu
   osm_key_a_o          <= 67;
   osm_key_b_o          <= 67;
   osm_combo_o          <= '0';
   osm_block_o          <= '0';

   -- IEC port: idle
   iec_reset_n_o        <= '1';
   iec_atn_n_o          <= '1';
   iec_clk_en_o         <= '0';
   iec_clk_n_o          <= '1';
   iec_data_en_o        <= '0';
   iec_data_n_o         <= '1';
   iec_srq_en_o         <= '0';
   iec_srq_n_o          <= '1';

   -- M2M-UPSTREAM floppy-pins: the internal drive makes the PC's floppy drives' sounds, or is
   -- one of them (fdd_sound.vhd: motor, select, step, direction; fdd_phys.vhd: side, write)
   f_density_o          <= '1';

   -- M2M-UPSTREAM pmod-pins: headers unpowered, all pins high-Z
   p1lo_io              <= (others => 'Z');
   p1hi_io              <= (others => 'Z');
   p2lo_io              <= (others => 'Z');
   p2hi_io              <= (others => 'Z');
   pmod1_en_o           <= '0';
   pmod2_en_o           <= '0';

   -- M2M-UPSTREAM eth-pins: driven by i_eth (eth_port.vhd) for the NE2000

   -- M2M-UPSTREAM sd-host: the engine port belongs to the disks (disk_sd.vhd, below)

   -- Expansion port: tristate everything; enabled because of the R5/R6 joystick port 2 bug
   cart_ctrl_oe_o       <= '0';
   cart_addr_oe_o       <= '0';
   cart_data_oe_o       <= '0';
   cart_en_o            <= '1';
   cart_reset_oe_o      <= '0';
   cart_game_oe_o       <= '0';
   cart_exrom_oe_o      <= '0';
   cart_nmi_oe_o        <= '0';
   cart_irq_oe_o        <= '0';
   cart_roml_oe_o       <= '0';
   cart_romh_oe_o       <= '0';
   cart_phi2_o          <= '0';
   cart_reset_o         <= '1';
   cart_dotclock_o      <= '0';
   cart_game_o          <= '1';
   cart_exrom_o         <= '1';
   cart_nmi_o           <= '1';
   cart_irq_o           <= '1';
   cart_roml_o          <= '0';
   cart_romh_o          <= '0';
   cart_ba_o            <= '0';
   cart_rw_o            <= '0';
   cart_io1_o           <= '0';
   cart_io2_o           <= '0';
   cart_a_o             <= (others => '0');
   cart_d_o             <= (others => '0');

   main_joy_1_up_n_o    <= '1';
   main_joy_1_down_n_o  <= '1';
   main_joy_1_left_n_o  <= '1';
   main_joy_1_right_n_o <= '1';
   main_joy_1_fire_n_o  <= '1';
   main_joy_2_up_n_o    <= '1';
   main_joy_2_down_n_o  <= '1';
   main_joy_2_left_n_o  <= '1';
   main_joy_2_right_n_o <= '1';
   main_joy_2_fire_n_o  <= '1';

   ---------------------------------------------------------------------------------------------
   -- Clocks
   ---------------------------------------------------------------------------------------------

   clk_gen : entity work.clk
      port map (
         sys_clk_i         => clk_i,           -- expects 100 MHz
         main_clk_o        => main_clk,        -- 66 MHz
         main_rst_o        => main_rst,
         video_clk_o       => video_clk,       -- the same clock
         video_rst_o       => video_rst,
         audio_clk_o       => audio_clk,       -- 24.556 MHz
         sdram_clk_o       => main_sdram_clk,  -- 66 MHz, 292.5 degrees + the fine phase
         mt32_clk_o        => mt32_clk,        -- 47.143 MHz, the MT-32's CPU
         sdram_ps_target_i => qnice_sdram_ps_target,
         sdram_ps_pos_o    => sdram_ps_pos
      ); -- clk_gen

   main_clk_o  <= main_clk;
   main_rst_o  <= main_rst;
   video_clk_o <= video_clk;
   video_rst_o <= video_rst;

   ---------------------------------------------------------------------------------------------
   -- main_clk
   ---------------------------------------------------------------------------------------------

   -- The PC is reset with the machine, by the Shell (cores start in reset until the firmware
   -- releases them) and by "Reset the PC" (m2m-rom.asm, through the CSR). It also stays in
   -- reset until its BIOS ROMs are in HyperRAM: z486's boot loader copies them from there the
   -- moment it leaves reset, and the Shell releases the core before PREP_START loads them.
   -- And while the HyperRAM side is in reset (main_hr_rst, below): the reset button resets
   -- HyperRAM with the core, and a boot read sent before it is back was lost (stage 2 for good).
   main_pc_reset <= main_rst or main_hr_rst or main_reset_m2m_i or main_reset_core_i or
                    not main_pc_roms_ok(0);

   -- The PC's CMOS clock again from the MEGA65's RTC whenever the PC restarts (pc_mgmt.vhd): the
   -- reset button and "Reset the PC" (main_pc_reset rises), and the keyboard controller's reset
   -- (port 64h <- FEh: Bochs' BIOS does Ctrl+Alt+Del so, and Windows restarts so). On a PC the
   -- CMOS clock is the RTC; here the PC's runs on from whatever it was set to, so a wrong time at
   -- power-on (the framework's first RTC read, 2026-11-06) stayed until the core restarted.
   p_main_rtc_sync : process (main_clk)
   begin
      if rising_edge(main_clk) then
         main_pc_reset_d <= main_pc_reset;
         main_rtc_sync   <= '0';
         if main_pc_reset = '1' and main_pc_reset_d = '0' then
            main_rtc_sync <= '1';
         end if;
         if main_dbg_io_wr_stb = '1' and main_dbg_io_wr = x"0064FE" then
            main_rtc_sync <= '1';
         end if;
      end if;
   end process p_main_rtc_sync;

   -- Power LED: green; blue while the reset button is held long.
   main_power_led_o     <= '1';
   main_power_led_col_o <= x"0000FF" when main_reset_m2m_i else x"00FF00";

   -- Drive LED: the PC's disk accesses, as a 1990s case LED shows its drive's activity line:
   -- amber while the hard disk or the CD-ROM drive has a command or a block in hand (ide.v asks
   -- pc_mgmt, or pc_mgmt / pc_cdrom read or write the card for them), green for the floppy
   -- drives (the floppy wins when both). Each access keeps it lit for 40 ms at least, so that a
   -- one-sector access still shows. main_disk_req is a toggle (one change per request,
   -- pc_mgmt.vhd), not a level: its changes count (rtcsnd took the level, and an odd count of
   -- requests left the LED on for good).
   p_main_drive_led : process (main_clk)
      constant C_HOLD : natural := CORE_CLK_SPEED / 25;      -- 40 ms
      variable v_hd   : boolean;
      variable v_fd   : boolean;
   begin
      if rising_edge(main_clk) then
         main_led_req_d <= main_disk_req;
         v_hd := main_ide0_request /= "000" or main_ide1_request /= "000" or
                 (main_disk_req /= main_led_req_d and main_disk_req_unit(1) = '1');  -- units 2, 3
         v_fd := main_fdd_request /= "00" or
                 (main_disk_req /= main_led_req_d and main_disk_req_unit(1) = '0');  -- units 0, 1
         if v_hd then
            main_led_hd <= C_HOLD;
         elsif main_led_hd /= 0 then
            main_led_hd <= main_led_hd - 1;
         end if;
         if v_fd then
            main_led_fd <= C_HOLD;
         elsif main_led_fd /= 0 then
            main_led_fd <= main_led_fd - 1;
         end if;
      end if;
   end process p_main_drive_led;

   main_drive_led_o     <= '1' when main_led_hd /= 0 or main_led_fd /= 0 else '0';
   main_drive_led_col_o <= x"00FF00" when main_led_fd /= 0 else x"FF8000";

   -- The internal floppy drive (the menu's "Internal drive"): "Sounds" follows the PC's floppy
   -- drives (motor and head; the motor only without a disk in it), "Drive A:" / "Drive B:" is
   -- that PC drive (fdd_phys reads its disks; fdd_sound positions the head and runs the motor),
   -- "Off" leaves it idle. "Sounds" only with "Real floppy speed" (config.vhd OPTM_AVAIL greys
   -- it out without): it counts as Off then, also for a settings file that still has it.
   main_phys <= main_osm_control_i(C_MENU_INT_B) & main_osm_control_i(C_MENU_INT_A);
   main_int_snd <= main_osm_control_i(C_MENU_INT_SND) and main_osm_control_i(C_MENU_REAL_SPEED);
   -- "Boot": 1st place in [1:0], 2nd in [3:2], 3rd in [5:4] (0 floppy with a disk else hard disk,
   -- 1 floppy, 2 hard disk, 3 CD-ROM). Floppy (or hard disk) then hard disk: 08h, as before
   main_boot_cfg <= "001011" when main_osm_control_i(C_MENU_BOOT_CD) = '1' else
                    "000010" when main_osm_control_i(C_MENU_BOOT_HDD) = '1' else
                    "001000";

   i_fdd_sound : entity work.fdd_sound
      generic map (
         G_CLK_HZ    => CORE_CLK_SPEED
      )
      port map (
         clk_i       => main_clk,
         rst_i       => main_rst,
         enable_i    => main_int_snd or main_phys(1) or main_phys(0),
         phys_i      => main_phys(1) or main_phys(0),
         phys_drv_i  => main_phys(1),
         recal_i     => main_phys_recal,
         pc_motor_i  => main_fdd_motor,
         pc_sel_i    => main_fdd_sel,
         pc_cyl0_i   => main_fdd_cyl(7 downto 0),
         pc_cyl1_i   => main_fdd_cyl(15 downto 8),
         f_selecta_o => f_selecta_o,
         f_motora_o  => f_motora_o,
         f_step_o    => f_step_o,
         f_stepdir_o => f_stepdir_o,
         f_track0_i  => f_track0_i,
         f_index_i   => f_index_i,
         f_diskchg_i => f_diskchanged_i,
         sel_ok_o    => main_snd_sel_ok,
         sel_fast_o  => main_snd_sel_fast,
         idx_n_o     => main_snd_idx_n,
         chg_n_o     => main_snd_chg_n,
         motor_o     => main_snd_motor,
         ready_o     => main_snd_ready,
         cyl_o       => main_snd_cyl,
         disk_o      => open,
         idx_off_o   => open,
         fault_o     => open
      );

   i_fdd_phys : entity work.fdd_phys
      generic map (
         G_CLK_HZ     => CORE_CLK_SPEED,
         G_WRITE      => C_FDD_WRITE
      )
      port map (
         clk_i        => main_clk,
         rst_i        => main_rst,
         enable_i     => main_phys(1) or main_phys(0),
         f_rdata_i    => f_rdata_i,
         f_wprot_i    => f_writeprotect_i,
         f_side1_o    => f_side1_o,
         f_wdata_o    => f_wdata_o,
         f_wgate_o    => f_wgate_o,
         sel_ok_i     => main_snd_sel_ok,
         sel_fast_i   => main_snd_sel_fast,
         idx_n_i      => main_snd_idx_n,
         chg_n_i      => main_snd_chg_n,
         motor_i      => main_snd_motor,
         head_cyl_i   => main_snd_cyl,
         head_ready_i => main_snd_ready,
         recal_o      => main_phys_recal,
         req_i        => main_phys_req,
         req_wr_i     => main_phys_wr,
         req_fresh_i  => main_phys_fresh,
         req_c_i      => main_phys_c,
         req_h_i      => main_phys_h,
         req_r_i      => main_phys_r,
         req_fmt_i    => main_phys_fmt,
         done_o       => main_phys_done,
         err_o        => main_phys_err,
         buf_addr_i   => main_disk_buf_addr,
         buf_rd_o     => main_phys_rd,
         buf_bad_o    => main_phys_bad,
         wbuf_we_i    => main_phys_we,
         wbuf_addr_i  => main_disk_buf_addr,
         wbuf_wd_i    => main_disk_buf_wd,
         dskchg_o     => main_phys_chg,
         wp_o         => main_phys_wp,
         stat_o       => main_phys_stat
      );

   -- its state for qmon.py fdd, a copy now and then (C_DEV_PC_CTL 0x0040..4F)
   p_main_phys_snap : process (main_clk)
   begin
      if rising_edge(main_clk) then
         if main_dbg_tick = 0 then                   -- (with the debug snapshot)
            main_phys_snap <= main_phys_stat;
         end if;
      end if;
   end process p_main_phys_snap;

   i_cdc_phys_snap : entity work.cdc_stable
      generic map (
         G_DATA_SIZE => 256
      )
      port map (
         src_data_i => main_phys_snap,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_phys_snap
      ); -- i_cdc_phys_snap

   -- the menu's MT-32 volume as an arithmetic shift of its samples (z486_mega65.sv)
   main_mt32_vol <= "00" when main_osm_control_i(C_MENU_MT32V_FULL) = '1' else
                    "10" when main_osm_control_i(C_MENU_MT32V_12) = '1' else
                    "01";

   -- "Reset mixer levels" (momentary: the firmware unselects it again): one main clock on its
   -- rising edge resets the SB16 mixer (sound.v, as a write of 00h to its register 00h). An edge,
   -- not the level, so an item that stayed on could not hold the mixer in reset.
   p_main_mixrst : process (main_clk)
   begin
      if rising_edge(main_clk) then
         main_mixrst_d  <= main_osm_control_i(C_MENU_SB_MIXRST);
         main_sb_mixrst <= main_osm_control_i(C_MENU_SB_MIXRST) and not main_mixrst_d;
      end if;
   end process p_main_mixrst;

   i_z486 : z486_mega65
      generic map (
         CLK_HZ             => CORE_CLK_SPEED
      )
      port map (
         clk_sys            => main_clk,
         clk_audio          => audio_clk,
         clk_sdram          => main_sdram_clk,
         clk_mt32           => mt32_clk,
         reset              => main_pc_reset,

         video_ce           => video_ce_o,
         video_r            => video_red_o,
         video_g            => video_green_o,
         video_b            => video_blue_o,
         video_hs           => video_hs_o,
         video_vs           => video_vs_o,
         video_hblank       => video_hblank_o,
         video_vblank       => video_vblank_o,

         fb_en              => main_fb_en,
         fb_width           => fb_hsize_o,
         fb_height          => fb_vsize_o,
         fb_format          => main_fb_format,
         fb_base            => main_fb_base,
         fb_stride          => fb_stride_o,
         fb_pal_a           => fb_pal_a_o,
         fb_pal_d           => fb_pal_dw_o,
         fb_pal_wr          => fb_pal_wr_o,
         scaler_16bpp       => video_16bpp_o,

         ddram_busy         => main_ddram_busy,
         ddram_burstcnt     => main_ddram_burstcnt,
         ddram_addr         => main_ddram_addr,
         ddram_dout         => main_ddram_dout,
         ddram_dout_ready   => main_ddram_dout_ready,
         ddram_rd           => main_ddram_rd,
         ddram_din          => main_ddram_din,
         ddram_be           => main_ddram_be,
         ddram_we           => main_ddram_we,

         sdram_clk          => sdram_clk_o,
         sdram_cke          => sdram_cke_o,
         sdram_a            => sdram_a_o,
         sdram_ba           => sdram_ba_o,
         sdram_dq           => sdram_dq_io,
         sdram_dqml         => sdram_dqml_o,
         sdram_dqmh         => sdram_dqmh_o,
         sdram_ncs          => sdram_cs_n_o,
         sdram_ncas         => sdram_cas_n_o,
         sdram_nras         => sdram_ras_n_o,
         sdram_nwe          => sdram_we_n_o,

         audio_l            => audio_l,
         audio_r            => audio_r,

         mgmt_address       => main_mgmt_address,
         mgmt_read          => main_mgmt_read,
         mgmt_readdata      => main_mgmt_readdata,
         mgmt_write         => main_mgmt_write,
         mgmt_writedata     => main_mgmt_writedata,
         fdd_request        => main_fdd_request,
         fdd_chg_en         => main_phys,
         fdd_chg            => main_phys_chg & main_phys_chg,
         fdd_real_speed     => main_osm_control_i(C_MENU_REAL_SPEED),
         fdd_wp             => main_phys and (main_phys_wp & main_phys_wp),
         fdd_motor          => main_fdd_motor,
         fdd_sel            => main_fdd_sel,
         fdd_cyl            => main_fdd_cyl,
         ide0_request       => main_ide0_request,
         ide1_request       => main_ide1_request,

         ps2_kbd_clk_in     => main_kbd_dev_clk,
         ps2_kbd_data_in    => main_kbd_dev_dat,
         ps2_kbd_clk_out    => main_kbd_host_clk,
         ps2_kbd_data_out   => main_kbd_host_dat,
         ps2_mouse_clk_in   => main_mouse_dev_clk,
         ps2_mouse_data_in  => main_mouse_dev_dat,
         joy_dig            => main_joy_dig,
         -- the axes from the ramp (joy_ramp.vhd; centre while the menu's "Axes" is Digital)
         joy_ana            => main_joy_ana,
         -- "Joystick: Off": the game port without a stick, as a PC with none plugged in (the
         -- MEGA65 can't tell a released digital stick from an empty port, and DOS Quake, finding
         -- one, stops to calibrate it with its prompts off screen)
         joy_off            => main_osm_control_i(C_MENU_JOY_OFF),
         -- the menu's joystick "Timing": Count (every 201h read counts the axes down)
         joy_count          => main_osm_control_i(C_MENU_JOY_COUNT),
         -- the menu's "Sound": SB16, MT-32 or both (the default); each is there unless the
         -- other one is chosen alone (the MPU-401 at 330h stays: without the MT-32 its MIDI
         -- goes nowhere)
         sb_enable          => not main_osm_control_i(C_MENU_SND_MT32),
         mt32_enable        => not main_osm_control_i(C_MENU_SND_SB),
         -- the menu's "MT-32 volume": full, -6 dB (the default) or -12 dB
         mt32_vol           => main_mt32_vol,
         -- the menu's "MT-32 output": clean (the default) or the real DAC's bit order
         mt32_clean         => not main_osm_control_i(C_MENU_MT32O_AUTH),
         -- the MT-32's ROMs (C_DEV_PC_MT32 below)
         mt32_ld_valid      => not main_mt32_empty,
         mt32_ld_ready      => main_mt32_ready,
         mt32_ld_crom       => main_mt32_dout(35),
         mt32_ld_addr       => main_mt32_dout(34 downto 16),
         mt32_ld_data       => main_mt32_dout(15 downto 0),
         mt32_roms_ok       => main_mt32_ok,
         mt32_cm            => main_mt32_cm,
         mt32_sfx           => main_mt32_sfx,
         mt32_hr_req        => main_mt32_hr_req,
         mt32_hr_addr       => main_mt32_hr_addr,
         mt32_hr_acc        => main_mt32_hr_acc,
         mt32_hr_val        => main_mt32_hr_val,
         mt32_hr_data       => main_mt32_hr_data,
         -- the menu's "Network card": the NE2000 at 300h, IRQ 10, on the Ethernet port
         ne2k_enable        => main_osm_control_i(C_MENU_NET),
         ne2k_mac           => eth_mac,
         -- the VGA is a W32i when the firmware loaded the W32i's BIOS (m2m-rom.asm, at the core's
         -- start: the menu's "ET4000/W32i", on by default, and /z486/w32i.rom there), so that the
         -- hardware always matches the BIOS; until 2026-12-12 the menu line itself, which a
         -- settings file from another card or menu could turn off under the loaded BIOS
         w32_on             => main_pc_roms_ok(1),
         dbg_w32            => main_dbg_w32,
         spr_wr             => fb_spr_wr_o,
         spr_a              => fb_spr_a_o,
         spr_dw             => fb_spr_dw_o,
         spr_regs           => fb_spr_regs_o,
         spr_tog            => fb_spr_tog_o,
         eth_clk50          => eth_clk50,
         eth_rst50          => eth_rst50,
         eth_rx_start       => eth_rx_start,
         eth_rx_valid       => eth_rx_valid,
         eth_rx_byte        => eth_rx_byte,
         eth_rx_end         => eth_rx_end,
         eth_rx_ok          => eth_rx_ok,
         eth_tx_start       => eth_tx_start,
         eth_tx_len         => eth_tx_len,
         eth_tx_addr        => eth_tx_addr,
         eth_tx_data        => eth_tx_data,
         eth_tx_busy        => eth_tx_busy,
         cpu_slow           => main_cpu_slow,
         -- the menu's "Refresh": 60 Hz (the default) or the VGA's own timing, which analog
         -- VGA monitors recognise (DOS text 720x400 at 70 Hz, 31.5 kHz; 60 Hz text has
         -- 26.9 kHz lines)
         video_f60          => not main_osm_control_i(C_MENU_RF_ORIG),
         -- the menu's "Boot": the BIOS's boot order (rtc.v CMOS 3Dh/38h; read at every boot)
         boot_cfg           => main_boot_cfg,
         ps2_mouse_clk_out  => main_mouse_host_clk,
         ps2_mouse_data_out => main_mouse_host_dat,

         ram_size           => C_RAM_SIZE,
         l2_enable          => main_l2_on(0),
         cache_off          => not main_l2_on(1),
         fast_off_sel       => main_fast_off,
         wc_off             => main_wc_off(0),
         rb_off             => main_rb_off(0),
         memwin_req         => main_memwin_req,
         memwin_echo        => main_memwin_echo,
         dbg_fb_rd          => main_fb_rd,
         dbg_rb_fill        => main_rb_fill,
         sb_take_starved    => not main_iot_arm(10),
         sb_mixer_reset     => main_sb_mixrst,
         l2_hits            => main_l2_hits,
         l2_misses          => main_l2_misses,

         dbg_boot_stage     => main_dbg_boot_stage,
         dbg_bios_loaded    => main_dbg_bios_loaded,
         dbg_vga_sig_checked => main_dbg_vga_checked,
         dbg_vga_sig_bad    => main_dbg_vga_bad,
         dbg_first_instr    => main_dbg_first_instr,
         dbg_post_code      => main_dbg_post_code,
         vga_dblscan        => main_vga_dbl,
         dbg_post_write     => main_dbg_post_write,
         dbg_cpu_pe         => main_dbg_cpu_pe,
         dbg_cpu_cs         => main_dbg_cpu_cs,
         dbg_cpu_eip        => main_dbg_cpu_eip,
         dbg_log_byte       => main_dbg_log_byte,
         dbg_log_we         => main_dbg_log_we,
         dbg_mem_busy       => main_dbg_mem_busy,
         dbg_io_rd          => main_dbg_io_rd,
         dbg_io_wr          => main_dbg_io_wr,
         dbg_sb_req         => main_dbg_sb_req,
         dbg_sb_irq         => main_dbg_sb_irq,
         dbg_io_rd_stb      => main_dbg_io_rd_stb,
         dbg_io_wr_stb      => main_dbg_io_wr_stb,
         dbg_sb_cmd_wait    => main_dbg_sb_cmd_wait,
         dbg_sb_smp_stb     => main_dbg_sb_smp_stb,
         dbg_sb_smp_dif     => main_dbg_sb_smp_dif,
         dbg_sb_smp_pos     => main_dbg_sb_smp_pos,
         dbg_sb_out_stb     => main_dbg_sb_out_stb,
         dbg_sb_out_dif     => main_dbg_sb_out_dif,
         dbg_sb_out_why     => main_dbg_sb_out_why,
         sb_soft            => not main_iot_arm(24),   -- the DSP's output stage (default on)
         inta_hold          => not main_iot_arm(20),
         dbg_pic            => main_dbg_pic,
         dbg_irq            => main_dbg_irq,
         dbg_mt32           => mt32_dbg,
         dbg_mt32_diag      => mt32_diag,
         dbg_ps2            => main_dbg_ps2,
         dbg_ps2_fifo       => main_dbg_ps2_fifo,
         dbg_inta_bad       => main_dbg_inta_bad,
         dbg_inta_last      => main_dbg_inta_last,
         cd_l               => main_cd_l,
         cd_r               => main_cd_r
      ); -- i_z486

   -- The Ethernet port behind the NE2000 (eth_port.vhd: Megamiga's RMII MAC with its own MMCM
   -- from the board's 100 MHz, the PHY's reset and management, the station address from the
   -- FPGA's DNA). The menu's "Network card" off holds the PHY in reset: no link, no frames.
   -- RMII phases 1/1 (Megamiga's, the MEGA65 network loader's).
   i_eth : entity work.eth_port
      port map (
         sys_clk_i     => clk_i,
         clk50_o       => eth_clk50,
         rst50_o       => eth_rst50,
         phy_rxd_i     => eth_rxd_i,
         phy_crsdv_i   => eth_rxdv_i,
         phy_txd_o     => eth_txd_o,
         phy_txen_o    => eth_txen_o,
         phy_mdc_o     => eth_mdc_o,
         phy_mdio_i    => eth_mdio_io,
         phy_mdio_o    => eth_mdio_out,
         phy_mdio_oe_o => eth_mdio_oe,
         phy_reset_n_o => eth_reset_o,
         phase_i       => "0101",
         enable_i      => main_osm_control_i(C_MENU_NET),   -- main clock, quasi-static
         mac_o         => eth_mac,
         mac_valid_o   => open,
         link_o        => eth_link,
         rx_start_o    => eth_rx_start,
         rx_valid_o    => eth_rx_valid,
         rx_byte_o     => eth_rx_byte,
         rx_end_o      => eth_rx_end,
         rx_ok_o       => eth_rx_ok,
         tx_start_i    => eth_tx_start,
         tx_len_i      => unsigned(eth_tx_len),
         tx_addr_o     => eth_tx_addr_u,
         tx_data_i     => eth_tx_data,
         tx_busy_o     => eth_tx_busy
      ); -- i_eth
   eth_tx_addr <= std_logic_vector(eth_tx_addr_u);
   eth_clock_o <= eth_clk50;                     -- the PHY's RMII reference
   eth_mdio_io <= eth_mdio_out when eth_mdio_oe = '1' else 'Z';
   eth_led2_o  <= eth_link(0);                   -- link

   -- The management bus: MiSTer's ARM side in hardware (CMOS, floppy, hard disk). Not reset
   -- with the PC: it configures the CMOS while the PC still waits for its ROMs.
   i_pc_mgmt : entity work.pc_mgmt
      generic map (
         G_CLK_HZ          => CORE_CLK_SPEED
      )
      port map (
         clk_i             => main_clk,
         rst_i             => main_rst,
         mgmt_address_o    => main_mgmt_address,
         mgmt_read_o       => main_mgmt_read,
         mgmt_write_o      => main_mgmt_write,
         mgmt_writedata_o  => main_mgmt_writedata,
         mgmt_readdata_i   => main_mgmt_readdata,
         fdd_request_i     => main_fdd_request,
         ide_request_i     => main_ide0_request,
         hr_gap_i          => main_hr_gap,
         ide1_request_i    => main_ide1_request,
         rtc_i             => main_rtc_i,
         rtc_sync_i        => main_rtc_sync,
         mnt_i             => qnice_disk_mnt,
         sd_req_o          => main_disk_req,
         sd_req_wr_o       => main_disk_req_wr,
         sd_req_unit_o     => main_disk_req_unit,
         sd_req_lba_o      => main_disk_req_lba,
         sd_req_cnt_o      => main_disk_req_cnt,
         sd_req_fresh_o    => main_disk_req_fresh,
         sd_done_i         => qnice_disk_done,
         sd_err_i          => qnice_disk_done_err,
         buf_addr_o        => main_disk_buf_addr,
         buf_we_o          => main_disk_buf_we,
         buf_wd_o          => main_disk_buf_wd,
         buf_rd_i          => main_disk_buf_rd,
         buf_bad_i         => main_disk_buf_bad,
         phys_i            => main_phys,
         phys_req_o        => main_phys_req,
         phys_wr_o         => main_phys_wr,
         phys_fresh_o      => main_phys_fresh,
         phys_c_o          => main_phys_c,
         phys_h_o          => main_phys_h,
         phys_r_o          => main_phys_r,
         phys_done_i       => main_phys_done,
         phys_err_i        => main_phys_err,
         phys_rd_i         => main_phys_rd,
         phys_bad_i        => main_phys_bad,
         phys_we_o         => main_phys_we,
         phys_fmt_o        => main_phys_fmt,
         cd_tab_addr_o     => main_cd_tab_addr,
         cd_tab_q_i        => main_cd_tab_q,
         cd_l_o            => main_cd_l,
         cd_r_o            => main_cd_r,
         cd_stb_o          => open,
         cd_stat_o         => main_cd_stat,
         trace_we_o        => main_tr_we,
         trace_o           => main_tr_d
      ); -- i_pc_mgmt

   -- The CD-ROM's track table (pc_cdrom.vhd has the layout): QNICE writes it (C_DEV_PC_CDTOC,
   -- window 0; windows 1 to 3 are the firmware's scratch: a cue sheet's text and the extent
   -- map's staging copy, as disk_sd's map is write-only for QNICE), the drive reads window 0
   -- on the PC's clock (the data two clocks after the address)
   qnice_cdtoc_we <= qnice_dev_ce_i and qnice_dev_we_i when qnice_dev_id_i = C_DEV_PC_CDTOC and
                                                            qnice_dev_addr_i(27 downto 14) = "00000000000000"
                     else '0';

   i_cd_toc : entity work.dualport_2clk_ram
      generic map (
         ADDR_WIDTH => 14,
         DATA_WIDTH => 16,
         FALLING_B  => true                    -- QNICE's device convention
      )
      port map (
         clock_a    => main_clk,
         address_a  => "00" & main_cd_tab_addr,
         q_a        => main_cd_tab_q,
         clock_b    => qnice_clk_i,
         address_b  => qnice_dev_addr_i(13 downto 0),
         data_b     => qnice_dev_data_i,
         wren_b     => qnice_cdtoc_we,
         q_b        => qnice_cdtoc_q
      ); -- i_cd_toc

   i_cdc_cd_stat : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 64,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i  => main_clk,
         src_data_i => main_cd_stat,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_cd_stat
      ); -- i_cdc_cd_stat

   -- The MEGA65 keyboard as the PC's PS/2 keyboard, reset with the PC: the BIOS sends the
   -- keyboard nothing (no FF reset; the log of a whole boot, 2026-11-07), so a key this module
   -- held for good would otherwise have stayed held until the core was loaded again.
   i_pc_keyboard : entity work.pc_keyboard
      generic map (
         G_CLK_HZ        => CORE_CLK_SPEED
      )
      port map (
         clk_i           => main_clk,
         rst_i           => main_pc_reset,
         key_num_i       => main_kb_key_num_i,
         key_pressed_n_i => main_kb_key_pressed_n_i,
         tx_valid_o      => main_kbd_tx_valid,
         tx_data_o       => main_kbd_tx_data,
         tx_ready_i      => main_kbd_tx_ready,
         rx_valid_i      => main_kbd_rx_valid,
         rx_data_i       => main_kbd_rx_data,
         dbg_o           => main_dbg_kbd
      ); -- i_pc_keyboard

   i_ps2_keyboard : entity work.ps2_device
      generic map (
         G_PS2_DIV  => CORE_CLK_SPEED / 32_000  -- 16 kHz
      )
      port map (
         clk_i      => main_clk,
         rst_i      => main_rst,
         tx_valid_i => main_ps2k_valid,
         tx_data_i  => main_ps2k_data,
         tx_ready_o => main_ps2k_ready,
         rx_valid_o => main_kbd_rx_valid,
         rx_data_o  => main_kbd_rx_data,
         ps2_clk_i  => main_kbd_host_clk,
         ps2_dat_i  => main_kbd_host_dat,
         ps2_clk_o  => main_kbd_dev_clk,
         ps2_dat_o  => main_kbd_dev_dat
      ); -- i_ps2_keyboard

   -- Keys typed from outside (C_DEV_PC_CTL 0x0050): QNICE's bytes cross to main_clk in a
   -- 16-byte FIFO. The line belongs to the FIFO from the moment the keyboard has sent nothing
   -- for 2 ms and the FIFO has a byte, until the FIFO has been empty for 2 ms: so neither
   -- side's multi-byte sequences (E0 prefixes, pc_keyboard's Shift fix-ups) are split. The
   -- keyboard waits meanwhile (its tx_ready held low); its answers to the 8042 come after.
   i_kin_fifo : xpm_fifo_async
      generic map (
         FIFO_MEMORY_TYPE    => "distributed",
         FIFO_WRITE_DEPTH    => 16,
         WRITE_DATA_WIDTH    => 8,
         READ_DATA_WIDTH     => 8,
         READ_MODE           => "fwft",
         FIFO_READ_LATENCY   => 0,
         WR_DATA_COUNT_WIDTH => 5,
         CDC_SYNC_STAGES     => 2,
         USE_ADV_FEATURES    => "0004"     -- wr_data_count only
      )
      port map (
         rst           => qnice_rst_i,
         wr_clk        => qnice_clk_i,
         wr_en         => qnice_kin_push,
         din           => qnice_kin_byte,
         wr_data_count => qnice_kin_count,
         rd_clk        => main_clk,
         rd_en         => main_kin_take,
         dout          => main_kin_byte,
         empty         => main_kin_empty,
         sleep         => '0',
         injectsbiterr => '0',
         injectdbiterr => '0'
      ); -- i_kin_fifo

   main_ps2k_valid   <= not main_kin_empty when main_kin_grant = '1' else main_kbd_tx_valid;
   main_ps2k_data    <= main_kin_byte      when main_kin_grant = '1' else main_kbd_tx_data;
   main_kbd_tx_ready <= main_ps2k_ready and not main_kin_grant;
   main_kin_take     <= main_kin_grant and not main_kin_empty and main_ps2k_ready;

   p_main_kin : process (main_clk)
   begin
      if rising_edge(main_clk) then
         if main_kin_grant = '0' then
            if main_kbd_tx_valid = '1' then
               main_kin_quiet <= 0;
            elsif main_kin_quiet /= CORE_CLK_SPEED / 500 then
               main_kin_quiet <= main_kin_quiet + 1;
            elsif main_kin_empty = '0' then
               main_kin_grant <= '1';
               main_kin_quiet <= 0;
            end if;
         else
            if main_kin_empty = '0' then
               main_kin_quiet <= 0;
            elsif main_kin_quiet /= CORE_CLK_SPEED / 500 then
               main_kin_quiet <= main_kin_quiet + 1;
            else
               main_kin_grant <= '0';
               main_kin_quiet <= 0;
            end if;
         end if;
         if main_rst = '1' then
            main_kin_grant <= '0';
            main_kin_quiet <= 0;
         end if;
      end if;
   end process p_main_kin;

   -- The turbo switch: CAPS LOCK (it latches) down = the CPU at 33 MHz, up = full speed
   -- (z486's throttle, cpu_slow; the keyboard sends the PC nothing for it)
   p_main_turbo : process (main_clk)
   begin
      if rising_edge(main_clk) then
         if main_kb_key_num_i = 72 then             -- CAPS LOCK
            main_cpu_slow <= not main_kb_key_pressed_n_i;
         end if;
      end if;
   end process p_main_turbo;

   -- The paddle lines. The framework names them as the C64 does: POT X is pin 9, a 1351's x
   -- (a mouSTer in C64 mode came out the right way round so, 2026-11-02); main_iot_arm(23)
   -- (qmon.py c1351 swap) swaps them. The game port's second fire button is on pin 9, POT X,
   -- as the C64GS's, or on pin 5 when the menu says so (C_MENU_JOY_P5: a two-button stick that
   -- has it there, qmon.py joy, 2026-11-02); the third on the other line.
   main_m1351_x   <= main_pot1_y_i when main_iot_arm(23) = '1' else main_pot1_x_i;
   main_m1351_y   <= main_pot1_x_i when main_iot_arm(23) = '1' else main_pot1_y_i;
   main_fire2_pot <= main_pot2_y_i when main_osm_control_i(C_MENU_JOY_P5) = '1' else main_pot2_x_i;
   main_fire3_pot <= main_pot2_x_i when main_osm_control_i(C_MENU_JOY_P5) = '1' else main_pot2_y_i;

   -- A joystick on port 2 as the PC's game port joystick (201h). Fire is button 1; a second
   -- and third fire button on the paddle lines (main_fire2_pot, main_fire3_pot: the C64 two-
   -- and three-button joysticks connect them to +5 V) are buttons 2 and 3. A pressed one reads near 255 here
   -- (M2M inverts the paddle values), an open line near 0. The directions and fire come from
   -- M2M raw (its debouncer is two flip-flops since the Amiga mouse's quadrature, which port 1
   -- needs unfiltered): debounced here, port 2 only. A switch's contacts bounce for a few ms
   -- as they close and open, and a game that counts presses (Jazz Jackrabbit's menus) took a
   -- bounce for another press. A line's new state is taken once it has differed from the
   -- debounced one for C_JOY_DEB_MS millisecond ticks in a row (4 to 5 ms late); a blip back
   -- restarts the count.
   p_main_joy : process (main_clk)
   begin
      if rising_edge(main_clk) then
         main_joy_raw <= not (main_joy_2_fire_n_i & main_joy_2_up_n_i & main_joy_2_down_n_i &
                              main_joy_2_left_n_i & main_joy_2_right_n_i);
         if main_joy_ms_div = CORE_CLK_SPEED / 1000 - 1 then
            main_joy_ms_div <= 0;
            main_joy_ms     <= '1';
         else
            main_joy_ms_div <= main_joy_ms_div + 1;
            main_joy_ms     <= '0';
         end if;
         for i in 0 to 4 loop
            if main_joy_raw(i) = main_joy_deb(i) then
               main_joy_cnt(i) <= 0;
            elsif main_joy_ms = '1' then
               if main_joy_cnt(i) = C_JOY_DEB_MS - 1 then
                  main_joy_deb(i) <= main_joy_raw(i);
                  main_joy_cnt(i) <= 0;
               else
                  main_joy_cnt(i) <= main_joy_cnt(i) + 1;
               end if;
            end if;
         end loop;
         if unsigned(main_fire2_pot) >= 192 then
            main_joy_b2 <= '1';
         elsif unsigned(main_fire2_pot) < 64 then
            main_joy_b2 <= '0';
         end if;
         if unsigned(main_fire3_pot) >= 192 then
            main_joy_b3 <= '1';
         elsif unsigned(main_fire3_pot) < 64 then
            main_joy_b3 <= '0';
         end if;
      end if;
   end process p_main_joy;

   -- The menu's "Axes": Digital (the default), the directions straight to the game port; or a
   -- ramp (joy_ramp.vhd): the axes move towards a held direction's end in 0.35 or 0.7 s and back
   -- to centre in 0.1 s ("Snap to centre": at once), through joystick.v's analog input (which
   -- z486_sources.py makes take it whenever it is off centre); the directions then don't reach
   -- the game port, the buttons do.
   main_joy_ramp_on <= main_osm_control_i(C_MENU_JOY_RAMP) or main_osm_control_i(C_MENU_JOY_RAMP_SLOW);

   i_joy_ramp : entity work.joy_ramp
      port map (
         clk_i    => main_clk,
         tick_i   => main_joy_ms,
         enable_i => main_joy_ramp_on,
         slow_i   => main_osm_control_i(C_MENU_JOY_RAMP_SLOW),
         snap_i   => main_osm_control_i(C_MENU_JOY_SNAP),
         up_i     => main_joy_deb(3),
         down_i   => main_joy_deb(2),
         left_i   => main_joy_deb(1),
         right_i  => main_joy_deb(0),
         ana_o    => main_joy_ana
      ); -- i_joy_ramp

   main_joy_dirs <= "0000" when main_joy_ramp_on = '1' else main_joy_deb(3 downto 0);
   main_joy_dig  <= '0' & main_joy_b3 & main_joy_b2 & main_joy_deb(4) & main_joy_dirs;

   -- the menu's "Mouse speed": the port's motion times 1, 1.5, 2 or 3
   main_mouse_speed <= "11" when main_osm_control_i(C_MENU_MOUSE_3)  = '1' else
                       "10" when main_osm_control_i(C_MENU_MOUSE_2)  = '1' else
                       "01" when main_osm_control_i(C_MENU_MOUSE_15) = '1' else
                       "00";

   -- A mouse on joystick port 1 as the PC's PS/2 mouse, always there (the BIOS waits for good
   -- for a mouse that does not answer). Not reset with the PC either.
   i_pc_mouse : entity work.pc_mouse
      generic map (
         G_CLK_HZ        => CORE_CLK_SPEED
      )
      port map (
         clk_i           => main_clk,
         rst_i           => main_rst,
         up_n_i          => main_joy_1_up_n_i,
         down_n_i        => main_joy_1_down_n_i,
         left_n_i        => main_joy_1_left_n_i,
         right_n_i       => main_joy_1_right_n_i,
         fire_n_i        => main_joy_1_fire_n_i,
         pot_x_i         => main_m1351_x,
         pot_y_i         => main_m1351_y,
         flip_i          => main_iot_arm(22 downto 21),
         c1351_o         => main_c1351,
         pin9_i          => main_pot1_x_i,             -- an Amiga mouse's right button
         pin5_i          => main_pot1_y_i,             -- and middle (a mouSTer's activepotlines)
         key_num_i       => main_kb_key_num_i,
         key_pressed_n_i => main_kb_key_pressed_n_i,
         speed_i         => main_mouse_speed,
         ext_stb_i       => main_mouse_ext_stb,
         ext_dx_i        => main_mouse_ext_dx,
         ext_dy_i        => main_mouse_ext_dy,
         ext_btn_i       => main_mouse_ext_btn,
         tx_valid_o      => main_mouse_tx_valid,
         tx_data_o       => main_mouse_tx_data,
         tx_ready_i      => main_mouse_tx_ready,
         rx_valid_i      => main_mouse_rx_valid,
         rx_data_i       => main_mouse_rx_data
      ); -- i_pc_mouse

   -- The mouse from outside (C_DEV_PC_CTL 0x0051/0x0052): one entry per clock into pc_mouse
   i_min_fifo : xpm_fifo_async
      generic map (
         FIFO_MEMORY_TYPE    => "distributed",
         FIFO_WRITE_DEPTH    => 16,
         WRITE_DATA_WIDTH    => 24,
         READ_DATA_WIDTH     => 24,
         READ_MODE           => "fwft",
         FIFO_READ_LATENCY   => 0,
         WR_DATA_COUNT_WIDTH => 5,
         CDC_SYNC_STAGES     => 2,
         USE_ADV_FEATURES    => "0004"     -- wr_data_count only
      )
      port map (
         rst           => qnice_rst_i,
         wr_clk        => qnice_clk_i,
         wr_en         => qnice_min_push,
         din           => qnice_min_din,
         wr_data_count => qnice_min_count,
         rd_clk        => main_clk,
         rd_en         => main_min_take,
         dout          => main_min_dout,
         empty         => main_min_empty,
         sleep         => '0',
         injectsbiterr => '0',
         injectdbiterr => '0'
      ); -- i_min_fifo

   main_min_take <= not main_min_empty;

   p_main_min : process (main_clk)
   begin
      if rising_edge(main_clk) then
         main_mouse_ext_stb <= '0';
         if main_min_empty = '0' then
            main_mouse_ext_stb <= '1';
            main_mouse_ext_dx  <= main_min_dout(7 downto 0);
            main_mouse_ext_dy  <= main_min_dout(15 downto 8);
            main_mouse_ext_btn <= main_min_dout(18 downto 16);
         end if;
         if main_rst = '1' then
            main_mouse_ext_btn <= "000";
         end if;
      end if;
   end process p_main_min;

   i_ps2_mouse : entity work.ps2_device
      generic map (
         G_PS2_DIV  => CORE_CLK_SPEED / 32_000  -- 16 kHz
      )
      port map (
         clk_i      => main_clk,
         rst_i      => main_rst,
         tx_valid_i => main_mouse_tx_valid,
         tx_data_i  => main_mouse_tx_data,
         tx_ready_o => main_mouse_tx_ready,
         rx_valid_o => main_mouse_rx_valid,
         rx_data_o  => main_mouse_rx_data,
         ps2_clk_i  => main_mouse_host_clk,
         ps2_dat_i  => main_mouse_host_dat,
         ps2_clk_o  => main_mouse_dev_clk,
         ps2_dat_o  => main_mouse_dev_dat
      ); -- i_ps2_mouse

   -- Debug: every 2^20 clocks (16 ms) a snapshot of the PC's state, still for long enough to
   -- cross to QNICE whole (cdc_stable). The log keeps the last 4096 entries: bits 9..8 say
   -- what bits 7..0 are, 00 a byte of the PC's debug port (the BIOS's port 0x402, the
   -- watchdog's stall messages), 01 a POST code, only when it changes (the Bochs BIOS writes
   -- port 0x80 as an I/O delay, thousands of zeros), 10 a byte from the 8042 to the keyboard,
   -- 11 one from the keyboard. Each PC reset starts the counters and the log afresh.
   p_main_dbg : process (main_clk)
   begin
      if rising_edge(main_clk) then
         main_dbg_tick <= main_dbg_tick + 1;
         main_dbg_vs_d <= video_vs_o;
         if video_vs_o = '1' and main_dbg_vs_d = '0' then
            main_dbg_vs_cnt <= main_dbg_vs_cnt + 1;
         end if;
         if main_dbg_post_write = '1' then
            main_dbg_post_cnt <= main_dbg_post_cnt + 1;
         end if;
         if main_dbg_log_wr = '1' then
            main_dbg_log_cnt <= main_dbg_log_cnt + 1;
         end if;
         -- the CPU's reads of the framebuffer and the read buffer's bursts (main_memory.sv)
         if main_fb_rd = '1' then
            main_vram_rd_cnt <= main_vram_rd_cnt + 1;
         end if;
         if main_rb_fill = '1' then
            main_vram_fill_cnt <= main_vram_fill_cnt + 1;
         end if;
         if main_dbg_tick = 0 then
            main_dbg_snap_cnt <= main_dbg_snap_cnt + 1;
            main_dbg_vram <= std_logic_vector(main_vram_fill_cnt) & std_logic_vector(main_vram_rd_cnt);
            main_dbg_snap <= main_dbg_io_wr & main_dbg_io_rd & "0000" & main_dbg_sb_req & main_joy_dig &
                             main_l2_on &
                             main_l2_misses & main_l2_hits &
                             std_logic_vector(main_dbg_snap_cnt) &
                             std_logic_vector(main_dbg_vs_cnt) &
                             std_logic_vector(main_dbg_log_cnt) &
                             main_dbg_cpu_eip &
                             main_dbg_cpu_cs &
                             std_logic_vector(main_dbg_post_cnt) & main_dbg_post_code &
                             "000000" & main_pc_reset & main_dbg_mem_busy & main_dbg_cpu_pe &
                             main_dbg_first_instr & main_dbg_vga_bad & main_dbg_vga_checked &
                             main_dbg_bios_loaded & main_dbg_boot_stage;
            -- the PICs and the 8042 (z486_sources.py): master ISR:IRR, slave ISR:IRR, slave
            -- IMR:master IMR, the IRQ lines, the 8042's state and FIFOs, the INTAs the PIC
            -- acknowledged with another vector than the CPU took, the last one's two vectors;
            -- the paddle values of port 1 (Y:X) and port 2, a 1351 on port 1 (pc_mouse.vhd);
            -- the keyboard translator's state (pc_keyboard.vhd, words 12:11); native's
            -- measurement (p_main_native): word 15 the last frame's width, its 70 Hz flag, the
            -- framebuffer on; 14 its lines, the frames alike so far; 13 the accepted width and
            -- 70 Hz flag; word 10's top the accepted lines
            main_dbg_snap2 <= std_logic_vector(main_nat_w) & main_nat_f & main_fb_en & "00" &
                              std_logic_vector(main_nat_h) &
                              std_logic_vector(to_unsigned(main_nat_same, 3)) & '0' &
                              main_nat_size(23 downto 12) & main_nat_size(24) & "000" &
                              main_dbg_kbd &
                              main_nat_size(11 downto 0) & "000" & main_c1351 &
                              main_pot2_y_i & main_pot2_x_i & main_pot1_y_i & main_pot1_x_i &
                              main_dbg_inta_last & main_dbg_inta_bad &
                              main_dbg_ps2_fifo & main_dbg_ps2 & main_dbg_irq &
                              main_dbg_pic(7 downto 0) & main_dbg_pic(31 downto 24) &
                              main_dbg_pic(15 downto 8) & main_dbg_pic(23 downto 16) &
                              main_dbg_pic(39 downto 32) & main_dbg_pic(47 downto 40);
         end if;
         if main_dbg_post_write = '1' then
            main_dbg_post_last <= main_dbg_post_code;
         end if;
         if main_pc_reset = '1' then
            main_dbg_post_last <= x"00";
            main_dbg_post_cnt <= (others => '0');
            main_dbg_log_cnt  <= (others => '0');
            main_dbg_vs_cnt   <= (others => '0');
         end if;
      end if;
   end process p_main_dbg;

   main_dbg_post_new  <= '1' when main_dbg_post_write = '1' and main_dbg_post_code /= main_dbg_post_last
                    else '0';
   -- the log: bits 9..8 the kind (00 a character, 01 a POST code, 10 to the device, 11 from it),
   -- bit 10 the mouse (else the keyboard)
   main_dbg_log_wr    <= main_dbg_post_new or main_dbg_log_we or main_kbd_rx_valid or
                         (main_kbd_tx_valid and main_kbd_tx_ready) or main_mouse_rx_valid or
                         (main_mouse_tx_valid and main_mouse_tx_ready);
   main_dbg_log_entry <= "0001" & main_dbg_post_code when main_dbg_post_new = '1' else
                         "0000" & main_dbg_log_byte  when main_dbg_log_we = '1' else
                         "0010" & main_kbd_rx_data   when main_kbd_rx_valid = '1' else
                         "0011" & main_kbd_tx_data   when (main_kbd_tx_valid and main_kbd_tx_ready) = '1' else
                         "0110" & main_mouse_rx_data when main_mouse_rx_valid = '1' else
                         "0111" & main_mouse_tx_data;

   i_dbg_log : entity work.dualport_2clk_ram
      generic map (
         ADDR_WIDTH => 12,
         DATA_WIDTH => 12,
         FALLING_B  => true                    -- QNICE's device convention
      )
      port map (
         clock_a    => main_clk,
         address_a  => std_logic_vector(main_dbg_log_cnt(11 downto 0)),
         data_a     => main_dbg_log_entry,
         wren_a     => main_dbg_log_wr,
         q_a        => open,
         clock_b    => qnice_clk_i,
         address_b  => qnice_dev_addr_i(11 downto 0),
         q_b        => qnice_dbg_log_q
      ); -- i_dbg_log

   -- The IDE trace: the last 512 events of the disks' controllers (pc_mgmt.vhd has the list),
   -- each with its sequence number and the time in 1.024 ms steps (65536 clocks). Not cleared
   -- by a PC reset: what led up to one stays readable.
   p_main_trace : process (main_clk)
   begin
      if rising_edge(main_clk) then
         main_tr_div <= main_tr_div + 1;
         if main_tr_div = x"FFFF" then
            main_tr_ms <= main_tr_ms + 1;
         end if;
         if main_tr_we = '1' then
            main_tr_seq <= main_tr_seq + 1;
         end if;
      end if;
   end process p_main_trace;
   main_tr_entry <= std_logic_vector(main_tr_seq) & std_logic_vector(main_tr_ms) & main_tr_d;

   i_ide_trace : entity work.dualport_2clk_ram
      generic map (
         ADDR_WIDTH => 9,
         DATA_WIDTH => 96,
         FALLING_B  => true                    -- QNICE's device convention
      )
      port map (
         clock_a    => main_clk,
         address_a  => std_logic_vector(main_tr_seq(8 downto 0)),
         data_a     => main_tr_entry,
         wren_a     => main_tr_we,
         q_a        => open,
         clock_b    => qnice_clk_i,
         address_b  => qnice_dev_addr_i(11 downto 3),
         q_b        => qnice_tr_q
      ); -- i_ide_trace

   -- The DMA and Sound Blaster I/O trace: the last 1024 of these, each with the time in
   -- microseconds (qmon.py iotrace):
   --   kind 0  a write to the DMA controllers (00-0F, C0-DF), their page registers (81-8F),
   --           the PICs (20/A0 but a plain end of interrupt and OCW3, which interrupt handlers
   --           and the CD-ROM driver's polling write all the time; 21 when it changes the
   --           mask), the 8042 (60, 64), the Sound Blaster (224-22F, not its FM ports) or the
   --           floppy controller (3F2 DOR, 3F4 DSR, 3F5 FIFO: commands, 3F7 CCR)
   --   kind 1  a read of the DSP (22A, 22E, 22F), the mixer (225), the DMA status (08, D0),
   --           the 8042 (60, 64) or the floppy controller (3F5: result bytes, 3F7: DIR); a read
   --           that returns what the last one logged did is left out (polling)
   --   kind 2  the Sound Blaster's IRQ rises
   --   kind 3  its DMA request waited 64 us or more before the DMA controller answered (bits
   --           31..16 the microseconds, 7..0 which request: 1 8-bit, 2 16-bit)
   --   kind 4  a request has waited 1 ms (the card has nothing to play); the trace stops
   --           there when QNICE started it so, until QNICE starts it again
   --   kind 5  a new DMA command the DSP held back for 64 us or more has started (bits 31..16
   --           the microseconds; sound_dsp.v waits for the block in progress to end)
   --   kind 6  a new DMA command has been held back for 1 ms
   --   kind 7  a DMA output sample jumped from the one before (left channel) by the threshold
   --           or more (main_iot_arm(19..12), in 256ths; bits 7..0 the jump in 256ths, 31..16
   --           its index in the DSP's block: a late buffer half jumps at index 0); with bit 12
   --           set, the DSP's output itself jumped so (before z486_mega65.sv's output stage),
   --           bits 9..8 why: 0 a DMA sample, 1 the DSP holds it at 0 (speaker off in SB Pro
   --           mode, 80h), 2 a direct output or ADPCM
   -- QNICE can also stop it (main_iot_arm(9)), or start it to stop when full (main_iot_arm(11):
   -- the first 1024 entries instead of the last). Started with main_iot_arm(26) ("timer"), kinds
   -- 0 and 1 take the timer and port 61h too: writes to 40-43h and 61h, reads of 40-42h and
   -- 61h (a program waiting on the speaker timer's output or the refresh bit, SpeedSys).
   -- Started with main_iot_arm(27) and (26) ("vga", both bits 3 and 4 of 0x0004), kinds 0 and 1
   -- are the VGA's ports (3B0-3DF, the reads but the input status 3BA/3DA, which drivers poll)
   -- and the ET4000/W32's (21xx), nothing else: a display driver's mode set, its bank switches.
   -- Started with main_iot_arm(27) ("mpu") alone, kinds 0 and 1 are the MPU-401's ports (330h
   -- and 331h, the MT-32's MIDI; every write, the reads as kind 1), the DMA controllers and the PICs as
   -- above but for the timer's, keyboard's and mouse's interrupts (specific ends of IRQ 0, 1,
   -- 12 and the cascade, mask changes of IRQ 0-2 and 12: Windows' VPICD masks, ends and
   -- unmasks IRQ 0 every tick, 1024 entries would be 18 seconds of it), the 8042, the Sound
   -- Blaster and the floppy out; kind 2 with bit 12 set is a change of IRQ line 3, 5, 7, 9,
   -- 10 or 11 (bits 3..0 the line, bit 7 its level).
   -- Bits 63..32 the time, 31..16 the port, 15..13 the kind, 7..0 the byte.
   p_main_iot : process (main_clk)
      function wr_ok (p : std_logic_vector(15 downto 0); tmr : std_logic) return boolean is
      begin
         return (tmr = '1' and (p(15 downto 2) = "00000000010000" or p = x"0061")) or
                p(15 downto 4) = x"000" or p(15 downto 5) = "00000000110" or
                (p(15 downto 4) = x"008" and p /= x"0080") or
                p = x"0060" or p = x"0064" or
                (p(15 downto 4) = x"022" and p(3 downto 2) /= "00" and p(3 downto 1) /= "100") or
                p = x"03F2" or p = x"03F4" or p = x"03F5" or p = x"03F7";   -- the floppy controller
      end function wr_ok;
      function pic_ok (p : std_logic_vector(15 downto 0); v, imr : std_logic_vector(7 downto 0))
         return boolean is
      begin
         return ((p = x"0020" or p = x"00A0") and v /= x"20" and v(4 downto 3) /= "01") or
                (p = x"0021" and v /= imr);
      end function pic_ok;
      function rd_ok (p : std_logic_vector(15 downto 0); tmr : std_logic) return boolean is
      begin
         return (tmr = '1' and (p = x"0040" or p = x"0041" or p = x"0042" or p = x"0061")) or
                p = x"022A" or p = x"022E" or p = x"022F" or p = x"0225" or p = x"0008" or
                p = x"00D0" or p = x"0060" or p = x"0064" or
                p = x"03F5" or p = x"03F7";                -- the floppy's results, DIR
      end function rd_ok;
      -- the VGA mode (main_iot_arm(27) and (26)): the VGA's ports and the ET4000/W32's
      function vga_port (p : std_logic_vector(15 downto 0)) return boolean is
      begin
         return p(15 downto 4) = x"03B" or p(15 downto 4) = x"03C" or p(15 downto 4) = x"03D" or
                p(15 downto 8) = x"21";
      end function vga_port;
      -- the MPU mode (main_iot_arm(27))
      function mpu_port (p : std_logic_vector(15 downto 0)) return boolean is
      begin
         return p(15 downto 1) = "000000110011000";                         -- 330, 331
      end function mpu_port;
      function dma_port (p : std_logic_vector(15 downto 0)) return boolean is
      begin
         return p(15 downto 4) = x"000" or p(15 downto 5) = "00000000110" or
                (p(15 downto 4) = x"008" and p /= x"0080");
      end function dma_port;
      function pic_snd_ok (p : std_logic_vector(15 downto 0);
                           v, imr, imr2 : std_logic_vector(7 downto 0)) return boolean is
      begin
         return (p = x"0020" and v /= x"20" and v(4 downto 3) /= "01" and
                 v /= x"60" and v /= x"61" and v /= x"62") or
                (p = x"00A0" and v /= x"20" and v(4 downto 3) /= "01" and v /= x"64") or
                (p = x"0021" and ((v xor imr) and x"F8") /= x"00") or
                (p = x"00A1" and ((v xor imr2) and x"EF") /= x"00");
      end function pic_snd_ok;
      function lowest (v : std_logic_vector(15 downto 0)) return natural is
      begin
         for i in 0 to 15 loop
            if v(i) = '1' then
               return i;
            end if;
         end loop;
         return 0;
      end function lowest;
      constant C_IOT_GL : std_logic_vector(15 downto 0) := x"0EA8";   -- IRQ 3, 5, 7, 9, 10, 11
      variable v_gl : natural range 0 to 15;
   begin
      if rising_edge(main_clk) then
         main_iot_tick <= '0';
         if main_iot_div = CORE_CLK_SPEED / 1_000_000 - 1 then   -- a microsecond
            main_iot_div  <= 0;
            main_iot_tick <= '1';
            main_iot_us   <= main_iot_us + 1;
         else
            main_iot_div  <= main_iot_div + 1;
         end if;

         main_iot_irq_d <= main_dbg_sb_irq;
         if main_dbg_sb_irq = '1' and main_iot_irq_d = '0' then
            main_iot_irq_p <= '1';
         end if;
         main_iot_req_d <= main_dbg_sb_req;
         if main_dbg_sb_req = "00" then
            if main_iot_wait >= 64 then
               main_iot_stall_p   <= '1';
               main_iot_stall     <= main_iot_wait;
               main_iot_stall_req <= main_iot_req_d;
            end if;
            main_iot_wait <= (others => '0');
         elsif main_iot_tick = '1' and main_iot_wait /= x"FFFF" then
            main_iot_wait <= main_iot_wait + 1;
            if main_iot_wait = 999 then
               main_iot_freeze_p <= '1';
            end if;
         end if;
         if main_dbg_sb_cmd_wait = '0' then
            if main_iot_cwait >= 64 then
               main_iot_cdef_p <= '1';
               main_iot_cdef   <= main_iot_cwait;
            end if;
            main_iot_cwait <= (others => '0');
         elsif main_iot_tick = '1' and main_iot_cwait /= x"FFFF" then
            main_iot_cwait <= main_iot_cwait + 1;
            if main_iot_cwait = 999 then
               main_iot_clong_p <= '1';
            end if;
         end if;
         if main_dbg_io_wr_stb = '1' and main_dbg_io_wr(23 downto 8) = x"0021" then
            main_iot_imr <= main_dbg_io_wr(7 downto 0);
         end if;
         if main_dbg_io_wr_stb = '1' and main_dbg_io_wr(23 downto 8) = x"00A1" then
            main_iot_imr2 <= main_dbg_io_wr(7 downto 0);
         end if;
         if main_dbg_sb_smp_stb = '1' and
            unsigned(main_dbg_sb_smp_dif(15 downto 8)) >= unsigned(main_iot_arm(19 downto 12)) then
            main_iot_jump_p <= '1';
            main_iot_jump   <= main_dbg_sb_smp_dif(15 downto 8);
            main_iot_jpos   <= main_dbg_sb_smp_pos;
         end if;
         if main_dbg_sb_out_stb = '1' and
            unsigned(main_dbg_sb_out_dif(15 downto 8)) >= unsigned(main_iot_arm(19 downto 12)) then
            main_iot_ojump_p <= '1';
            main_iot_ojump   <= main_dbg_sb_out_dif(15 downto 8);
            main_iot_owhy    <= main_dbg_sb_out_why;
         end if;

         main_iot_we <= '0';
         -- stopping when full: the 1024th entry may be on its way (main_iot_we)
         if main_iot_run = '1' and (main_iot_arm(11) = '0' or main_iot_cnt < 1023 or
                                    (main_iot_cnt = 1023 and main_iot_we = '0')) then
            if main_dbg_io_wr_stb = '1' and
               ((main_iot_arm(27) = '0' and
                 (wr_ok(main_dbg_io_wr(23 downto 8), main_iot_arm(26)) or
                  pic_ok(main_dbg_io_wr(23 downto 8), main_dbg_io_wr(7 downto 0), main_iot_imr))) or
                (main_iot_arm(27) = '1' and main_iot_arm(26) = '0' and
                 (mpu_port(main_dbg_io_wr(23 downto 8)) or dma_port(main_dbg_io_wr(23 downto 8)) or
                  pic_snd_ok(main_dbg_io_wr(23 downto 8), main_dbg_io_wr(7 downto 0),
                             main_iot_imr, main_iot_imr2))) or
               (main_iot_arm(27) = '1' and main_iot_arm(26) = '1' and
                vga_port(main_dbg_io_wr(23 downto 8)))) and
               not (main_iot_arm(25) = '1' and (main_dbg_io_wr(23 downto 8) = x"000C" or
                                                main_dbg_io_wr(23 downto 8) = x"00D8")) then
               main_iot_entry <= std_logic_vector(main_iot_us) & main_dbg_io_wr(23 downto 8) &
                                 "000" & "00000" & main_dbg_io_wr(7 downto 0);
               main_iot_we    <= '1';
            elsif main_dbg_io_rd_stb = '1' and
                  ((main_iot_arm(27) = '0' and rd_ok(main_dbg_io_rd(23 downto 8), main_iot_arm(26))) or
                   (main_iot_arm(27) = '1' and main_iot_arm(26) = '0' and
                    (mpu_port(main_dbg_io_rd(23 downto 8)) or
                     main_dbg_io_rd(23 downto 8) = x"0008" or
                     main_dbg_io_rd(23 downto 8) = x"00D0")) or
                   (main_iot_arm(27) = '1' and main_iot_arm(26) = '1' and
                    vga_port(main_dbg_io_rd(23 downto 8)) and
                    main_dbg_io_rd(23 downto 8) /= x"03DA" and
                    main_dbg_io_rd(23 downto 8) /= x"03BA")) and
                  main_dbg_io_rd /= main_iot_last_rd and
                  not (main_iot_arm(25) = '1' and (main_dbg_io_rd(23 downto 8) = x"0008" or
                                                   main_dbg_io_rd(23 downto 8) = x"00D0")) then
               main_iot_entry  <= std_logic_vector(main_iot_us) & main_dbg_io_rd(23 downto 8) &
                                  "001" & "00000" & main_dbg_io_rd(7 downto 0);
               main_iot_we     <= '1';
               main_iot_last_rd <= main_dbg_io_rd;
            elsif main_iot_irq_p = '1' then
               main_iot_entry <= std_logic_vector(main_iot_us) & x"0000" & "010" & "00000" & x"00";
               main_iot_we    <= '1';
               main_iot_irq_p <= '0';
            elsif main_iot_gl_p /= x"0000" then
               v_gl := lowest(main_iot_gl_p);
               main_iot_entry <= std_logic_vector(main_iot_us) & x"0000" & "010" & "10000" &
                                 main_dbg_irq(v_gl) & "000" &
                                 std_logic_vector(to_unsigned(v_gl, 4));
               main_iot_we    <= '1';
               main_iot_gl_p(v_gl) <= '0';
            elsif main_iot_stall_p = '1' then
               main_iot_entry   <= std_logic_vector(main_iot_us) & std_logic_vector(main_iot_stall) &
                                   "011" & "00000" & "000000" & main_iot_stall_req;
               main_iot_we      <= '1';
               main_iot_stall_p <= '0';
            elsif main_iot_freeze_p = '1' then
               main_iot_entry    <= std_logic_vector(main_iot_us) & x"0000" & "100" & "00000" &
                                    "000000" & main_dbg_sb_req;
               main_iot_we       <= '1';
               main_iot_freeze_p <= '0';
               main_iot_run      <= not main_iot_arm(8);
            elsif main_iot_cdef_p = '1' then
               main_iot_entry  <= std_logic_vector(main_iot_us) & std_logic_vector(main_iot_cdef) &
                                  "101" & "00000" & x"00";
               main_iot_we     <= '1';
               main_iot_cdef_p <= '0';
            elsif main_iot_clong_p = '1' then
               main_iot_entry   <= std_logic_vector(main_iot_us) & x"0000" & "110" & "00000" & x"00";
               main_iot_we      <= '1';
               main_iot_clong_p <= '0';
            elsif main_iot_jump_p = '1' then
               main_iot_entry  <= std_logic_vector(main_iot_us) & main_iot_jpos & "111" & "00000" &
                                  main_iot_jump;
               main_iot_we     <= '1';
               main_iot_jump_p <= '0';
            elsif main_iot_ojump_p = '1' then
               main_iot_entry   <= std_logic_vector(main_iot_us) & x"0000" & "111" & "100" &
                                   main_iot_owhy & main_iot_ojump;
               main_iot_we      <= '1';
               main_iot_ojump_p <= '0';
            end if;
         end if;
         if main_iot_we = '1' then
            main_iot_cnt <= main_iot_cnt + 1;
            if main_iot_cnt = 1023 then
               main_iot_full <= '1';
            end if;
         end if;
         if main_iot_arm(11) = '1' and main_iot_cnt >= 1024 then
            main_iot_run <= '0';
         end if;
         main_iot_gl_d <= main_dbg_irq;
         for i in 0 to 15 loop
            if C_IOT_GL(i) = '1' and main_iot_arm(27) = '1' and main_dbg_irq(i) /= main_iot_gl_d(i) then
               main_iot_gl_p(i) <= '1';
            end if;
         end loop;

         -- QNICE (re)starts it: empty, running
         main_iot_arm_d <= main_iot_arm;
         if main_iot_arm(7 downto 0) /= main_iot_arm_d(7 downto 0) then
            main_iot_run      <= '1';
            main_iot_cnt      <= (others => '0');
            main_iot_full     <= '0';
            main_iot_we       <= '0';
            main_iot_irq_p    <= '0';
            main_iot_stall_p  <= '0';
            main_iot_freeze_p <= '0';
            main_iot_cdef_p   <= '0';
            main_iot_clong_p  <= '0';
            main_iot_jump_p   <= '0';
            main_iot_gl_p     <= (others => '0');
            main_iot_last_rd  <= (others => '1');
         end if;
         if main_iot_arm(9) = '1' then
            main_iot_run <= '0';
         end if;
      end if;
   end process p_main_iot;

   main_iot_stat <= main_iot_run & main_iot_full & std_logic_vector(main_iot_cnt);

   i_io_trace : entity work.dualport_2clk_ram
      generic map (
         ADDR_WIDTH => 10,
         DATA_WIDTH => 64,
         FALLING_B  => true                    -- QNICE's device convention
      )
      port map (
         clock_a    => main_clk,
         address_a  => std_logic_vector(main_iot_cnt(9 downto 0)),
         data_a     => main_iot_entry,
         wren_a     => main_iot_we,
         q_a        => open,
         clock_b    => qnice_clk_i,
         address_b  => qnice_dev_addr_i(11 downto 2),
         q_b        => qnice_iot_q
      ); -- i_io_trace

   i_cdc_iot_arm : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 28,
         G_REGISTER_SRC => false
      )
      port map (
         src_clk_i  => qnice_clk_i,
         src_data_i => qnice_iot_arm,
         dst_clk_i  => main_clk,
         dst_data_o => main_iot_arm
      ); -- i_cdc_iot_arm

   -- the VGA repeats each row (200/240-line modes): crt_post.vhd's TV scanlines pair the lines;
   -- the SVGA framebuffer is shown: they pair them with the CRT menu's "Pairs" too
   i_cdc_vga_dbl : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 2,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i     => main_clk,
         src_data_i(0) => main_vga_dbl,
         src_data_i(1) => main_fb_en,
         dst_clk_i     => qnice_clk_i,
         dst_data_o    => qnice_vga_dbl
      ); -- i_cdc_vga_dbl

   i_cdc_iot_stat : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 18,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i  => main_clk,
         src_data_i => main_iot_stat,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_iot_stat
      ); -- i_cdc_iot_stat

   i_cdc_dbg_mt32 : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 16,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i  => mt32_clk,
         src_data_i => mt32_dbg,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_dbg_mt32
      ); -- i_cdc_dbg_mt32

   i_cdc_dbg_w32 : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 32,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i  => main_clk,
         src_data_i => main_dbg_w32,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_dbg_w32
      ); -- i_cdc_dbg_w32

   -- M2M-UPSTREAM vga-polarity: a VGA card tells an analog monitor how many lines its mode has by
   -- the sync polarity, from the misc output register (port 3C2h: bit 6 HSYNC, bit 7 VSYNC, 1 =
   -- negative): +/- 350 lines (EGA modes), -/+ 400 (DOS text, 320x200), -/- 480. z486's vga.v
   -- keeps those bits (general_hsync/general_vsync) but makes active-high syncs, and MiSTer's
   -- video_cleaner makes them active-high in any case, which the scaler wants; so on the VGA
   -- connector every mode had +/+ and a monitor had to guess: a Dell took DOS text for 640x350,
   -- sampled the 720-pixel lines with the wrong clock (uneven strokes, shimmer, edges cut off)
   -- and its auto adjust could not fix it. The bits come from the PC's writes to 3C2h (as
   -- vga.v takes them: no reset), the analog pipeline turns the connector's syncs to match.
   p_main_vga_pol : process (main_clk)
   begin
      if rising_edge(main_clk) then
         if main_dbg_io_wr_stb = '1' and main_dbg_io_wr(23 downto 8) = x"03C2" then
            main_vga_pol <= main_dbg_io_wr(7) & main_dbg_io_wr(6);
         end if;
      end if;
   end process p_main_vga_pol;

   video_vga_pol_o <= main_vga_pol;

   -- Native (M2M-UPSTREAM native): the PC's picture size as ascal sees it: the pixels (ce) of
   -- the widest line's display enable, the lines of a frame; the SVGA framebuffer's size while
   -- ascal shows it. A size counts once it held for eight frames (mode changes pass through
   -- odd frames). Bit 24: the frames are shorter than 1/65 s (main_clk's clocks from one
   -- vblank to the next), as a VGA's 400- and 350-line modes at 70 Hz with "Refresh: Original
   -- (VGA)"; with "60 Hz (HDMI)" (video_f60) every mode runs at 60 Hz. Held for the same eight
   -- frames as the size.
   p_main_native : process (main_clk)
      constant C_PER_65HZ : natural := CORE_CLK_SPEED / 65;
      variable v_de : std_logic;
      variable v_w  : unsigned(11 downto 0);
      variable v_l  : unsigned(11 downto 0);
      variable v_f  : std_logic;
   begin
      if rising_edge(main_clk) then
         if main_nat_per /= (main_nat_per'range => '1') then
            main_nat_per <= main_nat_per + 1;
         end if;
         if main_nat_per = C_PER_65HZ then
            main_nat_slow <= '1';
         end if;
         if video_ce_o = '1' then
            v_de := not (video_hblank_o or video_vblank_o);
            v_w  := main_nat_wmax;
            v_l  := main_nat_lines;
            main_nat_de_d <= v_de;
            main_nat_vb_d <= video_vblank_o;
            if v_de = '1' then
               main_nat_cnt <= main_nat_cnt + 1;
            elsif main_nat_de_d = '1' then             -- a line ended
               if main_nat_cnt > v_w then
                  v_w := main_nat_cnt;
               end if;
               v_l := v_l + 1;
               main_nat_cnt <= (others => '0');
            end if;
            if video_vblank_o = '1' and main_nat_vb_d = '0' then   -- a frame ended
               v_f := not main_nat_slow;
               if v_w = main_nat_w and v_l = main_nat_h and v_f = main_nat_f then
                  if main_nat_same = 7 then
                     main_nat_size <= v_f & std_logic_vector(v_w & v_l);
                  else
                     main_nat_same <= main_nat_same + 1;
                  end if;
               else
                  main_nat_same <= 0;
               end if;
               main_nat_w    <= v_w;
               main_nat_h    <= v_l;
               main_nat_f    <= v_f;
               main_nat_per  <= (others => '0');
               main_nat_slow <= '0';
               v_w := (others => '0');
               v_l := (others => '0');
            end if;
            main_nat_wmax  <= v_w;
            main_nat_lines <= v_l;
         end if;
         if main_fb_en = '1' then
            main_nat_size <= '0' & fb_hsize_o & fb_vsize_o;
         end if;
      end if;
   end process p_main_native;

   i_cdc_native : entity work.cdc_stable
      generic map (
         G_DATA_SIZE => 25
      )
      port map (
         src_data_i => main_nat_size,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_nat_size
      ); -- i_cdc_native

   -- The caches' switches into the PC's clock: the L2, z486's L1 (off: every access uncached)
   i_cdc_l2_on : entity work.cdc_stable
      generic map (
         G_DATA_SIZE => 2
      )
      port map (
         src_data_i => qnice_l2_on,
         dst_clk_i  => main_clk,
         dst_data_o => main_l2_on
      ); -- i_cdc_l2_on

   -- z486's fast paths one by one (debug, z486.sv fast_off_sel): quasi-static, taken by the CPU
   -- only at a pipeline flush
   i_cdc_fast_off : entity work.cdc_stable
      generic map (
         G_DATA_SIZE => 8
      )
      port map (
         src_data_i => qnice_fast_off,
         dst_clk_i  => main_clk,
         dst_data_o => main_fast_off
      ); -- i_cdc_fast_off

   -- write combining off (debug, main_memory.sv): quasi-static; the buffer still empties
   i_cdc_wc_off : entity work.cdc_stable
      generic map (
         G_DATA_SIZE => 1
      )
      port map (
         src_data_i => qnice_wc_off,
         dst_clk_i  => main_clk,
         dst_data_o => main_wc_off
      ); -- i_cdc_wc_off

   -- the read buffer off (debug, main_memory.sv): quasi-static
   i_cdc_rb_off : entity work.cdc_stable
      generic map (
         G_DATA_SIZE => 1
      )
      port map (
         src_data_i => qnice_rb_off,
         dst_clk_i  => main_clk,
         dst_data_o => main_rb_off
      ); -- i_cdc_rb_off

   -- the framebuffer read counters, a snapshot every 2^20 clocks (p_main_dbg)
   i_cdc_dbg_vram : entity work.cdc_stable
      generic map (
         G_DATA_SIZE => 64
      )
      port map (
         src_data_i => main_dbg_vram,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_dbg_vram
      ); -- i_cdc_dbg_vram

   -- the least time before a read sector's interrupt (pc_mgmt.vhd's hr_gap_i, issue 7)
   i_cdc_hr_gap : entity work.cdc_stable
      generic map (
         G_DATA_SIZE => 8
      )
      port map (
         src_data_i => qnice_hr_gap,
         dst_clk_i  => main_clk,
         dst_data_o => main_hr_gap
      ); -- i_cdc_hr_gap

   i_cdc_dbg_snap : entity work.cdc_stable
      generic map (
         G_DATA_SIZE => 256
      )
      port map (
         src_data_i => main_dbg_snap,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_dbg_snap
      ); -- i_cdc_dbg_snap

   i_cdc_dbg_snap2 : entity work.cdc_stable
      generic map (
         G_DATA_SIZE => 256
      )
      port map (
         src_data_i => main_dbg_snap2,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_dbg_snap2
      ); -- i_cdc_dbg_snap2

   -- One pixel clock enable for the picture and the OSM: the OSM canvas is the VGA's 640 wide
   video_ce_ovl_o <= video_ce_o;

   -- M2M-UPSTREAM rtg-framebuffer: ascal shows the SVGA framebuffer from HyperRAM while
   -- fb_ena_o = '1' (HDMI only). z486's DDR3 window 0x3F800000 is HyperRAM 0x400000 (below).
   fb_ena_o     <= main_fb_en;
   fb_format_o  <= '0' & main_fb_format;
   fb_base_o    <= x"00" & "01" & main_fb_base(21 downto 0);
   fb_pal_clk_o <= main_clk;

   ---------------------------------------------------------------------------------------------
   -- z486's DDR3 port in HyperRAM. DDR3 byte 0x3F800000.. (the SVGA framebuffer) is HyperRAM
   -- 0x400000..0x5FFFFF: 2 MB, the W32i's video memory (its banks, linear window and
   -- accelerator wrap there anyway; the ET4000AX's bank bit 5 and anything else above fold onto
   -- it, MT32 branch 2026-12-15); everything else (the boot image at 0x300C0000, all z486 reads
   -- there) folds into HyperRAM 0x300000..0x3FFFFF. The framework's ascal buffer has the 3 MB
   -- below 0x300000: three frames of 1 MB, triple buffered. HyperRAM 0x600000..0x67FFFF is the
   -- CM-32L's sound effects (the second half of its PCM ROM: m2m-rom.asm MT32_SFX writes it,
   -- mt32_z486.sv reads it through mt32_hrarb), which the PC cannot reach.
   ---------------------------------------------------------------------------------------------

   main_hr_addr <= "10"  & main_ddram_addr(17 downto 0) when main_ddram_addr(28 downto 19) = "0011111110" else
                   "011" & main_ddram_addr(16 downto 0);

   -- the MT-32's single reads among the PC's traffic (the PC first; mt32_hrarb.vhd)
   i_mt32_hrarb : entity work.mt32_hrarb
      port map (
         clk_i             => main_clk,
         rst_i             => main_ddram_rst,
         s_write_i         => main_ddram_we,
         s_read_i          => main_ddram_rd,
         s_address_i       => main_hr_addr,
         s_writedata_i     => main_ddram_din,
         s_byteenable_i    => main_ddram_be,
         s_burstcount_i    => main_ddram_burstcnt,
         s_readdata_o      => main_ddram_dout,
         s_readdatavalid_o => main_ddram_dout_ready,
         s_waitrequest_o   => main_ddram_busy,
         mt_req_i          => main_mt32_hr_req,
         mt_addr_i         => main_mt32_hr_addr,
         mt_accept_o       => main_mt32_hr_acc,
         mt_valid_o        => main_mt32_hr_val,
         mt_data_o         => main_mt32_hr_data,
         m_write_o         => main_arb_write,
         m_read_o          => main_arb_read,
         m_address_o       => main_arb_addr,
         m_writedata_o     => main_arb_wdata,
         m_byteenable_o    => main_arb_be,
         m_burstcount_o    => main_arb_burst,
         m_readdata_i      => main_arb_rdata,
         m_readdatavalid_i => main_arb_rdv,
         m_waitrequest_i   => main_arb_wait
      ); -- i_mt32_hrarb

   -- HyperRAM's reset in main_clk: a core reset (the reset button) resets HyperRAM, its arbiter
   -- and the HyperRAM side of the bridge (clk_m2m's hr_rst), so the main side's request FIFO
   -- resets with them, and the PC waits for them (main_pc_reset)
   i_cdc_hr_rst : xpm_cdc_async_rst
      generic map (
         RST_ACTIVE_HIGH => 1,
         DEST_SYNC_FF    => 4
      )
      port map (
         src_arst  => hr_rst_i,
         dest_clk  => main_clk,
         dest_arst => main_hr_rst
      ); -- i_cdc_hr_rst

   main_ddram_rst <= main_rst or main_hr_rst;

   i_avm_fifo_ddram : entity work.avm_fifo
      generic map (
         G_WR_DEPTH     => 16,
         G_RD_DEPTH     => 16,
         G_FILL_SIZE    => 1,
         G_ADDRESS_SIZE => 20,
         G_DATA_SIZE    => 64
      )
      port map (
         s_clk_i               => main_clk,
         s_rst_i               => main_ddram_rst,
         s_avm_waitrequest_o   => main_arb_wait,
         s_avm_write_i         => main_arb_write,
         s_avm_read_i          => main_arb_read,
         s_avm_address_i       => main_arb_addr,
         s_avm_writedata_i     => main_arb_wdata,
         s_avm_byteenable_i    => main_arb_be,
         s_avm_burstcount_i    => main_arb_burst,
         s_avm_readdata_o      => main_arb_rdata,
         s_avm_readdatavalid_o => main_arb_rdv,
         m_clk_i               => hr_clk_i,
         m_rst_i               => hr_rst_i,
         m_avm_waitrequest_i   => hr_wide_waitrequest,
         m_avm_write_o         => hr_wide_write,
         m_avm_read_o          => hr_wide_read,
         m_avm_address_o       => hr_wide_address,
         m_avm_writedata_o     => hr_wide_writedata,
         m_avm_byteenable_o    => hr_wide_byteenable,
         m_avm_burstcount_o    => hr_wide_burstcount,
         m_avm_readdata_i      => hr_wide_readdata,
         m_avm_readdatavalid_i => hr_wide_readdatavalid
      ); -- i_avm_fifo_ddram

   i_avm_decrease_ddram : entity work.avm_decrease
      generic map (
         G_SLAVE_ADDRESS_SIZE  => 20,
         G_SLAVE_DATA_SIZE     => 64,
         G_MASTER_ADDRESS_SIZE => 22,
         G_MASTER_DATA_SIZE    => 16
      )
      port map (
         clk_i                 => hr_clk_i,
         rst_i                 => hr_rst_i,
         s_avm_write_i         => hr_wide_write,
         s_avm_read_i          => hr_wide_read,
         s_avm_address_i       => hr_wide_address,
         s_avm_writedata_i     => hr_wide_writedata,
         s_avm_byteenable_i    => hr_wide_byteenable,
         s_avm_burstcount_i    => hr_wide_burstcount,
         s_avm_readdata_o      => hr_wide_readdata,
         s_avm_readdatavalid_o => hr_wide_readdatavalid,
         s_avm_waitrequest_o   => hr_wide_waitrequest,
         m_avm_write_o         => hr_core_write_o,
         m_avm_read_o          => hr_core_read_o,
         m_avm_address_o       => hr_core_address,
         m_avm_writedata_o     => hr_core_writedata_o,
         m_avm_byteenable_o    => hr_core_byteenable_o,
         m_avm_burstcount_o    => hr_core_burstcount_o,
         m_avm_readdata_i      => hr_core_readdata_i,
         m_avm_readdatavalid_i => hr_core_readdatavalid_i,
         m_avm_waitrequest_i   => hr_core_waitrequest_i
      ); -- i_avm_decrease_ddram

   hr_core_address_o <= "0000000000" & hr_core_address;

   ---------------------------------------------------------------------------------------------
   -- Audio: the samples change at the sample rate, hundreds of clocks apart (cdc_stable)
   ---------------------------------------------------------------------------------------------

   i_cdc_audio : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 32,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i  => audio_clk,
         src_data_i => audio_l & audio_r,
         dst_clk_i  => main_clk,
         dst_data_o => main_audio
      ); -- i_cdc_audio

   main_audio_left_o  <= signed(main_audio(31 downto 16));
   main_audio_right_o <= signed(main_audio(15 downto 0));

   ---------------------------------------------------------------------------------------------
   -- QNICE clock domain: video and audio settings, core devices (none yet)
   ---------------------------------------------------------------------------------------------

   -- Native: the smallest HDMI mode the PC's picture fits into at its own size: 640x480 at
   -- 60 Hz for 640x480 and 640x400, 720x480 for 720x400 text, 800x600 and 1024x768 for SVGA.
   -- A 400- or 350-line picture at 70 Hz ("Refresh: Original (VGA)") gets a VGA card's own
   -- 640x400 or 720x400 at 70 Hz (M2M-UPSTREAM vga70), so that HDMI, and VGA, which shows the
   -- HDMI picture, keep its rate; the scaler repeats or drops a frame about once a minute (the
   -- PC's 70.09 Hz and the HDMI clock's 70.09/70.11 Hz come from different clocks).
   -- The core gives 320/360-pixel lines without the VGA's pixel doubling and 200-line modes
   -- without line doubling: those come doubled (320x200 as 640x400). The scaler copies pixels
   -- into a window of that size in the middle; the monitor scales. Nothing sensible yet (the
   -- BIOS before the VGA BIOS) or larger than 1024x768: 640x480 or 1280x1024, scaled.
   p_qnice_native : process (qnice_clk_i)
      variable v_w  : natural range 0 to 4095;
      variable v_h  : natural range 0 to 4095;
      variable v_tw : natural range 0 to 8191;
      variable v_th : natural range 0 to 8191;
   begin
      if rising_edge(qnice_clk_i) then
         v_w := to_integer(unsigned(qnice_nat_size(23 downto 12)));
         v_h := to_integer(unsigned(qnice_nat_size(11 downto 0)));
         if v_w <= 400 then
            v_tw := 2 * v_w;
         else
            v_tw := v_w;
         end if;
         if v_h <= 300 then
            v_th := 2 * v_h;
         else
            v_th := v_h;
         end if;
         qnice_nat_on <= '1';
         if v_w < 256 or v_h < 160 then
            qnice_nat_mode <= C_VIDEO_HDMI_640_60;
            qnice_nat_on   <= '0';
         elsif v_tw <= 640 and v_th <= 400 and qnice_nat_size(24) = '1' then
            qnice_nat_mode <= C_VIDEO_VGA_640_70;
         elsif v_tw <= 720 and v_th <= 400 and qnice_nat_size(24) = '1' then
            qnice_nat_mode <= C_VIDEO_VGA_720_70;
         elsif v_tw <= 640 and v_th <= 480 then
            qnice_nat_mode <= C_VIDEO_HDMI_640_60;
         elsif v_tw <= 720 and v_th <= 480 then
            qnice_nat_mode <= C_VIDEO_HDMI_720_5994;
         elsif v_tw <= 800 and v_th <= 600 then
            qnice_nat_mode <= C_VIDEO_SVGA_800_60;
         elsif v_tw <= 1024 and v_th <= 768 then
            qnice_nat_mode <= C_VIDEO_SVGA_1024_60;
         else
            qnice_nat_mode <= C_VIDEO_SVGA_1280_60;
            qnice_nat_on   <= '0';
         end if;
         if v_tw <= 4095 and v_th <= 4095 then
            qnice_nat_w <= v_tw;
            qnice_nat_h <= v_th;
         end if;
      end if;
   end process p_qnice_native;

   qnice_native_o     <= qnice_nat_on & std_logic_vector(to_unsigned(qnice_nat_w, 12)) &
                         std_logic_vector(to_unsigned(qnice_nat_h, 12))
                            when qnice_osm_control_i(C_MENU_HDMI_NATIVE) = '1' else
                         (others => '0');

   qnice_hdmi_mode    <= qnice_nat_mode        when qnice_osm_control_i(C_MENU_HDMI_NATIVE) = '1' else
                         C_VIDEO_SVGA_1280_60  when qnice_osm_control_i(C_MENU_HDMI_1280) = '1' else
                         C_VIDEO_SVGA_960_60   when qnice_osm_control_i(C_MENU_HDMI_960)  = '1' else
                         C_VIDEO_SVGA_1024_60  when qnice_osm_control_i(C_MENU_HDMI_1024) = '1' else
                         C_VIDEO_SVGA_800_60   when qnice_osm_control_i(C_MENU_HDMI_800)  = '1' else
                         C_VIDEO_HDMI_4_3_50   when qnice_osm_control_i(C_MENU_HDMI_576P) = '1' else
                         C_VIDEO_HDMI_720_5994 when qnice_osm_control_i(C_MENU_HDMI_480P) = '1' else
                         C_VIDEO_HDMI_640_60   when qnice_osm_control_i(C_MENU_HDMI_640)  = '1' else
                         C_VIDEO_HDMI_16_9_60;
   qnice_video_mode_o <= qnice_hdmi_mode;

   qnice_dvi_o                <= '0';         -- HDMI with sound
   qnice_scandoubler_o        <= '0';         -- the PC's VGA is 31 kHz already
   qnice_retro15kHz_o         <= '0';
   qnice_csync_o              <= '0';
   qnice_audio_mute_o         <= '0';
   qnice_audio_filter_o       <= '0';
   qnice_zoom_crop_o          <= '0';
   -- The menu's size on HDMI (vga_osm.vhd draws cells of 16 - S pixels for the lowest set bit S,
   -- kept in the top right corner, M2M-UPSTREAM osm-anchor): half size in the 640- and 720-pixel
   -- modes (640x480, 480p, 576p and native's 400/480-line ones), where at full size the file
   -- browser filled the picture: 8-pixel cells, the 8x8 font 1:1 and crisp (75 %, 12-pixel
   -- cells, looked soft on
   -- the board, 2026-11-07); full size (the font doubled) in the others
   qnice_osm_cfg_scaling_o    <= "100000000" when qnice_hdmi_mode = C_VIDEO_HDMI_640_60   or
                                                  qnice_hdmi_mode = C_VIDEO_HDMI_720_5994 or
                                                  qnice_hdmi_mode = C_VIDEO_HDMI_4_3_50   or
                                                  qnice_hdmi_mode = C_VIDEO_VGA_640_70    or
                                                  qnice_hdmi_mode = C_VIDEO_VGA_720_70    else
                                 "000000001";
   -- the Filter menu: sharp bilinear (the default: 720x400 text at x1.2 (480p) or x1.8 (720p)
   -- without uneven strokes, still crisp), bilinear, nearest neighbour (ascal's MODE[1:0])
   qnice_ascal_mode_o         <= "00" when qnice_osm_control_i(C_MENU_HDMI_NATIVE) = '1' else
                                 "01" when qnice_osm_control_i(C_MENU_FLT_SMOOTH) = '1' else
                                 "00" when qnice_osm_control_i(C_MENU_FLT_PIXELS) = '1' else
                                 "10";
   qnice_ascal_polyphase_o    <= '0';
   -- the CRT emulation after the scaler (crt_post.vhd: the MEGA65 core's look), none in native
   -- mode (no scaling, the PC's own pixels): the CRT menu's modes,
   --    MEGA65         the horizontal filter (4 pixels in the VGA's doubled modes, 2 otherwise),
   --                   the lower half of each PC line at half brightness, smooth at any scale
   --                   (a pair of the VGA's lines when it repeats each row: 320x200's 200
   --                   scanlines), every second column at 240/255
   --    MEGA65 + mask  MEGA65 with its simulated shadow mask (odd columns at 224/255)
   -- and its Brightness: the picture after the scanlines and the mask x1, x1.25 or x1.5, at most
   -- 255 (they leave about 73 % of the light; dark game scenes went nearly black on an LCD), and
   -- its SVGA scanlines: "Pairs" pairs the lines of the SVGA framebuffer's modes as the VGA's
   -- doubled ones (for games that draw their 320x200 art doubled in 640x480, Gabriel Knight's CD
   -- version: on 720p a 640x480 line gets 1.5 HDMI lines, too few for scanlines of its own)
   qnice_crt_on               <= (qnice_osm_control_i(C_MENU_CRT_M65) or
                                  qnice_osm_control_i(C_MENU_CRT_MASK)) and
                                 not qnice_osm_control_i(C_MENU_HDMI_NATIVE);
   -- (crt_post's sl_i "10", the MEGA65's own rule of whole HDMI lines bright or dark, is not in
   -- the menu: uneven wherever a PC line is not a whole number of HDMI lines, i.e. almost always)
   qnice_scanlines_o          <= "00" when qnice_crt_on = '0' else
                                 "01";
   qnice_crt_o(1 downto 0)    <= "01" when qnice_crt_on = '1' and
                                           qnice_osm_control_i(C_MENU_CRT_MASK) = '1' else
                                 "00";                                        -- SHDEMU
   qnice_crt_o(2)             <= qnice_crt_on and qnice_osm_control_i(C_MENU_CRT_B25);  -- x1.25
   qnice_crt_o(3)             <= qnice_crt_on and qnice_osm_control_i(C_MENU_CRT_B50);  -- x1.5
   qnice_crt_o(4)             <= qnice_crt_on;                                -- the filter
   qnice_crt_o(5)             <= qnice_crt_on and                             -- 200 lines, or
                                 (qnice_vga_dbl(0) or                         -- the SVGA pairs
                                  (qnice_vga_dbl(1) and qnice_osm_control_i(C_MENU_CRT_PAIRS)));
   qnice_ascal_triplebuf_o    <= '1';         -- whole frames: the PC's 70 Hz text mode on 60 Hz
                                              -- HDMI tore while the screen changed
   qnice_flip_joyports_o      <= '0';

   -- C_DEV_PC_CTL (globals.vhd):
   --    0x0000      bit 0 = the PC's BIOS ROMs are in HyperRAM, bit 1 = its VGA BIOS is the
   --                W32i's (/z486/w32i.rom: the VGA is an ET4000/W32i, else the ET4000AX).
   --                Written by m2m-rom.asm (PREP_START); cleared with QNICE, whose firmware then
   --                loads them again. Clearing and setting it resets the PC.
   --    0x0001      the SDRAM clock's phase, signed fine steps from 292.5 degrees (clk.vhd)
   --    0x0002      read: where the phase shift is
   --    0x0003      bit 0 = the L2 cache is on (guest_l2.sv; default on, switching it on
   --                empties it first), bit 1 = z486's L1 caches are on (default on; off, every
   --                access goes uncached; back on, reset the PC: lines may be stale)
   --    0x0004      read: the I/O trace's entries written (p_main_iot); write: start it again
   --                (empty, running; bit 0 = stop at the Sound Blaster's first 1 ms DMA wait,
   --                bit 1 = stop when full, bit 2 = quiet: no DMA flip-flop clears or status
   --                reads, a polling driver's; bit 3 = the timer too; bit 4 = the MPU mode;
   --                bits 3 and 4 = the VGA mode: only the VGA's and the W32's ports)
   --    0x0005      read: bit 1 = it is running, bit 0 = it has wrapped (1024 or more);
   --                write: stop it
   --    0x0006      bit 0 = the Sound Blaster takes a new DMA command over a stalled transfer
   --                at once (sound_dsp.v's dma_take_starved, z486_sources.py; default on)
   --    0x0007      bits 7..0 = the smallest jump between two Sound Blaster samples the I/O
   --                trace logs, in 256ths (default 0x40; 0 logs every sample)
   --    0x0008..0B  read: the CD-ROM's audio (pc_cdrom.vhd's cd_stat_o), the high word first:
   --                the audio status | the LBA heard (23..16), its low word, the samples the
   --                FIFO did not have, the fewest words it held since the PLAY
   --    0x000C      bit 0 = the PIC holds its vector from the CPU's first INTA to its
   --                acknowledge (pic_inta_bridge.sv's vector_hold, z486_sources.py; default on)
   --    0x000D      bit 0 = a 1351 mouse's x reversed, bit 1 its y (pc_mouse.vhd's flip_i);
   --                bit 2 = its x and y swapped (main_m1351_x)
   --    0x000E      bit 0 = the Sound Blaster DSP's output stage (z486_mega65.sv's sb_soft:
   --                its output glides to 0 when it stops or holds it at 0; default on)
   --    0x000F      read: the MT-32's state (mt32_z486.sv's status, live): bit 15 its CPU
   --                runs, 14 it drew its sign-on, 13 turbo boot, 12 halt, 11 unimplemented
   --                opcode, 10 watchdog reset, 9 a MIDI byte lost, 8 it has made a sound,
   --                7..0 MIDI bytes received (mod 256)
   --    0x0056      bit 0 = the MT-32's ROMs are in (m2m-rom.asm: C_DEV_PC_MT32, then this);
   --                bit 1 = they are the CM-32L's (the module); while bit 0 is 0 the machine is
   --                held (z486_mega65.sv mt32_hold), so the firmware writes the module first
   --                with bit 0 = 0, then sets bit 0; bit 2 = the CM-32L's sound effects are in
   --                HyperRAM 0x600000 (m2m-rom.asm MT32_SFX; else they answer silence);
   --                cleared with QNICE
   --    0x0057      read: the MT-32's engine frames repeated (a tick late), mod 65536
   --    0x0058      read: its engine ticks dropped, mod 65536 (mt32_la32's counters, quasi-static)
   --    0x0059      bits 7..0 = z486's fast paths off, one per bit (debug, z486.sv fast_off_sel,
   --                qmon.py fast): 0 hardwired recipes (takes 3 with it), 1 port B's dead slot,
   --                2 branch-target lines and RET prediction, 3 VIPT direct loads, 4 VIPT RMW,
   --                5 microcode reads through the probe, 6 direct stores, 7 paging's prefetch
   --                translation; 0 after QNICE's reset (every path on); bit 8 = write
   --                combining off (debug, main_memory.sv via z486_sources.py, qmon.py wc): every
   --                framebuffer store to HyperRAM on its own as before, 0 after QNICE's reset;
   --                bit 9 = the read buffer off (debug, the same, qmon.py rb): every
   --                framebuffer read on its own as before, 0 after QNICE's reset
   --    0x005A..5D  read: the CPU's reads of the framebuffer (lo, hi) and the read buffer's
   --                32-byte bursts (lo, hi), mod 2^32, as of the last debug snapshot (16 ms;
   --                qmon.py vram)
   --    0x005E      the PC memory window (C_DEV_PC_MEM / C_DEV_PC_MEMB, pc_memwin.vhd; qmon.py
   --                mem): bit 0 = its writes allowed (0 after QNICE's reset); a write also
   --                clears the flags. Read: bit 0 as written, bits 3..1 its seq, bit 4 =
   --                recovering (accesses end at once with EEEE), bits 12..8 sticky flags:
   --                timeout, late (a timed-out access ran after all), cancelled, refused (a write
   --                without bit 0), unknown (the PC's reset came during an access)
   --    0x0010..17  read: the debug snapshot (p_main_dbg): status (bits 2..0 boot stage, 3 BIOS
   --                copied, 4/5 VGA BIOS signature checked/bad, 6 first instruction, 7 CPU PE,
   --                8 SDRAM busy, 9 PC in reset), POST count:code, CS, EIP low, EIP high,
   --                log count, VGA vsync count, snapshot count; 0x0018..1C the L2's line
   --                fills from the cache (lo, hi) and from the SDRAM (lo, hi), whether it is on
   --                (0x001C bits 1..0), the game port's joystick (bits 9..2, main_joy_dig) and
   --                the Sound Blaster's DMA requests (bit 10 8-bit, bit 11 16-bit);
   --                0x001D..1F the last I/O read (port, byte) and write (port, byte), 48 bits
   --                from bit 0 of 0x001D: read byte, read port, write byte, write port
   --    0x0020..2B  read: the FPGA's temperature, VCCINT, VCCAUX and VCCBRAM now, their maxima,
   --                their minima since the configuration (xadc_mon.vhd)
   --    0x0030..37  read: the second debug snapshot (p_main_dbg, the same moment): the master
   --                PIC's ISR:IRR, the slave's ISR:IRR, the slave's IMR:the master's IMR, the
   --                IRQ lines 15..0, the 8042's state and its FIFOs' bytes (ps2.v's dbg_state
   --                and dbg_fifo, z486_sources.py), the INTAs the PIC acknowledged with another
   --                vector than the CPU took since the PC's reset, the last one's (CPU:PIC);
   --    0x0038..3A  the paddle values (as the framework gives them: inverted) of port 1, Y:X,
   --                and port 2; bit 0 of 0x003A = a 1351 on port 1 (pc_mouse.vhd)
   --    0x0040..4F  read: the internal floppy drive (fdd_phys.vhd's stat_o, word k at 0x40 + k):
   --                requests, errors, the last status, ID fields, data fields, CRC errors, writes,
   --                the last ID (C:H, R:N), the buffer's cylinder and flags, the head and state,
   --                the PLL's cell, the index period (100 us), the buffer's slots, the request
   --    0x0050      write: bits 7..0 = a byte for the PC's keyboard line (set 2, which the
   --                8042 translates: make, break = F0h make, E0 prefixes), typed from
   --                outside; read: the bytes still in its FIFO (16 hold)
   --    0x0051      write: the PC's PS/2 mouse moves by bits 7..0 (dx, right +) and 15..8 (dy, up
   --                +), signed counts, as if the port's mouse had (pc_mouse.vhd adds them);
   --                read: the entries still in its FIFO (16 hold)
   --    0x0052      write: bits 2..0 = the buttons held from outside (left, right, middle),
   --                added to the port's mouse's until written again
   --    0x0053      bits 7..0 = the least time from the PC's request (a command, or its read
   --                of a block's last word) to a read sector's DRQ and interrupt, in 32 PC
   --                clocks (pc_mgmt.vhd's hr_gap_i; default 0x1D = 14.1 us, 0 = none; OS/2
   --                Warp 4.52 stops with TRAP 0008 below about 9.5 us, issue 7)
   --    0x0054..55  read: the ET4000/W32i (w32_top.sv, w32_acl.sv): 0x0055 = CRTC 30h (the
   --                linear window's base, 4 MB units) : CRTC 36h; 0x0054 bits 15..12 = the
   --                accelerator's blocks started (mod 16), 11..10 = the MMU region (0 off, 1
   --                A8000h, 2 B8000h), 9..6 = the ACL status (36h bits 3..0: SSO, XYST, busy,
   --                0), 5..3 = the GENDAC's depth (command bits 7..5), 2 = the sprite on, 1 =
   --                CRTC 36h bit 4 with a base below 64 MB (not decoded), 0 = the CR30 window
   --                decodes
   --    0x1000..1FFF read: the log (p_main_dbg), entry n at 0x1000 + n mod 4096
   --    0x2000..2FFF read: the IDE trace (p_main_trace), event n at 0x2000 + 8 * (n mod 512):
   --                its sequence number, milliseconds, then the event (pc_mgmt.vhd) in four
   --                words, the high one first
   --    0x3000..3FFF read: the I/O trace (p_main_iot), entry n at 0x3000 + 4 * (n mod 1024),
   --                its 64 bits the high word first
   p_qnice_pc_ctl : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         qnice_memwin_clr <= '0';
         if qnice_dev_ce_i = '1' and qnice_dev_we_i = '1' and qnice_dev_id_i = C_DEV_PC_CTL then
            if qnice_dev_addr_i = x"0000000" then
               qnice_pc_roms_ok    <= qnice_dev_data_i(1 downto 0);
            elsif qnice_dev_addr_i = x"0000001" then
               qnice_sdram_ps_target <= qnice_dev_data_i;
            elsif qnice_dev_addr_i = x"0000003" then
               qnice_l2_on <= qnice_dev_data_i(1 downto 0);
            elsif qnice_dev_addr_i = x"0000059" then
               qnice_fast_off <= qnice_dev_data_i(7 downto 0);
               qnice_wc_off   <= qnice_dev_data_i(8 downto 8);
               qnice_rb_off   <= qnice_dev_data_i(9 downto 9);
            elsif qnice_dev_addr_i = x"000005E" then
               qnice_memwin_wr_en <= qnice_dev_data_i(0);
               qnice_memwin_clr   <= '1';
            elsif qnice_dev_addr_i = x"0000004" then
               qnice_iot_arm(9 downto 0) <= '0' & qnice_dev_data_i(0) &
                                            std_logic_vector(unsigned(qnice_iot_arm(7 downto 0)) + 1);
               qnice_iot_arm(11) <= qnice_dev_data_i(1);
               qnice_iot_arm(25) <= qnice_dev_data_i(2);
               qnice_iot_arm(26) <= qnice_dev_data_i(3);
               qnice_iot_arm(27) <= qnice_dev_data_i(4);
            elsif qnice_dev_addr_i = x"0000005" then
               qnice_iot_arm(9) <= '1';
            elsif qnice_dev_addr_i = x"0000006" then
               qnice_iot_arm(10) <= not qnice_dev_data_i(0);
            elsif qnice_dev_addr_i = x"0000007" then
               qnice_iot_arm(19 downto 12) <= qnice_dev_data_i(7 downto 0);
            elsif qnice_dev_addr_i = x"000000C" then
               qnice_iot_arm(20) <= not qnice_dev_data_i(0);
            elsif qnice_dev_addr_i = x"000000D" then
               qnice_iot_arm(23 downto 21) <= qnice_dev_data_i(2 downto 0);
            elsif qnice_dev_addr_i = x"000000E" then
               qnice_iot_arm(24) <= not qnice_dev_data_i(0);
            elsif qnice_dev_addr_i = x"0000050" then
               qnice_kin_byte <= qnice_dev_data_i(7 downto 0);
            elsif qnice_dev_addr_i = x"0000051" then
               qnice_min_din <= "00000" & qnice_min_btn & qnice_dev_data_i;
            elsif qnice_dev_addr_i = x"0000052" then
               qnice_min_btn <= qnice_dev_data_i(2 downto 0);
               qnice_min_din <= "00000" & qnice_dev_data_i(2 downto 0) & x"0000";
            elsif qnice_dev_addr_i = x"0000053" then
               qnice_hr_gap <= qnice_dev_data_i(7 downto 0);
            elsif qnice_dev_addr_i = x"0000056" then
               qnice_mt32_ok <= qnice_dev_data_i(0);
               qnice_mt32_cm <= qnice_dev_data_i(1);
               qnice_mt32_sfx <= qnice_dev_data_i(2);
            end if;
         end if;
         -- one push per write to 0x0050, however long the write holds (high one full clock,
         -- so the FIFO's rising edge sees it once)
         if qnice_dev_ce_i = '1' and qnice_dev_we_i = '1' and qnice_dev_id_i = C_DEV_PC_CTL and
            qnice_dev_addr_i = x"0000050" then
            qnice_kin_we_d <= '1';
            qnice_kin_push <= not qnice_kin_we_d;
         else
            qnice_kin_we_d <= '0';
            qnice_kin_push <= '0';
         end if;
         -- one entry per write to 0x0051 or 0x0052, as for the keyboard
         if qnice_dev_ce_i = '1' and qnice_dev_we_i = '1' and qnice_dev_id_i = C_DEV_PC_CTL and
            (qnice_dev_addr_i = x"0000051" or qnice_dev_addr_i = x"0000052") then
            qnice_min_we_d <= '1';
            qnice_min_push <= not qnice_min_we_d;
         else
            qnice_min_we_d <= '0';
            qnice_min_push <= '0';
         end if;
         if qnice_rst_i = '1' then
            qnice_pc_roms_ok    <= "00";
            qnice_mt32_ok       <= '0';
            qnice_mt32_cm       <= '0';
            qnice_mt32_sfx      <= '0';
            qnice_l2_on         <= "11";
            qnice_fast_off      <= x"00";
            qnice_wc_off        <= "0";
            qnice_rb_off        <= "0";
            qnice_memwin_wr_en  <= '0';
            qnice_hr_gap        <= x"1D";
         end if;
      end if;
   end process p_qnice_pc_ctl;

   -- QNICE's reads: a select per source from the device and the address alone (the sources
   -- never overlap), then each source's data through an AND and one OR tree; EEEE where
   -- nothing is selected. The block RAMs among them are read on the falling edge, half a QNICE
   -- clock to the CPU: as an if-elsif chain (nested priority logic) this was the QNICE clock's
   -- slowest path; alone, from the RAM data to the result, 3 logic levels instead of 5.
   p_qnice_dev_data : process (all)
      variable v_ctl, v_blk0, v_any : boolean;
      variable v_word : natural range 0 to 7;
      variable v_low  : natural range 0 to 63;
      variable v_q    : natural range 0 to 3;
      variable v_d    : std_logic_vector(15 downto 0);

      procedure put(sel : boolean; d : std_logic_vector(15 downto 0)) is
      begin
         if sel then
            v_d   := v_d or d;
            v_any := true;
         end if;
      end procedure put;
   begin
      v_word := to_integer(unsigned(qnice_dev_addr_i(2 downto 0)));
      v_low  := to_integer(unsigned(qnice_dev_addr_i(5 downto 0)));
      v_q    := to_integer(unsigned(qnice_dev_addr_i(1 downto 0)));
      v_ctl  := qnice_dev_id_i = C_DEV_PC_CTL;
      v_blk0 := v_ctl and qnice_dev_addr_i(27 downto 6) = "0000000000000000000000";
      v_d    := (others => '0');
      v_any  := false;

      put(qnice_disk_sel = '1', qnice_disk_data);
      put(qnice_dev_id_i = C_DEV_PC_CDTOC, qnice_cdtoc_q);
      put(v_blk0 and v_low = 0, x"000" & "00" & qnice_pc_roms_ok);
      put(v_blk0 and v_low = 1, qnice_sdram_ps_target);
      put(v_blk0 and v_low = 2, qnice_sdram_ps_pos);
      put(v_blk0 and v_low = 3, x"000" & "00" & qnice_l2_on);
      put(v_blk0 and v_low = 4, qnice_iot_stat(15 downto 0));
      put(v_blk0 and v_low = 5, x"000" & "00" & qnice_iot_stat(17 downto 16));
      put(v_blk0 and v_low = 6, x"000" & "000" & not qnice_iot_arm(10));
      put(v_blk0 and v_low = 7, x"00" & qnice_iot_arm(19 downto 12));
      for k in 0 to 3 loop                     -- the CD-ROM's audio (pc_cdrom's cd_stat_o)
         put(v_blk0 and v_low = 8 + k, qnice_cd_stat(63 - 16 * k downto 48 - 16 * k));
      end loop;
      put(v_blk0 and v_low = 12, x"000" & "000" & not qnice_iot_arm(20));
      put(v_blk0 and v_low = 13, x"000" & "0" & qnice_iot_arm(23 downto 21));
      put(v_blk0 and v_low = 14, x"000" & "000" & not qnice_iot_arm(24));
      put(v_blk0 and v_low = 15, qnice_dbg_mt32);
      for k in 0 to 7 loop
         put(v_blk0 and v_low = 16 + k, qnice_dbg_snap(16 * k + 15 downto 16 * k));
         put(v_blk0 and v_low = 24 + k, qnice_dbg_snap(16 * k + 143 downto 16 * k + 128));
         put(v_blk0 and v_low = 48 + k, qnice_dbg_snap2(16 * k + 15 downto 16 * k));
         put(v_blk0 and v_low = 56 + k, qnice_dbg_snap2(16 * k + 143 downto 16 * k + 128));
      end loop;
      put(v_blk0 and v_low >= 32 and v_low <= 47, qnice_xadc);
      for k in 0 to 15 loop                    -- the internal floppy drive (fdd_phys's stat_o)
         put(v_ctl and qnice_dev_addr_i(27 downto 4) = x"000004" and
             to_integer(unsigned(qnice_dev_addr_i(3 downto 0))) = k,
             qnice_phys_snap(255 - 16 * k downto 240 - 16 * k));
      end loop;
      put(v_ctl and qnice_dev_addr_i(27 downto 0) = x"0000050", x"00" & "000" & qnice_kin_count);
      put(v_ctl and qnice_dev_addr_i(27 downto 0) = x"0000051", x"00" & "000" & qnice_min_count);
      put(v_ctl and qnice_dev_addr_i(27 downto 0) = x"0000053", x"00" & qnice_hr_gap);
      put(v_ctl and qnice_dev_addr_i(27 downto 0) = x"0000056", x"000" & "0" & qnice_mt32_sfx & qnice_mt32_cm & qnice_mt32_ok);
      put(v_ctl and qnice_dev_addr_i(27 downto 0) = x"0000057", qnice_mt32_diag(15 downto 0));
      put(v_ctl and qnice_dev_addr_i(27 downto 0) = x"0000058", qnice_mt32_diag(31 downto 16));
      put(v_ctl and qnice_dev_addr_i(27 downto 0) = x"0000059", "000000" & qnice_rb_off & qnice_wc_off & qnice_fast_off);
      put(v_ctl and qnice_dev_addr_i(27 downto 0) = x"000005E",
          "000" & qnice_memwin_flags & "000" & qnice_memwin_recov & qnice_memwin_seq & qnice_memwin_wr_en);
      put(qnice_memwin_sel_w = '1' or qnice_memwin_sel_b = '1', qnice_memwin_data);
      for k in 0 to 3 loop                     -- the framebuffer read counters (p_main_dbg)
         put(v_ctl and qnice_dev_addr_i(27 downto 0) = std_logic_vector(to_unsigned(16#5A# + k, 28)),
             qnice_dbg_vram(16 * k + 15 downto 16 * k));
      end loop;
      put(v_ctl and qnice_dev_addr_i(27 downto 0) = x"0000054", qnice_dbg_w32(15 downto 0));
      put(v_ctl and qnice_dev_addr_i(27 downto 0) = x"0000055", qnice_dbg_w32(31 downto 16));
      put(v_ctl and qnice_dev_addr_i(27 downto 12) = x"0001", "0000" & qnice_dbg_log_q);
      for k in 0 to 5 loop
         put(v_ctl and qnice_dev_addr_i(27 downto 12) = x"0002" and v_word = k,
             qnice_tr_q(95 - 16 * k downto 80 - 16 * k));
      end loop;
      for k in 0 to 3 loop
         put(v_ctl and qnice_dev_addr_i(27 downto 12) = x"0003" and v_q = k,
             qnice_iot_q(63 - 16 * k downto 48 - 16 * k));
      end loop;
      if not v_any then
         v_d := x"EEEE";
      end if;
      qnice_dev_data_o <= v_d;
   end process p_qnice_dev_data;
   qnice_dev_wait_o <= qnice_disk_wait when qnice_disk_sel = '1' else
                       -- the PC memory window: until the PC's side answers (at most ~20 us)
                       qnice_memwin_wait when qnice_memwin_sel_w = '1' or qnice_memwin_sel_b = '1' else
                       -- an MT-32 ROM word waits until it is in the FIFO (it drains far faster
                       -- than QNICE reads the file: never in practice)
                       qnice_dev_ce_i and qnice_dev_we_i and not qnice_mt32_done
                          when qnice_mt32_sel = '1' else '0';

   -- The PC memory window: the PC's memory (the SDRAM) through the QNICE's devices
   -- C_DEV_PC_MEM (words) and C_DEV_PC_MEMB (bytes) while the PC runs (pc_memwin.vhd has the
   -- rules; z486_mega65.sv's pcmem_port.sv does the accesses on the SDRAM's port 1 after the ISA
   -- DMA). qmon.py's "mem" reads and writes it through the Shell's D and P commands.
   qnice_memwin_sel_w <= '1' when qnice_dev_id_i = C_DEV_PC_MEM  else '0';
   qnice_memwin_sel_b <= '1' when qnice_dev_id_i = C_DEV_PC_MEMB else '0';

   i_memwin : entity work.pc_memwin
      port map (
         qnice_clk_i       => qnice_clk_i,
         qnice_rst_i       => qnice_rst_i,
         qnice_sel_w_i     => qnice_memwin_sel_w,
         qnice_sel_b_i     => qnice_memwin_sel_b,
         qnice_addr_i      => qnice_dev_addr_i,
         qnice_data_i      => qnice_dev_data_i,
         qnice_ce_i        => qnice_dev_ce_i,
         qnice_we_i        => qnice_dev_we_i,
         qnice_data_o      => qnice_memwin_data,
         qnice_wait_o      => qnice_memwin_wait,
         qnice_wr_en_i     => qnice_memwin_wr_en,
         qnice_flags_clr_i => qnice_memwin_clr,
         qnice_flags_o     => qnice_memwin_flags,
         qnice_seq_o       => qnice_memwin_seq,
         qnice_recov_o     => qnice_memwin_recov,
         main_clk_i        => main_clk,
         main_req_o        => main_memwin_req,
         main_echo_i       => main_memwin_echo
      ); -- i_memwin

   i_xadc_mon : entity work.xadc_mon
      port map (
         clk_i  => qnice_clk_i,
         idx_i  => qnice_dev_addr_i(3 downto 0),
         data_o => qnice_xadc
      ); -- i_xadc_mon

   -- The disks from image files on the SD card: floppy drives A: and B:, the hard disk, the
   -- CD-ROM (C_DEV_PC_DISK, _B, _HD, _CD: one CSR each; the firmware mounts them)
   qnice_disk_sel  <= '1' when qnice_dev_id_i = C_DEV_PC_DISK or qnice_dev_id_i = C_DEV_PC_DISK_B or
                               qnice_dev_id_i = C_DEV_PC_DISK_HD or
                               qnice_dev_id_i = C_DEV_PC_DISK_CD else '0';
   qnice_disk_unit <= "01" when qnice_dev_id_i = C_DEV_PC_DISK_B else
                      "10" when qnice_dev_id_i = C_DEV_PC_DISK_HD else
                      "11" when qnice_dev_id_i = C_DEV_PC_DISK_CD else "00";
   qnice_disk_ce   <= qnice_dev_ce_i and qnice_disk_sel;

   i_disk_sd : entity work.disk_sd
      generic map (
         G_QNICE_HZ    => QNICE_CLK_SPEED,
         G_LUTRAM      => 2               -- the ring in block RAM with its ECC, the write buffer
                                          -- in LUT RAM (disk_sd.vhd; 1: both in LUT RAM, as
                                          -- v0.1 to v0.4.1)
      )
      port map (
         qnice_clk_i   => qnice_clk_i,
         qnice_rst_i   => qnice_rst_i,
         qnice_addr_i  => qnice_dev_addr_i,
         qnice_data_i  => qnice_dev_data_i,
         qnice_ce_i    => qnice_disk_ce,
         qnice_unit_i  => qnice_disk_unit,
         qnice_we_i    => qnice_dev_we_i,
         qnice_data_o  => qnice_disk_data,
         qnice_wait_o  => qnice_disk_wait,
         sd_q2c_i      => sd_eng_i,
         sd_c2q_o      => sd_eng_o,
         mnt_o         => qnice_disk_mnt,
         req_i         => main_disk_req,
         req_wr_i      => main_disk_req_wr,
         req_unit_i    => main_disk_req_unit,
         req_lba_i     => main_disk_req_lba,
         req_cnt_i     => main_disk_req_cnt,
         req_fresh_i   => main_disk_req_fresh,
         done_o        => qnice_disk_done,
         done_err_o    => qnice_disk_done_err,
         main_clk_i    => main_clk,
         buf_addr_i    => main_disk_buf_addr,
         buf_we_i      => main_disk_buf_we,
         buf_wd_i      => main_disk_buf_wd,
         buf_rd_o      => main_disk_buf_rd,
         buf_bad_o     => main_disk_buf_bad
      ); -- i_disk_sd

   i_cdc_sdram_ps_pos : entity work.cdc_stable
      generic map (
         G_DATA_SIZE => 16
      )
      port map (
         src_data_i => sdram_ps_pos,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_sdram_ps_pos
      ); -- i_cdc_sdram_ps_pos

   -- A level that changes once per boot
   i_cdc_pc_roms_ok : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 2
      )
      port map (
         src_data_i => qnice_pc_roms_ok,
         dst_clk_i  => main_clk,
         dst_data_o => main_pc_roms_ok
      ); -- i_cdc_pc_roms_ok

   ---------------------------------------------------------------------------------------------
   -- The MT-32's ROMs (C_DEV_PC_MT32, globals.vhd): QNICE writes the files' 16-bit words, {byte
   -- 2i+1, byte 2i}, through 4K-word windows: windows 0x000-0x07F the PCM ROM (word i at device
   -- address i: 512 KB for an MT-32, 1 MB for a CM-32L), windows 0x080-0x087 the control ROM
   -- (word i at 0x80000 + i, 64 KB). Each write is one FIFO entry {crom, address, data} into
   -- main_clk, where z486_mega65.sv's loader writes both into the machine's block RAM (the PCM
   -- ROM at once, the control ROM through a handshake into the MT-32's clock). A write waits
   -- (qnice_dev_wait_o) until its entry is in the FIFO.
   ---------------------------------------------------------------------------------------------

   qnice_mt32_sel <= '1' when qnice_dev_id_i = C_DEV_PC_MT32 and
                              qnice_dev_addr_i(27 downto 20) = x"00" else '0';

   p_qnice_mt32 : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         qnice_mt32_push <= '0';
         if qnice_dev_ce_i = '1' and qnice_dev_we_i = '1' and qnice_mt32_sel = '1' then
            if qnice_mt32_done = '0' and qnice_mt32_push = '0' and qnice_mt32_full = '0' then
               -- high one full clock, so the FIFO's rising edge takes it once
               qnice_mt32_din  <= qnice_dev_addr_i(19 downto 0) & qnice_dev_data_i;
               qnice_mt32_push <= '1';
            end if;
            if qnice_mt32_push = '1' then
               qnice_mt32_done <= '1';
            end if;
         else
            qnice_mt32_done <= '0';
         end if;
         if qnice_rst_i = '1' then
            qnice_mt32_push <= '0';
            qnice_mt32_done <= '0';
         end if;
      end if;
   end process p_qnice_mt32;

   i_mt32_fifo : xpm_fifo_async
      generic map (
         FIFO_MEMORY_TYPE    => "distributed",
         FIFO_WRITE_DEPTH    => 16,
         WRITE_DATA_WIDTH    => 36,
         READ_DATA_WIDTH     => 36,
         READ_MODE           => "fwft",
         FIFO_READ_LATENCY   => 0,
         CDC_SYNC_STAGES     => 2,
         USE_ADV_FEATURES    => "0000"
      )
      port map (
         rst           => qnice_rst_i,
         wr_clk        => qnice_clk_i,
         wr_en         => qnice_mt32_push,
         din           => qnice_mt32_din,
         full          => qnice_mt32_full,
         rd_clk        => main_clk,
         rd_en         => main_mt32_take,
         dout          => main_mt32_dout,
         empty         => main_mt32_empty,
         sleep         => '0',
         injectsbiterr => '0',
         injectdbiterr => '0'
      ); -- i_mt32_fifo

   main_mt32_take <= not main_mt32_empty and main_mt32_ready;

   -- Levels that change once per boot or module switch (the firmware writes the module before it
   -- sets bit 0, so the two arrive in that order)
   i_cdc_mt32_ok : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 3
      )
      port map (
         src_data_i(0) => qnice_mt32_ok,
         src_data_i(1) => qnice_mt32_cm,
         src_data_i(2) => qnice_mt32_sfx,
         dst_clk_i     => main_clk,
         dst_data_o(0) => main_mt32_ok,
         dst_data_o(1) => main_mt32_cm,
         dst_data_o(2) => main_mt32_sfx
      ); -- i_cdc_mt32_ok

   -- the MT-32's engine counters (pc_audio_clk), quasi-static: a word may tear while it counts
   i_cdc_mt32_diag : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 32
      )
      port map (
         src_data_i => mt32_diag,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_mt32_diag
      ); -- i_cdc_mt32_diag

end architecture synthesis;

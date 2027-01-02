----------------------------------------------------------------------------------
-- z486 for MEGA65
--
-- Configuration data for the Shell: welcome and help screens, directories, the on-screen
-- menu (OSM). The address decoder at the end is the M2M template's; of the Megamiga fork's
-- additions it serves SEL_OPTM_ROWS (menu-rows) for greyed-out items only (OPTM_AVAIL, no
-- rows), not SEL_OPTM_DEPS.
--
-- Rules (Megamiga AGENTS.md, hard rules 7, 10, 11):
--   * OPTM_PAUSE stays false.
--   * The menu bit of a line is its line number: the C_MENU_* constants in mega65.vhd must
--     match OPTM_ITEMS below. make_rom.sh scrapes C_MENU_* and the core OPTM_G_* into
--     osm_const.asm (keep those constants single-line).
--   * Every menu growth: recheck MENU_HEAP_SIZE in m2m-rom.asm (the Shell goes fatal with
--     ERR_FATAL_HEAP1/2 at boot when it is too small).
--
-- Based on the MiSTer2MEGA65 template (sy2002 and MJoergen, 2022) and pc10-iii's config.vhd
-- (Johan Smolinski); licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity config is
port (
   clk_i       : in std_logic;

   -- bits 27 .. 12:    select configuration data block; called "Selector" hereafter
   -- bits 11 downto 0: address the up to 4k the configuration data
   address_i   : in std_logic_vector(27 downto 0);

   -- config data
   data_o      : out std_logic_vector(15 downto 0)
);
end entity config;

architecture beh of config is

-- The version of the core: welcome/help screens and the core name derive from it
constant CORE_VERSION : string := "0.1";

----------------------------------------------------------------------------------------------------------
-- String and character constants (specific for the Anikki-16x16 font)
----------------------------------------------------------------------------------------------------------

constant CHR_LINE_1  : character := character'val(196);
constant CHR_LINE_5  : string := CHR_LINE_1 & CHR_LINE_1 & CHR_LINE_1 & CHR_LINE_1 & CHR_LINE_1;
constant CHR_LINE_10 : string := CHR_LINE_5 & CHR_LINE_5;

----------------------------------------------------------------------------------------------------------
-- Welcome and Help Screens
----------------------------------------------------------------------------------------------------------

constant WHS_RECORDS   : natural := 2;
constant WHS_MAX_PAGES : natural := 1;

constant SEL_WHS           : std_logic_vector(15 downto 0) := x"1000";

type WHS_INDEX_TYPE is array (0 to WHS_MAX_PAGES - 1) of natural;

type WHS_RECORD_TYPE is record
   page_count  : natural;
   page_start  : WHS_INDEX_TYPE;
   page_length : WHS_INDEX_TYPE;
end record;

type WHS_RECORD_ARRAY_TYPE is array (0 to WHS_RECORDS - 1) of WHS_RECORD_TYPE;

-- The OSM canvas is 40 x 30 characters (globals.vhd), the frame takes two of each.
constant SCR_WELCOME : string :=
   "z486 for MEGA65 " & CORE_VERSION & "\n\n" &
   "A 486DX2-class PC: nand2mario's z486\n\n" &
   "Powered by MiSTer2MEGA65\n\n" &
   "Press Space to continue.\n";

constant HELP_1 : string :=
   " z486 for MEGA65 " & CORE_VERSION & "\n\n" &
   " " & CHR_LINE_10 & CHR_LINE_10 & CHR_LINE_10 & "\n" &
   " Work in progress: no disks, no BIOS\n" &
   " loading and no keyboard yet.\n\n" &
   " Help            this menu\n\n" &
   " Press Space to close the help screen.";

constant WHS_DATA : string := SCR_WELCOME & HELP_1;

constant SCR_WELCOME_START : natural := 0;
constant HELP_1_START      : natural := SCR_WELCOME'length;

constant WHS : WHS_RECORD_ARRAY_TYPE := (
   (page_count    => 1,
    page_start    => (0 => SCR_WELCOME_START),
    page_length   => (0 => SCR_WELCOME'length)),

   (page_count    => 1,
    page_start    => (0 => HELP_1_START),
    page_length   => (0 => HELP_1'length))
);

----------------------------------------------------------------------------------------------------------
-- Set start folder for file browser and specify config file for menu persistence
----------------------------------------------------------------------------------------------------------

constant SEL_DIR_START     : std_logic_vector(15 downto 0) := x"0100";
constant SEL_CFG_FILE      : std_logic_vector(15 downto 0) := x"0101";

constant DIR_START         : string := "/z486";
constant CFG_FILE          : string := "/z486/z486cfg";

----------------------------------------------------------------------------------------------------------
-- General configuration settings: Reset, Pause, OSD behavior, Ascal, etc. (Selector 0x0110)
----------------------------------------------------------------------------------------------------------

constant SEL_GENERAL       : std_logic_vector(15 downto 0) := x"0110";  -- !!! DO NOT TOUCH !!!

constant RESET_COUNTER     : natural := 100;
constant OPTM_PAUSE        : boolean := false;     -- hard rule 7
constant WELCOME_ACTIVE    : boolean := false;
constant WELCOME_AT_RESET  : boolean := false;
constant KEYBOARD_AT_RESET : boolean := false;
constant JOY_1_AT_RESET    : boolean := false;
constant JOY_2_AT_RESET    : boolean := false;
constant KEYBOARD_AT_OSD   : boolean := false;
constant JOY_1_AT_OSD      : boolean := false;
constant JOY_2_AT_OSD      : boolean := false;
constant ASCAL_USAGE       : natural := 2;   -- 2 = AUSE_DIRECT: ascal mode from ASCAL_MODE below
constant ASCAL_MODE        : natural := 0;   -- nearest neighbour
constant SAVE_SETTINGS     : boolean := true;
constant VD_ANTI_THRASHING_DELAY : natural := 2000;
constant VD_ITERATION_SIZE       : natural := 100;

----------------------------------------------------------------------------------------------------------
-- Name of the core
----------------------------------------------------------------------------------------------------------

constant SEL_CORENAME      : std_logic_vector(15 downto 0) := x"0200";
constant CORENAME          : string := "z486 " & CORE_VERSION;

----------------------------------------------------------------------------------------------------------
-- On-Screen-Menu (OSM)
----------------------------------------------------------------------------------------------------------

constant SEL_OPTM_ITEMS       : std_logic_vector(15 downto 0) := x"0300";
constant SEL_OPTM_GROUPS      : std_logic_vector(15 downto 0) := x"0301";
constant SEL_OPTM_STDSEL      : std_logic_vector(15 downto 0) := x"0302";
constant SEL_OPTM_LINES       : std_logic_vector(15 downto 0) := x"0303";
constant SEL_OPTM_START       : std_logic_vector(15 downto 0) := x"0304";
constant SEL_OPTM_ICOUNT      : std_logic_vector(15 downto 0) := x"0305";
constant SEL_OPTM_MOUNT_DRV   : std_logic_vector(15 downto 0) := x"0306";
constant SEL_OPTM_SINGLESEL   : std_logic_vector(15 downto 0) := x"0307";
constant SEL_OPTM_MOUNT_STR   : std_logic_vector(15 downto 0) := x"0308";
constant SEL_OPTM_DIMENSIONS  : std_logic_vector(15 downto 0) := x"0309";
constant SEL_OPTM_SAVING_STR  : std_logic_vector(15 downto 0) := x"030A";
constant SEL_OPTM_HELP        : std_logic_vector(15 downto 0) := x"0310";
constant SEL_OPTM_CRTROM      : std_logic_vector(15 downto 0) := x"0311";
constant SEL_OPTM_CRTROM_STR  : std_logic_vector(15 downto 0) := x"0312";
constant SEL_OPTM_ROWS        : std_logic_vector(15 downto 0) := x"0314";   -- M2M-UPSTREAM menu-rows

constant OPTM_G_TEXT       : integer := 16#00000#;         -- text that cannot be selected
constant OPTM_G_CLOSE      : integer := 16#000FF#;         -- menu items that closes menu
constant OPTM_G_STDSEL     : integer := 16#00100#;         -- item within a group that is selected by default
constant OPTM_G_LINE       : integer := 16#00200#;         -- draw a line at this position
constant OPTM_G_START      : integer := 16#00400#;         -- selector / cursor position after startup (only use once!)
constant OPTM_G_HEADLINE   : integer := 16#01000#;         -- like OPTM_G_TEXT but will be shown in a brigher color
constant OPTM_G_SINGLESEL  : integer := 16#08000#;         -- single select item
constant OPTM_G_MOUNT_DRV  : integer := 16#08800#;         -- line item means: mount drive
constant OPTM_G_HELP       : integer := 16#0A000#;         -- line item means: help screen; first occurance = WHS(1)
constant OPTM_G_SUBMENU    : integer := 16#0C000#;         -- starts/ends a section that is treated as submenu
constant OPTM_G_LOAD_ROM   : integer := 16#18000#;         -- line item means: load ROM

constant OPTM_GTC          : natural := 17;                -- Amount of significant bits in OPTM_G_* constants

constant OPTM_S_MOUNT      : string := "<Mount Drive>";
constant OPTM_S_CRTROM     : string := "<No Disk>";
constant OPTM_S_SAVING     : string := "<Saving>";

-- Size of menu and menu items. The line numbers are the bits of qnice_osm_control_i
-- (mega65.vhd C_MENU_*):
--     0  z486                    headline
--     1  ----
--     2  Floppy A: %s            manual load 0: the file browser, DISK_PREP mounts it
--     3  Floppy B: %s            manual load 1
--     4  Internal drive: %s      submenu: the MEGA65's floppy drive
--     5    Internal floppy drive headline
--     6    ----
--     7    Off                   C_MENU_INT_OFF (default): the drive idle. First in the group:
--                                Sounds hands its selection to it when greyed out (menu.asm
--                                _OPTM_DESEL gives it to the group's first available item)
--     8    Sounds                C_MENU_INT_SND: its motor and head follow the PC's floppy
--                                drives, which are images (fdd_sound.vhd; steps only with a
--                                disk in it); only with "Real floppy speed" (greyed out
--                                without it)
--     9    Drive A:              C_MENU_INT_A: it is the PC's A: (fdd_phys.vhd: real disks),
--                                the image of A: is put aside
--    10    Drive B:              C_MENU_INT_B: it is the PC's B:
--    11    ----
--    12    Back to main menu
--    13  Hard disk: %s           manual load 2 (the PC sees it after a reset; m2m-rom.asm
--                                remembers it in the settings file: "hdd=")
--    14  CD-ROM: %s              manual load 3: an ISO image (pc_cdrom.vhd), any time
--    15  Real floppy speed       C_MENU_REAL_SPEED (default off): the floppy images at a real
--                                drive's speed (floppy.v real_speed: a turning disk, steps);
--                                makes the internal drive's Sounds available (OPTM_AVAIL)
--    16  Boot: %s                submenu: the BIOS's boot order (z486_mega65.sv boot_cfg, rtc.v
--                                CMOS 3Dh/38h, read at every boot: a change counts from the next reset)
--    17    Boot order            headline
--    18    ----
--    19    Floppy, hard disk     (default, bootcfg 08h) A: with a disk in it, else C:
--    20    CD-ROM, hard disk     C_MENU_BOOT_CD (0Bh): the CD-ROM drive's disc if it boots (El
--                                Torito), else C:
--    21    Hard disk             C_MENU_BOOT_HDD (02h): C:, a disk in A: or not
--    22    ----
--    23    Back to main menu
--    24  ----
--    25  HDMI: %s                submenu
--    26    HDMI mode             headline
--    27    ----
--    28    720p 60 Hz 16:9       C_MENU_HDMI_720P (default; the 4:3 picture between bars)
--    29    640x480 60 Hz         C_MENU_HDMI_640: the VGA's own 640x480 (4:3): 480-line
--                                modes 1:1, 400-line ones x1.2
--    30    480p 59.94 Hz 4:3     C_MENU_HDMI_480P
--    31    576p 50 Hz 4:3        C_MENU_HDMI_576P: 720x576 at 50 Hz, the MEGA65's own PAL
--                                mode (the PC's 60 or 70 frames a second shown at 50)
--    32    800x600 60 Hz         C_MENU_HDMI_800
--    33    1024x768 60 Hz        C_MENU_HDMI_1024
--    34    1280x960 60 Hz 4:3    C_MENU_HDMI_960 (M2M-UPSTREAM sxga-mode: 90 MHz, reduced
--                                blanking): the 4:3 picture filling it, 640x480 doubled
--                                exactly, for a monitor that scales a 4:3 input to its height
--    35    1280x1024 60 Hz 5:4   C_MENU_HDMI_1280 (a 5:4 monitor's own resolution, reduced
--                                blanking: 1280x960 between bars, the monitor scales nothing)
--    36    Native resolution     C_MENU_HDMI_NATIVE: the PC's own resolution, the monitor
--                                scales (720x400 text in 720x400 at 70 Hz with "Refresh:
--                                Original", else in 720x480; 640x480, SVGA 1:1)
--    37    ----
--    38    Back to main menu
--    39  Filter: %s              submenu: ascal's interpolation
--    40    Scaling filter        headline
--    41    ----
--    42    Sharp                 (default): sharp bilinear
--    43    Smooth                C_MENU_FLT_SMOOTH: bilinear
--    44    Pixels                C_MENU_FLT_PIXELS: nearest neighbour
--    45    ----
--    46    Back to main menu
--    47  CRT: %s                 submenu: the CRT emulation after the scaler (crt_post.vhd), none
--                                in native mode
--    48    CRT emulation         headline
--    49    ----
--    50    Off                   (default)
--    51    MEGA65                C_MENU_CRT_M65: the MEGA65 core's look: a softer picture, the
--                                lower half of each of the PC's lines at half brightness
--                                (smooth at any scale), every second column a little darker;
--                                200 scanlines in 320x200 and 320x240 games
--    52    MEGA65 + mask         C_MENU_CRT_MASK: MEGA65 with its simulated shadow mask
--                                (SHDEMU: every second column darker still)
--    53    ----
--    54    Brightness            headline (2026-12-31): the picture after the scanlines and the
--                                mask, which leave about 73 % of its light (dark scenes went
--                                nearly black on an LCD)
--    55    ----
--    56    Normal                (default): the MEGA65's look as it is
--    57    +25 %                 C_MENU_CRT_B25: x1.25, at most 255
--    58    +50 %                 C_MENU_CRT_B50: x1.5, at most 255
--    59    ----
--    60    SVGA scanlines        headline (2027-01-01): how the SVGA framebuffer's modes (640x480
--                                and up) place the scanlines
--    61    ----
--    62    Single                (default): the lower half of every PC line darker (none where a
--                                PC line gets fewer than two HDMI lines: 640x480 on 720p)
--    63    Pairs                 C_MENU_CRT_PAIRS: two PC lines as one, as in the VGA's doubled
--                                modes: for games that draw their 320x200 art doubled in
--                                640x480 (Gabriel Knight's CD version); true 640x480 screens
--                                (a desktop) get stripes
--    64    ----
--    65    Back to main menu
--    66  Refresh: %s             submenu: the PC's refresh rate (z486's video_f60)
--    67    PC refresh rate       headline
--    68    ----
--    69    60 Hz (HDMI)          (default) every mode retimed to 60 Hz: smooth on 60 Hz HDMI
--    70    Original (VGA)        C_MENU_RF_ORIG: the VGA's own timing (DOS text 70 Hz,
--                                31.5 kHz); native HDMI, and VGA (the HDMI picture), follow
--    71    ----
--    72    Back to main menu
--    73  Joystick: %s            submenu: the game port's joystick (port 2)
--    74    Joystick (port 2)     headline
--    75    ----
--    76    Pin 9 fire 2          (default) fire 2 on POT X, as the C64GS's second button
--    77    Pin 5 fire 2          C_MENU_JOY_P5: on POT Y, as some sticks have it
--    78    Off                   C_MENU_JOY_OFF: no joystick on the game port (201h reads FFh)
--    79    ----
--    80    Timing                headline: how the game port's axes answer (z486_MiSTer
--                                joystick.v's timed input)
--    81    ----
--    82    Timed                 (default) as a real stick: the IBM formula, 1.1 us steps
--    83    Count                 C_MENU_JOY_COUNT: every 201h read counts the axes down
--                                (MiSTer's "Count 6+256"): for games that count their
--                                reads, as Jazz Jackrabbit (its count ends at ~1000,
--                                before a timed centre on this fast port)
--    84    ----
--    85    Axes                  headline: where the game port's axes come from
--    86    ----
--    87    Digital               (default) the stick's directions: each axis at one end or centre
--    88    Ramp 0.35 s           C_MENU_JOY_RAMP: joy_ramp.vhd: a held direction moves the axis
--                                to its end in 0.35 s, a released one back in 0.1 s (joystick.v's
--                                analog input; the directions don't reach the game port)
--    89    Ramp 0.7 s            C_MENU_JOY_RAMP_SLOW: the same in 0.7 s
--    90    ----
--    91    Snap to centre        C_MENU_JOY_SNAP (default off): with a ramp, a released axis is
--                                back at centre at once
--    92    ----
--    93    Back to main menu
--    94  Mouse: %s               submenu: the mouse on port 1 (pc_mouse.vhd's speed_i)
--    95    Mouse speed           headline: the port's motion times this, for the PC's mouse
--                                port (the motion from outside, C_DEV_PC_CTL 0x0051, is not)
--    96    ----
--    97    1x                    (default) count for count
--    98    1.5x                  C_MENU_MOUSE_15: every other count twice
--    99    2x                    C_MENU_MOUSE_2
--    100   3x                    C_MENU_MOUSE_3
--    101   ----
--    102   Back to main menu
--    103 Sound: %s               submenu: the sound cards in the PC (options.asm cuts the
--                                line at OPTM_DX - 2 = 22 characters: the names stay short)
--    104   Sound cards           headline
--    105   ----
--    106   SB16                  C_MENU_SND_SB: the Sound Blaster 16 alone: no MT-32 (its
--                                ROMs are not loaded; MIDI at 330h goes nowhere)
--    107   MT-32                 C_MENU_SND_MT32: the Roland MT-32 alone: nothing answers at
--                                220-22F (z486_sources.py sb_enable); AdLib's OPL3 at 388 and
--                                the CD audio stay, through the SB16 mixer's last levels
--    108   SB16 + MT-32          (default) both: the MT-32 behind the MPU-401 at 330h
--                                (mt32_z486.sv; its ROMs /z486/MT32_CONTROL.ROM, MT32_PCM.ROM),
--                                the SB16 at 220h
--    109   Reset mixer levels    C_MENU_SB_MIXRST, momentary (m2m-rom.asm unselects it again): the
--                                SB16 mixer's volumes and switches back to their reset levels
--                                (master, voice, FM, CD, line 29/31), as a write of 00h to its
--                                register 00h, without resetting the PC: a game that leaves its
--                                levels behind (Ultima Underworld II's voice, set per sound) no
--                                longer carries them into the next one (sound.v via z486_sources.py)
--    110   MT-32 model           headline: which Roland module (mt32_z486.sv cm_mode; the
--                                firmware's MT32_LOAD loads its control ROM and holds the
--                                machine meanwhile, at the core's start and when it changes)
--    111   ----
--    112   MT-32 (v1.07)         (default) the first-generation MT-32: /z486/MT32_CONTROL.ROM
--    113   CM-32L / LAPC-I       C_MENU_MT32M_CM: the second generation (its sound effects, for
--                                Sierra's 1990s games): /z486/CM32L_CONTROL.ROM; the PCM ROM's first
--                                512 KB are the MT-32's (MT32_PCM.ROM), its sound effects (the
--                                second half, CM32L_PCM.ROM) in HyperRAM 0x600000
--    114   ----
--    115   MT-32 output          headline: what the LA32's sum becomes on its way to the DAC
--                                (mt32-hdl la32_chip.sv ST_FIN, z486_sources.py MT32_OUT_PATCHES)
--    116   ----
--    117   Clean                 (default) the sum as it is, doubled in mt32_la32's wide mix after
--                                the volume (the reverb's 16-bit input clipped), as Munt's default
--                                (DOSBox, ScummVM): a loud song clips at "Full" at most
--    118   Authentic             C_MENU_MT32O_AUTH: the real boards' DAC bit order (the sum doubled,
--                                its bit 14 dropped on the MT-32, moved to bit 0 on the CM-32L): a
--                                peak beyond half the LA32's range wraps and clicks, as on the real
--                                modules, at any volume
--    119   ----
--    120   MT-32 volume          headline: the MT-32's level in the output (z486_mega65.sv
--                                mt32_vol; it is added after the SB16 mixer, which leaves it
--                                alone, so its full scale is the output's), applied in the module
--                                before its mix is clipped: -6 and -12 dB are headroom for loud
--                                songs (mt32_la32 pre_shift)
--    121   ----
--    122   Full                  C_MENU_MT32V_FULL: as the box's own line out (0 dB)
--    123   -6 dB                 (default)
--    124   -12 dB                C_MENU_MT32V_12
--    125   ----
--    126   Back to main menu
--    127 Network card            C_MENU_NET (default off): the NE2000 at 300h, IRQ 10
--                                (ne2000_z486.sv) on the Ethernet port (eth_port.vhd); off:
--                                nothing at 300h, the PHY in reset
--    128 ET4000/W32i             C_MENU_W32 (default on): the VGA is a Tseng ET4000/W32i
--                                (CORE/sv/w32, z486_sources.py) with /z486/w32i.rom as its
--                                BIOS (m2m-rom.asm, at the core's start); off, or on without
--                                that file: the ET4000AX with /z486/boot1.rom. On by default
--                                since 2026-12-12: a settings file from an older menu resets
--                                to the defaults, and the W32i came up off on every card the
--                                core had not seen yet
--    129 ----
--    130 Help
--    131 Reset the PC            C_MENU_RESET (no line between it and "Close Menu": the main
--                                menu has its 23 lines, see OPTM_DY)
--    132 Close Menu
--
-- The settings file keeps one byte per line: change CFG_SIG_VAL in m2m-rom.asm with every
-- layout change (and MENU_HEAP_SIZE there when the menu grows).
constant OPTM_SIZE         : natural := 133;
constant OPTM_DX           : natural := 24;
constant OPTM_DY           : natural := 23;   -- the main menu's lines (0-4, 13-16, 24-25, 39, 47, 66, 73, 94, 103, 127-132):
                                              -- at most 23: the window (+2) must fit the OSM's 25 rows
                                              -- (VGA_DY / FONT_DY; 25 lines wrapped its bottom to the top)

constant OPTM_ITEMS        : string :=
   " z486\n"                  &
   "\n"                       &
   " Floppy A: %s\n"          &
   " Floppy B: %s\n"          &
   " Internal drive: %s\n"    &
   " Internal floppy drive\n" &
   "\n"                       &
   " Off\n"                   &
   " Sounds\n"                &
   " Drive A:\n"              &
   " Drive B:\n"              &
   "\n"                       &
   " Back to main menu\n"     &
   " Hard disk: %s\n"         &
   " CD-ROM: %s\n"            &
   " Real floppy speed\n"     &
   " Boot: %s\n"              &
   " Boot order\n"            &
   "\n"                       &
   " Floppy, hard disk\n"     &
   " CD-ROM, hard disk\n"     &
   " Hard disk\n"             &
   "\n"                       &
   " Back to main menu\n"     &
   "\n"                       &
   " HDMI: %s\n"              &
   " HDMI mode\n"             &
   "\n"                       &
   " 720p 60 Hz 16:9\n"       &
   " 640x480 60 Hz\n"         &
   " 480p 59.94 Hz 4:3\n"     &
   " 576p 50 Hz 4:3\n"        &
   " 800x600 60 Hz\n"         &
   " 1024x768 60 Hz\n"        &
   " 1280x960 60 Hz 4:3\n"    &
   " 1280x1024 60 Hz 5:4\n"   &
   " Native resolution\n"     &
   "\n"                       &
   " Back to main menu\n"     &
   " Filter: %s\n"            &
   " Scaling filter\n"        &
   "\n"                       &
   " Sharp\n"                 &
   " Smooth\n"                &
   " Pixels\n"                &
   "\n"                       &
   " Back to main menu\n"     &
   " CRT: %s\n"               &
   " CRT emulation\n"         &
   "\n"                       &
   " Off\n"                   &
   " MEGA65\n"                &
   " MEGA65 + mask\n"         &
   "\n"                       &
   " Brightness\n"            &
   "\n"                       &
   " Normal\n"                &
   " +25 %\n"                 &
   " +50 %\n"                 &
   "\n"                       &
   " SVGA scanlines\n"        &
   "\n"                       &
   " Single\n"                &
   " Pairs\n"                 &
   "\n"                       &
   " Back to main menu\n"     &
   " Refresh: %s\n"           &
   " PC refresh rate\n"       &
   "\n"                       &
   " 60 Hz (HDMI)\n"          &
   " Original (VGA)\n"        &
   "\n"                       &
   " Back to main menu\n"     &
   " Joystick: %s\n"          &
   " Joystick (port 2)\n"     &
   "\n"                       &
   " Pin 9 fire 2\n"          &
   " Pin 5 fire 2\n"          &
   " Off\n"                   &
   "\n"                       &
   " Timing\n"                &
   "\n"                       &
   " Timed\n"                 &
   " Count\n"                 &
   "\n"                       &
   " Axes\n"                  &
   "\n"                       &
   " Digital\n"               &
   " Ramp 0.35 s\n"           &
   " Ramp 0.7 s\n"            &
   "\n"                       &
   " Snap to centre\n"        &
   "\n"                       &
   " Back to main menu\n"     &
   " Mouse: %s\n"             &
   " Mouse speed\n"           &
   "\n"                       &
   " 1x\n"                    &
   " 1.5x\n"                  &
   " 2x\n"                    &
   " 3x\n"                    &
   "\n"                       &
   " Back to main menu\n"     &
   " Sound: %s\n"             &
   " Sound cards\n"           &
   "\n"                       &
   " SB16\n"                  &
   " MT-32\n"                 &
   " SB16 + MT-32\n"          &
   " Reset mixer levels\n"    &
   " MT-32 model\n"           &
   "\n"                       &
   " MT-32 (v1.07)\n"         &
   " CM-32L / LAPC-I\n"       &
   "\n"                       &
   " MT-32 output\n"          &
   "\n"                       &
   " Clean\n"                 &
   " Authentic\n"             &
   "\n"                       &
   " MT-32 volume\n"          &
   "\n"                       &
   " Full\n"                  &
   " -6 dB\n"                 &
   " -12 dB\n"                &
   "\n"                       &
   " Back to main menu\n"     &
   " Network card\n"          &
   " ET4000/W32i\n"           &
   "\n"                       &
   " Help\n"                  &
   " Reset the PC\n"          &
   " Close Menu\n";

-- Menu groups (single-line: make_rom.sh scrapes them into osm_const.asm as PC_OPTM_G_*)
constant OPTM_G_HDMI       : integer := 1;
constant OPTM_G_RESET      : integer := 2;
constant OPTM_G_FDD_A      : integer := 3;
constant OPTM_G_FDD_B      : integer := 4;
constant OPTM_G_HDD        : integer := 5;
constant OPTM_G_FILTER     : integer := 6;
constant OPTM_G_CD         : integer := 8;
constant OPTM_G_JOY        : integer := 9;
constant OPTM_G_REFRESH    : integer := 10;
constant OPTM_G_SOUND      : integer := 11;
constant OPTM_G_SPEED      : integer := 12;
constant OPTM_G_BOOT       : integer := 13;
constant OPTM_G_SNDCARD    : integer := 14;
constant OPTM_G_CRT        : integer := 17;
constant OPTM_G_MT32VOL    : integer := 18;
constant OPTM_G_JOYT       : integer := 19;
constant OPTM_G_NET        : integer := 20;
constant OPTM_G_JOYA       : integer := 21;
constant OPTM_G_JOYS       : integer := 22;
constant OPTM_G_W32        : integer := 23;
constant OPTM_G_MT32MOD    : integer := 24;
constant OPTM_G_MT32OUT    : integer := 25;
constant OPTM_G_SBMIXRST   : integer := 26;
constant OPTM_G_MOUSE      : integer := 27;
constant OPTM_G_CRTBR      : integer := 28;
constant OPTM_G_CRTPR      : integer := 29;

type OPTM_GTYPE is array (0 to OPTM_SIZE - 1) of integer range 0 to 2**OPTM_GTC- 1;

constant OPTM_GROUPS       : OPTM_GTYPE := ( OPTM_G_TEXT + OPTM_G_HEADLINE,            --  0 z486
                                             OPTM_G_LINE,                              --  1
                                             OPTM_G_FDD_A + OPTM_G_LOAD_ROM + OPTM_G_START,  --  2 Floppy A: %s
                                             OPTM_G_FDD_B + OPTM_G_LOAD_ROM,           --  3 Floppy B: %s
                                             OPTM_G_SUBMENU,                           --  4 Internal drive: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            --  5 Internal floppy drive
                                             OPTM_G_LINE,                              --  6
                                             OPTM_G_SOUND + OPTM_G_STDSEL,             --  7 Off
                                             OPTM_G_SOUND,                             --  8 Sounds
                                             OPTM_G_SOUND,                             --  9 Drive A:
                                             OPTM_G_SOUND,                             -- 10 Drive B:
                                             OPTM_G_LINE,                              -- 11
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,            -- 12 Back
                                             OPTM_G_HDD + OPTM_G_LOAD_ROM,             -- 13 Hard disk: %s
                                             OPTM_G_CD + OPTM_G_LOAD_ROM,              -- 14 CD-ROM: %s
                                             OPTM_G_SPEED + OPTM_G_SINGLESEL,          -- 15 Real floppy speed
                                             OPTM_G_SUBMENU,                           -- 16 Boot: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 17 Boot order
                                             OPTM_G_LINE,                              -- 18
                                             OPTM_G_BOOT + OPTM_G_STDSEL,              -- 19 Floppy, hard disk
                                             OPTM_G_BOOT,                              -- 20 CD-ROM, hard disk
                                             OPTM_G_BOOT,                              -- 21 Hard disk
                                             OPTM_G_LINE,                              -- 22
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,            -- 23 Back
                                             OPTM_G_LINE,                              -- 24
                                             OPTM_G_SUBMENU,                           -- 25 HDMI: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 26 HDMI mode
                                             OPTM_G_LINE,                              -- 27
                                             OPTM_G_HDMI + OPTM_G_STDSEL,              -- 28 720p 60 Hz
                                             OPTM_G_HDMI,                              -- 29 640x480 60 Hz
                                             OPTM_G_HDMI,                              -- 30 480p 59.94 Hz
                                             OPTM_G_HDMI,                              -- 31 576p 50 Hz
                                             OPTM_G_HDMI,                              -- 32 800x600 60 Hz
                                             OPTM_G_HDMI,                              -- 33 1024x768 60 Hz
                                             OPTM_G_HDMI,                              -- 34 1280x960 60 Hz
                                             OPTM_G_HDMI,                              -- 35 1280x1024 60 Hz
                                             OPTM_G_HDMI,                              -- 36 Native resolution
                                             OPTM_G_LINE,                              -- 37
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,            -- 38 Back
                                             OPTM_G_SUBMENU,                           -- 39 Filter: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 40 Scaling filter
                                             OPTM_G_LINE,                              -- 41
                                             OPTM_G_FILTER + OPTM_G_STDSEL,            -- 42 Sharp
                                             OPTM_G_FILTER,                            -- 43 Smooth
                                             OPTM_G_FILTER,                            -- 44 Pixels
                                             OPTM_G_LINE,                              -- 45
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,            -- 46 Back
                                             OPTM_G_SUBMENU,                           -- 47 CRT: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 48 CRT emulation
                                             OPTM_G_LINE,                              -- 49
                                             OPTM_G_CRT + OPTM_G_STDSEL,               -- 50 Off
                                             OPTM_G_CRT,                               -- 51 MEGA65
                                             OPTM_G_CRT,                               -- 52 MEGA65 + mask
                                             OPTM_G_LINE,                              -- 53
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 54 Brightness
                                             OPTM_G_LINE,                              -- 55
                                             OPTM_G_CRTBR + OPTM_G_STDSEL,             -- 56 Normal
                                             OPTM_G_CRTBR,                             -- 57 +25 %
                                             OPTM_G_CRTBR,                             -- 58 +50 %
                                             OPTM_G_LINE,                              -- 59
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 60 SVGA scanlines
                                             OPTM_G_LINE,                              -- 61
                                             OPTM_G_CRTPR + OPTM_G_STDSEL,             -- 62 Single
                                             OPTM_G_CRTPR,                             -- 63 Pairs
                                             OPTM_G_LINE,                              -- 64
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,            -- 65 Back
                                             OPTM_G_SUBMENU,                           -- 66 Refresh: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 67 PC refresh rate
                                             OPTM_G_LINE,                              -- 68
                                             OPTM_G_REFRESH + OPTM_G_STDSEL,           -- 69 60 Hz (HDMI)
                                             OPTM_G_REFRESH,                           -- 70 Original (VGA)
                                             OPTM_G_LINE,                              -- 71
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,            -- 72 Back
                                             OPTM_G_SUBMENU,                           -- 73 Joystick: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 74 Joystick (port 2)
                                             OPTM_G_LINE,                              -- 75
                                             OPTM_G_JOY + OPTM_G_STDSEL,               -- 76 Pin 9 fire 2
                                             OPTM_G_JOY,                               -- 77 Pin 5 fire 2
                                             OPTM_G_JOY,                               -- 78 Off
                                             OPTM_G_LINE,                              -- 79
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 80 Timing
                                             OPTM_G_LINE,                              -- 81
                                             OPTM_G_JOYT + OPTM_G_STDSEL,              -- 82 Timed
                                             OPTM_G_JOYT,                              -- 83 Count
                                             OPTM_G_LINE,                              -- 84
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 85 Axes
                                             OPTM_G_LINE,                              -- 86
                                             OPTM_G_JOYA + OPTM_G_STDSEL,              -- 87 Digital
                                             OPTM_G_JOYA,                              -- 88 Ramp 0.35 s
                                             OPTM_G_JOYA,                              -- 89 Ramp 0.7 s
                                             OPTM_G_LINE,                              -- 90
                                             OPTM_G_JOYS + OPTM_G_SINGLESEL,           -- 91 Snap to centre
                                             OPTM_G_LINE,                              -- 92
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,            -- 93 Back
                                             OPTM_G_SUBMENU,                           -- 94 Mouse: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 95 Mouse speed
                                             OPTM_G_LINE,                              -- 96
                                             OPTM_G_MOUSE + OPTM_G_STDSEL,             -- 97 1x
                                             OPTM_G_MOUSE,                             -- 98 1.5x
                                             OPTM_G_MOUSE,                             -- 99 2x
                                             OPTM_G_MOUSE,                             -- 100 3x
                                             OPTM_G_LINE,                              -- 101
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,            -- 102 Back
                                             OPTM_G_SUBMENU,                           -- 103 Sound: %s
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 104 Sound cards
                                             OPTM_G_LINE,                              -- 105
                                             OPTM_G_SNDCARD,                           -- 106 SB16
                                             OPTM_G_SNDCARD,                           -- 107 MT-32
                                             OPTM_G_SNDCARD + OPTM_G_STDSEL,           -- 108 SB16 + MT-32
                                             OPTM_G_SBMIXRST + OPTM_G_SINGLESEL,       -- 109 Reset mixer levels
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 110 MT-32 model
                                             OPTM_G_LINE,                              -- 111
                                             OPTM_G_MT32MOD + OPTM_G_STDSEL,           -- 112 MT-32 (v1.07)
                                             OPTM_G_MT32MOD,                           -- 113 CM-32L / LAPC-I
                                             OPTM_G_LINE,                              -- 114
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 115 MT-32 output
                                             OPTM_G_LINE,                              -- 116
                                             OPTM_G_MT32OUT + OPTM_G_STDSEL,           -- 117 Clean
                                             OPTM_G_MT32OUT,                           -- 118 Authentic
                                             OPTM_G_LINE,                              -- 119
                                             OPTM_G_TEXT + OPTM_G_HEADLINE,            -- 120 MT-32 volume
                                             OPTM_G_LINE,                              -- 121
                                             OPTM_G_MT32VOL,                           -- 122 Full
                                             OPTM_G_MT32VOL + OPTM_G_STDSEL,           -- 123 -6 dB
                                             OPTM_G_MT32VOL,                           -- 124 -12 dB
                                             OPTM_G_LINE,                              -- 125
                                             OPTM_G_CLOSE + OPTM_G_SUBMENU,            -- 126 Back
                                             OPTM_G_NET + OPTM_G_SINGLESEL,            -- 127 Network card
                                             OPTM_G_W32 + OPTM_G_SINGLESEL + OPTM_G_STDSEL, -- 128 ET4000/W32i
                                             OPTM_G_LINE,                              -- 129
                                             OPTM_G_HELP,                              -- 130 Help
                                             OPTM_G_RESET + OPTM_G_SINGLESEL,          -- 131 Reset the PC
                                             OPTM_G_CLOSE                              -- 132 Close Menu
                                           );

-- Greyed out (M2M-UPSTREAM menu-rows, as Megamiga's config.vhd): an item of group "grp" whose
-- position in the group is in the bit mask "items" (bit 0 = the group's first item) is drawn
-- dimmed and the cursor skips it unless an item in the bit mask "mask" of the group "mother"
-- is selected. A single-select mother: mask 1 = available while it is on, mask 0 = while it
-- is off (menu.asm _OPTM_AVAIL). A greyed-out selection goes to the group's first available
-- item (menu.asm _OPTM_DESEL); mega65.vhd ignores it in that state too.
type OPTM_AREC is record
   grp, items, mother, mask : natural;
end record;
type OPTM_ATYPE is array (natural range <>) of OPTM_AREC;
constant OPTM_AVAIL : OPTM_ATYPE := (
   -- the internal drive's Sounds (item 1 of its group) only with "Real floppy speed"
   0 => (OPTM_G_SOUND, 2, OPTM_G_SPEED, 1)
);

-- The layout word of every item (SEL_OPTM_ROWS; menu_rows.asm): bit 1 = greyed-out rule with
-- bits 5..2 = the mother's item mask and bits 13..6 = the mother group (no rows: bit 0 stays 0)
type OPTM_LTYPE is array (0 to OPTM_SIZE - 1) of natural;
function optmLayout return OPTM_LTYPE is
   type cnt_t is array (0 to 255) of natural;
   variable cnt : cnt_t := (others => 0);
   variable r   : OPTM_LTYPE := (others => 0);
   variable g   : natural;
begin
   for i in 0 to OPTM_SIZE - 1 loop
      g := OPTM_GROUPS(i) mod 256;
      for k in OPTM_AVAIL'range loop
         if g = OPTM_AVAIL(k).grp and (OPTM_AVAIL(k).items / 2 ** cnt(g)) mod 2 = 1 then
            r(i) := r(i) + 2 + OPTM_AVAIL(k).mask * 4 + OPTM_AVAIL(k).mother * 64;
         end if;
      end loop;
      cnt(g) := cnt(g) + 1;
   end loop;
   return r;
end function optmLayout;
constant OPTM_LAYOUT : OPTM_LTYPE := optmLayout;

begin

addr_decode : process(clk_i)
   -- return ASCII value of given string at the position defined by index (zero-based)
   pure function str2data(str : string; index : integer) return std_logic_vector is
   variable strpos : integer;
   begin
      strpos := index + 1;
      if strpos <= str'length then
         return std_logic_vector(to_unsigned(character'pos(str(strpos)), 16));
      else
         return X"0000"; -- zero terminated strings
      end if;
   end function str2data;

   -- return the dimensions of the Options menu
   pure function getDXDY(dx, dy, index: natural) return std_logic_vector is
   begin
      case index is
         when 0 => return std_logic_vector(to_unsigned(dx + 2, 16));
         when 1 => return std_logic_vector(to_unsigned(dy + 2, 16));
         when others => return X"0000";
      end case;
   end function getDXDY;

   -- convert bool to std_logic_vector
   pure function bool2slv(b: boolean) return std_logic_vector is
   begin
      if b then
         return x"0001";
      else
         return x"0000";
      end if;
   end function bool2slv;

   -- return the General Configuration settings
   function getGenConf(index: natural) return std_logic_vector is
   begin
      case index is
         when 1      => return std_logic_vector(to_unsigned(RESET_COUNTER, 16));
         when 2      => return bool2slv(OPTM_PAUSE);
         when 3      => return bool2slv(WELCOME_ACTIVE);
         when 4      => return bool2slv(WELCOME_AT_RESET);
         when 5      => return bool2slv(KEYBOARD_AT_RESET);
         when 6      => return bool2slv(JOY_1_AT_RESET);
         when 7      => return bool2slv(JOY_2_AT_RESET);
         when 8      => return bool2slv(KEYBOARD_AT_OSD);
         when 9      => return bool2slv(JOY_1_AT_OSD);
         when 10     => return bool2slv(JOY_2_AT_OSD);
         when 11     => return std_logic_vector(to_unsigned(ASCAL_USAGE, 16));
         when 12     => return std_logic_vector(to_unsigned(ASCAL_MODE, 16));
         when 13     => return std_logic_vector(to_unsigned(VD_ANTI_THRASHING_DELAY, 16));
         when 14     => return std_logic_vector(to_unsigned(VD_ITERATION_SIZE, 16));
         when 15     => return bool2slv(SAVE_SETTINGS);
         when others => return x"0000";
      end case;
   end function getGenConf;

   variable index           : integer;
   variable whs_page_index  : integer;
   variable whs_array_index : integer;

begin

   if falling_edge(clk_i) then

      index := to_integer(unsigned(address_i(11 downto 0)));
      whs_page_index  := to_integer(unsigned(address_i(19 downto 12)));
      whs_array_index := to_integer(unsigned(address_i(23 downto 20)));

      data_o <= x"EEEE";

      -----------------------------------------------------------------------------------
      -- Welcome & Help System: upper 4 bits of address equal SEL_WHS' upper 4 bits
      -----------------------------------------------------------------------------------

      if address_i(27 downto 24) = SEL_WHS(15 downto 12) then

         if  whs_array_index < WHS_RECORDS then
            if index = 4095 then
               data_o <= std_logic_vector(to_unsigned(WHS(whs_array_index).page_count, 16));
            else
               if index < WHS(whs_array_index).page_length(whs_page_index) then
                  data_o <= str2data(WHS_DATA, WHS(whs_array_index).page_start(whs_page_index) + index);
               else
                  data_o <= (others => '0'); -- zero-terminated strings
               end if;
            end if;
         end if;

      -----------------------------------------------------------------------------------
      -- All other selectors, which are 16-bit values
      -----------------------------------------------------------------------------------

      else

         case address_i(27 downto 12) is
            when SEL_GENERAL           => data_o <= getGenConf(index);
            when SEL_DIR_START         => data_o <= str2data(DIR_START, index);
            when SEL_CFG_FILE          => data_o <= str2data(CFG_FILE, index);
            when SEL_CORENAME          => data_o <= str2data(CORENAME, index);
            when SEL_OPTM_ITEMS        => data_o <= str2data(OPTM_ITEMS, index);
            when SEL_OPTM_MOUNT_STR    => data_o <= str2data(OPTM_S_MOUNT, index);
            when SEL_OPTM_CRTROM_STR   => data_o <= str2data(OPTM_S_CRTROM, index);
            when SEL_OPTM_SAVING_STR   => data_o <= str2data(OPTM_S_SAVING, index);
            when SEL_OPTM_GROUPS       => data_o <= std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(15)) &
                                                    std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(14)) & "0" &
                                                    std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(12)) & "0000" &
                                                    std_logic_vector(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(7 downto 0));
            when SEL_OPTM_STDSEL       => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(8));
            when SEL_OPTM_LINES        => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(9));
            when SEL_OPTM_START        => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(10));
            when SEL_OPTM_MOUNT_DRV    => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(11));
            when SEL_OPTM_HELP         => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(13));
            when SEL_OPTM_SINGLESEL    => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(15));
            when SEL_OPTM_CRTROM       => data_o <= x"000" & "000" & std_logic(to_unsigned(OPTM_GROUPS(index), OPTM_GTC)(16));
            when SEL_OPTM_ICOUNT       => data_o <= x"00" & std_logic_vector(to_unsigned(OPTM_SIZE, 8));
            when SEL_OPTM_DIMENSIONS   => data_o <= getDXDY(OPTM_DX, OPTM_DY, index);
            -- M2M-UPSTREAM menu-rows: the layout word of the item (OPTM_LAYOUT); index 4095 is
            -- the feature probe (x"2D52"), without it the firmware reads no layout words
            when SEL_OPTM_ROWS         => if index = 4095 then
                                             data_o <= x"2D52";
                                          elsif index < OPTM_SIZE then
                                             data_o <= std_logic_vector(to_unsigned(OPTM_LAYOUT(index), 16));
                                          end if;

            when others                => null;
         end case;
      end if;
   end if;
end process;

end architecture beh;

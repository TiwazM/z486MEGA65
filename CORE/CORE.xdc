## z486 for MEGA65
##
## Core specific constraints (M2M/common.xdc and M2M/MEGA65-R6.xdc hold the framework's)
##
## Based on the M2M template, Megamiga's and pc10-iii's CORE/CORE.xdc; licensed under GPL v3

## The PC's clock, 66 MHz, also M2M's video clock (CORE/vhdl/clk.vhd), and the audio clock
## (24.558 MHz) for OPL3 and the Sound Blaster
create_generated_clock -name main_clk  [get_pins CORE/clk_gen/i_clk_main/CLKOUT1]
create_generated_clock -name pc_audio_clk [get_pins CORE/clk_gen/i_clk_main/CLKOUT0]

## The SDRAM clock: main_clk's frequency at 292.5 degrees plus a fine phase set at run time
## (clk.vhd). It only clocks the ODDR that forwards it to the pin.
create_generated_clock -name sdram_clk [get_pins CORE/clk_gen/i_clk_main/CLKOUT2]

## ascal asynchronous FIFO data crossings (Megamiga CORE.xdc, framework paths): i_dpram is
## written on i_clk (= main_clk) and read on avl_clk (= hr_clk), o_dpram is written on avl_clk
## and read on o_clk (= hdmi_clk). Bound them to one destination period instead of the
## impossible edge-alignment requirement (and its hold-fix detours).
set_max_delay -datapath_only 10.000 \
   -from [get_pins -hierarchical -regexp {.*/i_ascal/i_dpram_reg.*/CLK}] \
   -to   [get_cells -hierarchical -regexp {.*/i_ascal/avl_dr_reg\[[0-9]+\]}]
set_max_delay -datapath_only 13.400 \
   -from [get_pins -hierarchical -regexp {.*/i_ascal/o_dpram_reg.*/CLK}] \
   -to   [get_cells -hierarchical -regexp {.*/i_ascal/o_dr_reg\[[0-9]+\]}]

## ascal's reset: common.xdc false-paths it "-through .../i_ascal/reset_na", a pin that synthesis
## optimizes away (CRITICAL WARNING 12-4739). reset_na combines the video reset (main_clk here)
## and the HyperRAM reset and clears ascal's per-domain reset registers asynchronously; without
## the cut their recovery checks fail by up to 6.6 ns. The same cut, by pin names that survive
## synthesis: the CLR pins of i_reset_na_reg (i_clk), o_reset_na_reg (o_clk) and their siblings.
set_false_path -to [get_pins -hierarchical -filter {NAME =~ i_framework/i_av_pipeline/i_digital_pipeline/i_ascal/*_reset_na_reg/CLR}]

## qnice_clk (50 MHz) <-> main_clk: all crossings are synchronizers, cdc_stable or the
## framework's own CDCs; bound them to one qnice period (max_delay, not false_path, so the
## tighter cdc_stable bounds of common.xdc stay in force).
set_max_delay -datapath_only 20.000 -from [get_clocks qnice_clk] -to [get_clocks main_clk]
set_max_delay -datapath_only 20.000 -from [get_clocks main_clk] -to [get_clocks qnice_clk]

## main_clk <-> pc_audio_clk (common.xdc's audio_clk is the framework's HDMI audio clock): one
## MMCM, but no useful common period (64 / 24.556 MHz). The PC crosses with its own
## synchronizers and FIFOs (sound.v, opl3), mega65.vhd with cdc_stable; bound them to one
## main_clk period.
set_max_delay -datapath_only 15.000 -from [get_clocks main_clk]  -to [get_clocks pc_audio_clk]
set_max_delay -datapath_only 15.000 -from [get_clocks pc_audio_clk] -to [get_clocks main_clk]

## The Roland MT-32's CPU and board (CORE/sv/mt32_z486.sv), 47.143 MHz: the same MMCM, no useful
## common period with main_clk or pc_audio_clk (its LA32 and reverb run on pc_audio_clk). Every
## crossing is built async-safe (Rollin' Llama's mt32_xing, mt32_fetch and mt32_la32: gray FIFO
## pointers, toggles, 2FF synchronizers; mt32_z486's own toggles and synchronizers; cdc_stable
## to QNICE): bound them to one destination period (max_delay, not false_path, so a gray FIFO's
## data arrives within a read clock).
create_generated_clock -name mt32_clk [get_pins CORE/clk_gen/i_clk_main/CLKOUT3]
set_max_delay -datapath_only 20.000 -from [get_clocks mt32_clk]     -to [get_clocks pc_audio_clk]
set_max_delay -datapath_only 20.000 -from [get_clocks pc_audio_clk] -to [get_clocks mt32_clk]
set_max_delay -datapath_only 15.000 -from [get_clocks mt32_clk]     -to [get_clocks main_clk]
set_max_delay -datapath_only 15.000 -from [get_clocks main_clk]     -to [get_clocks mt32_clk]
set_max_delay -datapath_only 20.000 -from [get_clocks mt32_clk]     -to [get_clocks qnice_clk]
## the MT-32 engine's counters (mega65.vhd i_cdc_mt32_diag: cdc_stable, quasi-static) to QNICE
set_max_delay -datapath_only 20.000 -from [get_clocks pc_audio_clk] -to [get_clocks qnice_clk]

## M2M-UPSTREAM rtg-framebuffer (Megamiga's rule for its RTG registers): z486's SVGA framebuffer
## descriptor (z486_mega65.sv, main clock) drives ascal's framebuffer-mode inputs, which ascal
## samples in its Avalon (hr_clk) and output (hdmi_clk) domains. The descriptor only changes on
## a mode switch; a torn value lasts one frame at most (MiSTer's sys_top.sdc false-paths FB_*
## too). The palette writes stay timed: ascal's palette RAM is written on fb_pal_clk = main_clk.
set_false_path -from [get_cells -hierarchical -filter {IS_SEQUENTIAL && NAME =~ CORE/i_z486/fb_*}] -to [get_clocks {hr_clk hdmi_clk}]

## M2M-UPSTREAM scaler-16bpp, the same kind of setting: z486's scaler_16bpp (z486_mega65.sv, main
## clock) picks ascal's 16bpp format for pictures wider than 720 pixels (Super VGA 16 colours), an
## <ASYNC> input that ascal samples in its input (i_clk = main_clk, stays timed) and output
## (hdmi_clk) domains. It only changes on a mode switch; a torn value lasts one frame at most.
## Timed as synchronous it needs 0.35 ns (64 vs 90 MHz edges) and failed by 2.3 ns.
set_false_path -from [get_cells -hierarchical -filter {IS_SEQUENTIAL && NAME =~ CORE/i_z486/scaler_16bpp*}] -to [get_clocks hdmi_clk]

## M2M-UPSTREAM w32-sprite: the W32i sprite's register bundle and its toggle (w32_sprite.sv, main
## clock) into ascal's output domain. ascal syncs the toggle (o_spr_tsync) and takes the bundle two
## clocks after it changed; the bundle then stays for a PC frame. Bounded to one hdmi_clk period.
## The image RAM's writes stay timed (spr_clk = main_clk, like the palette).
set_max_delay -datapath_only 10.000 -from [get_cells -hierarchical -filter {IS_SEQUENTIAL && NAME =~ CORE/i_z486/w32_sprite/regs_o*}] -to [get_clocks hdmi_clk]
set_max_delay -datapath_only 10.000 -from [get_cells -hierarchical -filter {IS_SEQUENTIAL && NAME =~ CORE/i_z486/w32_sprite/tog_o*}] -to [get_clocks hdmi_clk]

## The reset and boot hand-over registers (system.sv, clk_sys = main_clk). z486_mister.sdc cuts
## both ("asynchronous by design"); here the cut let the CPU's reset release reach its ~12,400
## endpoints over two to three clocks, differently in every layout (tools/reset_skew.tcl;
## tools/reset_check.tcl checks a routed layout's reset paths).
## cpu_reset_n is now timed like any main_clk path, its asynchronous clears included (recovery and
## removal; replicated: max_fanout in system.sv, via z486_sources.py). AMD (UG949) asks for reset
## deassertion to be timed.
## boot_done is timed too, except into the CPU (z486_cpu): only there do its consumers wait for it.
## It rises 8 clocks before cpu_reset_n releases the CPU and falls in the clock that puts the CPU
## into reset, so a CPU flop sees a changing boot_done only while it is held in reset; two clocks
## bound those paths. Its other consumers (system.sv's SDRAM and DDR port selects between the boot
## loader and the CPU / framebuffer, the DMA snoop) do not wait and keep the single-clock check.
set_max_delay -datapath_only 30.000 \
    -from [get_cells -hierarchical -filter {IS_SEQUENTIAL && NAME =~ CORE/i_z486/*boot_done*}] \
    -to   [get_cells -hierarchical -filter {IS_SEQUENTIAL && NAME =~ CORE/i_z486/core/z486_cpu/*}]

## Floorplan: the CPU in the middle of the chip, clock regions X0Y1..X1Y2 (rows 50..149), next
## to the SDRAM controller (bank 34, X1Y2). Unconstrained, it spread over six clock regions across
## the full width (slice columns 6..163, rows 13..131) and its critical paths were 76-82 %
## routing. Columns 0..5 stay out: pblock_vga (MEGA65-R6.xdc) holds them in rows 75..99. About
## 15.6K slices for the CPU's 42K LUTs (67 %), 180 RAMB36 for its 21 + 10/2, 360 DSPs for 25.
create_pblock pblock_z486_cpu
add_cells_to_pblock pblock_z486_cpu [get_cells CORE/i_z486/core/z486_cpu]
resize_pblock pblock_z486_cpu -add {SLICE_X6Y50:SLICE_X163Y149 RAMB18_X0Y20:RAMB18_X8Y59 RAMB36_X0Y10:RAMB36_X8Y29 DSP48_X0Y20:DSP48_X8Y59}

## SDRAM (R6: IS42S16320F) pin registers in the IOBs (Megamiga's rule). The I/O timing itself
## (the SDRAM clock's phase against the board's traces) is not constrained: the phase is set on
## the board (clk.vhd). Not sdram_cs_n_o: sdram.v only selects between two chips of a 128 MB
## module, so with one 64 MB chip it is a constant 0 without a flip-flop (Place 30-722).
set_property IOB TRUE [get_ports {sdram_a_o[*] sdram_ba_o[*] sdram_ras_n_o sdram_cas_n_o sdram_we_n_o sdram_dqml_o sdram_dqmh_o sdram_dq_io[*]}]

## M2M-UPSTREAM sd-host: the native 4-bit SD bus needs pull-ups on CMD and DAT0..DAT3 of both
## slots. Port names are the SPI ones of the board XDCs: mosi = CMD, miso = DAT0, reset = DAT3.
set_property -dict {PULLUP TRUE} [get_ports {sd_mosi_o sd_miso_i sd_d1_i sd_d2_i sd_reset_o}]
set_property -dict {PULLUP TRUE} [get_ports {sd2_mosi_o sd2_miso_i sd2_d1_i sd2_d2_i sd2_reset_o}]

## The NE2000's Ethernet port (eth_port.vhd: Megamiga's eth_mac.vhd / eth_clk.vhd, as MegaMac's
## mac_eth.vhd): the RMII clocks from their own MMCM (100 MHz -> 50 MHz reference, also driven
## to the PHY, and 200 MHz, phase aligned).
create_generated_clock -name eth_clk50  [get_pins CORE/i_eth/i_clk/i_mmcm/CLKOUT0]
create_generated_clock -name eth_clk200 [get_pins CORE/i_eth/i_clk/i_mmcm/CLKOUT1]
## core clock <-> MAC side (50 MHz): only ne2k_host.sv crosses, through request/acknowledge
## toggles with two-FF synchronizers and values held steady while they cross; its buffers are
## dual-clock block RAM; the station address (eth_dna.vhd) is static after start-up.
set_max_delay -datapath_only -from [get_clocks main_clk]  -to [get_clocks eth_clk50] 10.000
set_max_delay -datapath_only -from [get_clocks eth_clk50] -to [get_clocks main_clk]  10.000
## RMII: RX is oversampled at 200 MHz at a selectable phase and TX leaves through a 200 MHz delay
## line (as in the MEGA65 core), so the pins have no fixed timing to check; MDC/MDIO and the PHY
## reset are slow (about 1.5 MHz) and static.
set_false_path -from [get_ports {eth_rxd_i[*] eth_rxdv_i eth_rxer_i eth_mdio_io}]
set_false_path -to   [get_ports {eth_txd_o[*] eth_txen_o eth_mdc_o eth_mdio_io eth_reset_o eth_led2_o}]

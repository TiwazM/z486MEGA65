# Provenance of the vendored framework (M2M/)

`M2M/` is the MiSTer2MEGA65 framework as modified by the **Megamiga** project
(johansmolinski/Megamiga), copied unchanged (tracked files only) from its `main`
branch at commit **`85fd76f`** (2026-10-27). The base is M2M V2.0.1 (sy2002 and
MJoergen, GPL-3.0) plus Megamiga's framework exceptions, each tagged
`M2M-UPSTREAM <name>` in the code and listed in Megamiga's `AGENTS.md`. The ones
z486 relies on:

- `sdram-pins`: the R4/R5/R6 SDRAM pins reach the core (`MEGA65_Core`).
- `rtg-framebuffer`: ascal can show a framebuffer in HyperRAM (MiSTer's FB_*
  semantics), used for z486's SVGA modes.
- `sd-host`: the native 4-bit SD host with an engine port for the core (the
  fast disk path pc10-iii uses; not wired yet).
- `core-io-hook`, `cfg-strings`, `code-banks`, `rom-32k`: the firmware
  callbacks and memory layout `CORE/m2m-rom/m2m-rom.asm` follows.

`M2M/QNICE` is a git submodule: TiwazM/QNICE-FPGA, branch `z486`, pinned to
**`ddcd7a3`**: johansmolinski/QNICE-FPGA's `fat32-fastseek` (up to `e519791`, its FILE_MAP
fast path with direct SD buffer reads) merged with upstream QNICE-FPGA's FAT32
end-of-chain fix (its commit `5ed2100a`, issue 204), from v0.4.1. Both fixed
the broken-long-name stack leak in `FAT32$DIR_LIST`; the merge keeps
upstream's version, which also looks at the entry that broke the sequence
again. On top of it, **`d7377a2`** (2026-12): the EAE (`vhdl/EAE.vhd`) divides
one step a clock with its busy flag set instead of with two combinatorial
dividers (1,347 LUTs to about 200; the firmware's math library waits for the
flag), results identical to the old netlist's, a divisor of 0 included. Up to
v0.4 the submodule was johansmolinski/QNICE-FPGA at `78aeaac`
(the commit Megamiga `main` pins).

`tools/megamiga-CORE-R6.xpr` is Megamiga's `CORE/CORE-R6.xpr` at the same
commit: `tools/gen_xpr.py` takes the framework's file list and settings from it.

The CORE side (`CORE/vhdl/mega65.vhd`'s entity, `config.vhd`, `globals.vhd`,
`clk.vhd`, the firmware build in `CORE/m2m-rom/`, `tools/gen_xpr.py`) started
from pc10-iii (johansmolinski/pc10-iii at `0f363cb`), which uses the same fork
(its R6 board top is identical to this one).

Rules (Megamiga's):

- Leave `M2M/` as it is. A framework change that cannot be avoided gets an
  `M2M-UPSTREAM <name>` tag at every changed place and an entry here:
  - `reset-write` (`M2M/vhdl/av_pipeline/ascal.vhd`): ascal's write request
    resets; a reset in one of its input write bursts left a burst half done,
    and the HyperRAM side waited for its beats for good.
  - `wad-reset` (`M2M/vhdl/av_pipeline/ascal.vhd`, PR 8 by syscowa-google,
    2026-12): a read burst's acknowledge comes by its own beat count, and the
    frame's `avl_wad` reset waits for a burst still arriving. A burst under
    way at that reset (the line fetch runs late in the frames of a mode change
    since the fetch queue) lost its acknowledge, `o_readlev` stayed up for
    good: the picture flickered, and after a second time it stood (black)
    until the core was loaded again.
  - `16bpp-eol` (`M2M/vhdl/av_pipeline/ascal.vhd`): in 16-bit mode the end of a
    line's burst count step and the next line's reset came in the same clock,
    so every other line was never written.
  - `scaler-16bpp` (`digital_pipeline.vhd`, `av_pipeline.vhd`, `framework.vhd`,
    `top_mega65-r6.vhd`): the core can ask ascal to keep its picture at 16 bit
    (565) instead of 24; z486 does for pictures wider than 720 pixels, whose
    24-bit write and read exceed the HyperRAM's bandwidth.
  - `w32-sprite` (`M2M/vhdl/av_pipeline/ascal.vhd`, `digital_pipeline.vhd`,
    `av_pipeline.vhd`, `framework.vhd`, `top_mega65-r6.vhd`; 2026-12): ascal draws a
    hardware cursor over the framebuffer picture (generic `SPRITE`, the core's
    `ASCAL_SPRITE`): the ET4000/W32i's sprite, 2 bits a pixel, 64x64 or 128x128.
    Its image (one block RAM) and a register bundle come from the core
    (`CORE/sv/w32/w32_sprite.sv`, which fetches the image from the framebuffer
    once a PC frame); ascal tracks each unpacked pixel's place in the sprite
    beside its unpack pipeline (`o_sh`..`o_sh4`, the fetches' source lines in a
    FIFO beside `o_primv`) and sets the pixel black, white or inverted before
    the scaling filter. `CORE/sim/run_ascal_spr.sh` checks it against 86Box's
    rules.
  - `crt-post` (`M2M/vhdl/av_pipeline/crt_post.vhd`, `ascal.vhd`,
    `digital_pipeline.vhd`, `av_pipeline.vhd`, `framework.vhd`,
    `top_mega65-r6.vhd`; 2026-11, the MEGA65 core's look since 2026-12-18): CRT
    emulation after the scaler, before the menu overlay. ascal passes each output
    line's vertical fraction and the upper input line's lowest bit
    (`o_vline_frac`, `o_vline_odd`) with the pixels; `crt_post.vhd` does the
    MEGA65 core's horizontal filter, scanlines on the core's own lines at any
    scale and every second column a little darker. It replaced the earlier
    `scanlines` (every second HDMI line darker). Since 2026-12-31 a brightness
    (`gain_i` on the CRT word's bits 3..2, the old glow and gamma bits): the
    result x1.25 or x1.5, at most 255. `CORE/sim/run_crt_post.sh`.
  - `unused-paths` (`M2M/vhdl/av_pipeline/av_pipeline.vhd`, `framework.vhd`,
    `qnice_wrapper.vhd`, `QNICE/qnice.vhd`; 2026-12-18): parts z486 builds but
    never uses, left out to make room on a full device (about 2,000 LUTs and
    3,000 flip-flops less, 8 DSPs and a block RAM tile). `av_pipeline`'s
    generics `G_ANALOG_VIDEO` (the analog pipeline with its OSM, scandoubler
    and soft-blank: the VGA pins show the HDMI picture since `vga-from-hdmi`;
    QNICE then reads the OSM VRAM back through its HDMI copy, which gets the
    same writes) and `G_AUDIO_FILTER` (MiSTer's `audio_out`, which z486 never
    turns on), both false in `CORE/vhdl/globals.vhd` (`ANALOG_VIDEO`,
    `AUDIO_FILTER`); `qnice.vhd`'s `G_CFD_REGS` (`QNICE_CFD_REGS`, false: the
    256 general purpose flags behind `M2M$CFD_ADDR`/`M2M$CFD_DATA` stay 0,
    neither the firmware nor `mega65.vhd` uses them); the HyperRAM statistics
    (device `C_SYS_HYPERRAM`, 0x0041, never read by z486's firmware) without
    their clock crossing (`framework.vhd`, the device reads 0); and the
    `xpm_cdc_array_single` crossings of settings and measurements in
    `framework.vhd` and `av_pipeline.vhd` with 2 synchroniser stages instead of
    the default 4.
  - `typematic-time` (`M2M/rom/sysdef.asm`, `keyboard.asm`,
    `keyboard_vars.asm`): the cursor keys' repeat in the Shell's menus starts
    after 0.4 s and steps 20 times a second, timed with QNICE's cycle counter.
    M2M counted it in keyboard scans, which our menu loop (both SD slots, the
    drives, the serial monitor in `HANDLE_CORE_IO`) makes much slower than the
    0.5 s and 12 per second it was tuned for.
  - `fat32-fastmap` (`M2M/rom/sdcards.asm`, `SDC$MOUNT`): after a slot's
    FAT32 mount the handle gets `FAT32$DEV_DIRECT` = 1, so `FAT32$FILE_MAP`
    (mounting a disk or CD image) reads the FAT through the slot controller's
    buffer registers instead of one call per byte. The slot's byte read
    selects that controller and leaves it selected. The QNICE side is
    Johan Smolinski's MegaX change, in the submodule from v0.4.1.
  - `sd-stop-after-block` (`M2M/vhdl/QNICE/sdhost.vhd`; MegaPPC 17ba34b,
    2026-12-11, z486 the same day): in SPI mode an engine read run that a
    QNICE command preempts before the card's first data token takes that one
    block, drops it (`p_drop`: not stored, not counted) and only then sends
    CMD12. MegaPPC's card (back slot, SPI) answered the read that followed a
    CMD12 sent straight behind CMD18 with 512 zeros and a valid CRC: FAT
    sectors of zeros in the firmware (`FAT32$ERR_CHAIN`, files not found, an
    empty file browser), with no error anywhere. z486 has the same controller
    and the same parked runs (`disk_sd.vhd`): MegaPPC's bench failed all 18 of
    its SPI cases on it. z486 also clears `p_drop` at the controller's reset
    (a reset during the dropped block would drop the next read too, with no
    error). The native bus's path is unchanged. Benches
    `CORE/sim/run_sdhost_qmix.sh` (36 cases, the card model's `G_ABORT_ZERO`)
    and `run_sdhost.sh`.
- `.xpr` SFType values: only `VHDL2008`, `SVerilog` or none (anything else
  makes Vivado crash on project open).
- To update: copy Megamiga's `M2M/` again (tracked files only), move the
  submodule to the commit Megamiga pins, copy its `CORE/CORE-R6.xpr` to
  `tools/megamiga-CORE-R6.xpr`, update the hashes above, and rebuild.

Known framework warnings (also in Megamiga's builds): an empty pblock for
upstream's old SD card controller (`MEGA65-R6.xdc`), a false path through
ascal's `reset_na` that synthesis optimizes away (`common.xdc`), and IOB/pblock
notes on the HyperRAM pins.

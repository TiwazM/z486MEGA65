# Post-route check of the CPU's reset release (system.sv cpu_reset_n, replicated) and of
# boot_done, on a routed checkpoint: argv = the checkpoint. Read-only.
#  - cpu_reset_n to asynchronous clears/presets: recovery (max) and removal (min) slack
#  - cpu_reset_n to everything else (synchronous resets, data): setup and hold slack
#  - boot_done into the CPU (bounded to 30 ns) and to its other consumers (single clock)
#  - the async_default path group as a whole (every recovery/removal check in the design)
# Run in the Vivado container from the repository root, as tools/build_r6.sh does, e.g.
#   vivado -mode batch -nojournal -source tools/reset_check.tcl -tclargs CORE/reports/impl/mega65_r6_routed.dcp
set dcp [lindex $argv 0]
open_checkpoint $dcp
set_clock_uncertainty -setup 0 [get_clocks main_clk]

proc summ {tag paths} {
    set n [llength $paths]
    if {$n == 0} { puts "CHECK $tag: no paths"; return }
    set worst ""; set wp ""; set neg 0
    foreach p $paths {
        set s [get_property SLACK $p]
        if {$s eq ""} { continue }
        if {$s < 0} { incr neg }
        if {$worst eq "" || $s < $worst} { set worst $s; set wp $p }
    }
    set ex [expr {$wp ne "" ? [get_property EXCEPTION $wp] : ""}]
    puts [format "CHECK %-44s paths %6d  worst slack %8s ns  negative %d  %s" $tag $n $worst $neg $ex]
    if {$wp ne ""} { puts "      worst: [get_property STARTPOINT_PIN $wp] -> [get_property ENDPOINT_PIN $wp]" }
}

set rst  [get_cells -hierarchical -filter {IS_SEQUENTIAL && NAME =~ CORE/i_z486/*cpu_reset_n*}]
set bdn  [get_cells -hierarchical -filter {IS_SEQUENTIAL && NAME =~ CORE/i_z486/*boot_done*}]
puts "CHECK cpu_reset_n registers: [llength $rst]   boot_done registers: [llength $bdn]"
set apins [get_pins -quiet -of_objects [get_cells -hierarchical -filter {IS_SEQUENTIAL}] -filter {REF_PIN_NAME == CLR || REF_PIN_NAME == PRE}]
set cpu  [get_cells -hierarchical -filter {IS_SEQUENTIAL && NAME =~ CORE/i_z486/core/z486_cpu/*}]

summ "cpu_reset_n -> CLR/PRE recovery (max)" [get_timing_paths -quiet -from $rst -to $apins -delay_type max -max_paths 100000 -nworst 1]
summ "cpu_reset_n -> CLR/PRE removal (min)"  [get_timing_paths -quiet -from $rst -to $apins -delay_type min -max_paths 100000 -nworst 1]
summ "cpu_reset_n -> all endpoints setup"    [get_timing_paths -quiet -from $rst -delay_type max -max_paths 100000 -nworst 1]
summ "cpu_reset_n -> all endpoints hold"     [get_timing_paths -quiet -from $rst -delay_type min -max_paths 100000 -nworst 1]
summ "boot_done -> CPU (max_delay 30)"       [get_timing_paths -quiet -from $bdn -to $cpu -delay_type max -max_paths 100000 -nworst 1]
summ "boot_done -> outside the CPU setup"    [get_timing_paths -quiet -from $bdn -delay_type max -max_paths 100000 -nworst 1 -filter {ENDPOINT_PIN !~ CORE/i_z486/core/z486_cpu/*}]
summ "boot_done -> outside the CPU hold"     [get_timing_paths -quiet -from $bdn -delay_type min -max_paths 100000 -nworst 1 -filter {ENDPOINT_PIN !~ CORE/i_z486/core/z486_cpu/*}]
summ "async_default recovery (all)"          [get_timing_paths -quiet -group async_default -delay_type max -max_paths 100000 -nworst 1]
summ "async_default removal (all)"           [get_timing_paths -quiet -group async_default -delay_type min -max_paths 100000 -nworst 1]
close_design

# How long the CPU's reset release (system.sv cpu_reset_n, false-pathed in CORE.xdc
# before 2026-12-13) and
# boot_done take to reach their endpoints in saved routed layouts. Read-only analysis.
# Run in the Vivado container from the repository root, as tools/build_r6.sh does, e.g.
#   vivado -mode batch -nojournal -source tools/reset_skew.tcl
set period 15.152
foreach tag {v042w7 v042w8 v042w8d v041s_fresh} {
    set dcp /core/CORE/reports/ref/mega65_r6_routed.$tag.dcp
    if {![file exists $dcp]} { puts "RESULT $tag: no checkpoint"; continue }
    open_checkpoint $dcp
    foreach pat {*cpu_reset_n* *boot_done*} {
        set src [get_cells -hierarchical -filter "IS_SEQUENTIAL && NAME =~ CORE/i_z486/$pat"]
        set paths [get_timing_paths -quiet -from $src -max_paths 200000 -nworst 1 -setup]
        set n [llength $paths]
        set worst 0.0; set wpath ""; set over 0; set over14 0
        foreach p $paths {
            set d [get_property DATAPATH_DELAY $p]
            set sk [get_property SKEW $p]
            if {$d eq ""} { continue }
            if {$sk eq ""} { set sk 0.0 }
            set eff [expr {$d - $sk}]
            if {$eff > $worst} { set worst $eff; set wpath $p }
            if {$eff > $period - 0.1} { incr over }
            if {$eff > 14.0} { incr over14 }
        }
        puts [format "RESULT %s %s: sources %d, endpoints %d, worst delay-skew %.3f ns, >%.2f ns: %d, >14 ns: %d" \
            $tag $pat [llength $src] $n $worst [expr {$period - 0.1}] $over $over14]
        if {$wpath ne ""} {
            puts "RESULT $tag $pat worst to: [get_property ENDPOINT_PIN $wpath]  exception: [get_property EXCEPTION $wpath]"
        }
    }
    close_design
}

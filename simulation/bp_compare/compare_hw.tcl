set home [file dirname [file normalize [info script]]]
set library [file normalize [file join $home .. .. code new]]
set part xcku060-ffva1156-2-i
set_param general.maxThreads 2
if {$argc != 8} {error "Expected action architecture INPUTS HIDDEN SECOND OUTPUTS LR_SHIFT checkpoint"}
lassign $argv action variant inputs hidden second outputs shift checkpoint
if {$action ni {synth route} || $variant ni {A B}} {error "Invalid configuration"}
set generics {}
foreach name {INPUTS HIDDEN SECOND OUTPUTS LR_SHIFT} value [lrange $argv 2 6] {
    if {![string is integer -strict $value]} {error "Invalid $name"}
    lappend generics $name=$value
}
set top [expr {$variant eq "A" ? "bp_train" : "online_train"}]
if {$action eq "route" && $variant eq "B"} {
    open_checkpoint $checkpoint
    if {[get_property PART [current_design]] ne $part} {error "Unexpected part"}
} else {
    foreach unit {DFF full_adder parallel_online_adder_block parallel_online_adder vector_append selector append_and_select output_and_update MSDF_MUL_ADD} {
        read_verilog [file join $library $unit.v]
    }
    if {$variant eq "A"} {
        read_verilog -sv [list [file join $home bp_layer.sv] [file join $home bp_train.sv]]
    } else {
        foreach unit {serial_online_adder_block MSDF_ADD} {read_verilog [file join $library $unit.v]}
        read_verilog [file join $home .. .. code mac_test2 mac_test2.srcs sources_1 new RELU_MSDF.v]
        foreach unit {online_tree online_layer online_train} {read_verilog -sv [file join $home $unit.sv]}
    }
    read_xdc [file join $home clock.xdc]
    synth_design -top $top -part $part -mode out_of_context -generic $generics
}
set clock [get_clocks bp_clk]
if {[llength $clock]!=1 || [get_property PERIOD $clock]!=10.0} {error "Expected bp_clk at 100 MHz"}
proc worst {clock kind} {
    set paths [get_timing_paths -from $clock -to $clock -delay_type $kind -max_paths 1]
    if {[llength $paths]!=1} {error "No $kind internal timing path"}
    set slack [get_property SLACK $paths]
    if {![string is double -strict $slack]} {error "Invalid slack"}
    return $slack
}
report_utilization -file utilization.rpt
if {$action eq "synth"} {
    report_utilization -hierarchical -hierarchical_depth 2 -file hierarchy.rpt
    report_timing_summary -delay_type max -max_paths 5 -file timing.rpt
    set setup [worst $clock max]
    write_checkpoint model.dcp
    puts "COMPARE_SYNTH $variant setup=$setup"
} else {
    opt_design
    place_design
    route_design
    report_route_status -file route_status.rpt
    report_timing_summary -delay_type min_max -max_paths 5 -report_unconstrained -file timing.rpt
    report_utilization -file routed_utilization.rpt
    report_drc -file drc.rpt
    set setup [worst $clock max]
    set hold [worst $clock min]
    set violations [llength [get_drc_violations -quiet -filter {SEVERITY == Error}]]
    puts "COMPARE_ROUTE $variant setup=$setup hold=$hold drc=$violations"
}
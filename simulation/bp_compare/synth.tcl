set home [file dirname [file normalize [info script]]]
set library [file normalize [file join $home .. .. code new]]
set part xcku060-ffva1156-2-i
if {$argc != 5} {error "Expected INPUTS HIDDEN SECOND OUTPUTS LR_SHIFT"}
set generics {}
foreach name {INPUTS HIDDEN SECOND OUTPUTS LR_SHIFT} value $argv {
    if {![string is integer -strict $value]} {error "Invalid value for $name"}
    lappend generics $name=$value
}
set_param general.maxThreads 2
foreach unit {DFF full_adder parallel_online_adder_block parallel_online_adder vector_append selector append_and_select output_and_update MSDF_MUL_ADD} {
    read_verilog [file join $library $unit.v]
}
read_verilog -sv [list [file join $home bp_layer.sv] [file join $home bp_train.sv]]
read_xdc [file join $home clock.xdc]
synth_design -top bp_train -part $part -mode out_of_context -generic $generics
report_utilization -file utilization.rpt
report_utilization -hierarchical -hierarchical_depth 2 -file hierarchy.rpt
report_timing_summary -delay_type max -max_paths 5 -file timing.rpt
set path [get_timing_paths -from [all_registers] -to [all_registers] -max_paths 1 -delay_type max]
if {[llength $path] == 0} {error "No timed register path"}
set slack [get_property SLACK $path]
set rows [split [report_utilization -return_string] "\n"]
proc used {rows names} {
    foreach row $rows {
        set fields [split $row |]
        set label [string trimright [string trim [lindex $fields 1]] *]
        set count [string map {, {}} [string trim [lindex $fields 2]]]
        if {$label in $names && [string is integer -strict $count]} {return $count}
    }
    error "Missing utilization field: $names"
}
set lut [used $rows {{CLB LUTs} {Slice LUTs}}]
set ff [used $rows {{Register as Flip Flop}}]
set br18 [llength [get_cells -hier -quiet -filter {REF_NAME =~ RAMB18*}]]
set br36 [llength [get_cells -hier -quiet -filter {REF_NAME =~ RAMB36*}]]
set dsp [used $rows {DSPs DSP48E2}]
if {$lut == 0 || $ff == 0} {error "Unexpected empty design"}
puts "BP_SYNTH_PASS lut=$lut ff=$ff br18=$br18 br36=$br36 dsp=$dsp slack=$slack"
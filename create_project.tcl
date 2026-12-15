set root [file dirname [file normalize [info script]]]
set output [file join $root build vivado]
set rom [file join $root build rom]
set sources [file join $root code mac_test2 mac_test2.srcs]
set top bp_784_12_10_test
set part xcvu19p-fsva3824-2-e
if {[llength $argv] == 1} {set part [lindex $argv 0]}
foreach name {mnist784_q7.coe mnist784_labels.coe} {
    if {![file isfile [file join $rom $name]]} {error "Missing $name: run prepare.mjs in rom784 mode first"}
}
if {[file exists [file join $output msdf_bp_784.xpr]]} {error "Project already exists: $output/msdf_bp_784.xpr"}
create_project msdf_bp_784 $output -part $part
add_files -fileset sources_1 -norecurse [glob -directory [file join $root code new] *.v]
add_files -fileset sources_1 -norecurse [glob -directory [file join $sources sources_1 new] *.v]
add_files -fileset sim_1 -norecurse [file join $sources sim_1 new TB_784_12_10.v]
add_files -fileset constrs_1 -norecurse [file join $root constraints clock.xdc]
foreach {name width depth filename} {
    bram_data_16x100 784 800 mnist784_q7.coe
    bram_lable_16x100 10 100 mnist784_labels.coe
} {
    set coefficient [file join $rom $filename]
    add_files -fileset sources_1 -norecurse $coefficient
    create_ip -name blk_mem_gen -vendor xilinx.com -library ip -version 8.4 -module_name $name
    set ip [get_ips $name]
    set_property -dict [list CONFIG.Interface_Type Native CONFIG.Memory_Type Single_Port_ROM \
        CONFIG.Write_Width_A $width CONFIG.Write_Depth_A $depth CONFIG.Enable_A Use_ENA_Pin \
        CONFIG.Register_PortA_Output_of_Memory_Primitives false \
        CONFIG.Register_PortA_Output_of_Memory_Core false \
        CONFIG.Load_Init_File true CONFIG.Coe_File $coefficient] $ip
    generate_target all $ip
}
set_property top $top [get_filesets sources_1]
set_property top TB_784_12_10 [get_filesets sim_1]
set_property xsim.simulate.runtime all [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
puts "PROJECT_READY $output/msdf_bp_784.xpr"
close_project
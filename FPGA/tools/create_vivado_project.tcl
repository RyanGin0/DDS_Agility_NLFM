set root [file normalize [file join [file dirname [info script]] ..]]
set out [file normalize [lindex $argv 0]]
if {$out eq {}} {error {Pass a fresh output directory}}
if {[file exists [file join $out project]]} {error {Fresh project directory required}}
if {![string match 2025.2* [version -short]]} {error {Vivado 2025.2 required}}
set_param general.maxThreads 2
create_project waveform_generator [file join $out project] -part xczu47dr-ffve1156-2-e
set_property target_language Verilog [current_project]
set_property simulator_language Mixed [current_project]
config_ip_cache -disable_cache
foreach f [lsort [glob [file join $root fpga rtl *]]] {add_files -norecurse $f}
set_property top waveform_generator_top [get_filesets sources_1]
file mkdir [file join $out vendor_ip]
create_ip -name dds_compiler -vendor xilinx.com -library ip -version 6.0 -module_name dds_sine_generator -dir [file join $out vendor_ip]
set_property -dict [list CONFIG.PartsPresent {Phase_Generator_and_SIN_COS_LUT} CONFIG.DDS_Clock_Rate {400} CONFIG.Channels {1} CONFIG.Mode_of_Operation {Standard} CONFIG.Modulus {9} CONFIG.Output_Type {Integer} CONFIG.Parameter_Entry {Hardware_Parameters} CONFIG.Spurious_Free_Dynamic_Range {45} CONFIG.Frequency_Resolution {0.4} CONFIG.Noise_Shaping {None} CONFIG.Phase_Width {32} CONFIG.Output_Width {14} CONFIG.Phase_Increment {Streaming} CONFIG.Resync {false} CONFIG.Phase_offset {Streaming} CONFIG.Output_Selection {Sine_and_Cosine} CONFIG.Negative_Sine {false} CONFIG.Negative_Cosine {false} CONFIG.Amplitude_Mode {Full_Range} CONFIG.Memory_Type {Auto} CONFIG.Optimization_Goal {Auto} CONFIG.DSP48_Use {Minimal} CONFIG.Has_Phase_Out {false} CONFIG.DATA_Has_TLAST {Not_Required} CONFIG.Has_TREADY {false} CONFIG.S_PHASE_Has_TUSER {Not_Required} CONFIG.S_PHASE_TUSER_Width {1} CONFIG.M_DATA_Has_TUSER {Not_Required} CONFIG.M_PHASE_Has_TUSER {Not_Required} CONFIG.S_CONFIG_Sync_Mode {On_Vector} CONFIG.OUTPUT_FORM {Twos_Complement} CONFIG.Latency_Configuration {Auto} CONFIG.Latency {10} CONFIG.Has_ARESETn {true} CONFIG.Has_ACLKEN {true} CONFIG.Output_Frequency1 {0} CONFIG.PINC1 {0} CONFIG.Phase_Offset_Angles1 {0} CONFIG.POFF1 {0} CONFIG.Output_Frequency2 {0} CONFIG.PINC2 {0} CONFIG.Phase_Offset_Angles2 {0} CONFIG.POFF2 {0} CONFIG.Output_Frequency3 {0} CONFIG.PINC3 {0} CONFIG.Phase_Offset_Angles3 {0} CONFIG.POFF3 {0} CONFIG.Output_Frequency4 {0} CONFIG.PINC4 {0} CONFIG.Phase_Offset_Angles4 {0} CONFIG.POFF4 {0} CONFIG.Output_Frequency5 {0} CONFIG.PINC5 {0} CONFIG.Phase_Offset_Angles5 {0} CONFIG.POFF5 {0} CONFIG.Output_Frequency6 {0} CONFIG.PINC6 {0} CONFIG.Phase_Offset_Angles6 {0} CONFIG.POFF6 {0} CONFIG.Output_Frequency7 {0} CONFIG.PINC7 {0} CONFIG.Phase_Offset_Angles7 {0} CONFIG.POFF7 {0} CONFIG.Output_Frequency8 {0} CONFIG.PINC8 {0} CONFIG.Phase_Offset_Angles8 {0} CONFIG.POFF8 {0} CONFIG.Output_Frequency9 {0} CONFIG.PINC9 {0} CONFIG.Phase_Offset_Angles9 {0} CONFIG.POFF9 {0} CONFIG.Output_Frequency10 {0} CONFIG.PINC10 {0} CONFIG.Phase_Offset_Angles10 {0} CONFIG.POFF10 {0} CONFIG.Output_Frequency11 {0} CONFIG.PINC11 {0} CONFIG.Phase_Offset_Angles11 {0} CONFIG.POFF11 {0} CONFIG.Output_Frequency12 {0} CONFIG.PINC12 {0} CONFIG.Phase_Offset_Angles12 {0} CONFIG.POFF12 {0} CONFIG.Output_Frequency13 {0} CONFIG.PINC13 {0} CONFIG.Phase_Offset_Angles13 {0} CONFIG.POFF13 {0} CONFIG.Output_Frequency14 {0} CONFIG.PINC14 {0} CONFIG.Phase_Offset_Angles14 {0} CONFIG.POFF14 {0} CONFIG.Output_Frequency15 {0} CONFIG.PINC15 {0} CONFIG.Phase_Offset_Angles15 {0} CONFIG.POFF15 {0} CONFIG.Output_Frequency16 {0} CONFIG.PINC16 {0} CONFIG.Phase_Offset_Angles16 {0} CONFIG.POFF16 {0} CONFIG.POR_mode {false} CONFIG.GUI_Behaviour {Coregen} CONFIG.explicit_period {false} CONFIG.period {1}] [get_ips dds_sine_generator]
generate_target all [get_ips dds_sine_generator]
update_compile_order -fileset sources_1
source [file join $root fpga board create_waveform_system.tcl]
set bd [get_files */waveform_system.bd]
if {[llength $bd]!=1} {error {Expected one waveform system BD}}
validate_bd_design
save_bd_design
generate_target all $bd
add_files -norecurse [make_wrapper -files $bd -top]
foreach f [lsort [glob [file join $root fpga constraints *.xdc]]] {add_files -norecurse -fileset constrs_1 $f}
set_property USED_IN {implementation} [get_files */debug_status_cdc.xdc]
set_property PROCESSING_ORDER LATE [get_files */pl_reference_clock.xdc]
set_property PROCESSING_ORDER LATE [get_files */external_trigger_cdc.xdc]
update_compile_order -fileset sources_1
create_ip_run $bd
set dds [get_files */dds_sine_generator.xci]
if {[get_property GENERATE_SYNTH_CHECKPOINT $dds]} {create_ip_run $dds}
set hook [file join $root tools synthesis_threads.tcl]
foreach run [get_runs -filter {IS_SYNTHESIS == 1}] {set_property STEPS.SYNTH_DESIGN.TCL.PRE $hook $run}
set_property STRATEGY Flow_PerfOptimized_high [get_runs synth_1]
foreach run {synth_1 impl_1} {set_property AUTO_INCREMENTAL_CHECKPOINT 0 [get_runs $run]}
set_property INCREMENTAL_CHECKPOINT {} [get_runs impl_1]
set_property STRATEGY Performance_Explore [get_runs impl_1]
set_property STEPS.PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveExplore [get_runs impl_1]
set_property STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE NoTimingRelaxation [get_runs impl_1]
set_property STEPS.PHYS_OPT_DESIGN.IS_ENABLED true [get_runs impl_1]
set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED false [get_runs impl_1]
set f [open [file join $out source_closure.txt] w]
foreach s [get_files -compile_order sources -used_in synthesis] {puts $f $s}
close $f
set f [open [file join $out bd_cells.tsv] w]
foreach c [get_bd_cells] {puts $f "$c\t[get_property TYPE $c]\t[get_property VLNV $c]"}
close $f
write_bd_tcl -force [file join $out regenerated_board_design.tcl]
report_ip_status -file [file join $out ip_status.rpt]
foreach ip [get_ips -quiet] {if {[get_property IS_LOCKED $ip]} {error "Locked IP: $ip"}}
close_project
open_project [file join $out project waveform_generator.xpr]
open_bd_design [get_files */waveform_system.bd]
validate_bd_design
puts FUNCTIONAL_WAVEFORM_PROJECT_CREATED

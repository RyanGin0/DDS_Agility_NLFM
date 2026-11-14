set out [file normalize [lindex $report_args 0]]
file mkdir $out
if {![report_route_status -boolean_check ROUTED_FULLY]} {error {Implementation is not fully routed}}
set wave [get_pins -hier -quiet -filter {NAME =~ */waveform_control/inst/wave_clk}]
if {![llength $wave]} {error {Wave clock missing}}
set wave_clocks [get_clocks -of_objects $wave]
if {![llength $wave_clocks]} {error {No wave clock constraints}}
foreach clock $wave_clocks {
 if {abs([get_property PERIOD $clock]-2.5)>0.00001} {error {400 MHz clock changed}}
}
if {[llength [get_cells -hier -quiet -filter {IS_BLACKBOX == 1}]]} {error {Black boxes remain}}
report_timing_summary -delay_type min_max -report_unconstrained -check_timing_verbose -max_paths 20 -file [file join $out timing_summary.rpt]
report_bus_skew -delay_type min_max -max_paths 10 -file [file join $out bus_skew.rpt]
report_timing -delay_type max -max_paths 30 -file [file join $out setup.rpt]
report_timing -delay_type min -max_paths 30 -file [file join $out hold.rpt]
report_utilization -hierarchical -file [file join $out utilization.rpt]
report_route_status -file [file join $out routing.rpt]
report_drc -file [file join $out drc.rpt]
report_methodology -file [file join $out methodology.rpt]
set mf [open [file join $out methodology_objects.tsv] w]
puts $mf "NAME\tSEVERITY\tDESCRIPTION"
foreach v [get_methodology_violations -quiet] {
 set detail {}
 foreach prop {DETAILS DESCRIPTION} {
  if {$prop in [list_property $v]} {set detail [get_property $prop $v]; break}
 }
 if {$detail eq {}} {error "Missing methodology details for $v"}
 puts $mf "[get_property NAME $v]\t[get_property SEVERITY $v]\t[string map [list \n { } \t { }] $detail]"
}
close $mf
report_cdc -details -file [file join $out cdc.rpt]
report_clocks -file [file join $out clocks.rpt]
write_xdc -force -exclude_physical [file join $out constraints.xdc]
set severe [get_drc_violations -quiet -filter {SEVERITY == Error || SEVERITY == "Critical Warning"}]
if {[llength $severe]} {error "Severe DRC: $severe"}
source [file join [file dirname [info script]] report_trigger_route.tcl]
rf_trigger_route::report [file join $out trigger_route]
write_checkpoint -force [file join $out routed.dcp]
set paths_file [open [file join $out negative_paths.tsv] w]
puts $paths_file "slack_ns\tstartpoint\tendpoint\tlogic_levels\tdelay_ns"
foreach p [get_timing_paths -delay_type max -slack_lesser_than 0.1 -max_paths 1000 -nworst 1] {
 puts $paths_file "[get_property SLACK $p]\t[get_property STARTPOINT_PIN $p]\t[get_property ENDPOINT_PIN $p]\t[get_property LOGIC_LEVELS $p]\t[get_property DATAPATH_DELAY $p]"
}
close $paths_file
puts ROSS_IMPLEMENTATION_REPORTS_COMPLETE

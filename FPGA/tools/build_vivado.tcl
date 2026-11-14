# Reconstruct and route the waveform generator from the functional source tree.
# Usage: vivado -mode batch -source /absolute/project/tools/build_vivado.tcl -tclargs /absolute/fresh/output
set tool_dir [file dirname [file normalize [info script]]]
source [file join $tool_dir create_vivado_project.tcl]
launch_runs synth_1 -jobs 1
wait_on_run synth_1
foreach r [get_runs -filter {IS_SYNTHESIS == 1}] {
    if {![string match {synth_design Complete*} [get_property STATUS $r]]} {error "Synthesis failed: $r"}
}
launch_runs impl_1 -to_step route_design -jobs 1
wait_on_run impl_1
if {![string match {route_design Complete*} [get_property STATUS [get_runs impl_1]]]} {error {Route failed}}
open_run impl_1
set report_args [list [file join $out route_01]]
source [file join $tool_dir report_implementation.tcl]
puts WAVEFORM_GENERATOR_ROUTED

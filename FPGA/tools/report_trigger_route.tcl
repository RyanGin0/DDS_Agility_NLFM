# Read-only targeted STA on the CURRENT, fully routed design. Source only
# defines procedures. It never opens a project/checkpoint, changes constraints,
# updates properties, runs implementation, or connects/programs hardware.
#
# In the console AFTER the matching routed run/checkpoint has been opened:
#   source /absolute/project/tools/report_trigger_route.tcl
#   rf_trigger_route::report /absolute/output/trigger_route_evidence
#
# API references read from this installed Vivado 2025.2 distribution:
#   <Vivado>/doc/eng/man/get_timing_paths
#   <Vivado>/doc/eng/man/report_timing
#   <Vivado>/doc/eng/man/report_route_status
#   <Vivado>/doc/eng/man/get_clocks
# get_timing_paths -user_ignored selects ignored paths; normal paths must have
# finite native slack. report_timing -of_objects cannot also take -delay_type.
# Route booleans, not a static file name, establish fully routed state.

namespace eval rf_trigger_route {}

proc rf_trigger_route::one {objects label} {
    if {[llength $objects] != 1} {error "$label must be unique; found [llength $objects]: $objects"}
    return [lindex $objects 0]
}

proc rf_trigger_route::finite {value label} {
    if {![regexp {^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$} $value]} {
        error "$label is not finite numeric STA data: $value"
    }
    return $value
}

proc rf_trigger_route::text {path value} {
    set f [open $path {WRONLY CREAT EXCL}]
    try {puts $f $value} finally {close $f}
}

proc rf_trigger_route::pin {cell ref} {
    return [one [get_pins -of_objects $cell -filter "REF_PIN_NAME == $ref"] "$cell/$ref"]
}

proc rf_trigger_route::run {out} {
    if {![string match {2025.2*} [version -short]]} {error {This check requires the referenced Vivado 2025.2 API}}
    set design [one [current_design] {Open design}]
    report_route_status -ignore_cache -file [file join $out routing.rpt]
    foreach {kind wanted} {PLACED_FULLY 1 ROUTED_FULLY 1 ERRORS_IN_ROUTES 0} {
        set actual [report_route_status -boolean_check $kind]
        if {$actual ne $wanted} {error "Current design fails $kind: $actual (required $wanted)"}
    }
    set trigger [one [get_ports trigger0] {Physical trigger0 port}]
    set cells {};set qpins {};set dpins {};set clock_name {};set records {}
    # Include any FD replicas with this prefix in discovery, then require the
    # original three exact names. LUTs sharing the prefix are not stage flops.
    set candidates [get_cells -hierarchical -regexp {.*u_engine/trigger_sync_reg\[[012]\].*}]
    set ffs {}
    foreach cell $candidates {
        if {[string match {FD*} [get_property REF_NAME $cell]]} {lappend ffs $cell}
    }
    if {[llength $ffs] != 3} {error "Expected exactly three trigger stage flops, including replicas; found $ffs"}
    set parent {}
    for {set i 0} {$i < 3} {incr i} {
        set pattern [format {.*u_engine/trigger_sync_reg\[%d\]} $i]
        set cell [one [get_cells -hierarchical -regexp $pattern] "trigger stage $i"]
        if {$cell ni $ffs} {error "Stage $i is not an FD primitive: $cell"}
        set name [get_property NAME $cell]
        if {$i == 0} {set parent [file dirname $name]}
        if {[file dirname $name] ne $parent} {error {Trigger stages belong to different engine instances}}
        if {[string toupper [get_property ASYNC_REG $cell]] ni {TRUE 1}} {error "Missing ASYNC_REG on $cell"}
        set loc [get_property LOC $cell];set bel [get_property BEL $cell]
        if {$loc eq {} || $bel eq {}} {error "No physical LOC/BEL on $cell"}
        set cp [pin $cell C];set q [pin $cell Q];set d [pin $cell D]
        set clock [one [get_clocks -of_objects $cp] "Stage $i clock"]
        set period [finite [get_property PERIOD $clock] "Stage $i period"]
        if {abs($period-2.5) > 0.000001} {error "Trigger stage is not clocked at 400 MHz: $cell period=$period"}
        set actual_clock [get_property NAME $clock]
        if {$i == 0} {set clock_name $actual_clock}
        if {$actual_clock ne $clock_name} {error {Trigger stages have different clock objects}}
        lappend cells $cell;lappend qpins $q;lappend dpins $d
        lappend records [dict create stage $i cell $name async_reg [get_property ASYNC_REG $cell] \
            clock $actual_clock period_ns $period loc $loc bel $bel]
    }
    set ingress {}
    foreach delay {max min} {
        set p [one [get_timing_paths -user_ignored -from $trigger -to [lindex $dpins 0] \
            -delay_type $delay -max_paths 1] "Ignored trigger ingress $delay"]
        if {[get_property ENDPOINT_PIN $p] ne [get_property NAME [lindex $dpins 0]] || \
            [get_property STARTPOINT_PIN $p] ne [get_property NAME $trigger]} {
            error {Native trigger ingress endpoints differ from the physical port and first D}
        }
        set body [report_timing -of_objects $p -path_type full_clock_expanded -input_pins -return_string]
        text [file join $out ingress_${delay}.rpt] $body
        if {![regexp {Timing Exception:[ \t]+False Path} $body]} {
            error "Trigger ingress $delay is not an actual native False Path"
        }
        lappend ingress [dict create delay_type $delay native_false_path true \
            startpoint [get_property STARTPOINT_PIN $p] endpoint [get_property ENDPOINT_PIN $p]]
    }
    set paths {}
    for {set i 0} {$i < 2} {incr i} {
        set from [lindex $qpins $i];set to [lindex $dpins [expr {$i+1}]]
        foreach delay {max min} {
            # An empty ignored query is required as well as a finite normal
            # timing path; an exception cannot masquerade as normal STA.
            set ignored [get_timing_paths -user_ignored -from $from -to $to -delay_type $delay -max_paths 1]
            if {[llength $ignored]} {error "Trigger stage $i->$i+1 $delay is user-ignored"}
            set p [one [get_timing_paths -no_report_unconstrained -from $from -to $to \
                -delay_type $delay -max_paths 1] "Normal trigger stage $i->[expr {$i+1}] $delay"]
            set start [get_property STARTPOINT_PIN $p];set end [get_property ENDPOINT_PIN $p]
            # A register path may name its launch C rather than Q. Compare it
            # with actual C/Q pin objects of the expected primitive; avoid a
            # second glob lookup of a full pin name containing array brackets.
            set launch_names [list [get_property NAME [pin [lindex $cells $i] C]] [get_property NAME $from]]
            if {$start ni $launch_names || $end ne [get_property NAME $to]} {
                error "Unexpected native stage path endpoints: $start -> $end"
            }
            if {[get_property STARTPOINT_CLOCK $p] ne $clock_name || [get_property ENDPOINT_CLOCK $p] ne $clock_name} {
                error {Native stage launch/capture clocks differ from the verified 400 MHz clock}
            }
            set slack [finite [get_property SLACK $p] "Stage $i $delay slack"]
            set body [report_timing -of_objects $p -path_type full_clock_expanded -input_pins -return_string]
            text [file join $out stage${i}_${delay}.rpt] $body
            if {[regexp {Timing Exception:} $body]} {error "Normal trigger stage $i $delay has a timing exception"}
            lappend paths [dict create stage_from $i stage_to [expr {$i+1}] delay_type $delay \
                startpoint $start endpoint $end slack_ns $slack]
            if {$slack < 0} {error "Native trigger stage $i $delay violation: $slack ns"}
        }
    }
    return [dict create status PASS scope {actual routed trigger-chain STA only; no MTBF, input pulse-width or board/RF acceptance} \
        design $design vivado_version [version -short] route_fully true stages $records ingress $ingress paths $paths]
}

proc rf_trigger_route::report {output_directory} {
    set out [file normalize $output_directory]
    if {[file exists $out]} {error "Fresh evidence directory required: $out"}
    file mkdir $out
    set code [catch {run $out} result options]
    if {$code} {
        text [file join $out result.txt] [dict create status FAIL reason $result \
            scope {no trigger timing acceptance; retain partial native reports for diagnosis}]
        return -options $options $result
    }
    text [file join $out result.txt] $result
    puts "RF_TRIGGER_ROUTE_STA_PASS $out"
    return $result
}

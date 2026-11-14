# Only the physical asynchronous input to the first synchronizer stage.
# Later synchronizer stages and all waveform paths retain normal timing.
set external_trigger_first [get_cells -hier -regexp {.*u_engine/trigger_sync_reg\[0\]}]
# XDC parsing does not support Tcl flow control. Native post-route verification
# in scripts/v108/report_trigger_route.tcl requires exactly one first stage and
# checks this sole ingress exception plus normal STA on stages 1 and 2.
set_false_path -from [get_ports trigger0] -to [get_pins -of_objects $external_trigger_first -filter {REF_PIN_NAME == D}]

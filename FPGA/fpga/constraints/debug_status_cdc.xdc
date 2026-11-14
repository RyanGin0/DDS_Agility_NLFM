# The asynchronous RFDC/clock/SYSREF bundle is intentionally sampled by the
# first stage of a two-flop ASYNC_REG synchronizer in system_status_monitor.v.
# Do not attempt setup/hold closure from the source domains to the metastability
# catcher. Paths from status_meta to status_sync remain timed at clk100.
set_false_path -to [get_pins -hierarchical -regexp {^.*/system_status_monitor/inst/status_meta_reg\[[0-9]+\]/D$}]



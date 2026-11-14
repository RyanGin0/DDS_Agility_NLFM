# The board's 400 MHz differential input also clocks PL_SYSREF_SYNC before
# the Clock Wizard. Its scoped default primary clock omitted that upstream
# register. Move that same named primary to the real top-level P-side input;
# preserve the IP's 2.5 ns period, jitter and automatically derived MMCM clocks.
# This file must be processed LATE, after the Clock Wizard's scoped XDC.
create_clock -name u_waveform_system/waveform_system_i/sample_clock_generator/inst/clk_in1 -period 2.500 [get_ports FPGA_clk_p_0]
set_input_jitter [get_clocks u_waveform_system/waveform_system_i/sample_clock_generator/inst/clk_in1] 0.025

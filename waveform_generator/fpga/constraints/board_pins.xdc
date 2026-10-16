
set_property PACKAGE_PIN AP11 [get_ports FPGA_clk_p_0]
set_property PACKAGE_PIN AP10 [get_ports FPGA_clk_n_0]
#set_property PACKAGE_PIN AL9 [get_ports SYS_C_P]
#set_property PACKAGE_PIN AM9 [get_ports SYS_C_N]
#set_property IOSTANDARD LVDS [get_ports SYS_C_P]
set_property PACKAGE_PIN AM10 [get_ports PL_SYSREF_P]
set_property PACKAGE_PIN AN10 [get_ports PL_SYSREF_N]
set_property IOSTANDARD LVDS [get_ports PL_SYSREF_N]
set_property IOSTANDARD LVDS [get_ports PL_SYSREF_P]

set_property -dict {PACKAGE_PIN D11 IOSTANDARD LVCMOS33} [get_ports LMK04828_sclk_0]
set_property -dict {PACKAGE_PIN B10 IOSTANDARD LVCMOS33} [get_ports LMK04828_sdata_0]
set_property -dict {PACKAGE_PIN D9 IOSTANDARD LVCMOS33} [get_ports LMK04828_sdata_out]
set_property -dict {PACKAGE_PIN C11 IOSTANDARD LVCMOS33} [get_ports LMK04828_cs_0]

#LMK_REF_SEL0
set_property -dict {PACKAGE_PIN C10 IOSTANDARD LVCMOS33} [get_ports {ps_4io[0]}]
#LMK_REF_SEL1
set_property -dict {PACKAGE_PIN C9 IOSTANDARD LVCMOS33} [get_ports {ps_4io[1]}]
#LMK_RESET
set_property -dict {PACKAGE_PIN E11 IOSTANDARD LVCMOS33} [get_ports {ps_4io[2]}]
#LMK_SYNC
set_property -dict {PACKAGE_PIN E9 IOSTANDARD LVCMOS33} [get_ports {ps_4io[3]}]

##GPIO_1Y
#set_property -dict {PACKAGE_PIN AP6 IOSTANDARD LVCMOS18} [get_ports {ps_4io[4]}]
##GPIO_2Y
#set_property -dict {PACKAGE_PIN AP5 IOSTANDARD LVCMOS18} [get_ports {ps_4io[5]}]


set_property IOSTANDARD LVDS [get_ports FPGA_clk_p_0]

set_property PACKAGE_PIN B12 [get_ports trigger0]
set_property IOSTANDARD LVCMOS18 [get_ports trigger0]
set_property PACKAGE_PIN A14 [get_ports trigger1]
set_property IOSTANDARD LVCMOS18 [get_ports trigger1]
set_property PULLDOWN true [get_ports trigger1]

# ILA cores and their clocks/probes are instantiated explicitly in waveform_system.bd.
# Do not add implementation-only debug-core insertion commands here: those
# ILAs would be invisible in the Block Design GUI.

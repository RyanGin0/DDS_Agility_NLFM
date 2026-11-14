
################################################################
# This is a generated script based on design: waveform_system
#
# Though there are limitations about the generated script,
# the main purpose of this utility is to make learning
# IP Integrator Tcl commands easier.
################################################################

namespace eval _tcl {
proc get_script_folder {} {
   set script_path [file normalize [info script]]
   set script_folder [file dirname $script_path]
   return $script_folder
}
}
variable script_folder
set script_folder [_tcl::get_script_folder]

################################################################
# Check if script is running in correct Vivado version.
################################################################
set scripts_vivado_version 2025.2
set current_vivado_version [version -short]

if { [string first $scripts_vivado_version $current_vivado_version] == -1 } {
   puts ""
   if { [string compare $scripts_vivado_version $current_vivado_version] > 0 } {
      catch {common::send_gid_msg -ssname BD::TCL -id 2042 -severity "ERROR" " This script was generated using Vivado <$scripts_vivado_version> and is being run in <$current_vivado_version> of Vivado. Sourcing the script failed since it was created with a future version of Vivado."}

   } else {
     catch {common::send_gid_msg -ssname BD::TCL -id 2041 -severity "ERROR" "This script was generated using Vivado <$scripts_vivado_version> and is being run in <$current_vivado_version> of Vivado. Please run the script in Vivado <$scripts_vivado_version> then open the design in Vivado <$current_vivado_version>. Upgrade the design by running \"Tools => Report => Report IP Status...\", then run write_bd_tcl to create an updated script."}

   }

   return 1
}

################################################################
# START
################################################################

# To test this script, run the following commands from Vivado Tcl console:
# source waveform_system_script.tcl


# The design that will be created by this Tcl script contains the following 
# module references:
# rfdc_sysref_bridge, system_status_monitor, supervisor_debug_signals, waveform_axi_adapter, rf_trigger_gpio_adapter

# Please add the sources of those modules before sourcing this Tcl script.

# If there is no project opened, this script will create a
# project, but make sure you do not have an existing project
# <./myproj/project_1.xpr> in the current working folder.

set list_projs [get_projects -quiet]
if { $list_projs eq "" } {
   create_project project_1 myproj -part xczu47dr-ffve1156-2-e
}


# CHANGE DESIGN NAME HERE
variable design_name
set design_name waveform_system

# This script was generated for a remote BD. To create a non-remote design,
# change the variable <run_remote_bd_flow> to <0>.

set run_remote_bd_flow 0
if { $run_remote_bd_flow == 1 } {
  # Set the reference directory for source file relative paths (by default 
  # the value is script directory path)
  set origin_dir ./bd

  # Use origin directory path location variable, if specified in the tcl shell
  if { [info exists ::origin_dir_loc] } {
     set origin_dir $::origin_dir_loc
  }

  set str_bd_folder [file normalize ${origin_dir}]
  set str_bd_filepath ${str_bd_folder}/${design_name}/${design_name}.bd

  # Check if remote design exists on disk
  if { [file exists $str_bd_filepath ] == 1 } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2030 -severity "ERROR" "The remote BD file path <$str_bd_filepath> already exists!"}
     common::send_gid_msg -ssname BD::TCL -id 2031 -severity "INFO" "To create a non-remote BD, change the variable <run_remote_bd_flow> to <0>."
     common::send_gid_msg -ssname BD::TCL -id 2032 -severity "INFO" "Also make sure there is no design <$design_name> existing in your current project."

     return 1
  }

  # Check if design exists in memory
  set list_existing_designs [get_bd_designs -quiet $design_name]
  if { $list_existing_designs ne "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2033 -severity "ERROR" "The design <$design_name> already exists in this project! Will not create the remote BD <$design_name> at the folder <$str_bd_folder>."}

     common::send_gid_msg -ssname BD::TCL -id 2034 -severity "INFO" "To create a non-remote BD, change the variable <run_remote_bd_flow> to <0> or please set a different value to variable <design_name>."

     return 1
  }

  # Check if design exists on disk within project
  set list_existing_designs [get_files -quiet */${design_name}.bd]
  if { $list_existing_designs ne "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2035 -severity "ERROR" "The design <$design_name> already exists in this project at location:
    $list_existing_designs"}
     catch {common::send_gid_msg -ssname BD::TCL -id 2036 -severity "ERROR" "Will not create the remote BD <$design_name> at the folder <$str_bd_folder>."}

     common::send_gid_msg -ssname BD::TCL -id 2037 -severity "INFO" "To create a non-remote BD, change the variable <run_remote_bd_flow> to <0> or please set a different value to variable <design_name>."

     return 1
  }

  # Now can create the remote BD
  # NOTE - usage of <-dir> will create <$str_bd_folder/$design_name/$design_name.bd>
  create_bd_design -dir $str_bd_folder $design_name
} else {

  # Create regular design
  if { [catch {create_bd_design $design_name} errmsg] } {
     common::send_gid_msg -ssname BD::TCL -id 2038 -severity "INFO" "Please set a different value to variable <design_name>."

     return 1
  }
}

current_bd_design $design_name

set bCheckIPsPassed 1
##################################################################
# CHECK IPs
##################################################################
set bCheckIPs 1
if { $bCheckIPs == 1 } {
   set list_check_ips "\ 
xilinx.com:ip:proc_sys_reset:5.0\
xilinx.com:ip:clk_wiz:6.0\
xilinx.com:ip:usp_rf_data_converter:2.6\
xilinx.com:ip:zynq_ultra_ps_e:3.5\
xilinx.com:ip:ila:6.2\
xilinx.com:ip:xlslice:1.0\
"

   set list_ips_missing ""
   common::send_gid_msg -ssname BD::TCL -id 2011 -severity "INFO" "Checking if the following IPs exist in the project's IP catalog: $list_check_ips ."

   foreach ip_vlnv $list_check_ips {
      set ip_obj [get_ipdefs -all $ip_vlnv]
      if { $ip_obj eq "" } {
         lappend list_ips_missing $ip_vlnv
      }
   }

   if { $list_ips_missing ne "" } {
      catch {common::send_gid_msg -ssname BD::TCL -id 2012 -severity "ERROR" "The following IPs are not found in the IP Catalog:\n  $list_ips_missing\n\nResolution: Please add the repository containing the IP(s) to the project." }
      set bCheckIPsPassed 0
   }

}

##################################################################
# CHECK Modules
##################################################################
set bCheckModules 1
if { $bCheckModules == 1 } {
   set list_check_mods "\ 
rfdc_sysref_bridge\
system_status_monitor\
supervisor_debug_signals\
waveform_axi_adapter\
rf_trigger_gpio_adapter\
"

   set list_mods_missing ""
   common::send_gid_msg -ssname BD::TCL -id 2020 -severity "INFO" "Checking if the following modules exist in the project's sources: $list_check_mods ."

   foreach mod_vlnv $list_check_mods {
      if { [can_resolve_reference $mod_vlnv] == 0 } {
         lappend list_mods_missing $mod_vlnv
      }
   }

   if { $list_mods_missing ne "" } {
      catch {common::send_gid_msg -ssname BD::TCL -id 2021 -severity "ERROR" "The following module(s) are not found in the project: $list_mods_missing" }
      common::send_gid_msg -ssname BD::TCL -id 2022 -severity "INFO" "Please add source files for the missing module(s) above."
      set bCheckIPsPassed 0
   }
}

if { $bCheckIPsPassed != 1 } {
  common::send_gid_msg -ssname BD::TCL -id 2023 -severity "WARNING" "Will not continue with creation of design due to the error(s) above."
  return 3
}

##################################################################
# DESIGN PROCs
##################################################################



# Procedure to create entire design; Provide argument to make
# procedure reusable. If parentCell is "", will use root.
proc create_root_design { parentCell } {

  variable script_folder
  variable design_name

  if { $parentCell eq "" } {
     set parentCell [get_bd_cells /]
  }

  # Get object for parentCell
  set parentObj [get_bd_cells $parentCell]
  if { $parentObj == "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2090 -severity "ERROR" "Unable to find parent cell <$parentCell>!"}
     return
  }

  # Make sure parentObj is hier blk
  set parentType [get_property TYPE $parentObj]
  if { $parentType ne "hier" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2091 -severity "ERROR" "Parent <$parentObj> has TYPE = <$parentType>. Expected to be <hier>."}
     return
  }

  # Save current instance; Restore later
  set oldCurInst [current_bd_instance .]

  # Set parent object as current
  current_bd_instance $parentObj


  # Create interface ports
  set vin0_01 [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vin0_01 ]

  set dac0_clk [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 dac0_clk ]
  set_property -dict [ list \
   CONFIG.FREQ_HZ {250000000.0} \
   ] $dac0_clk

  set vout00 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vout00 ]

  set vout01 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vout01 ]

  set sysref_in [ create_bd_intf_port -mode Slave -vlnv xilinx.com:display_usp_rf_data_converter:diff_pins_rtl:1.0 sysref_in ]

  set vin0_23 [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vin0_23 ]

  set adc1_clk [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 adc1_clk ]
  set_property -dict [ list \
   CONFIG.FREQ_HZ {3932160000.0} \
   ] $adc1_clk

  set vin1_01 [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vin1_01 ]

  set vin1_23 [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vin1_23 ]

  set adc2_clk [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 adc2_clk ]
  set_property -dict [ list \
   CONFIG.FREQ_HZ {3932160000.0} \
   ] $adc2_clk

  set vin2_01 [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vin2_01 ]

  set vin2_23 [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vin2_23 ]

  set adc3_clk [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 adc3_clk ]
  set_property -dict [ list \
   CONFIG.FREQ_HZ {3932160000.0} \
   ] $adc3_clk

  set vin3_01 [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vin3_01 ]

  set vin3_23 [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vin3_23 ]

  set dac1_clk [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 dac1_clk ]
  set_property -dict [ list \
   CONFIG.FREQ_HZ {4915200000.0} \
   ] $dac1_clk

  set vout02 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vout02 ]

  set vout03 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vout03 ]

  set ps_4io [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:gpio_rtl:1.0 ps_4io ]

  set adc0_clk [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 adc0_clk ]
  set_property -dict [ list \
   CONFIG.FREQ_HZ {5000000000.0} \
   ] $adc0_clk

  set adc2_clk_1 [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 adc2_clk_1 ]
  set_property -dict [ list \
   CONFIG.FREQ_HZ {5000000000.0} \
   ] $adc2_clk_1

  set adc3_clk_1 [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 adc3_clk_1 ]
  set_property -dict [ list \
   CONFIG.FREQ_HZ {5000000000.0} \
   ] $adc3_clk_1

  set dac2_clk [ create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 dac2_clk ]
  set_property -dict [ list \
   CONFIG.FREQ_HZ {400000000.0} \
   ] $dac2_clk

  set vout10 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vout10 ]

  set vout11 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vout11 ]

  set vout12 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vout12 ]

  set vout13 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:diff_analog_io_rtl:1.0 vout13 ]

  set trigger0 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:gpio_rtl:1.0 trigger0 ]

  set trigger1 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:gpio_rtl:1.0 trigger1 ]


  # Create ports
  set FPGA_clk_n_0 [ create_bd_port -dir I -type clk -freq_hz 400000000 FPGA_clk_n_0 ]
  set FPGA_clk_p_0 [ create_bd_port -dir I -type clk -freq_hz 400000000 FPGA_clk_p_0 ]
  set SPI0_SCLK_I [ create_bd_port -dir I SPI0_SCLK_I ]
  set SPI0_MOSI_I [ create_bd_port -dir I SPI0_MOSI_I ]
  set SPI0_MOSI_O [ create_bd_port -dir O SPI0_MOSI_O ]
  set SPI0_SS_O [ create_bd_port -dir O SPI0_SS_O ]
  set PL_SYSREF_N [ create_bd_port -dir I PL_SYSREF_N ]
  set PL_SYSREF_P [ create_bd_port -dir I PL_SYSREF_P ]
  set SPI0_SCLK_O [ create_bd_port -dir O SPI0_SCLK_O ]

  # Create instance: dac_stream_reset, and set properties
  set dac_stream_reset [ create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 dac_stream_reset ]

  # Create instance: rf_reference_inputs, and set properties
  set block_name rfdc_sysref_bridge
  set block_cell_name rf_reference_inputs
  if { [catch {set rf_reference_inputs [create_bd_cell -type module -reference $block_name $block_cell_name] } errmsg] } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2095 -severity "ERROR" "Unable to add referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     return 1
   } elseif { $rf_reference_inputs eq "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2096 -severity "ERROR" "Unable to referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     return 1
   }
  
  set_property -dict [ list \
   CONFIG.FREQ_HZ {400000000} \
 ] [get_bd_pins $rf_reference_inputs/PL_CLK]

  # Create instance: sample_clock_generator, and set properties
  set sample_clock_generator [ create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz:6.0 sample_clock_generator ]
  set_property -dict [list \
    CONFIG.CLKIN1_JITTER_PS {25.0} \
    CONFIG.CLKOUT1_JITTER {73.802} \
    CONFIG.CLKOUT1_PHASE_ERROR {151.150} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {400} \
    CONFIG.CLKOUT2_JITTER {73.802} \
    CONFIG.CLKOUT2_PHASE_ERROR {151.150} \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {400} \
    CONFIG.CLKOUT2_USED {true} \
    CONFIG.CLKOUT3_JITTER {83.477} \
    CONFIG.CLKOUT3_PHASE_ERROR {79.885} \
    CONFIG.CLKOUT3_REQUESTED_OUT_FREQ {100.000} \
    CONFIG.CLKOUT3_USED {false} \
    CONFIG.JITTER_SEL {Max_I_Jitter} \
    CONFIG.MMCM_BANDWIDTH {LOW} \
    CONFIG.MMCM_CLKFBOUT_MULT_F {3.000} \
    CONFIG.MMCM_CLKIN1_PERIOD {2.500} \
    CONFIG.MMCM_CLKIN2_PERIOD {10.0} \
    CONFIG.MMCM_CLKOUT0_DIVIDE_F {3.000} \
    CONFIG.MMCM_CLKOUT1_DIVIDE {3} \
    CONFIG.MMCM_CLKOUT2_DIVIDE {1} \
    CONFIG.MMCM_DIVCLK_DIVIDE {1} \
    CONFIG.NUM_OUT_CLKS {2} \
    CONFIG.OVERRIDE_MMCM {false} \
    CONFIG.PRIM_IN_FREQ {400} \
    CONFIG.USE_LOCKED {true} \
    CONFIG.USE_PHASE_ALIGNMENT {true} \
    CONFIG.USE_RESET {false} \
  ] $sample_clock_generator


  # Create instance: processor_axi_interconnect, and set properties
  set processor_axi_interconnect [ create_bd_cell -type ip -vlnv xilinx.com:ip:axi_interconnect:2.1 processor_axi_interconnect ]
  set_property CONFIG.NUM_MI {2} $processor_axi_interconnect


  # Create instance: processor_reset, and set properties
  set processor_reset [ create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 processor_reset ]

  # Create instance: adc_stream_reset, and set properties
  set adc_stream_reset [ create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 adc_stream_reset ]

  # Create instance: rf_data_converter, and set properties
  set rf_data_converter [ create_bd_cell -type ip -vlnv xilinx.com:ip:usp_rf_data_converter:2.6 rf_data_converter ]
  set_property -dict [list \
    CONFIG.ADC0_Clock_Source {1} \
    CONFIG.ADC0_Multi_Tile_Sync {true} \
    CONFIG.ADC0_Outclk_Freq {39.063} \
    CONFIG.ADC0_PLL_Enable {false} \
    CONFIG.ADC0_Refclk_Freq {5000.000} \
    CONFIG.ADC0_Sampling_Rate {5} \
    CONFIG.ADC1_Clock_Dist {2} \
    CONFIG.ADC1_Multi_Tile_Sync {true} \
    CONFIG.ADC1_Outclk_Freq {39.063} \
    CONFIG.ADC1_PLL_Enable {true} \
    CONFIG.ADC1_Refclk_Freq {400.000} \
    CONFIG.ADC1_Sampling_Rate {5} \
    CONFIG.ADC2_Clock_Source {1} \
    CONFIG.ADC2_Multi_Tile_Sync {true} \
    CONFIG.ADC2_Outclk_Freq {39.063} \
    CONFIG.ADC2_PLL_Enable {false} \
    CONFIG.ADC2_Refclk_Freq {5000.000} \
    CONFIG.ADC2_Sampling_Rate {5} \
    CONFIG.ADC3_Clock_Source {1} \
    CONFIG.ADC3_Multi_Tile_Sync {true} \
    CONFIG.ADC3_Outclk_Freq {39.063} \
    CONFIG.ADC3_PLL_Enable {false} \
    CONFIG.ADC3_Refclk_Freq {5000.000} \
    CONFIG.ADC3_Sampling_Rate {5} \
    CONFIG.ADC_Coarse_Mixer_Freq00 {3} \
    CONFIG.ADC_Coarse_Mixer_Freq02 {3} \
    CONFIG.ADC_Coarse_Mixer_Freq10 {3} \
    CONFIG.ADC_Coarse_Mixer_Freq12 {3} \
    CONFIG.ADC_Coarse_Mixer_Freq20 {3} \
    CONFIG.ADC_Coarse_Mixer_Freq22 {3} \
    CONFIG.ADC_Coarse_Mixer_Freq30 {3} \
    CONFIG.ADC_Coarse_Mixer_Freq32 {3} \
    CONFIG.ADC_Data_Type00 {0} \
    CONFIG.ADC_Data_Type02 {0} \
    CONFIG.ADC_Data_Type10 {0} \
    CONFIG.ADC_Data_Type12 {0} \
    CONFIG.ADC_Data_Type20 {0} \
    CONFIG.ADC_Data_Type22 {0} \
    CONFIG.ADC_Data_Type30 {0} \
    CONFIG.ADC_Data_Type32 {0} \
    CONFIG.ADC_Data_Width00 {2} \
    CONFIG.ADC_Data_Width02 {2} \
    CONFIG.ADC_Data_Width10 {2} \
    CONFIG.ADC_Data_Width12 {2} \
    CONFIG.ADC_Data_Width20 {2} \
    CONFIG.ADC_Data_Width22 {2} \
    CONFIG.ADC_Data_Width30 {2} \
    CONFIG.ADC_Data_Width32 {2} \
    CONFIG.ADC_Decimation_Mode00 {8} \
    CONFIG.ADC_Decimation_Mode02 {8} \
    CONFIG.ADC_Decimation_Mode10 {8} \
    CONFIG.ADC_Decimation_Mode12 {8} \
    CONFIG.ADC_Decimation_Mode20 {8} \
    CONFIG.ADC_Decimation_Mode22 {8} \
    CONFIG.ADC_Decimation_Mode30 {8} \
    CONFIG.ADC_Decimation_Mode32 {8} \
    CONFIG.ADC_Dither00 {true} \
    CONFIG.ADC_Dither02 {true} \
    CONFIG.ADC_Dither10 {true} \
    CONFIG.ADC_Dither12 {true} \
    CONFIG.ADC_Dither20 {true} \
    CONFIG.ADC_Dither22 {true} \
    CONFIG.ADC_Dither30 {true} \
    CONFIG.ADC_Dither32 {true} \
    CONFIG.ADC_Mixer_Mode00 {2} \
    CONFIG.ADC_Mixer_Mode02 {2} \
    CONFIG.ADC_Mixer_Mode10 {2} \
    CONFIG.ADC_Mixer_Mode12 {2} \
    CONFIG.ADC_Mixer_Mode20 {2} \
    CONFIG.ADC_Mixer_Mode22 {2} \
    CONFIG.ADC_Mixer_Mode30 {2} \
    CONFIG.ADC_Mixer_Mode32 {2} \
    CONFIG.ADC_Mixer_Type00 {1} \
    CONFIG.ADC_Mixer_Type02 {1} \
    CONFIG.ADC_Mixer_Type10 {1} \
    CONFIG.ADC_Mixer_Type12 {1} \
    CONFIG.ADC_Mixer_Type20 {1} \
    CONFIG.ADC_Mixer_Type22 {1} \
    CONFIG.ADC_Mixer_Type30 {1} \
    CONFIG.ADC_Mixer_Type32 {1} \
    CONFIG.ADC_OBS12 {false} \
    CONFIG.ADC_OBS22 {false} \
    CONFIG.ADC_OBS32 {false} \
    CONFIG.ADC_Slice02_Enable {true} \
    CONFIG.ADC_Slice10_Enable {true} \
    CONFIG.ADC_Slice12_Enable {true} \
    CONFIG.ADC_Slice20_Enable {true} \
    CONFIG.ADC_Slice22_Enable {true} \
    CONFIG.ADC_Slice30_Enable {true} \
    CONFIG.ADC_Slice32_Enable {true} \
    CONFIG.DAC0_Clock_Dist {1} \
    CONFIG.DAC0_Multi_Tile_Sync {true} \
    CONFIG.DAC0_Outclk_Freq {400.000} \
    CONFIG.DAC0_PLL_Enable {true} \
    CONFIG.DAC0_Refclk_Freq {400.000} \
    CONFIG.DAC0_Sampling_Rate {6.4} \
    CONFIG.DAC1_Clock_Source {4} \
    CONFIG.DAC1_Multi_Tile_Sync {true} \
    CONFIG.DAC1_Outclk_Freq {400.000} \
    CONFIG.DAC1_PLL_Enable {true} \
    CONFIG.DAC1_Refclk_Freq {400.000} \
    CONFIG.DAC1_Sampling_Rate {6.4} \
    CONFIG.DAC2_Clock_Dist {0} \
    CONFIG.DAC2_Clock_Source {4} \
    CONFIG.DAC2_Multi_Tile_Sync {true} \
    CONFIG.DAC2_Outclk_Freq {400.000} \
    CONFIG.DAC2_PLL_Enable {true} \
    CONFIG.DAC2_Refclk_Freq {400.000} \
    CONFIG.DAC2_Sampling_Rate {6.4} \
    CONFIG.DAC3_Clock_Source {4} \
    CONFIG.DAC3_Multi_Tile_Sync {true} \
    CONFIG.DAC3_Outclk_Freq {400.000} \
    CONFIG.DAC3_PLL_Enable {true} \
    CONFIG.DAC3_Refclk_Freq {400.000} \
    CONFIG.DAC3_Sampling_Rate {6.4} \
    CONFIG.DAC_Coarse_Mixer_Freq00 {3} \
    CONFIG.DAC_Coarse_Mixer_Freq02 {3} \
    CONFIG.DAC_Coarse_Mixer_Freq10 {3} \
    CONFIG.DAC_Coarse_Mixer_Freq12 {3} \
    CONFIG.DAC_Coarse_Mixer_Freq20 {3} \
    CONFIG.DAC_Coarse_Mixer_Freq22 {3} \
    CONFIG.DAC_Coarse_Mixer_Freq30 {3} \
    CONFIG.DAC_Coarse_Mixer_Freq32 {3} \
    CONFIG.DAC_Data_Width00 {16} \
    CONFIG.DAC_Data_Width02 {16} \
    CONFIG.DAC_Data_Width10 {16} \
    CONFIG.DAC_Data_Width12 {16} \
    CONFIG.DAC_Data_Width20 {16} \
    CONFIG.DAC_Data_Width22 {16} \
    CONFIG.DAC_Data_Width30 {16} \
    CONFIG.DAC_Data_Width32 {16} \
    CONFIG.DAC_Debug {true} \
    CONFIG.DAC_Decoder_Mode00 {1} \
    CONFIG.DAC_Decoder_Mode02 {1} \
    CONFIG.DAC_Decoder_Mode10 {0} \
    CONFIG.DAC_Decoder_Mode12 {0} \
    CONFIG.DAC_Decoder_Mode20 {0} \
    CONFIG.DAC_Decoder_Mode22 {0} \
    CONFIG.DAC_Decoder_Mode30 {0} \
    CONFIG.DAC_Decoder_Mode32 {0} \
    CONFIG.DAC_Interpolation_Mode00 {1} \
    CONFIG.DAC_Interpolation_Mode02 {1} \
    CONFIG.DAC_Interpolation_Mode10 {1} \
    CONFIG.DAC_Interpolation_Mode12 {1} \
    CONFIG.DAC_Interpolation_Mode20 {1} \
    CONFIG.DAC_Interpolation_Mode22 {1} \
    CONFIG.DAC_Interpolation_Mode30 {1} \
    CONFIG.DAC_Interpolation_Mode32 {1} \
    CONFIG.DAC_Invsinc_Ctrl32 {true} \
    CONFIG.DAC_Mixer_Mode00 {2} \
    CONFIG.DAC_Mixer_Mode02 {2} \
    CONFIG.DAC_Mixer_Mode10 {2} \
    CONFIG.DAC_Mixer_Mode12 {2} \
    CONFIG.DAC_Mixer_Mode20 {2} \
    CONFIG.DAC_Mixer_Mode22 {2} \
    CONFIG.DAC_Mixer_Mode30 {2} \
    CONFIG.DAC_Mixer_Mode32 {2} \
    CONFIG.DAC_Mixer_Type00 {1} \
    CONFIG.DAC_Mixer_Type02 {1} \
    CONFIG.DAC_Mixer_Type10 {1} \
    CONFIG.DAC_Mixer_Type12 {1} \
    CONFIG.DAC_Mixer_Type20 {1} \
    CONFIG.DAC_Mixer_Type22 {1} \
    CONFIG.DAC_Mixer_Type30 {1} \
    CONFIG.DAC_Mixer_Type32 {1} \
    CONFIG.DAC_Nyquist02 {1} \
    CONFIG.DAC_Nyquist32 {1} \
    CONFIG.DAC_RTS {false} \
    CONFIG.DAC_Slice00_Enable {true} \
    CONFIG.DAC_Slice02_Enable {true} \
    CONFIG.DAC_Slice10_Enable {true} \
    CONFIG.DAC_Slice12_Enable {true} \
    CONFIG.DAC_Slice20_Enable {true} \
    CONFIG.DAC_Slice22_Enable {true} \
    CONFIG.DAC_Slice30_Enable {true} \
    CONFIG.DAC_Slice32_Enable {true} \
  ] $rf_data_converter


  # Create instance: processing_system, and set properties
  set processing_system [ create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e:3.5 processing_system ]
  set_property -dict [list \
    CONFIG.PSU_BANK_0_IO_STANDARD {LVCMOS18} \
    CONFIG.PSU_BANK_1_IO_STANDARD {LVCMOS18} \
    CONFIG.PSU_BANK_2_IO_STANDARD {LVCMOS18} \
    CONFIG.PSU_DDR_RAM_HIGHADDR {0xFFFFFFFF} \
    CONFIG.PSU_DDR_RAM_HIGHADDR_OFFSET {0x800000000} \
    CONFIG.PSU_DDR_RAM_LOWADDR_OFFSET {0x80000000} \
    CONFIG.PSU_MIO_1_DRIVE_STRENGTH {12} \
    CONFIG.PSU_MIO_1_SLEW {fast} \
    CONFIG.PSU_MIO_4_INPUT_TYPE {cmos} \
    CONFIG.PSU_MIO_TREE_PERIPHERALS {Quad SPI Flash#Quad SPI Flash#Quad SPI Flash#Quad SPI Flash#Quad SPI Flash#Quad SPI Flash##Quad SPI Flash#Quad SPI Flash#Quad SPI Flash#Quad SPI Flash#Quad SPI Flash#Quad\
SPI Flash#SD 0#SD 0#SD 0#SD 0#SD 0#SD 0#SD 0#SD 0#SD 0#SD 0####################UART 0#UART 0##SD 1#SD 1#SD 1#SD 1#SD 1#SD 1#SD 1#############Gem 3#Gem 3#Gem 3#Gem 3#Gem 3#Gem 3#Gem 3#Gem 3#Gem 3#Gem 3#Gem\
3#Gem 3#MDIO 3#MDIO 3} \
    CONFIG.PSU_MIO_TREE_SIGNALS {sclk_out#miso_mo1#mo2#mo3#mosi_mi0#n_ss_out##n_ss_out_upper#mo_upper[0]#mo_upper[1]#mo_upper[2]#mo_upper[3]#sclk_out_upper#sdio0_data_out[0]#sdio0_data_out[1]#sdio0_data_out[2]#sdio0_data_out[3]#sdio0_data_out[4]#sdio0_data_out[5]#sdio0_data_out[6]#sdio0_data_out[7]#sdio0_cmd_out#sdio0_clk_out####################rxd#txd##sdio1_cd_n#sdio1_data_out[0]#sdio1_data_out[1]#sdio1_data_out[2]#sdio1_data_out[3]#sdio1_cmd_out#sdio1_clk_out#############rgmii_tx_clk#rgmii_txd[0]#rgmii_txd[1]#rgmii_txd[2]#rgmii_txd[3]#rgmii_tx_ctl#rgmii_rx_clk#rgmii_rxd[0]#rgmii_rxd[1]#rgmii_rxd[2]#rgmii_rxd[3]#rgmii_rx_ctl#gem3_mdc#gem3_mdio_out}\
\
    CONFIG.PSU_SD0_INTERNAL_BUS_WIDTH {8} \
    CONFIG.PSU_SD1_INTERNAL_BUS_WIDTH {4} \
    CONFIG.PSU__ACT_DDR_FREQ_MHZ {1066.656006} \
    CONFIG.PSU__CRF_APB__ACPU_CTRL__ACT_FREQMHZ {1333.320068} \
    CONFIG.PSU__CRF_APB__DBG_FPD_CTRL__ACT_FREQMHZ {249.997498} \
    CONFIG.PSU__CRF_APB__DBG_TSTMP_CTRL__ACT_FREQMHZ {249.997498} \
    CONFIG.PSU__CRF_APB__DDR_CTRL__ACT_FREQMHZ {533.328003} \
    CONFIG.PSU__CRF_APB__DDR_CTRL__FREQMHZ {1067} \
    CONFIG.PSU__CRF_APB__DPDMA_REF_CTRL__ACT_FREQMHZ {533.328003} \
    CONFIG.PSU__CRF_APB__GDMA_REF_CTRL__ACT_FREQMHZ {533.328003} \
    CONFIG.PSU__CRF_APB__TOPSW_LSBUS_CTRL__ACT_FREQMHZ {99.999001} \
    CONFIG.PSU__CRF_APB__TOPSW_MAIN_CTRL__ACT_FREQMHZ {533.328003} \
    CONFIG.PSU__CRL_APB__ADMA_REF_CTRL__ACT_FREQMHZ {499.994995} \
    CONFIG.PSU__CRL_APB__AMS_REF_CTRL__ACT_FREQMHZ {49.999500} \
    CONFIG.PSU__CRL_APB__CPU_R5_CTRL__ACT_FREQMHZ {499.994995} \
    CONFIG.PSU__CRL_APB__DBG_LPD_CTRL__ACT_FREQMHZ {249.997498} \
    CONFIG.PSU__CRL_APB__DLL_REF_CTRL__ACT_FREQMHZ {1499.984985} \
    CONFIG.PSU__CRL_APB__GEM3_REF_CTRL__ACT_FREQMHZ {124.998749} \
    CONFIG.PSU__CRL_APB__GEM_TSU_REF_CTRL__ACT_FREQMHZ {249.997498} \
    CONFIG.PSU__CRL_APB__GEM_TSU_REF_CTRL__SRCSEL {IOPLL} \
    CONFIG.PSU__CRL_APB__IOU_SWITCH_CTRL__ACT_FREQMHZ {249.997498} \
    CONFIG.PSU__CRL_APB__LPD_LSBUS_CTRL__ACT_FREQMHZ {99.999001} \
    CONFIG.PSU__CRL_APB__LPD_SWITCH_CTRL__ACT_FREQMHZ {499.994995} \
    CONFIG.PSU__CRL_APB__PCAP_CTRL__ACT_FREQMHZ {187.498123} \
    CONFIG.PSU__CRL_APB__PL0_REF_CTRL__ACT_FREQMHZ {99.999001} \
    CONFIG.PSU__CRL_APB__QSPI_REF_CTRL__ACT_FREQMHZ {299.997009} \
    CONFIG.PSU__CRL_APB__SDIO0_REF_CTRL__ACT_FREQMHZ {199.998001} \
    CONFIG.PSU__CRL_APB__SDIO1_REF_CTRL__ACT_FREQMHZ {199.998001} \
    CONFIG.PSU__CRL_APB__SPI0_REF_CTRL__ACT_FREQMHZ {199.998001} \
    CONFIG.PSU__CRL_APB__TIMESTAMP_REF_CTRL__ACT_FREQMHZ {33.333000} \
    CONFIG.PSU__CRL_APB__UART0_REF_CTRL__ACT_FREQMHZ {99.999001} \
    CONFIG.PSU__CSU__PERIPHERAL__ENABLE {0} \
    CONFIG.PSU__DDRC__BG_ADDR_COUNT {1} \
    CONFIG.PSU__DDRC__CL {16} \
    CONFIG.PSU__DDRC__CWL {11} \
    CONFIG.PSU__DDRC__DEVICE_CAPACITY {8192 MBits} \
    CONFIG.PSU__DDRC__DRAM_WIDTH {16 Bits} \
    CONFIG.PSU__DDRC__ROW_ADDR_COUNT {16} \
    CONFIG.PSU__DDRC__SPEED_BIN {DDR4_2400P} \
    CONFIG.PSU__DDRC__T_FAW {32} \
    CONFIG.PSU__DDRC__T_RAS_MIN {32.0} \
    CONFIG.PSU__DDRC__T_RC {46} \
    CONFIG.PSU__DDRC__T_RCD {15} \
    CONFIG.PSU__DDRC__T_RP {15} \
    CONFIG.PSU__DDR_HIGH_ADDRESS_GUI_ENABLE {1} \
    CONFIG.PSU__DDR__INTERFACE__FREQMHZ {533.500} \
    CONFIG.PSU__DLL__ISUSED {1} \
    CONFIG.PSU__ENET3__FIFO__ENABLE {0} \
    CONFIG.PSU__ENET3__GRP_MDIO__ENABLE {1} \
    CONFIG.PSU__ENET3__GRP_MDIO__IO {MIO 76 .. 77} \
    CONFIG.PSU__ENET3__PERIPHERAL__ENABLE {1} \
    CONFIG.PSU__ENET3__PERIPHERAL__IO {MIO 64 .. 75} \
    CONFIG.PSU__ENET3__PTP__ENABLE {0} \
    CONFIG.PSU__ENET3__TSU__ENABLE {0} \
    CONFIG.PSU__GEM3_COHERENCY {0} \
    CONFIG.PSU__GEM3_ROUTE_THROUGH_FPD {0} \
    CONFIG.PSU__GEM__TSU__ENABLE {0} \
    CONFIG.PSU__GPIO_EMIO_WIDTH {4} \
    CONFIG.PSU__GPIO_EMIO__PERIPHERAL__ENABLE {1} \
    CONFIG.PSU__GPIO_EMIO__PERIPHERAL__IO {4} \
    CONFIG.PSU__IOU_SLCR__TTC0__ACT_FREQMHZ {100.000000} \
    CONFIG.PSU__LPD_SLCR__CSUPMU__ACT_FREQMHZ {100} \
    CONFIG.PSU__LPD_SLCR__CSUPMU__FREQMHZ {100} \
    CONFIG.PSU__PROTECTION__FPD_SEGMENTS {SA:0xFD1A0000; SIZE:1280; UNIT:KB; RegionTZ:Secure; WrAllowed:Read/Write; subsystemId:PMU Firmware |  SA:0xFD000000; SIZE:64; UNIT:KB; RegionTZ:Secure; WrAllowed:Read/Write;\
subsystemId:PMU Firmware |  SA:0xFD010000; SIZE:64; UNIT:KB; RegionTZ:Secure; WrAllowed:Read/Write; subsystemId:PMU Firmware |  SA:0xFD020000; SIZE:64; UNIT:KB; RegionTZ:Secure; WrAllowed:Read/Write; subsystemId:PMU\
Firmware |  SA:0xFD030000; SIZE:64; UNIT:KB; RegionTZ:Secure; WrAllowed:Read/Write; subsystemId:PMU Firmware |  SA:0xFD040000; SIZE:64; UNIT:KB; RegionTZ:Secure; WrAllowed:Read/Write; subsystemId:PMU Firmware\
|  SA:0xFD050000; SIZE:64; UNIT:KB; RegionTZ:Secure; WrAllowed:Read/Write; subsystemId:PMU Firmware |  SA:0xFD610000; SIZE:512; UNIT:KB; RegionTZ:Secure; WrAllowed:Read/Write; subsystemId:PMU Firmware\
|  SA:0xFD5D0000; SIZE:64; UNIT:KB; RegionTZ:Secure; WrAllowed:Read/Write; subsystemId:PMU Firmware | SA:0xFD1A0000 ; SIZE:1280; UNIT:KB; RegionTZ:Secure ; WrAllowed:Read/Write; subsystemId:Secure Subsystem}\
\
    CONFIG.PSU__PROTECTION__MASTERS {USB1:NonSecure;0|USB0:NonSecure;0|S_AXI_LPD:NA;0|S_AXI_HPC1_FPD:NA;0|S_AXI_HPC0_FPD:NA;0|S_AXI_HP3_FPD:NA;0|S_AXI_HP2_FPD:NA;0|S_AXI_HP1_FPD:NA;0|S_AXI_HP0_FPD:NA;0|S_AXI_ACP:NA;0|S_AXI_ACE:NA;0|SD1:NonSecure;1|SD0:NonSecure;1|SATA1:NonSecure;0|SATA0:NonSecure;0|RPU1:Secure;1|RPU0:Secure;1|QSPI:NonSecure;1|PMU:NA;1|PCIe:NonSecure;0|NAND:NonSecure;0|LDMA:NonSecure;1|GPU:NonSecure;1|GEM3:NonSecure;1|GEM2:NonSecure;0|GEM1:NonSecure;0|GEM0:NonSecure;0|FDMA:NonSecure;1|DP:NonSecure;0|DAP:NA;1|Coresight:NA;1|CSU:NA;1|APU:NA;1}\
\
    CONFIG.PSU__PROTECTION__SLAVES {LPD;USB3_1_XHCI;FE300000;FE3FFFFF;0|LPD;USB3_1;FF9E0000;FF9EFFFF;0|LPD;USB3_0_XHCI;FE200000;FE2FFFFF;0|LPD;USB3_0;FF9D0000;FF9DFFFF;0|LPD;UART1;FF010000;FF01FFFF;0|LPD;UART0;FF000000;FF00FFFF;1|LPD;TTC3;FF140000;FF14FFFF;0|LPD;TTC2;FF130000;FF13FFFF;0|LPD;TTC1;FF120000;FF12FFFF;0|LPD;TTC0;FF110000;FF11FFFF;1|FPD;SWDT1;FD4D0000;FD4DFFFF;0|LPD;SWDT0;FF150000;FF15FFFF;0|LPD;SPI1;FF050000;FF05FFFF;0|LPD;SPI0;FF040000;FF04FFFF;1|FPD;SMMU_REG;FD5F0000;FD5FFFFF;1|FPD;SMMU;FD800000;FDFFFFFF;1|FPD;SIOU;FD3D0000;FD3DFFFF;1|FPD;SERDES;FD400000;FD47FFFF;1|LPD;SD1;FF170000;FF17FFFF;1|LPD;SD0;FF160000;FF16FFFF;1|FPD;SATA;FD0C0000;FD0CFFFF;0|LPD;RTC;FFA60000;FFA6FFFF;1|LPD;RSA_CORE;FFCE0000;FFCEFFFF;1|LPD;RPU;FF9A0000;FF9AFFFF;1|LPD;R5_TCM_RAM_GLOBAL;FFE00000;FFE3FFFF;1|LPD;R5_1_Instruction_Cache;FFEC0000;FFECFFFF;1|LPD;R5_1_Data_Cache;FFED0000;FFEDFFFF;1|LPD;R5_1_BTCM_GLOBAL;FFEB0000;FFEBFFFF;1|LPD;R5_1_ATCM_GLOBAL;FFE90000;FFE9FFFF;1|LPD;R5_0_Instruction_Cache;FFE40000;FFE4FFFF;1|LPD;R5_0_Data_Cache;FFE50000;FFE5FFFF;1|LPD;R5_0_BTCM_GLOBAL;FFE20000;FFE2FFFF;1|LPD;R5_0_ATCM_GLOBAL;FFE00000;FFE0FFFF;1|LPD;QSPI_Linear_Address;C0000000;DFFFFFFF;1|LPD;QSPI;FF0F0000;FF0FFFFF;1|LPD;PMU_RAM;FFDC0000;FFDDFFFF;1|LPD;PMU_GLOBAL;FFD80000;FFDBFFFF;1|FPD;PCIE_MAIN;FD0E0000;FD0EFFFF;0|FPD;PCIE_LOW;E0000000;EFFFFFFF;0|FPD;PCIE_HIGH2;8000000000;BFFFFFFFFF;0|FPD;PCIE_HIGH1;600000000;7FFFFFFFF;0|FPD;PCIE_DMA;FD0F0000;FD0FFFFF;0|FPD;PCIE_ATTRIB;FD480000;FD48FFFF;0|LPD;OCM_XMPU_CFG;FFA70000;FFA7FFFF;1|LPD;OCM_SLCR;FF960000;FF96FFFF;1|OCM;OCM;FFFC0000;FFFFFFFF;1|LPD;NAND;FF100000;FF10FFFF;0|LPD;MBISTJTAG;FFCF0000;FFCFFFFF;1|LPD;LPD_XPPU_SINK;FF9C0000;FF9CFFFF;1|LPD;LPD_XPPU;FF980000;FF98FFFF;1|LPD;LPD_SLCR_SECURE;FF4B0000;FF4DFFFF;1|LPD;LPD_SLCR;FF410000;FF4AFFFF;1|LPD;LPD_GPV;FE100000;FE1FFFFF;1|LPD;LPD_DMA_7;FFAF0000;FFAFFFFF;1|LPD;LPD_DMA_6;FFAE0000;FFAEFFFF;1|LPD;LPD_DMA_5;FFAD0000;FFADFFFF;1|LPD;LPD_DMA_4;FFAC0000;FFACFFFF;1|LPD;LPD_DMA_3;FFAB0000;FFABFFFF;1|LPD;LPD_DMA_2;FFAA0000;FFAAFFFF;1|LPD;LPD_DMA_1;FFA90000;FFA9FFFF;1|LPD;LPD_DMA_0;FFA80000;FFA8FFFF;1|LPD;IPI_CTRL;FF380000;FF3FFFFF;1|LPD;IOU_SLCR;FF180000;FF23FFFF;1|LPD;IOU_SECURE_SLCR;FF240000;FF24FFFF;1|LPD;IOU_SCNTRS;FF260000;FF26FFFF;1|LPD;IOU_SCNTR;FF250000;FF25FFFF;1|LPD;IOU_GPV;FE000000;FE0FFFFF;1|LPD;I2C1;FF030000;FF03FFFF;0|LPD;I2C0;FF020000;FF02FFFF;0|FPD;GPU;FD4B0000;FD4BFFFF;0|LPD;GPIO;FF0A0000;FF0AFFFF;1|LPD;GEM3;FF0E0000;FF0EFFFF;1|LPD;GEM2;FF0D0000;FF0DFFFF;0|LPD;GEM1;FF0C0000;FF0CFFFF;0|LPD;GEM0;FF0B0000;FF0BFFFF;0|FPD;FPD_XMPU_SINK;FD4F0000;FD4FFFFF;1|FPD;FPD_XMPU_CFG;FD5D0000;FD5DFFFF;1|FPD;FPD_SLCR_SECURE;FD690000;FD6CFFFF;1|FPD;FPD_SLCR;FD610000;FD68FFFF;1|FPD;FPD_DMA_CH7;FD570000;FD57FFFF;1|FPD;FPD_DMA_CH6;FD560000;FD56FFFF;1|FPD;FPD_DMA_CH5;FD550000;FD55FFFF;1|FPD;FPD_DMA_CH4;FD540000;FD54FFFF;1|FPD;FPD_DMA_CH3;FD530000;FD53FFFF;1|FPD;FPD_DMA_CH2;FD520000;FD52FFFF;1|FPD;FPD_DMA_CH1;FD510000;FD51FFFF;1|FPD;FPD_DMA_CH0;FD500000;FD50FFFF;1|LPD;EFUSE;FFCC0000;FFCCFFFF;1|FPD;Display\
Port;FD4A0000;FD4AFFFF;0|FPD;DPDMA;FD4C0000;FD4CFFFF;0|FPD;DDR_XMPU5_CFG;FD050000;FD05FFFF;1|FPD;DDR_XMPU4_CFG;FD040000;FD04FFFF;1|FPD;DDR_XMPU3_CFG;FD030000;FD03FFFF;1|FPD;DDR_XMPU2_CFG;FD020000;FD02FFFF;1|FPD;DDR_XMPU1_CFG;FD010000;FD01FFFF;1|FPD;DDR_XMPU0_CFG;FD000000;FD00FFFF;1|FPD;DDR_QOS_CTRL;FD090000;FD09FFFF;1|FPD;DDR_PHY;FD080000;FD08FFFF;1|DDR;DDR_LOW;0;7FFFFFFF;1|DDR;DDR_HIGH;800000000;87FFFFFFF;1|FPD;DDDR_CTRL;FD070000;FD070FFF;1|LPD;Coresight;FE800000;FEFFFFFF;1|LPD;CSU_DMA;FFC80000;FFC9FFFF;1|LPD;CSU;FFCA0000;FFCAFFFF;1|LPD;CRL_APB;FF5E0000;FF85FFFF;1|FPD;CRF_APB;FD1A0000;FD2DFFFF;1|FPD;CCI_REG;FD5E0000;FD5EFFFF;1|LPD;CAN1;FF070000;FF07FFFF;0|LPD;CAN0;FF060000;FF06FFFF;0|FPD;APU;FD5C0000;FD5CFFFF;1|LPD;APM_INTC_IOU;FFA20000;FFA2FFFF;1|LPD;APM_FPD_LPD;FFA30000;FFA3FFFF;1|FPD;APM_5;FD490000;FD49FFFF;1|FPD;APM_0;FD0B0000;FD0BFFFF;1|LPD;APM2;FFA10000;FFA1FFFF;1|LPD;APM1;FFA00000;FFA0FFFF;1|LPD;AMS;FFA50000;FFA5FFFF;1|FPD;AFI_5;FD3B0000;FD3BFFFF;1|FPD;AFI_4;FD3A0000;FD3AFFFF;1|FPD;AFI_3;FD390000;FD39FFFF;1|FPD;AFI_2;FD380000;FD38FFFF;1|FPD;AFI_1;FD370000;FD37FFFF;1|FPD;AFI_0;FD360000;FD36FFFF;1|LPD;AFIFM6;FF9B0000;FF9BFFFF;1|FPD;ACPU_GIC;F9010000;F907FFFF;1}\
\
    CONFIG.PSU__QSPI_COHERENCY {0} \
    CONFIG.PSU__QSPI_ROUTE_THROUGH_FPD {0} \
    CONFIG.PSU__QSPI__GRP_FBCLK__ENABLE {0} \
    CONFIG.PSU__QSPI__PERIPHERAL__DATA_MODE {x4} \
    CONFIG.PSU__QSPI__PERIPHERAL__ENABLE {1} \
    CONFIG.PSU__QSPI__PERIPHERAL__IO {MIO 0 .. 12} \
    CONFIG.PSU__QSPI__PERIPHERAL__MODE {Dual Parallel} \
    CONFIG.PSU__SD0_COHERENCY {0} \
    CONFIG.PSU__SD0_ROUTE_THROUGH_FPD {0} \
    CONFIG.PSU__SD0__CLK_200_SDR_OTAP_DLY {0x3} \
    CONFIG.PSU__SD0__CLK_50_DDR_ITAP_DLY {0x12} \
    CONFIG.PSU__SD0__CLK_50_DDR_OTAP_DLY {0x6} \
    CONFIG.PSU__SD0__CLK_50_SDR_ITAP_DLY {0x15} \
    CONFIG.PSU__SD0__CLK_50_SDR_OTAP_DLY {0x6} \
    CONFIG.PSU__SD0__DATA_TRANSFER_MODE {8Bit} \
    CONFIG.PSU__SD0__GRP_POW__ENABLE {0} \
    CONFIG.PSU__SD0__PERIPHERAL__ENABLE {1} \
    CONFIG.PSU__SD0__PERIPHERAL__IO {MIO 13 .. 22} \
    CONFIG.PSU__SD0__RESET__ENABLE {0} \
    CONFIG.PSU__SD0__SLOT_TYPE {eMMC} \
    CONFIG.PSU__SD1_COHERENCY {0} \
    CONFIG.PSU__SD1_ROUTE_THROUGH_FPD {0} \
    CONFIG.PSU__SD1__CLK_50_SDR_ITAP_DLY {0x15} \
    CONFIG.PSU__SD1__CLK_50_SDR_OTAP_DLY {0x5} \
    CONFIG.PSU__SD1__DATA_TRANSFER_MODE {4Bit} \
    CONFIG.PSU__SD1__GRP_CD__ENABLE {1} \
    CONFIG.PSU__SD1__GRP_CD__IO {MIO 45} \
    CONFIG.PSU__SD1__GRP_POW__ENABLE {0} \
    CONFIG.PSU__SD1__GRP_WP__ENABLE {0} \
    CONFIG.PSU__SD1__PERIPHERAL__ENABLE {1} \
    CONFIG.PSU__SD1__PERIPHERAL__IO {MIO 46 .. 51} \
    CONFIG.PSU__SD1__SLOT_TYPE {SD 2.0} \
    CONFIG.PSU__SPI0__GRP_SS0__IO {EMIO} \
    CONFIG.PSU__SPI0__GRP_SS1__ENABLE {0} \
    CONFIG.PSU__SPI0__GRP_SS2__ENABLE {0} \
    CONFIG.PSU__SPI0__PERIPHERAL__ENABLE {1} \
    CONFIG.PSU__SPI0__PERIPHERAL__IO {EMIO} \
    CONFIG.PSU__TSU__BUFG_PORT_PAIR {0} \
    CONFIG.PSU__TTC0__CLOCK__ENABLE {0} \
    CONFIG.PSU__TTC0__PERIPHERAL__ENABLE {1} \
    CONFIG.PSU__TTC0__WAVEOUT__ENABLE {0} \
    CONFIG.PSU__UART0__BAUD_RATE {115200} \
    CONFIG.PSU__UART0__MODEM__ENABLE {0} \
    CONFIG.PSU__UART0__PERIPHERAL__ENABLE {1} \
    CONFIG.PSU__UART0__PERIPHERAL__IO {MIO 42 .. 43} \
    CONFIG.SUBPRESET1 {Custom} \
  ] $processing_system


  # Create instance: system_status_monitor, and set properties
  set block_name system_status_monitor
  set block_cell_name system_status_monitor
  if { [catch {set system_status_monitor [create_bd_cell -type module -reference $block_name $block_cell_name] } errmsg] } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2095 -severity "ERROR" "Unable to add referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     return 1
   } elseif { $system_status_monitor eq "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2096 -severity "ERROR" "Unable to referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     return 1
   }
  
  # Create instance: system_status_ila, and set properties
  set system_status_ila [ create_bd_cell -type ip -vlnv xilinx.com:ip:ila:6.2 system_status_ila ]
  set_property -dict [list \
    CONFIG.C_ADV_TRIGGER {false} \
    CONFIG.C_DATA_DEPTH {1024} \
    CONFIG.C_ENABLE_ILA_AXI_MON {false} \
    CONFIG.C_EN_STRG_QUAL {0} \
    CONFIG.C_INPUT_PIPE_STAGES {0} \
    CONFIG.C_MONITOR_TYPE {Native} \
    CONFIG.C_NUM_OF_PROBES {1} \
    CONFIG.C_PROBE0_TYPE {0} \
    CONFIG.C_PROBE0_WIDTH {50} \
  ] $system_status_ila


  # Create instance: system_debug_signals, and set properties
  set block_name supervisor_debug_signals
  set block_cell_name system_debug_signals
  if { [catch {set system_debug_signals [create_bd_cell -type module -reference $block_name $block_cell_name] } errmsg] } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2095 -severity "ERROR" "Unable to add referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     return 1
   } elseif { $system_debug_signals eq "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2096 -severity "ERROR" "Unable to referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     return 1
   }
  
  # Create instance: waveform_control, and set properties
  set block_name waveform_axi_adapter
  set block_cell_name waveform_control
  if { [catch {set waveform_control [create_bd_cell -type module -reference $block_name $block_cell_name] } errmsg] } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2095 -severity "ERROR" "Unable to add referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     return 1
   } elseif { $waveform_control eq "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2096 -severity "ERROR" "Unable to referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     return 1
   }
  
  # Create instance: waveform_debug_ila, and set properties
  set waveform_debug_ila [ create_bd_cell -type ip -vlnv xilinx.com:ip:ila:6.2 waveform_debug_ila ]
  set_property -dict [list \
    CONFIG.C_DATA_DEPTH {1024} \
    CONFIG.C_INPUT_PIPE_STAGES {2} \
    CONFIG.C_MONITOR_TYPE {Native} \
    CONFIG.C_NUM_OF_PROBES {1} \
    CONFIG.C_PROBE0_WIDTH {192} \
  ] $waveform_debug_ila


  # Create instance: rf_trigger_gpio, and set properties
  set block_name rf_trigger_gpio_adapter
  set block_cell_name rf_trigger_gpio
  if { [catch {set rf_trigger_gpio [create_bd_cell -type module -reference $block_name $block_cell_name] } errmsg] } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2095 -severity "ERROR" "Unable to add referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     return 1
   } elseif { $rf_trigger_gpio eq "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2096 -severity "ERROR" "Unable to referenced block <$block_name>. Please add the files for ${block_name}'s definition into the project."}
     return 1
   }
    set_property CONFIG.PULSE_CYCLES {4} $rf_trigger_gpio


  # Create instance: wave_clock_monitor, and set properties
  set wave_clock_monitor [ create_bd_cell -type ip -vlnv xilinx.com:ip:xlslice:1.0 wave_clock_monitor ]
  set_property -dict [list \
    CONFIG.DIN_FROM {139} \
    CONFIG.DIN_TO {139} \
    CONFIG.DIN_WIDTH {192} \
    CONFIG.DOUT_WIDTH {1} \
  ] $wave_clock_monitor


  # Create interface connections
  connect_bd_intf_net -intf_net adc1_clk_1 [get_bd_intf_ports adc1_clk] [get_bd_intf_pins rf_data_converter/adc1_clk]
  connect_bd_intf_net -intf_net dac0_clk_1 [get_bd_intf_ports dac0_clk] [get_bd_intf_pins rf_data_converter/dac0_clk]
  connect_bd_intf_net -intf_net processor_axi_interconnect_M00_AXI [get_bd_intf_pins rf_data_converter/s_axi] [get_bd_intf_pins processor_axi_interconnect/M00_AXI]
  connect_bd_intf_net -intf_net processor_axi_interconnect_M01_AXI [get_bd_intf_pins processor_axi_interconnect/M01_AXI] [get_bd_intf_pins waveform_control/S_AXI]
  connect_bd_intf_net -intf_net sysref_in_1 [get_bd_intf_ports sysref_in] [get_bd_intf_pins rf_data_converter/sysref_in]
  connect_bd_intf_net -intf_net rf_data_converter_vout00 [get_bd_intf_ports vout00] [get_bd_intf_pins rf_data_converter/vout00]
  connect_bd_intf_net -intf_net rf_data_converter_vout01 [get_bd_intf_ports vout01] [get_bd_intf_pins rf_data_converter/vout02]
  connect_bd_intf_net -intf_net rf_data_converter_vout10 [get_bd_intf_ports vout02] [get_bd_intf_pins rf_data_converter/vout10]
  connect_bd_intf_net -intf_net rf_data_converter_vout12 [get_bd_intf_ports vout03] [get_bd_intf_pins rf_data_converter/vout12]
  connect_bd_intf_net -intf_net rf_data_converter_vout20 [get_bd_intf_ports vout10] [get_bd_intf_pins rf_data_converter/vout20]
  connect_bd_intf_net -intf_net rf_data_converter_vout22 [get_bd_intf_ports vout11] [get_bd_intf_pins rf_data_converter/vout22]
  connect_bd_intf_net -intf_net rf_data_converter_vout30 [get_bd_intf_ports vout12] [get_bd_intf_pins rf_data_converter/vout30]
  connect_bd_intf_net -intf_net rf_data_converter_vout32 [get_bd_intf_ports vout13] [get_bd_intf_pins rf_data_converter/vout32]
  connect_bd_intf_net -intf_net rf_trigger_gpio_pad0 [get_bd_intf_pins rf_trigger_gpio/pad0] [get_bd_intf_ports trigger0]
  connect_bd_intf_net -intf_net rf_trigger_gpio_pad1 [get_bd_intf_pins rf_trigger_gpio/pad1] [get_bd_intf_ports trigger1]
  connect_bd_intf_net -intf_net vin0_01_1 [get_bd_intf_ports vin0_01] [get_bd_intf_pins rf_data_converter/vin0_01]
  connect_bd_intf_net -intf_net vin0_23_1 [get_bd_intf_ports vin0_23] [get_bd_intf_pins rf_data_converter/vin0_23]
  connect_bd_intf_net -intf_net vin1_01_1 [get_bd_intf_ports vin1_01] [get_bd_intf_pins rf_data_converter/vin1_01]
  connect_bd_intf_net -intf_net vin1_23_1 [get_bd_intf_ports vin1_23] [get_bd_intf_pins rf_data_converter/vin1_23]
  connect_bd_intf_net -intf_net vin2_01_1 [get_bd_intf_ports vin2_01] [get_bd_intf_pins rf_data_converter/vin2_01]
  connect_bd_intf_net -intf_net vin2_23_1 [get_bd_intf_ports vin2_23] [get_bd_intf_pins rf_data_converter/vin2_23]
  connect_bd_intf_net -intf_net vin3_01_1 [get_bd_intf_ports vin3_01] [get_bd_intf_pins rf_data_converter/vin3_01]
  connect_bd_intf_net -intf_net vin3_23_1 [get_bd_intf_ports vin3_23] [get_bd_intf_pins rf_data_converter/vin3_23]
  connect_bd_intf_net -intf_net waveform_stream_m00_axis [get_bd_intf_pins waveform_control/m00_axis] [get_bd_intf_pins rf_data_converter/s00_axis]
  connect_bd_intf_net -intf_net waveform_stream_m02_axis [get_bd_intf_pins waveform_control/m02_axis] [get_bd_intf_pins rf_data_converter/s02_axis]
  connect_bd_intf_net -intf_net waveform_stream_m10_axis [get_bd_intf_pins waveform_control/m10_axis] [get_bd_intf_pins rf_data_converter/s10_axis]
  connect_bd_intf_net -intf_net waveform_stream_m12_axis [get_bd_intf_pins waveform_control/m12_axis] [get_bd_intf_pins rf_data_converter/s12_axis]
  connect_bd_intf_net -intf_net waveform_stream_m20_axis [get_bd_intf_pins waveform_control/m20_axis] [get_bd_intf_pins rf_data_converter/s20_axis]
  connect_bd_intf_net -intf_net waveform_stream_m22_axis [get_bd_intf_pins waveform_control/m22_axis] [get_bd_intf_pins rf_data_converter/s22_axis]
  connect_bd_intf_net -intf_net waveform_stream_m30_axis [get_bd_intf_pins waveform_control/m30_axis] [get_bd_intf_pins rf_data_converter/s30_axis]
  connect_bd_intf_net -intf_net waveform_stream_m32_axis [get_bd_intf_pins waveform_control/m32_axis] [get_bd_intf_pins rf_data_converter/s32_axis]
  connect_bd_intf_net -intf_net processing_system_GPIO_0 [get_bd_intf_ports ps_4io] [get_bd_intf_pins processing_system/GPIO_0]
  connect_bd_intf_net -intf_net processing_system_M_AXI_HPM0_LPD [get_bd_intf_pins processing_system/M_AXI_HPM0_LPD] [get_bd_intf_pins processor_axi_interconnect/S00_AXI]

  # Create port connections
  connect_bd_net -net FPGA_clk_n_0_1  [get_bd_ports FPGA_clk_n_0] \
  [get_bd_pins rf_reference_inputs/PL_CLK_N]
  connect_bd_net -net FPGA_clk_p_0_1  [get_bd_ports FPGA_clk_p_0] \
  [get_bd_pins rf_reference_inputs/PL_CLK_P]
  connect_bd_net -net rf_reference_inputs_FPGAPL_ref_clk  [get_bd_pins rf_reference_inputs/PL_CLK] \
  [get_bd_pins sample_clock_generator/clk_in1]
  connect_bd_net -net rf_reference_inputs_user_sysref_adc  [get_bd_pins rf_reference_inputs/user_sysref_adc] \
  [get_bd_pins rf_data_converter/user_sysref_adc]
  connect_bd_net -net rf_reference_inputs_user_sysref_dac  [get_bd_pins rf_reference_inputs/user_sysref_dac] \
  [get_bd_pins system_status_monitor/sysref_dac_async] \
  [get_bd_pins rf_data_converter/user_sysref_dac]
  connect_bd_net -net Net  [get_bd_pins adc_stream_reset/peripheral_aresetn] \
  [get_bd_pins rf_data_converter/m0_axis_aresetn] \
  [get_bd_pins rf_data_converter/m1_axis_aresetn] \
  [get_bd_pins rf_data_converter/m2_axis_aresetn] \
  [get_bd_pins rf_data_converter/m3_axis_aresetn]
  connect_bd_net -net PL_SYSREF_N_0_1  [get_bd_ports PL_SYSREF_N] \
  [get_bd_pins rf_reference_inputs/PL_SYSREF_N]
  connect_bd_net -net PL_SYSREF_P_0_1  [get_bd_ports PL_SYSREF_P] \
  [get_bd_pins rf_reference_inputs/PL_SYSREF_P]
  connect_bd_net -net SPI0_MOSI_I_1  [get_bd_ports SPI0_MOSI_I] \
  [get_bd_pins processing_system/emio_spi0_m_i]
  connect_bd_net -net SPI0_SCLK_I_1  [get_bd_ports SPI0_SCLK_I] \
  [get_bd_pins processing_system/emio_spi0_sclk_i]
  connect_bd_net -net sample_clock_generator_clk_out1  [get_bd_pins sample_clock_generator/clk_out1] \
  [get_bd_pins rf_reference_inputs/clk_adc] \
  [get_bd_pins adc_stream_reset/slowest_sync_clk]
  connect_bd_net -net sample_clock_generator_clk_out2  [get_bd_pins sample_clock_generator/clk_out2] \
  [get_bd_pins dac_stream_reset/slowest_sync_clk] \
  [get_bd_pins rf_reference_inputs/clk_dac] \
  [get_bd_pins rf_data_converter/m0_axis_aclk] \
  [get_bd_pins rf_data_converter/m1_axis_aclk] \
  [get_bd_pins rf_data_converter/m2_axis_aclk] \
  [get_bd_pins rf_data_converter/m3_axis_aclk] \
  [get_bd_pins waveform_debug_ila/clk] \
  [get_bd_pins rf_data_converter/s0_axis_aclk] \
  [get_bd_pins rf_data_converter/s1_axis_aclk] \
  [get_bd_pins rf_data_converter/s2_axis_aclk] \
  [get_bd_pins rf_data_converter/s3_axis_aclk] \
  [get_bd_pins waveform_control/wave_clk] \
  [get_bd_pins rf_trigger_gpio/clk]
  connect_bd_net -net sample_clock_generator_locked  [get_bd_pins sample_clock_generator/locked] \
  [get_bd_pins system_status_monitor/clk_wiz_locked_async] \
  [get_bd_pins dac_stream_reset/ext_reset_in] \
  [get_bd_pins adc_stream_reset/ext_reset_in]
  connect_bd_net -net system_status_monitor_dbg_heartbeat_edges  [get_bd_pins system_status_monitor/dbg_heartbeat_edges] \
  [get_bd_pins system_debug_signals/dbg_heartbeat_edges]
  connect_bd_net -net system_status_monitor_dbg_status  [get_bd_pins system_status_monitor/dbg_status] \
  [get_bd_pins system_debug_signals/dbg_status]
  connect_bd_net -net system_status_monitor_dbg_sticky  [get_bd_pins system_status_monitor/dbg_sticky] \
  [get_bd_pins system_debug_signals/dbg_sticky]
  connect_bd_net -net system_status_monitor_dbg_sysref_edges  [get_bd_pins system_status_monitor/dbg_sysref_edges] \
  [get_bd_pins system_debug_signals/dbg_sysref_edges]
  connect_bd_net -net system_debug_signals_dbg_bus  [get_bd_pins system_debug_signals/dbg_bus] \
  [get_bd_pins system_status_ila/probe0]
  connect_bd_net -net wave_clock_monitor_Dout  [get_bd_pins wave_clock_monitor/Dout] \
  [get_bd_pins system_status_monitor/heartbeat_async]
  connect_bd_net -net processor_reset_interconnect_aresetn  [get_bd_pins dac_stream_reset/peripheral_aresetn] \
  [get_bd_pins system_status_monitor/da_resetn_async] \
  [get_bd_pins rf_data_converter/s0_axis_aresetn] \
  [get_bd_pins rf_data_converter/s1_axis_aresetn] \
  [get_bd_pins rf_data_converter/s2_axis_aresetn] \
  [get_bd_pins rf_data_converter/s3_axis_aresetn] \
  [get_bd_pins waveform_control/wave_aresetn] \
  [get_bd_pins rf_trigger_gpio/resetn]
  connect_bd_net -net processor_reset_peripheral_aresetn  [get_bd_pins processor_reset/peripheral_aresetn] \
  [get_bd_pins processor_axi_interconnect/ARESETN] \
  [get_bd_pins processor_axi_interconnect/S00_ARESETN] \
  [get_bd_pins processor_axi_interconnect/M00_ARESETN] \
  [get_bd_pins processor_axi_interconnect/M01_ARESETN] \
  [get_bd_pins rf_data_converter/s_axi_aresetn] \
  [get_bd_pins waveform_control/s_axi_aresetn]
  connect_bd_net -net rf_data_converter_dac3_pll_lock  [get_bd_pins rf_data_converter/dac3_pll_lock] \
  [get_bd_pins system_status_monitor/dac3_pll_lock_async]
  connect_bd_net -net rf_data_converter_dac3_powerup_state  [get_bd_pins rf_data_converter/dac3_powerup_state] \
  [get_bd_pins system_status_monitor/dac3_powerup_async]
  connect_bd_net -net rf_data_converter_dac3_status  [get_bd_pins rf_data_converter/dac3_status] \
  [get_bd_pins system_status_monitor/dac3_status_async]
  connect_bd_net -net waveform_control_debug_trace  [get_bd_pins waveform_control/debug_trace] \
  [get_bd_pins waveform_debug_ila/probe0] \
  [get_bd_pins wave_clock_monitor/Din] \
  [get_bd_pins rf_trigger_gpio/debug_trace]
  connect_bd_net -net rf_trigger_gpio_trigger_sample  [get_bd_pins rf_trigger_gpio/trigger_sample] \
  [get_bd_pins waveform_control/trigger_in]
  connect_bd_net -net processing_system_emio_spi0_m_o  [get_bd_pins processing_system/emio_spi0_m_o] \
  [get_bd_ports SPI0_MOSI_O]
  connect_bd_net -net processing_system_emio_spi0_sclk_o  [get_bd_pins processing_system/emio_spi0_sclk_o] \
  [get_bd_ports SPI0_SCLK_O]
  connect_bd_net -net processing_system_emio_spi0_ss_o_n  [get_bd_pins processing_system/emio_spi0_ss_o_n] \
  [get_bd_ports SPI0_SS_O]
  connect_bd_net -net processing_system_pl_clk1  [get_bd_pins processing_system/pl_clk0] \
  [get_bd_pins system_status_monitor/clk100] \
  [get_bd_pins system_status_ila/clk] \
  [get_bd_pins processor_axi_interconnect/ACLK] \
  [get_bd_pins processor_axi_interconnect/S00_ACLK] \
  [get_bd_pins processor_axi_interconnect/M00_ACLK] \
  [get_bd_pins processor_axi_interconnect/M01_ACLK] \
  [get_bd_pins processor_reset/slowest_sync_clk] \
  [get_bd_pins rf_data_converter/s_axi_aclk] \
  [get_bd_pins processing_system/maxihpm0_lpd_aclk] \
  [get_bd_pins waveform_control/s_axi_aclk]
  connect_bd_net -net processing_system_pl_resetn0  [get_bd_pins processing_system/pl_resetn0] \
  [get_bd_pins system_status_monitor/resetn] \
  [get_bd_pins processor_reset/ext_reset_in]

  # Create address segments
  assign_bd_address -offset 0x80000000 -range 0x00040000 -target_address_space [get_bd_addr_spaces processing_system/Data] [get_bd_addr_segs rf_data_converter/s_axi/Reg] -force
  assign_bd_address -offset 0x80100000 -range 0x00010000 -target_address_space [get_bd_addr_spaces processing_system/Data] [get_bd_addr_segs waveform_control/S_AXI/reg0] -force


  # Restore current instance
  current_bd_instance $oldCurInst

  validate_bd_design
  save_bd_design
}
# End of create_root_design()


##################################################################
# MAIN FLOW
##################################################################

create_root_design ""



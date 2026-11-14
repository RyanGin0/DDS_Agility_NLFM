# 功能命名与目录约定

工程统一名称为 `waveform_generator`。源文件名表达职责；构建日期和轮次只出现在外部 `build/` 目录、日志和构建清单中。模块/函数入口随文件一起改名，并同步调用、BD 模块引用与 XDC 层级。

| 目录 | 内容 |
|---|---|
| `fpga/rtl` | 自编 RTL，模块名与功能对应 |
| `fpga/constraints` | 板级引脚、参考时钟与特定 CDC 约束 |
| `fpga/board` | Vivado 原生导出的 BD 重建 Tcl |
| `fpga/ip` | DDS IP 的显式配置，厂商代码由工具重新生成 |
| `processor/src` | PS 网络服务、波形协议、邮箱硬件访问和校正管理 |
| `matlab` | 波形/跳频控制、补偿数学与采集分析 |
| `python/waveform_compiler` | 离线参数编译、紧凑波形计划与二次扫频 |
| `models` | 实测链路补偿模型 |
| `tools` | 工程重建、综合布线、报告与离线回归入口 |
| `tests` | 原有行为测试迁移后的功能命名入口 |

## RTL 职责

| 新文件/模块 | 职责 |
|---|---|
| `clock_domain_session.sv` | 跨时钟域复位与会话握手 |
| `waveform_command_decoder.sv` | 解析邮箱命令，校验 CRC 并展开波形系数 |
| `cw_hop_controller.sv` | 256 点 CW 码流/随机跳频、触发推进及相位生成 |
| `dac_stream_fanout.sv` | 将 RF 数据及通道包络映射到八路 DAC |
| `parallel_phase_generator.sv` | 16 路并行相位/幅度递推、段预取和热缓存 |
| `waveform_engine.sv` | 普通波形与 CW 跳频的运行、装载和状态控制；含校正存储子模块 |
| `waveform_axi_registers.sv` | AXI-Lite 寄存器、命令邮箱和状态快照 |
| `waveform_axi_adapter.v` | BD 使用的 Verilog AXI 接口适配层 |
| `rf_envelope_gpio.sv` | 输出与两个 RF 通道有效样本对应的电平包络 |
| `rf_trigger_gpio_adapter.v` | BD 使用的 RF 包络 GPIO 适配层 |
| `differential_clock_buffer.v` | 差分 LVDS 参考输入与全局时钟缓冲 |
| `rfdc_sysref_bridge.v` | PL 参考时钟输入与 ADC/DAC SYSREF 转接 |
| `system_status_monitor.v` | 时钟/RFDC/复位状态采样与监督 |
| `supervisor_debug_signals.v` | 打包状态监督信号供 ILA 观测 |
| `waveform_generator_top.v` | 板级顶层，引脚、BD 和外设端口连接 |

## 软件入口

- `start_waveform_control.m` / `waveform_control_panel.m`：日常 RF 波形及跳频操作。
- `waveform_advanced_panel.m`：普通波形参数表、分析及跳频详细控制。
- `cw_hop_plan.m`、`cw_hop_control.m`、`cw_hop_editor.m`：跳频计划、设备事务及编辑器。
- `+waveform`：编译、协议、设备状态及示波器通信。
- `+lfm_correction`、`+link_correction`、`+correction_image`：LFM 补偿、链路模型计算和校正镜像编解码。
- `+dac_math`：DAC 相位/幅度量化。
- `waveform_compiler`：Python 冷编译器；`tools/compile_waveform_plan.py` 为命令行入口。
- `waveform_server_main.c`、`waveform_tcp_server.c`、`waveform_runtime.c`、`waveform_hw_access.c`：PS 主程序、TCP 服务、异步事务与 PL 邮箱访问。

## 保留的有意义标识

厂商生成文件由 Vivado 按新工程/BD/IP 名重新生成；其库名中的 `v6_0` 等是实际 IP 版本，不手工修改。板卡原理图中的 `PL_SYSREF`、`LMK04828`、`DAC0/1`、`trigger0/1` 等保留物理含义。DPD1、CWQ2、协议数值、旧校准模型中已发布的 schema/诊断标识保留兼容性；这些不再作为新源文件或模块的名字。`rename_map.json` 保留旧名作为追溯记录。

## 源文件迁移对照

以下为源文件来源；当前有效内容与哈希以最终源清单为准。

| 历史源路径 | 当前源路径 |
|---|---|
| `rtl/v1/v106_cdc_session.sv` | `fpga/rtl/clock_domain_session.sv` |
| `rtl/v108/v108_control.sv` | `fpga/rtl/waveform_command_decoder.sv` |
| `rtl/v108/v108_cw_sequence.sv` | `fpga/rtl/cw_hop_controller.sv` |
| `rtl/v108/v108_pair_fanout.sv` | `fpga/rtl/dac_stream_fanout.sv` |
| `rtl/v108/v108_phase_compact.sv` | `fpga/rtl/parallel_phase_generator.sv` |
| `rtl/v108/v108_wave_engine.sv` | `fpga/rtl/waveform_engine.sv` |
| `rtl/v108/v108_waveform_axi.sv` | `fpga/rtl/waveform_axi_registers.sv` |
| `rtl/integration/v106_waveform_axi_bd_adapter.v` | `fpga/rtl/waveform_axi_adapter.v` |
| `rtl/v108/v108_marker_gpio.sv` | `fpga/rtl/rf_envelope_gpio.sv` |
| `rtl/integration/v107_marker_gpio_bd_adapter.v` | `fpga/rtl/rf_trigger_gpio_adapter.v` |
| `47DR_ADDA_PS.srcs/sources_1/new/diff_single_g.v` | `fpga/rtl/differential_clock_buffer.v` |
| `47DR_ADDA_PS.srcs/sources_1/imports/new/MTS_CLK.v` | `fpga/rtl/rfdc_sysref_bridge.v` |
| `47DR_ADDA_PS.srcs/sources_1/new/debug_supervisor.v` | `fpga/rtl/system_status_monitor.v` |
| `47DR_ADDA_PS.srcs/sources_1/new/ila_debug_pack.v` | `fpga/rtl/supervisor_debug_signals.v` |
| `47DR_ADDA_PS.srcs/sources_1/new/myrftest.v` | `fpga/rtl/waveform_generator_top.v` |
| `47DR_ADDA_PS.srcs/constrs_1/new/overvoltage_sign.xdc` | `fpga/constraints/board_pins.xdc` |
| `47DR_ADDA_PS.srcs/constrs_1/new/debug_ila_cdc.xdc` | `fpga/constraints/debug_status_cdc.xdc` |
| `47DR_ADDA_PS.srcs/constrs_1/new/v106_root_clock.xdc` | `fpga/constraints/pl_reference_clock.xdc` |
| `47DR_ADDA_PS.srcs/constrs_1/new/v108_trigger_input.xdc` | `fpga/constraints/external_trigger_cdc.xdc` |
| `host/v108/compiler.py` | `python/waveform_compiler/compiler.py` |
| `host/v108/lab.py` | `python/waveform_compiler/compact_plan.py` |
| `host/v108/wire.py` | `python/waveform_compiler/protocol.py` |
| `host/v108/global_quadratic.py` | `python/waveform_compiler/quadratic_sweep.py` |
| `host/v108/__init__.py` | `python/waveform_compiler/__init__.py` |
| `matlab/analyze_saved_scope.m` | `matlab/analyze_saved_scope.m` |
| `matlab/dds_analysis_track.m` | `matlab/capture_frequency_track.m` |
| `matlab/dds_chassis_lfm_profile.m` | `matlab/wideband_lfm_profile.m` |
| `matlab/dds_control_config.m` | `matlab/waveform_config.m` |
| `matlab/dds_control_panel.m` | `matlab/waveform_advanced_panel.m` |
| `matlab/dds_control_tools.m` | `matlab/waveform_config_tools.m` |
| `matlab/dds_control_workflow.m` | `matlab/waveform_control_state.m` |
| `matlab/dds_cw_editor.m` | `matlab/cw_hop_editor.m` |
| `matlab/dds_cw_plan.m` | `matlab/cw_hop_plan.m` |
| `matlab/dds_cw_sequence.m` | `matlab/cw_hop_control.m` |
| `matlab/dds_cw_sequence_config.m` | `matlab/cw_hop_connection.m` |
| `matlab/dds_cw_sequence_controls.m` | `matlab/cw_hop_panel.m` |
| `matlab/dds_duallo_profile.m` | `matlab/dual_lo_rf_profile.m` |
| `matlab/dds_lab.m` | `matlab/waveform_controller.m` |
| `matlab/dds_rf_config.m` | `matlab/rf_waveform_config.m` |
| `matlab/dds_waveform_panel.m` | `matlab/waveform_control_panel.m` |
| `matlab/find_scope_file.m` | `matlab/find_scope_file.m` |
| `matlab/lfm_analysis.m` | `matlab/lfm_analysis.m` |
| `matlab/lfm_linearity_stft.m` | `matlab/lfm_linearity_stft.m` |
| `matlab/lfm_toolkit_compression.m` | `matlab/lfm_toolkit_compression.m` |
| `matlab/lfm_toolkit_linearity.m` | `matlab/lfm_toolkit_linearity.m` |
| `matlab/nlfm_analysis.m` | `matlab/nlfm_analysis.m` |
| `matlab/read_scope_segment.m` | `matlab/read_scope_segment.m` |
| `matlab/scope_stft_track.m` | `matlab/scope_stft_track.m` |
| `matlab/sha256_hex_compat.m` | `matlab/sha256_hex_compat.m` |
| `matlab/+wavev1/analyzeCapture.m` | `matlab/+waveform/analyzeCapture.m` |
| `matlab/+wavev1/bootHello.m` | `matlab/+waveform/bootHello.m` |
| `matlab/+wavev1/commandReceipt.m` | `matlab/+waveform/commandReceipt.m` |
| `matlab/+wavev1/compile.m` | `matlab/+waveform/compile.m` |
| `matlab/+wavev1/control.m` | `matlab/+waveform/control.m` |
| `matlab/+wavev1/example.m` | `matlab/+waveform/example.m` |
| `matlab/+wavev1/exchange.m` | `matlab/+waveform/exchange.m` |
| `matlab/+wavev1/frame.m` | `matlab/+waveform/frame.m` |
| `matlab/+wavev1/nyquist.m` | `matlab/+waveform/nyquist.m` |
| `matlab/+wavev1/requireBuildIdentity.m` | `matlab/+waveform/requireBuildIdentity.m` |
| `matlab/+wavev1/response.m` | `matlab/+waveform/response.m` |
| `matlab/+wavev1/run.m` | `matlab/+waveform/run.m` |
| `matlab/+wavev1/scope.m` | `matlab/+waveform/scope.m` |
| `matlab/+wavev1/scopeControl.m` | `matlab/+waveform/scopeControl.m` |
| `matlab/+wavev1/scopeErrors.m` | `matlab/+waveform/scopeErrors.m` |
| `matlab/+wavev1/status.m` | `matlab/+waveform/status.m` |
| `matlab/+wavev1/timings.m` | `matlab/+waveform/timings.m` |
| `matlab/+lfmquality/analyzeStitch.m` | `matlab/+lfm_correction/analyzeStitch.m` |
| `matlab/+lfmquality/bindModel.m` | `matlab/+lfm_correction/bindModel.m` |
| `matlab/+lfmquality/compareControls.m` | `matlab/+lfm_correction/compareControls.m` |
| `matlab/+lfmquality/compilePairV108.m` | `matlab/+lfm_correction/compileSampleAlignedPair.m` |
| `matlab/+lfmquality/reference.m` | `matlab/+lfm_correction/reference.m` |
| `matlab/+lfmquality/validateMapping.m` | `matlab/+lfm_correction/validateMapping.m` |
| `matlab/+lfmquality/validatePhaseReference.m` | `matlab/+lfm_correction/validatePhaseReference.m` |
| `matlab/+wp8a/build_manifest.m` | `matlab/+correction_image/build_manifest.m` |
| `matlab/+wp8a/crc32.m` | `matlab/+correction_image/crc32.m` |
| `matlab/+wp8a/duration_to_channel_words.m` | `matlab/+correction_image/duration_to_channel_words.m` |
| `matlab/+wp8a/is_duplicate_conflict.m` | `matlab/+correction_image/is_duplicate_conflict.m` |
| `matlab/+wp8a/load_dpd_image.m` | `matlab/+correction_image/load_dpd_image.m` |
| `matlab/+wp8a/make_artificial_lut.m` | `matlab/+correction_image/make_artificial_lut.m` |
| `matlab/+wp8a/make_error_mutations.m` | `matlab/+correction_image/make_error_mutations.m` |
| `matlab/+wp8a/make_identity_lut.m` | `matlab/+correction_image/make_identity_lut.m` |
| `matlab/+wp8a/pack_dpd_image.m` | `matlab/+correction_image/pack_dpd_image.m` |
| `matlab/+wp8a/private/error_result.m` | `matlab/+correction_image/private/error_result.m` |
| `matlab/+wp8a/private/get_u16le.m` | `matlab/+correction_image/private/get_u16le.m` |
| `matlab/+wp8a/private/get_u32le.m` | `matlab/+correction_image/private/get_u32le.m` |
| `matlab/+wp8a/private/header_crc.m` | `matlab/+correction_image/private/header_crc.m` |
| `matlab/+wp8a/private/put_u16le.m` | `matlab/+correction_image/private/put_u16le.m` |
| `matlab/+wp8a/private/put_u32le.m` | `matlab/+correction_image/private/put_u32le.m` |
| `matlab/+wp8a/private/require_integer.m` | `matlab/+correction_image/private/require_integer.m` |
| `matlab/+wp8a/private/sha256_hex.m` | `matlab/+correction_image/private/sha256_hex.m` |
| `matlab/+wp8a/private/status_name.m` | `matlab/+correction_image/private/status_name.m` |
| `matlab/+wp8a/private/success_result.m` | `matlab/+correction_image/private/success_result.m` |
| `matlab/+wp8a/private/words_to_bytes.m` | `matlab/+correction_image/private/words_to_bytes.m` |
| `matlab/+wp8a/s32_to_wire_u32.m` | `matlab/+correction_image/s32_to_wire_u32.m` |
| `matlab/+wp8a/save_dpd_image.m` | `matlab/+correction_image/save_dpd_image.m` |
| `matlab/+wp8a/structural_lut_length.m` | `matlab/+correction_image/structural_lut_length.m` |
| `matlab/+wp8a/unpack_dpd_image.m` | `matlab/+correction_image/unpack_dpd_image.m` |
| `matlab/+wp8a/validate_config.m` | `matlab/+correction_image/validate_config.m` |
| `matlab/+wp8a/validate_frame.m` | `matlab/+correction_image/validate_frame.m` |
| `matlab/+wp8a/wire_u32_to_s32.m` | `matlab/+correction_image/wire_u32_to_s32.m` |
| `matlab/+wp8b/chooseHold.m` | `matlab/+link_correction/chooseHold.m` |
| `matlab/+wp8b/compileChannel.m` | `matlab/+link_correction/compileChannel.m` |
| `matlab/+wp8b/evaluateLink.m` | `matlab/+link_correction/evaluateLink.m` |
| `matlab/+wp8b/identifyLink.m` | `matlab/+link_correction/identifyLink.m` |
| `matlab/+wp8b/inputDigest.m` | `matlab/+link_correction/inputDigest.m` |
| `matlab/+wp8b/linkModel.m` | `matlab/+link_correction/linkModel.m` |
| `matlab/+wp8b/private/prepareHoldScreen.m` | `matlab/+link_correction/private/prepareHoldScreen.m` |
| `matlab/+wp8b/private/rejectHoldScreen.m` | `matlab/+link_correction/private/rejectHoldScreen.m` |
| `matlab/+wp8b/provenanceJson.m` | `matlab/+link_correction/provenanceJson.m` |
| `matlab/+wp5/applyPhase.m` | `matlab/+dac_math/applyPhase.m` |
| `matlab/+wp5/gain.m` | `matlab/+dac_math/gain.m` |
| `matlab/+wp5/quantizeAmplitude.m` | `matlab/+dac_math/quantizeAmplitude.m` |
| `matlab/+wp5/quantizePhase.m` | `matlab/+dac_math/quantizePhase.m` |
| `PS/Test/src/dpd_lut_memtest.c` | `processor/src/correction_ram_selftest.c` |
| `PS/Test/src/dpd_lut_memtest.h` | `processor/src/correction_ram_selftest.h` |
| `PS/Test/src/dpd_netif.c` | `processor/src/ethernet_interface.c` |
| `PS/Test/src/dpd_netif.h` | `processor/src/ethernet_interface.h` |
| `PS/Test/src/dpd_protocol.c` | `processor/src/waveform_protocol.c` |
| `PS/Test/src/dpd_protocol.h` | `processor/src/waveform_protocol.h` |
| `PS/Test/src/dpd_tcp.c` | `processor/src/waveform_tcp_server.c` |
| `PS/Test/src/dpd_tcp.h` | `processor/src/waveform_tcp_server.h` |
| `PS/Test/src/dpd_transaction.c` | `processor/src/correction_transaction.c` |
| `PS/Test/src/dpd_transaction.h` | `processor/src/correction_transaction.h` |
| `PS/Test/src/dpd_transaction_platform.c` | `processor/src/correction_device_adapter.c` |
| `PS/Test/src/dpd_transaction_platform.h` | `processor/src/correction_device_adapter.h` |
| `PS/Test/src/lfm_dpd_ctrl.c` | `processor/src/correction_controller.c` |
| `PS/Test/src/lfm_dpd_ctrl.h` | `processor/src/correction_controller.h` |
| `PS/Test/src/lfm_dpd_hw_map.h` | `processor/src/correction_register_map.h` |
| `PS/Test/src/lmk_pin_status.c` | `processor/src/clock_chip_status.c` |
| `PS/Test/src/lmk_pin_status.h` | `processor/src/clock_chip_status.h` |
| `PS/Test/src/main.c` | `processor/src/waveform_server_main.c` |
| `PS/Test/src/platform.c` | `processor/src/processor_platform.c` |
| `PS/Test/src/platform.h` | `processor/src/processor_platform.h` |
| `PS/Test/src/platform_config.h` | `processor/src/processor_board_config.h` |
| `PS/Test/src/sig_data0.h` | `processor/src/dac_channel0_reference.h` |
| `PS/Test/src/sig_data1.h` | `processor/src/dac_channel1_reference.h` |
| `PS/Test/src/spi_ctrl.c` | `processor/src/clock_chip_spi.c` |
| `PS/Test/src/spi_ctrl.h` | `processor/src/clock_chip_spi.h` |
| `PS/Test/src/v106_epoch.c` | `processor/src/boot_epoch.c` |
| `PS/Test/src/v106_epoch.h` | `processor/src/boot_epoch.h` |
| `PS/Test/src/v106_hal.c` | `processor/src/waveform_hw_access.c` |
| `PS/Test/src/v106_hal.h` | `processor/src/waveform_hw_access.h` |
| `PS/Test/src/v106_platform.c` | `processor/src/waveform_device.c` |
| `PS/Test/src/v106_platform.h` | `processor/src/waveform_device.h` |
| `PS/Test/src/v106_registers.h` | `processor/src/waveform_mailbox_registers.h` |
| `PS/Test/src/v1_control.c` | `processor/src/waveform_runtime.c` |
| `PS/Test/src/v1_control.h` | `processor/src/waveform_runtime.h` |
| `PS/Test/src/v1_sdt_compat.h` | `processor/src/processor_device_tree.h` |
| `reports/chassis_duallo_20261013/lfm_normal_compensation_after_cw/compensated/shape_correction_candidate.mat` | `models/dual_lo_lfm_compensation.mat` |

原分离式校正寄存器硬件的板级自测，以及旧版工具生成的链接脚本，不属于当前紧凑波形硬件的生产源集；保留在历史来源中，未迁入当前源目录。新 PS 构建应由 Vitis 2025.2 当前 XSA 生成链接脚本。

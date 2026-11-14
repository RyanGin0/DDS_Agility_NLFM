# MATLAB 配套 BIT 的 FPGA 源码基线

本分支保留与已提供 BIT 相对应的 FPGA 源码，并记录来源；它不声称 DAC0 的板级触发问题已经解决。

- FPGA 源码位于本分支 `waveform_generator/fpga/`。
- Linux 原始源码提交：`3cbcbad5678f50b520faeed7a46836ea0ced6a20`。这是 Linux 本地仓库的提交，不是本 GitHub 仓库的提交。
- 本 GitHub 仓库中此前导入该源码的提交为 `ebec94797a1c4e1efd1630122e2173a194d3f1f3`。基于本文件创建分支前，已对下列 21 个 FPGA 构建输入逐项比较 Git blob，全部一致。
- Linux 原始提交的 `git archive` 和留存源码归档 SHA-256 均为 `ea4ca64655cbfb6f8f83475b566a2a799b38235773691bc8e5507a0180ce5dff`；归档内 228 个文件与本机源码快照逐项一致。
- `waveform_generator.bit` SHA-256：`32201aace3061bc4164c0d1894396c5bfac6a3a191d2bcef15578a9141621baa`。
- `waveform_generator.xsa` SHA-256：`535df2b779596c23f3bfe542a3072b9c176cc90d510d6d54aad608e9249b3b7f`。XSA 内嵌 BIT 与上述独立 BIT 的 SHA-256 一致。
- 导出所用布线检查点 SHA-256：`730e6512c4e620df569b05089a50bded75716235950d5d6044626004e8b3390e`；工具版本 Vivado/Vitis 2025.2，波形时钟 400 MHz，DAC 6.4 GS/s。
- 本分支提交源码和此追溯记录，不包含 BIT、XSA、DCP 或 BOOT.BIN 二进制文件。BIT/XSA 是依据本机留存文件核验的。
- Windows MATLAB 提交 `b46dd8cb93a3b3f4b7a9c34380fbc03fc5e19964` 与目标 PS build ID `0x187D9B3C` 由用户提供，尚未取得其源码和构建记录，因此未验证 MATLAB → PS ELF → BOOT.BIN 的完整绑定。不要把本分支现有 PS 源码直接认定为该目标固件；同一次本机旧构建记录的 PS build ID 是 `0x91124237`。
- 布线检查点记录 WNS −0.031 ns，setup 未完全收敛；该数字不是本次重新运行的实现结果。DAC0 故障在离线数字仿真中未复现，RFDC 模拟和实际硬件仍需核查。

## 已核验 FPGA 输入 SHA-256

路径相对于 `waveform_generator/`。

| 文件 | SHA-256 |
|---|---|
| `fpga/board/create_waveform_system.tcl` | `2090b5cc95d2d86c21b02da2e1b4651fd34454bc72c7b5299dee90f026731ea5` |
| `fpga/constraints/board_pins.xdc` | `ff9d895f34073823121d705a42421a0c90fb5a817629931b42a692334b88c9f4` |
| `fpga/constraints/debug_status_cdc.xdc` | `27c151243c5129fc9c41691c2460b775c65b8330c47ca8f37a866a252eccb23a` |
| `fpga/constraints/external_trigger_cdc.xdc` | `dddcf107da215ee3d194fb7f0479c185059c82ff92fc534c8290b3cd3aec22fd` |
| `fpga/constraints/pl_reference_clock.xdc` | `1334b271ed22cf2ca035a9fdd3f025742ceb9ba8b2083f1120b3c42508ffb6d3` |
| `fpga/ip/dds_sine_generator_config.json` | `2bc3dac52dacd19054e581da487dbaca9a16eb47b67939484d4e7a0780ee0b57` |
| `fpga/rtl/clock_domain_session.sv` | `b68b7438f421c173df91664c1f9cce9a8aee93a060ac6aea88f055048a0e4e53` |
| `fpga/rtl/cw_hop_controller.sv` | `d5cdb73675b4a9be3b5b1432e4fe15a9dc8b3e162fe8992946fa85fb54a52f8a` |
| `fpga/rtl/dac_stream_fanout.sv` | `0f6e515d85fafc5004827262f5816d90a6c81f000beab407b24cdc194c8a256f` |
| `fpga/rtl/differential_clock_buffer.v` | `7f6377da9eed38a259f9628b7c0eb0d1d4ebeb02af1ce8894924ebf1e13bf464` |
| `fpga/rtl/parallel_phase_generator.sv` | `50c9664cb1d0aea03c195368d3982b41a280088787faadf25fc7d3dc37b74f05` |
| `fpga/rtl/rf_envelope_gpio.sv` | `d0d3c29cbf9c302df552578ab5c986e3a07d4ab251907026c4acad8a079807b6` |
| `fpga/rtl/rf_trigger_gpio_adapter.v` | `1ba3468ceb7be895317d803c1a09f1c178062d9d70c1b7ff32d21e13ec9079ff` |
| `fpga/rtl/rfdc_sysref_bridge.v` | `b4dde2ef5851732eda0faea33c7ce48d4d0cc887bf4d8c314a6c9f820b8fefc7` |
| `fpga/rtl/supervisor_debug_signals.v` | `4ef506aaf4d48409112cc8087163ec85227429e27e891077e2bf4dbd181b33f7` |
| `fpga/rtl/system_status_monitor.v` | `20e50df6c1b91cb6a044b4eb890f5209aa83162fa8f8555aa3df7b7512e62eaa` |
| `fpga/rtl/waveform_axi_adapter.v` | `ebd041ea23c56e9f57d676b591e3367d3a6a2f2f8accadad7e398ceaffe4f148` |
| `fpga/rtl/waveform_axi_registers.sv` | `916c594ab6f401b9277f9e22259a31653de4178340180c4f49f20584cadc951c` |
| `fpga/rtl/waveform_command_decoder.sv` | `21d17ffd73117e5a6d635b48db6d626d052658e1c23e4a6717bdd84a5a89d9c8` |
| `fpga/rtl/waveform_engine.sv` | `33deee8a3f9f7ac5f0126d284f534fd7291380b8059e3b6398d22bcc307adef0` |
| `fpga/rtl/waveform_generator_top.v` | `eb8e2bde743f3775e49db29a7548866026405a06e63344be97c5496d0416d4b5` |

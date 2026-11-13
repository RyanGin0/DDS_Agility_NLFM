# DDS_Agility_NLFM

## 2026-11-13 阶段性集成

Verilog/SystemVerilog、Vitis C 和 MATLAB 控制界面已集中审阅。当前交付是**离线审阅与回归后的源码阶段，不是新固件或板级验收版**。

- 当前 MATLAB 界面：根目录 `open_lab.m`，或 Windows `start_lab.cmd`。打开和预览不连接硬件，不自动启动输出。
- `app/`：当前 GUI、主机协议、编译器、资源和 Python 运行时。
- `waveform_generator/fpga/`：15 个 RTL 文件、16 个模块，板级约束、DDS 配置和 BD 重建脚本。
- `waveform_generator/processor/src/`：Vitis/A53 TCP 服务、协议、邮箱及波形状态机。
- `waveform_generator/python/`：旧测试入口的兼容桥，实际只使用 `app/source/python/waveform_compiler` 一份编译器。
- `tests/`、`waveform_generator/tests/`：主机、原生 C、模块级及集成仿真测试。

保持 Vivado/Vitis **2025.2**、**xczu47dr-ffve1156-2-e**、波形时钟 **400 MHz**、DAC **6.4 GS/s**、**16 samples/word**。支持 CW/LFM、补偿 LFM、二次 NLFM 和最多 256 点 CW 码流/随机捷变频；波形组 AGILE 已移除。

审阅与测试记录：

- [阶段性结果及未关闭门禁](docs/INTEGRATION_REVIEW.md)
- [逐 FPGA 模块审阅](waveform_generator/docs/RTL_MODULE_AUDIT.md)
- [Vitis/通信协议审阅](waveform_generator/docs/PROCESSOR_PROTOCOL_AUDIT.md)
- [MATLAB/主机测试与完整源码清单](audit/README.md)
- [实施范围及分支来源](docs/INTEGRATION_PLAN.md)

主要修复包括 RTL 配置边界、TCP 发送失败后的对象生命周期、STOP 的 epoch/所有权、非法协议帧校验及未知命令结果的防重放。完整通过项与限制以各报告为准，不把 mock、数字仿真或历史报告等同于实际网络、RFDC 或模拟 RF 验收。

`app/config/firmware_capabilities.json` 的 `0x187D9B3C` 是历史配置中的 PS build ID，仅用于既有设备身份检查。本次没有生成匹配的新 BIT/XSA/ELF/BOOT.BIN，没有烧录、连接或启动板卡。修改后的源码必须重新构建并完成身份绑定与板测，才能作为新固件交付。

[FPGA 基线追溯](waveform_generator/docs/MATLAB_BITSTREAM_BASELINE.md)记录历史 BIT/XSA 的 SHA-256；旧实现 WNS **−0.031 ns**，setup 尚未完全收敛，本次离线功能通过不关闭此门禁。

`waveform_generator/matlab/` 保留不同接口的历史分析、校正与回归代码，不是当前 GUI 的运行路径；不要与 `app/source/matlab` 随意同时 `genpath`。旧 CW 交易 mock 未模拟当前 neutral LOAD，不能证明当前主机到 RTL 的兼容性。`waveform_generator/start_waveform_control.m` 已转到根目录当前界面。

原迁移 ZIP、SHA256SUMS、HANDOFF 和 implementation reports 保留供追溯，不能代表修改后源码的固件或验收结果。

## 以下为原 main 的历史说明（2026-10-16）

当前 Linux 工程源代码位于 [waveform_generator/](waveform_generator/)，文件、模块和构建入口均按功能命名。Vivado/Vitis 2025.2，器件 xczu47dr-ffve1156-2-e，波形时钟 400 MHz。

- 普通 CW、LFM、补偿 LFM、二次 NLFM；MATLAB 配置 PRI 和可调脉宽，DAC0/DAC1 对应 RF 有效包络。
- 最多 256 点 CW 捷变频：码流循环或带种子的随机模式，外触发推进，触发间保持 CW；原波形组捷变已移除。
- [工程与构建入口](waveform_generator/README.md)、[功能说明](waveform_generator/docs/CURRENT_FUNCTIONS.md)、[命名依据](waveform_generator/docs/NAMING_GUIDE.md)。
- [本次收尾记录](waveform_generator/docs/BUILD_ACCEPTANCE.md)、[原生报告](waveform_generator/reports/accepted_implementation/)、[检查点与校验清单](waveform_generator/delivery/accepted_implementation.json)。

2026-10-16 保留用户认可的实现：WNS **−0.031 ns**、TNS **−3.455 ns**，setup 尚未完全收敛；hold、脉宽和 bus skew 检查通过，数字功能回归通过。本版没有新 bitstream 配套交付，未烧录、未进行板上 RF 验收。大型 routed DCP 与完整构建日志保留在原 Linux 构建目录，仓库中记录路径及 SHA-256。

此前的 `DDS_Agility_NLFM_minimal_20261015_122831.zip` 和 `SHA256SUMS.txt` 保留作迁移历史；其中的固件不代表当前新源码。新工程使用上面的源码目录；历史迁移步骤见 [HANDOFF.md](HANDOFF.md) 后续历史部分。

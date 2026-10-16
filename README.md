# DDS_Agility_NLFM

当前 Linux 工程源代码位于 [waveform_generator/](waveform_generator/)，文件、模块和构建入口均按功能命名。Vivado/Vitis 2025.2，器件 xczu47dr-ffve1156-2-e，波形时钟 400 MHz。

- 普通 CW、LFM、补偿 LFM、二次 NLFM；MATLAB 配置 PRI 和可调脉宽，DAC0/DAC1 对应 RF 有效包络。
- 最多 256 点 CW 捷变频：码流循环或带种子的随机模式，外触发推进，触发间保持 CW；原波形组捷变已移除。
- [工程与构建入口](waveform_generator/README.md)、[功能说明](waveform_generator/docs/CURRENT_FUNCTIONS.md)、[命名依据](waveform_generator/docs/NAMING_GUIDE.md)。
- [本次收尾记录](waveform_generator/docs/BUILD_ACCEPTANCE.md)、[原生报告](waveform_generator/reports/accepted_implementation/)、[检查点与校验清单](waveform_generator/delivery/accepted_implementation.json)。

2026-10-16 保留用户认可的实现：WNS **−0.031 ns**、TNS **−3.455 ns**，setup 尚未完全收敛；hold、脉宽和 bus skew 检查通过，数字功能回归通过。本版没有新 bitstream 配套交付，未烧录、未进行板上 RF 验收。大型 routed DCP 与完整构建日志保留在原 Linux 构建目录，仓库中记录路径及 SHA-256。

此前的 `DDS_Agility_NLFM_minimal_20261015_122831.zip` 和 `SHA256SUMS.txt` 保留作迁移历史；其中的固件不代表当前新源码。新工程使用上面的源码目录；历史迁移步骤见 [HANDOFF.md](HANDOFF.md) 后续历史部分。

# FPGA 与处理器

Vivado/Vitis 2025.2，器件 `xczu47dr-ffve1156-2-e`。波形逻辑每个 400 MHz 时钟周期处理 16 个样本，DAC 采样率为 6.4 GS/s。

| 查找内容 | 入口 |
|---|---|
| 波形模式、DAC0/DAC1 包络和 GPIO 触发 | [功能和输出映射](docs/CURRENT_FUNCTIONS.md) |
| 板级连接、RTL、引脚与时钟 | [BD 重建 Tcl](fpga/board/create_waveform_system.tcl)、[RTL](fpga/rtl/)、[约束](fpga/constraints/) |
| PS 启动、TCP 服务、命令寄存器 | [启动程序](processor/src/waveform_server_main.c)、[TCP 服务](processor/src/waveform_tcp_server.c)、[邮箱定义](processor/src/waveform_mailbox_registers.h) |
| 创建工程、综合布线、导出 XSA 和构建 ELF | [仓库构建说明](../README.md)、[构建工具](tools/) |
| 离线验证 | [Windows RTL 仿真](tools/verify_fpga_modules.ps1)、[原生 C 与协议向量](tools/verify_processor.py)、[回归用例](tests/) |

上位机从 [MATLAB/open_lab.m](../MATLAB/open_lab.m) 启动。[FPGA/python](python/waveform_compiler/__init__.py) 供旧测试导入同一份 [Python 波形编译器](../MATLAB/app/source/python/waveform_compiler/)。

## 历史记录

- 2026-10-16 的布线结果给出了 setup、hold、CDC 和实板验证范围。[实现记录](docs/BUILD_ACCEPTANCE.md)
- 已交付 BIT/XSA 与导入源码的对应关系可按文件哈希核对。[BIT 基线](docs/MATLAB_BITSTREAM_BASELINE.md)
- 2026-11-13 的 RTL 和处理器审阅分别记录了各模块的覆盖、故障复现和实测范围。[RTL 审阅](docs/RTL_MODULE_AUDIT.md)、[PS 与协议审阅](docs/PROCESSOR_PROTOCOL_AUDIT.md)
- 旧文件名、迁移时的路径与哈希保存在[迁移映射](rename_map.json)。后续源码修复及验证见[2026-11-16 审阅记录](../audit/SOURCE_REVIEW_20261116.md)。

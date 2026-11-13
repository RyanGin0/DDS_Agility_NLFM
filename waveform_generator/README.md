# RF 波形与捷变频发生系统

**首次下载请先看仓库根目录的 [完整构建与本地复现步骤](../README.md#下载后从哪里开始)。** 其中区分工程生成、综合/实现、数值时序门禁、BIT/XSA、Vitis 与离线回归，并提供 Windows/Linux 命令和实际验证范围。当前源码不是已完成硬件验收的固件发布。

当前开发源目录是本目录，工程统一命名为 `waveform_generator`。硬件顶层为 `waveform_generator_top`，BD 为 `waveform_system`。源文件按职责命名；日期和构建轮次仅用于外部构建目录、日志及结果记录。

- `fpga/`：RTL、引脚/时钟/CDC 约束、BD 重建脚本、DDS 配置。
- `processor/src/`：A53 波形服务、TCP 协议、硬件邮箱、启动身份和校正管理。
- `matlab/`：保留的历史分析/校正/回归实现，不是当前 GUI 路径；当前入口为仓库根目录 `open_lab.m`。
- `python/waveform_compiler/`：兼容导入入口，实际编译器统一为 `../app/source/python/waveform_compiler/`；生成 FPGA 波形计划，不连接设备。
- `models/dual_lo_lfm_compensation.mat`：保留原始内容的双 LO 实测补偿模型。
- `tools/`、`tests/`：工程重建、综合布线与已有功能的回归验证。

[命名依据及新旧源文件对照](docs/NAMING_GUIDE.md)、[功能范围](docs/CURRENT_FUNCTIONS.md)。旧 `../project` 与历史构建保留用于追溯。

在 MATLAB 中运行 `start_waveform_control.m` 可打开主界面；打开及预览不会连接板卡。普通 CW/LFM/补偿 LFM/二次 NLFM 使用 MATLAB 下发的 PRI 和脉宽；256 点 CW 跳频支持码流与带种子的随机模式，每个有效外触发推进一次，触发间保持当前 CW。原波形组捷变已删除。

使用 Vivado 2025.2、`xczu47dr-ffve1156-2-e`，波形时钟 400 MHz，16 samples/word。只生成工程时使用 `tools/create_vivado_project.tcl`；综合/布线使用 `tools/build_vivado.tcl`。两者的唯一参数都是全新绝对输出目录，不能共用同一个已生成目录。后者输出原生时序、DRC、CDC 和触发链报告及 routed DCP，不自动生成或下载 bitstream。数值时序验收入口为 `tools/check_routed_timing.py --route OUTPUT/route_01 --output OUTPUT/timing_gate.json`，实现结束不等于时序闭合。

PS Linux 构建入口为 `bash tools/build_processor.sh HARDWARE_XSA FRESH_OUTPUT [MatchingCandidate|PlatformProbe]`，Windows 入口为 `tools/build_processor.ps1`，内部使用 Vitis 2025.2。默认要求 XSA 含匹配 bitstream；`PlatformProbe` 仅验证平台及软件构建，不能视为配套部署交付。链接脚本由当前 XSA 生成，再保留启动身份页和校验 ARM 栈；不使用旧工具生成的链接脚本。不自动生成 BOOT.BIN。

当前离线验证命令与工作目录以[根 README](../README.md#4-不接板卡的本地回归)为准：原生 C 使用 `tools/verify_processor.py`，Windows FPGA 12 模块 bench 使用 `tools/verify_fpga_modules.ps1` 并自动生成 AMD 原生 DDS 行为模型。旧 `tests/matlab` 和 `tools/verify_fpga.py` 保留历史用途，不替代当前 GUI 的两组 `../tests/test_host_*.m` 测试。

## 以下为 2026-10-16 的历史构建记录

本次工作输出在 `/home/ryangin/projects/DDS_Agility_NLFM/build/semantic_names_20261016_01/`，构建状态见其中 `build_state.json`。最终 STA 结果和交付阶段以该目录最终报告为准。`delivery/active_software.json` 和 `pending_frequency_hopping.json` 是历史硬件身份绑定，保留用于设备识别；新工程未烧录，不能把历史绑定当作本次构建结果。

本版已按用户认可的当前时序收尾：400 MHz，WNS −0.031 ns（setup 尚未完全收敛）；hold、脉宽及 bus skew 通过，功能回归通过。详见 [收尾记录](docs/BUILD_ACCEPTANCE.md)、[检查点及证据清单](delivery/accepted_implementation.json) 和 `reports/accepted_implementation/`。当前任务的 Vivado 会话已关闭，停止后续优化。

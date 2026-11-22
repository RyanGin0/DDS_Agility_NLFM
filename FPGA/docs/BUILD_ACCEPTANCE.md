# 2026-10-16 实现收尾记录

本记录对应 2026-10-16 保留的布线检查点。用户接受了下列负 setup 裕量，两个以正裕量为门限的检查均退出 1。报告和任务状态保留在仓库中。[实现清单](../delivery/accepted_implementation.json)、[原生报告](../reports/accepted_implementation/)

| 检查 | 最终结果 |
|---|---|
| 波形时钟 | 400 MHz / 2.500 ns，约束未放宽 |
| Setup | WNS −0.031 ns，TNS −3.455 ns，304 个违例端点；用户接受，未完全收敛 |
| Hold | WHS +0.001 ns，THS 0，0 个违例端点 |
| 脉宽检查 | +0.250 ns，0 个违例端点 |
| Bus skew | 4 条均通过，最差裕量 +2.068 ns |
| 布线 | Fully Routed，249726 个可布线网络均完成，0 个布线错误 |

所选检查点 `waveform_generator_routed.dcp` 来源于 `physical_01/routed.dcp`，SHA-256 为 `730e6512c4e620df569b05089a50bded75716235950d5d6044626004e8b3390e`。原 XPR 的初次布线 WNS 为 −0.070 ns。

功能验证通过：21 项 Python、16 项 MATLAB、4 套原生 C、4 套含 AMD DDS 模型的 FPGA 仿真；995064 个有效 DAC 字与基线逐周期一致；1002000 次随机跳频验证通过。15 个生产 C 文件使用新 XSA/BSP 完成原生编译链接（PlatformProbe）。命名审计确认 BD 连线、地址和 IP 配置保持一致，DDS 103 项参数一致，综合闭包没有旧源文件依赖。

该实现简化了寄存器使能、裁剪单配置热缓存并调整启动系数存储映射，保持 PRI、RF 包络和触发延迟。波形核心 OOC 资源为 LUT 114372 / FF 169897 / BRAM 146 / DSP 72，移除波形组后的同口径基线为 125120 / 196161 / 221 / 72。

原生报告保留 37 条 DRC Warning（无 Error/Critical Warning）、15 条 methodology Warning、18 条与基线集合一致的 CDC Critical；CDC 未宣称清零。外部 PL_SYSREF_P 输入及 trigger1 输出延迟覆盖仍不完整。三级触发同步链布线检查通过，实板输入脉宽、MTBF 和模拟链路延迟未在此验收。

当日构建和处理器编译退出 0。PS ELF 用于 PlatformProbe，未生成新 BIT，未进行 JTAG、烧录或板级 RF 测量。迁移包记录来源提交 `ed2629ac229fc8ca15058295fa71ddc64bcec64b`，另含未提交修改。[迁移来源](../delivery/source_provenance.json)、[路径和哈希对照](../rename_map.json)

# 当前工程收尾记录

用户于 2026-10-16 明确要求：“当前时序可以了，保留并收尾，提交git即可。” 本版据此保留，停止进一步优化；原 setup 正裕量目标尚未达到。

| 检查 | 最终结果 |
|---|---|
| 波形时钟 | 400 MHz / 2.500 ns，约束未放宽 |
| Setup | WNS −0.031 ns，TNS −3.455 ns，304 个违例端点；用户接受，未完全收敛 |
| Hold | WHS +0.001 ns，THS 0，0 个违例端点 |
| 脉宽检查 | +0.250 ns，0 个违例端点 |
| Bus skew | 4 条均通过，最差裕量 +2.068 ns |
| 布线 | Fully Routed，249726 个可布线网络均完成，0 个布线错误 |

保留的权威检查点为 `/home/ryangin/projects/DDS_Agility_NLFM/build/semantic_names_20261016_01/waveform_generator_routed.dcp`，SHA-256 `730e6512c4e620df569b05089a50bded75716235950d5d6044626004e8b3390e`。在 Vivado 中执行 `source /home/ryangin/projects/DDS_Agility_NLFM/build/semantic_names_20261016_01/open_accepted_design.tcl` 可打开。来源为 `physical_01/routed.dcp`；原 XPR 中初次布线为 WNS −0.070 ns，最终结果以这里单独保留的优化后 DCP 为准。

功能验证通过：21 项 Python、16 项 MATLAB、4 套原生 C、4 套含 AMD DDS 模型的 FPGA 仿真；995064 个有效 DAC 字与基线逐周期一致；1002000 次随机跳频验证通过。15 个生产 C 文件使用新 XSA/BSP 完成原生编译链接（PlatformProbe）。命名审计确认 BD 连线、地址和 IP 配置保持一致，DDS 103 项参数一致，综合闭包没有旧源文件依赖。

当前保留的优化为命令有效沿不变的寄存器使能简化、单配置热缓存裁剪与启动系数存储映射调整。未改变 PRI、RF 包络、触发及波形的周期延迟，未降低时钟频率、增加时序例外或应用备选 RTL。波形核心 OOC 资源为 LUT 114372 / FF 169897 / BRAM 146 / DSP 72；移除波形组后的同口径基线为 125120 / 196161 / 221 / 72。

原生报告保留 37 条 DRC Warning（无 Error/Critical Warning）、15 条 methodology Warning、18 条与基线集合一致的 CDC Critical；CDC 未宣称清零。外部 PL_SYSREF_P 输入及 trigger1 输出延迟覆盖仍不完整。三级触发同步链布线检查通过，实板输入脉宽、MTBF 和模拟链路延迟未在此验收。

原正 setup 门禁的两个检查任务退出码均为 1，原因是负 setup；原始状态与日志原样保留。本次收尾依据用户最新接受指令另行记录，不改写门禁结果。构建及处理器编译任务退出 0；当前任务创建的两个 Vivado 会话已关闭，备选构建未启动。

本版没有生成新 bitstream，PS ELF 为 PlatformProbe 编译验证；未烧录、未启动板上 RF、未改写历史 active/pending 身份绑定，JTAG 仍按用户要求留空。完整构建与任务日志保留于 `/home/ryangin/projects/DDS_Agility_NLFM/build/semantic_names_20261016_01`；仓库内 `reports/accepted_implementation/` 保存所选实现的原生报告、检查摘要与校验清单。

迁移包没有 `.git` 元数据，仅记录原来源 HEAD `ed2629ac229fc8ca15058295fa71ddc64bcec64b`，且包含原工作区未提交修改。当前规范化工程在本目录建立独立本地 Git 仓库，配置已核实的来源 `https://github.com/RyanGin0/DDS_Agility_NLFM.git`，不伪造祖先关系，也不推送远端。旧工程及迁移包继续保留；新旧文件映射见 `rename_map.json`。

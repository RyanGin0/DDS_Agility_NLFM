# 阶段性信号发生系统集成审阅

日期：2026-11-13。交付范围：集中源码、复现缺陷、最小修复、离线模块/跨层测试和主分支集成。**没有连接、烧录或启动硬件；不是“所有情况绝对无误”的证明。**

## 分支与集成选择

审阅开始时全部远端分支为：

| 分支 | 提交 | 处理 |
|---|---|---|
| main | ebec94797a1c4e1efd1630122e2173a194d3f1f3 | 保留 FPGA、Vitis、原有回归与历史来源 |
| codex/fpga-bit-32201aac-20261113 | 1a7deb73a61d2bafa87904156fc58c35004f6344 | 比 main 仅新增 FPGA/BIT 追溯文档，RTL/C 相同 |
| codex/release-20261110 | 7a33d72897ca40339ebb9e049dd3447ba531d6d3 | 独立历史，作为当前 MATLAB GUI 与 host 实现 |

没有将无共同祖先的 release 机械覆盖到 main。合并树保留原 main/FPGA/GUI 三个来源和历史报告；用户原目录及其中未提交修改未被改写。所有工作在新隔离目录进行。

运行入口统一为根目录 `open_lab.m`。`waveform_generator/start_waveform_control.m` 转到同一入口。GUI 与 FPGA fixtures 统一使用 `app/source/python/waveform_compiler`；旧 Python 路径仅作兼容桥，删除4份重复实现，两个入口的 CW/LFM/NLFM 数据包逐字节一致。

## 实际修复

1. **FPGA 配置边界**：opcode12 曾接受 enable=0、无效 tail、保留位和超 PRI 几何。先用独立 bench 复现，再在冷配置状态中拒绝非法输入，以37位计算防止32位回绕；没有改变正常触发/数据路径的流水级。
2. **TCP fatal-write 生命周期**：tcp_write 非 ERR_MEM 错误引发 abort 后，旧代码继续减缓冲区长度并 memmove，实测访问冲突。现在立即结束处理，并使相应 lwIP 回调返回 ERR_ABRT。
3. **STOP 所有权**：错误 epoch 或已完成 STOP 的历史重放曾提前解除 CW 所有权。现在只有新且被接受的 STOP 才转移所有权；补测拒绝、重放和真正新 STOP。
4. **主机非法帧**：Python schema3 解码补充 header/status、PLN1/schema、表 CRC、LUT 长度/CRC 检查，拒绝重新计算外层 CRC 的非法内容。
5. **未知命令结果**：MATLAB CWQ2 收到错误类型/长度/脏状态 ACK 后进入 unknown，禁止再次 START；允许查询和显式 STOP 恢复，不盲目重发变更。

安全清理：删除顶层32条未使用 wire 和6条悬空 assign，真实 BD 实例与实际 LMK/MISO 连接保持不变；保留必要 IPI 包装层，不把兼容端口误当冗余硬件删除。

## 验证结果

| 层级 | 实际执行结果 | 不能代表什么 |
|---|---|---|
| FPGA | 12个 behavioral bench 全通过，覆盖15份RTL定义的16个模块中可独立仿真的模块及AXI集成；顶层另作语法和连接静态审阅 | 不代表完整RFDC/PS板级展开、实现时序或真实RF |
| 相位/包络/跳频 | 相位6,535,712值；RF包络1,364,514检查；CW集成491,272检查；随机跳频1,002,000次 | 不是模拟输出精度或物理外触发验收 |
| 原生 C | 45次最终调用通过：原始协议/HAL/TCP、boot epoch、4种fatal-write、完整流压力及35个主机向量 | mock lwIP/MMIO，不是XSA/BSP目标ELF构建 |
| TCP压力 | 926,089检查，100次最大524,288字节传输/重连、1000畸形头、分包粘包/背压/超时，最终PCB/pbuf为0 | 不代表实际PHY/GEM吞吐或硬件通信 |
| 跨语言 | 3个合法schema3帧接受、21个非法变体拒绝且不BEGIN/PUBLISH；11个CWQ2真实主机封装通过C校验；另以真实host payload走LOAD_APPLY与邮箱模型 | CWQ2封装校验不等于物理完整编程会话 |
| Python | 原21项、新协议8项、集成入口/身份标识3项，合计32项通过 | 不代表设备实测 |
| MATLAB | 最终集成目录14项命名测试通过，0失败、0未完成；另有CW/LFM/NLFM/HOP及全带RF NLFM离线自检通过 | GUI视觉、所有模型及实际仪器未全部验收 |

最终集成目录第一次启动曾遇 MathWorks 服务错误5202；随后同一 R2026b（26.2.0.3386108）正常启动并完成14项测试，耗时24.77秒，退出码0，未改登录、许可或权限。最终日志为 `audit/matlab_integrated_retry.log`，未执行的首次启动不计入通过数。

源码审查另覆盖97份当前 MATLAB 和5份当前 Python，Code Analyzer/AST 无解析错误。告警和模块清单在 [host报告](../audit/README.md)。独立最终审阅未发现阻止本源码阶段合并的代码缺陷，并独立复跑了原21项、新协议8项和当时的2项入口测试。

证据：

- [FPGA逐模块清单](../waveform_generator/docs/RTL_MODULE_AUDIT.md)
- [处理器逐组审阅及协议契约](../waveform_generator/docs/PROCESSOR_PROTOCOL_AUDIT.md)
- [本次RTL机器清单与12份日志](../waveform_generator/reports/integration_review_20261113/rtl_verification.json)
- [本次C机器清单与45份日志](../waveform_generator/reports/integration_review_20261113/processor_verification.json)
- [MATLAB/Python前后回归、帧序列和来源清单](../audit/README.md)

## 分层契约

ABI ID `0x56313038`，compact version `0x00030003`，每profile128段、总256段，CWQ2点/码表各256。主机、C和RTL约束一致。历史advanced version `0x00030001` 与512/4096容量不是当前compact能力。

PL的 `0x43575132` 是CWQ2能力标识，不是PS软件build。`0x187D9B3C` 仅保留为已有设备的历史预期PS身份；capabilities的build_status已改为 `HISTORICAL_IDENTITY_REBUILD_REQUIRED`，不再把历史“匹配构建通过”标签当作本源码的新证据。HELLO本身不能证明BIT、XSA、ELF和BOOT.BIN配套。

## 有意保留的历史代码

旧 `waveform_generator/matlab` 中30份文件与当前实现文本相同、12份同名但接口/行为不同、49份独有。当前GUI不把该树加入运行路径。保留其分析/校正及历史回归用途，不盲删private helper或用model-only新API替换旧UI的save/load/compare等接口。

旧 correction controller/selftest 等是历史兼容/诊断库，未当作compact生产功能。部分legacy_quality逻辑可被综合常量剪枝，但删除其端口涉及BD/HAL契约，需要独立回归。本次没有声称“所有历史代码均已删除”或“所有历史路径均被动态验收”。

## 尚未关闭的交付门禁

1. 用本次修改后的RTL重新综合、布局布线，并验证setup/hold、CDC、bus skew、MTS/SYSREF。历史WNS −0.031 ns尚未setup闭合，不能沿用为本次新结果。
2. 展开完整生成BD/RFDC系统，导出新XSA；构建配套Vitis ELF、启动身份与BOOT.BIN，记录每件SHA-256及build ID。
3. 在另行明确授权的硬件阶段验证HELLO/停止/触发、DAC0/1包络、双通道普通/跳频切换、实际PHY通信及RF质量。之前的DAC0板级触发问题未在本次物理复测。

这些是后续硬件交付条件，不以离线通过替代。

## 复现入口

从仓库根目录执行：

```powershell
app/runtime/python/python.exe -m unittest discover -s tests -v
$env:PYTHONPATH=(Resolve-Path waveform_generator/python).Path
app/runtime/python/python.exe -m unittest discover -s waveform_generator/tests/python -v
app/runtime/python/python.exe waveform_generator/tools/verify_processor.py NEW_OUTPUT --cc GCC_PATH --vectors audit/vectors
waveform_generator/tools/verify_fpga_modules.ps1 -Vivado VIVADO_2025_2_PATH -Python app/runtime/python/python.exe -OutputDirectory NEW_RTL_OUTPUT
```

MATLAB：`r=runtests({'tests/test_host_transport.m','tests/test_host_lifecycle.m'}); assertSuccess(r);`。所有输出目录须新建，避免把旧日志当本次成功。完整目标工程构建仍使用 `waveform_generator/tools/build_vivado.tcl` 和 `build_processor.py/sh` 的契约。

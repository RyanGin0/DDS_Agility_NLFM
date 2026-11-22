# 2026-11-13 源码集成记录

当日合入三个来源，保留各自的 Git 历史。此记录中的测试数字属于目录拆分前的源码，现行入口见[仓库首页](../README.md)。

| 来源 | 当时的提交 | 内容 |
|---|---|---|
| main | `ebec94797a1c4e1efd1630122e2173a194d3f1f3` | FPGA、PS 和回归 |
| FPGA 追溯分支 | `1a7deb73a61d2bafa87904156fc58c35004f6344` | 原有硬件产物的来源 |
| MATLAB release 分支 | `7a33d72897ca40339ebb9e049dd3447ba531d6d3` | GUI、主机传输与打包的 Python |

## 修复与接口

- PL 拒绝 opcode 12 中无效的 enable、tail、保留位和超 PRI 几何；以 37 位计算边界，保持有效触发流水级。
- PS 在 lwIP fatal-write 后中止处理并返回 ERR_ABRT。错误 epoch 和已完成 STOP 的重放均保留 CW 所有权。
- Python schema3 解码检查 header、PLN1/schema、表和 LUT 的 CRC。MATLAB 对不可确认的 CWQ2 回复保留 unknown，允许查询或显式 STOP，阻止重复 START。
- 两条 Python 导入路径共用一份编译器，CW/LFM/NLFM 的包逐字节相同。后续目录拆分移除了旧 MATLAB 树。

## 当时的验证

| 层级 | 结果 | 证据 |
|---|---|---|
| RTL | 12 个 behavioral bench 通过，含相位、包络、跳频及 AXI 集成 | [逐模块审阅](../FPGA/docs/RTL_MODULE_AUDIT.md)、[机器清单与日志](../FPGA/reports/integration_review_20261113/rtl_verification.json) |
| PS / 主机帧 | 45 次原生 C 调用通过，覆盖分包、背压、超时、合法与非法帧。使用 mock lwIP/MMIO。 | [处理器契约](../FPGA/docs/PROCESSOR_PROTOCOL_AUDIT.md)、[机器清单](../FPGA/reports/integration_review_20261113/processor_verification.json) |
| Python / MATLAB | 32 项 Python 和 14 项 MATLAB 测试通过，完成五类波形离线编译。MATLAB 首次因服务错误 5202 未启动，重试后退出码 0。 | [主机审阅与验证记录](../audit/README.md) |

本轮未运行完整布局布线、时序/CDC/MTS 签核、配套固件构建或板测。后续桌面实现的实测结果另见[2026-11-14 构建记录](../audit/DESKTOP_BUILD_20261114.md)。当前选择的 PS build ID 由[固件配置](../MATLAB/app/config/firmware_capabilities.json)决定，HELLO 仅验证 PS 身份和协议。

逐项计数、原测试环境和目录拆分前的复现命令可查[历史全文](https://github.com/RyanGin0/DDS_Agility_NLFM/blob/6f5ece58ffdb1b33ae3b7c6cfa38481738325160/docs/INTEGRATION_REVIEW.md)。

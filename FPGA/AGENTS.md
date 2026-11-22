# FPGA / PS 子目录规则

合并按[仓库规则](../AGENTS.md)执行。向用户报告当前 PR 和完整 head SHA、审阅及验证结果后，须取得本次明确确认。

## 设计和构建

- 从本目录相对定位源码。Vivado/Vitis 2025.2，器件 `xczu47dr-ffve1156-2-e`，工程 `waveform_generator`，顶层 `waveform_generator_top`，BD `waveform_system`。目录与工具见 [README](README.md)。
- 保持 400 MHz、6.4 GS/s 和 16 samples/word。时序修复必须保持触发和波形延迟，禁止降频或放宽时序例外以取得正裕量。
- 源文件、模块和 BD 实例按功能命名；重命名时同步调用、XDC 层级、构建入口和测试。保留厂商 IP 标识、物理引脚名及已发布协议和校准格式。日期和构建轮次用于输出目录、日志和结果。
- 维护普通波形的 PRI/脉宽和通道包络，以及 CW 码流/随机跳频的频点和触发约定。[功能和输出映射](docs/CURRENT_FUNCTIONS.md)

## 验证和设备

- RTL 先测模块，再测连接、跨时钟复位、背压、状态所有权及主机/PS/PL 协议。分别报告工程创建、综合、实现时序和 CDC、BIT/XSA、ELF、BOOT.BIN、烧录与板级 RF 验收。
- 按实际工具和环境运行任务，使用全新输出目录，记录命令、退出码及日志。仅关闭本任务启动的会话。缺少环境或未执行的检查标为 `NOT_RUN`。
- 板卡连接、启动、烧录及改写 active/pending 软件绑定均需当前任务明确授权。
- 保留历史工程、迁移包、交付绑定及原始报告；新产物单独存放。提交可追溯的摘要和哈希，旧数据按其构建来源解释。[历史实现记录](docs/BUILD_ACCEPTANCE.md)

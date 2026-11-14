# FPGA / PS 子目录规则

本文件补充根目录 `../AGENTS.md`。**所有检查通过后仍必须取得用户针对当前 PR/head 的明确确认，才能合并；本目录的技术要求不能代替合并授权。**

## 目录与工具

- 以当前 checkout 的本目录为源码根，不依赖任何固定 `/home/...` 或 Windows 路径。Vivado 工程名 `waveform_generator`，顶层 `waveform_generator_top`，BD `waveform_system`。
- 源文件与模块按功能命名，不把开发版本号或构建日期叠加到源文件名；日期和轮次只用于独立构建目录、日志及结果记录。
- RTL、约束、BD 在 `fpga/`，处理器源码在 `processor/src/`，构建和验证入口在 `tools/`。命名来源见 `rename_map.json` 和 `docs/NAMING_GUIDE.md`。
- 当前 MATLAB GUI 在`../MATLAB/open_lab.m`，实现为 `../MATLAB/app/source/matlab`；当前 Python 编译器为 `../MATLAB/app/source/python/waveform_compiler`。本目录 `python/waveform_compiler` 是兼容桥，旧 `matlab/` 已移除，历史版本保留在 Git 中。
- Vivado/Vitis 固定 2025.2、器件 `xczu47dr-ffve1156-2-e`、400 MHz、6.4 GS/s、16 samples/word。不能降低频率、放宽时序例外或改变触发/波形延迟来获得正裕量。
- 长任务使用当前环境支持的受控进程方式，独立日志和新输出目录，记录命令与退出码。只关闭本任务自己创建的进程，不要求其他贡献者安装历史本机辅助脚本。
- MATLAB/Vivado/Vitis 的调用方式以根 README 和实际已安装版本为准；不能把不可用的本机 MCP、ROSS 配置或不支持的 API 当作成功验证。

## 设计与验证

- 波形组捷变已移除；CW 多频点支持码流/随机模式，最多256点。普通波形使用 MATLAB PRI/脉宽；CW 跳频在外触发间保持 CW。DAC0/1 对应通道 RF 有效包络。
- 文件、模块、BD 实例名变化必须同步引用、约束、测试和构建入口。厂商 IP 内部名、物理引脚及已发布协议/校准格式不能仅为改名而破坏兼容。
- RTL 逐模块测试后再连接验证，覆盖接口、跨时钟复位、背压、状态所有权和主机/PS/PL 契约。时序或板级检查不能用 Python/native mock 替代。
- 工程创建、综合、实现、BIT/XSA、Vitis ELF、BOOT.BIN、烧录与 RF 验收分别报告，不把某一阶段成功等同完整交付。
- 未获当前任务明确授权，不连接/启动板卡、不烧录、不改写 active/pending 软件绑定。没有 JTAG 或仪器条件时报告 `NOT_RUN`，不得沿用旧任务授权。
- 历史工程、迁移 ZIP、旧交付绑定和报告保留供追溯；不覆盖、不当作本提交的新构建。大产物留在新输出目录，提交必要摘要和哈希。

## 历史时序记录

2026-10-16 的保留结果是 WNS −0.031 ns，setup 未完全闭合，详见 `docs/BUILD_ACCEPTANCE.md`。这是历史事实，不是当前提交的时序验收、继续优化或合并许可。新增优化/实现工作以本次用户范围为准，不能自动应用未经复核的备选 RTL。

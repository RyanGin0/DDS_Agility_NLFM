# 当前工程

- 主源码目录为本目录 `/home/ryangin/projects/DDS_Agility_NLFM/work/waveform_generator`，Vivado 项目名 `waveform_generator`，顶层 `waveform_generator_top`，BD `waveform_system`。按功能命名，不把开发版本号或构建日期叠加到源文件名。
- 旧 `../project` 保留作历史来源、旧交付绑定及回归参考。不要覆盖、删除或把旧产物当作本目录的新构建。
- 硬件 RTL、约束、BD 重建源在 `fpga/`；处理器代码在 `processor/src/`；MATLAB 在 `matlab/`；Python 编译器在 `python/waveform_compiler/`；工具在 `tools/`；命名来源见 `rename_map.json` 和 `docs/NAMING_GUIDE.md`。
- 保持 Vivado/Vitis 2025.2、xczu47dr-ffve1156-2-e、400 MHz 波形时钟、6.4 GS/s 与 16 samples/word。时序优化不允许降低频率、扩大例外或改变触发/波形延迟来获得正裕量。
- 波形组捷变已删除；捷变仅为 CW 多频点的码流/随机模式，最多 256 点。普通波形使用 MATLAB PRI/可调脉宽；CW 跳频在外触发间保持 CW。DAC0/1 对应各通道 RF 有效包络。
- 源文件名/模块名/BD 实例名变更必须同步所有引用、约束、测试与构建入口。厂商 IP 内部名称、物理引脚标识、已发布协议/校准模型的格式标识不得仅为消除历史字样而破坏兼容性。
- 综合、实现、BIT/ELF 生成和烧录分别记录。当前任务授权为综合/布线及命名整理；JTAG 连接参数仍待用户提供。不要调用硬件或改写 active/pending 软件绑定。
- 长任务用 `/home/ryangin/.local/bin/tmux-task`，每次使用新名字并检查记录的退出码。只关闭当前任务自己创建的 ROSS/MATLAB 会话。
- MATLAB 通过 `.codex/config.toml` 中本目录的 MCP 执行离线测试。ROSS 使用同一配置中的本地桥接，显式 working_dir；2025.2 不支持的新版 API 不得当作成功验证。

- 2026-10-16 最新用户要求：当前时序可以，保留收尾并提交 Git。所选 WNS −0.031 ns；setup 未完全收敛，按用户接受结果保留，不再自动继续优化或应用备选 RTL。最终记录见 `docs/BUILD_ACCEPTANCE.md`。

# 运行代码结构

正式入口为 open_lab.m → radarlab.open → radarlab.Controller。界面回调管理参数草稿和展示，Controller 负责联锁、采集事务、停止确认与持久化。

| 模块 | 当前职责 |
| --- | --- |
| +radarlab/+ui | 基本波形、补偿、捷变频及仪器编辑控件 |
| ConfigStore / InstrumentConfig / AtomicFile | 配置校验、旧配置兼容迁移、原子保存 |
| compile / compileRF / mapCompRF / regenerate | 编译编排、双本振频率映射、跳频表 |
| source/matlab/+waveform/compile | 调用包内 Python；只使用本地解释器，不联网安装、不生成 pycache |
| source/python/waveform_compiler | 多项式量化、紧凑计划、跨频段 NLFM、协议打包和包结构自校验 |
| Hardware / FpgaAdapter / ScopeAdapter | 网口设备适配与资源释放 |
| waveform_controller / cw_hop_control / +waveform | 底层协议会话、身份确认、预加载、启动/停止及示波器协议 |
| +lfm_correction / +link_correction / +correction_image / +dac_math | 已加载 H 的评估、幅相补偿、量化及二进制打包 |
| integrity / analyze / lfmToolkit / lfmTrack / alignNLFM | 数据完整性、分块时频轨迹和质量指标 |
| CaptureStore / plotCapture / plotSTFT / qualityRows | 数据归档与界面结果展示 |

2026-11-06 清理了 48 个不属于当前 GUI 流程的旧文件，包括旧离线分析入口、模型辨识/测试辅助工具和重复的 LSY 原始参考副本。原文件位于维护包 docs/source_cleanup_20261106/retired_source。

waveform_config_tools 仅保留当前界面使用的 H 模型详情读取。已取消无人消费的 display_spectrum 计算；CW 分析自身的频谱与 SFDR 保留。LSY 线性度仍由 lfmToolkit/lfmTrack 的分块实现计算，未改变指标公式。

保留了协议异常路径、配置迁移与数学检查；它们可能不出现在正常成功路径中，但不能据此视作无用代码。内置 Python 标准库属于运行环境，未按静态引用逐文件裁剪。底层协议兼容分支本轮没有做行为性删改；没有真实设备测试，不声称每个硬件分支都已覆盖。

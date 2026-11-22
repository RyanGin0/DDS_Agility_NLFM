# 波形模式与输出映射

普通波形使用 LAB2 schema3 紧凑计划。CW 跳频使用 CWQ2，外部触发在频点之间推进。紧凑计划拒绝已退役的波形组模式及其组切换、ARM 和 DISARM 命令。

| 功能 | 当前源码行为 |
|---|---|
| 普通 CW | 双通道独立配置，按 MATLAB 下发的 PRI 输出，可调脉宽、起点、幅度和初相位 |
| 直出 LFM | 配置起止频率、脉宽和起点，支持上扫和下扫 |
| 补偿 LFM | 按链路 H 模型计算补偿，支持两条射频路径的目标分配 |
| 二次 NLFM | 单路支持升降频；跨 9 GHz 的全局二次扫频要求升频、初始相位为 0° |
| CW 码流捷变 | 1–256 个不同频点、1–256 项码流；每个有效外触发推进一项，末尾循环 |
| CW 随机捷变 | 2–256 个候选频点；FPGA 自主选频、相邻不重复，可设置非零 32 位种子复现序列 |

普通脉冲每路脉宽最大 500 μs，PRI 最大 1000 μs，脉冲窗口必须落在 PRI 内。CW 跳频 START 后静默等待首个有效触发，此后在触发间保持当前 CW。MATLAB 双本振 RF 目标覆盖 6.5–11.5 GHz，单频目标低于 9 GHz 分给 CH0，达到 9 GHz 分给 CH1。直连 DAC 时，标记跟随实际启用的数字通道。[主机能力配置](../../MATLAB/app/config/firmware_capabilities.json)

### DAC0 和 DAC1 的输出触发

| 标记输出 | 对应波形 | RFDC Tile0 数据与输出接口 |
|---|---|---|
| DAC0 | CH0 | `m00_axis` → `s00_axis` → Block0（顶层 `vout00`） |
| DAC1 | CH1 | `m02_axis` → `s02_axis` → Block2（顶层 `vout01`） |

每一路独立跟随本路的有效 RF 样本包络。有效窗口内的 DAC 标记码为 `0x4000`，窗口外为 `0x0000`。两路窗口重叠时两路标记同时为高。STOP 完成、复位或发生故障后标记归零。上述高低电平指送给 RFDC 的数字标记码，外部端口的实际幅值、直流保持和延时需要板测。

`trigger0`（B12）接收外部触发。`trigger1`（A14）在每个 400 MHz 时钟周期输出一个合并包络位。被接受的数据字中，两通道共 32 个样本只要有一个有效，该字对应的 GPIO 就为高。[数据字与包络](../fpga/rtl/waveform_engine.sv)、[DAC 标记](../fpga/rtl/dac_stream_fanout.sv)、[GPIO 寄存器](../fpga/rtl/rf_envelope_gpio.sv)、[RFDC 连线](../fpga/board/create_waveform_system.tcl)

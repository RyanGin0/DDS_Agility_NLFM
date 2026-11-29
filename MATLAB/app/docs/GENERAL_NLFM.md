# 通用 NLFM

通用模式接收机箱 RF 瞬时频率。输入范围为 6.5–11.5 GHz，脉宽为 0.16–500 µs，PRI 以 2.5 ns 为单位。MATLAB 在触发前拟合分段二次频率并积分为三次相位。FPGA 以 400 MHz、每拍 16 样点生成 Q32 DDS 相位。相邻段继承 Q60 结束相位。

## 使用

在基本波形页选择 NLFM，再选择 MATLAB 函数文件或两列时间和频率表。函数接受向量时间并返回 Hz。表的时间单位为秒，从 0 开始，严格递增且覆盖脉宽，点间按线性插值。预览显示参考轨迹、定点回放、整脉冲 R² 和段数。启用 H 补偿时，选择与两个 RF 通道映射匹配的校准模型。

也可以从 MATLAB 脚本调用现有编译入口。appRoot 指向 MATLAB/app。

```matlab
addpath(appRoot);
cfg = radarlab.defaults;
cfg.mode = 'NLFM';
cfg.nlfm_model = 'general';
cfg.frequency_input = 'RF';
cfg.pulse_s = 100e-6;
cfg.pri_s = 500e-6;
cfg.nlfm_input = @(t) 9e9 - 2.5e9*cos(2*pi*32*t/cfg.pulse_s);
cfg.compensation_enabled = true;
cfg.quality_file = '@models/H_fullband_closedloop_20261110.mat';
compiled = radarlab.compile(cfg,appRoot);
disp(compiled.summary)
disp(compiled.report)
```

报告包含各通道有效段数、最短段长、各段预取就绪及截止字、最小预取余量、R²、频率 RMSE 和峰值误差。字序号从 0 开始，每字 2.5 ns。

板卡预加载要求通用 NLFM 的配套 BIT/ELF。HELLO 必须报告 ABI 00030004 和能力 0x400。操作前从配套构建记录选择实际 PS build ID 和 BIT/ELF 哈希。用连接、预览、预加载、启动、停止的现有操作顺序。

## 装载和运行

PLN1 schema3 使用 0x20 功能位表示通用 NLFM。两个通道独立存放最多 2,048 个 88 字节相位段记录。新模式的补偿表低 16 位为零，增益仍复用原查表和乘法。可选切换表位于 LUT 之后，长度以 8 字节记录数写入头部偏移 208。每条记录含 32 位波形字序号和 32 位无符号选择掩码，掩码的低 16 位一一对应 DAC 样点，每个位为 1 时由 CH1 输出。首字之前默认 CH0，后续未列出的字沿用前一事件的最后一位。外层 payload CRC 覆盖切换表。PS 限定顺序、范围、两路几何和有效长度，PL 完成段和增益的读回。通用格式由 HELLO 能力检查隔离，旧计划保留原容量和预取门限。

两路用同一个 RF 参考时间，各自减去 LO 相位，并补偿各自的 H 相位。低于 9 GHz 选 CH0，其余选 CH1。预取展开每拍计算两路样点，编译采用 17 拍保守预算。编译器找不到在容量和预取限制内达到 R² 门限的方案时，返回具体段号或最差误差位置。

## 复现与板测

在空的临时目录生成压力计划。MATLAB 还会用独立的整段合成 RF 验证测频窗口和全部 64 个跨界的覆盖。

```matlab
addpath('tests');
test_general_nlfm(outputDir);
test_general_nlfm_measurement;
```

运行 FPGA/tools/verify_fpga_modules.ps1，选择 tb_general_nlfm，并用 GeneralNlfmFrame 指向 pressure.bin。Native C 通过 FPGA/tools/verify_processor.py 的 --nlfm-frame 参数检查同一计划和非法掩码。原有检查见 CONTRIBUTING.md。

板测用已知触发与实际链路延时给分析器提供脉冲起点。GUI 的 MATLAB 入口是 app.Controller.setAnalysisOrigin(origin_s)，其中 origin_s 是原始示波器时间轴上的秒值。随后验证两路本振相对相位及跨界时延。完成独立测量后，在采集的 metadata 中记录 nlfm_seam_calibration_verified 和测量记录编号。校准模型必须对应实际通道、线缆和参考面，现有示例模型的历史数据没有绝对双路 LO 相位标定。记录示波器完整采集、频率 RMSE、峰值误差、有效窗口以及跨界覆盖数。最终比较的对象是实际整脉冲频率轨迹和输入目标，门限为 R² ≥ 0.999999。

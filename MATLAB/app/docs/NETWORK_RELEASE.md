# MATLAB 网口上位机

## 启动与自检

Windows 上双击 `MATLAB/start_lab.cmd`，或在已有 MATLAB 会话运行 `MATLAB/open_lab.m`。启动器默认优先选择 R2024b，也可在 `matlab_startup.matlab_executable` 指定安装路径。入口要求 R2021a 或更新版本。LFM 谱峰线性度分析需要 Signal Processing Toolbox。[Windows 启动器](../../start_lab.ps1) · [MATLAB 入口](../../open_lab.m)

迁移时完整复制 `MATLAB/` 到可写目录，包括内置的 Windows Python。路径清单中的相对路径以清单所在目录为基准。修改清单后重新打开界面。运行时的主要设置如下。[路径清单](../../paths.json)

| 设置 | 用途 |
| --- | --- |
| `data_dir`、`log_dir` | 默认分别写入 `app/data/sessions` 和 `app/logs`。界面的“选择数据目录”更新 `data_dir`，加载旧预设继续使用该位置。 |
| `models_dir`、`presets_dir` | 存放 H 模型和波形预设。配置中的 `@models/` 相对于模型目录。 |
| `python_executable`、`temporary_dir` | 波形编译使用指定解释器。临时目录留空时使用本机系统临时目录。 |

打开界面后可先运行“一键自检”，查看设备连接前可验证的项目，包括必需函数、数据目录写入、CW、LFM、NLFM 和跳频编译。2026-11-06 的运行版检查记录覆盖 R2026b 离线环境。部署机上的 MATLAB 版本、工具箱和设备需在当地核实。[自检实现](../+radarlab/selfcheck.m)

## 连接与采集

1. 在固件配置的 `selected_firmware` 选择板上已运行的配套版本，保存后重开界面。`jtag_20261120` 登记的 PS build ID 为 `0x88FF40F6`，`legacy_qspi` 为 `0x187D9B3C`。连接时 HELLO 核对 PS 身份和协议，PL 身份需对照相应 BIT 的构建或烧录记录。新增固件条目需使用兼容的 LAB2 schema3 / CWQ2 接口和已确认的 PS build ID。[固件配置](../config/firmware_capabilities.json) · [HELLO 校验](../source/matlab/+waveform/bootHello.m)
2. 在仪器配置中设置 FPGA 及示波器的实际地址。`active.scope` 选择 `UXR0134A` 或 `DSOZ592A` 预设，`scope_serial` 可用于核对示波器序列号。填写与接线一致的主信号、监视通道、触发源和测量位置。编辑 JSON 后重开界面，或在“仪器配置”中依次点击“从配置文件重载”和“应用并保存”。加载波形预设会沿用当前示波器设置。[仪器配置](../config/instruments.json) · [预设校验](../+radarlab/InstrumentConfig.m)
3. 连接设备，确认停止状态，配置波形后生成预览并预加载。“启动输出”启动已加载的波形，手动输出结束后点击“停止输出”并核对回读状态。停止回读失败时，输出状态为未知。[控制联锁](../+radarlab/Controller.m)
4. “输出并采集一次”先武装示波器，再启动 FPGA。新采集完成后确认停止，才读取冻结记录。“采集一次”下载示波器已有记录，保留其来源，分析时单独处理它与当前波形配置的对应关系。真实采集的原始数据保存在采集目录的 `raw_scope.mat`，`transaction.json` 记录保存状态。[示波器读回](../+radarlab/ScopeAdapter.m) · [归档实现](../+radarlab/CaptureStore.m)

## 源码定位

| 需要查什么 | 从哪里开始 |
| --- | --- |
| GUI 回调、参数编辑和停止联锁 | [open.m](../+radarlab/open.m) 管理界面，[Controller.m](../+radarlab/Controller.m) 管理预览、预加载、启动和采集事务。 |
| 波形预设与硬件参数 | [ConfigStore.m](../+radarlab/ConfigStore.m) 校验预设，[settings.m](../+radarlab/settings.m) 把通道与触发角色转为驱动设置。 |
| 波形编译与补偿 | [radarlab.compile](../+radarlab/compile.m) 分派波形模式，[compileRF.m](../+radarlab/compileRF.m) 映射双本振 RF 目标。[waveform.compile](../source/matlab/+waveform/compile.m) 处理补偿并调用 [Python 编译入口](../source/tools/compile_waveform_plan.py)。 |
| 设备命令与回执 | [FpgaAdapter.m](../+radarlab/FpgaAdapter.m) 路由 LAB2 与 CWQ2 命令，[ScopeAdapter.m](../+radarlab/ScopeAdapter.m) 管理 SCPI 连接、触发和读取。 |
| 参考频率、脉冲完整性和指标 | [measurementConfig.m](../+radarlab/measurementConfig.m) 选择直连 DAC 或机箱 RF 参考，[integrity.m](../+radarlab/integrity.m) 检查采样和边界，[analyze.m](../+radarlab/analyze.m) 按模式计算指标。LFM 谱峰轨迹由 [lfmTrack.m](../+radarlab/lfmTrack.m) 分帧提取。 |
| 单独分析示波器文件 | [main_linear.m](../../analysis/main_linear.m) 计算 LFM 线性度，[NLFM_R2.m](../../analysis/NLFM_R2.m) 计算二次扫频相似度。运行前按实际记录修改脚本开头的 MAT 路径、采样率和波形参数。 |

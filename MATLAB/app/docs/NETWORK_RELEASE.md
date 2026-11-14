# 用户运行版

唯一入口：运行根目录 open_lab.m。根目录包含入口、paths.json 和 app 文件夹。

## 环境

64 位 Windows、MATLAB R2021a 或更新版本；LFM 的 LSY STFT 分析需要 Signal Processing Toolbox。MATLAB 许可应适合隔离电脑使用。完整复制本包，包括内置 Python。正常使用不需要 AMD/Vivado/Vitis、另装 Python、VISA 或 AWG 驱动，不需要联网下载。

将包放在可写目录，避免 Program Files 等受保护位置。默认数据保存至 app/data/sessions，日志保存至 app/logs；这些目录首次使用时生成。路径统一从根目录 paths.json 读取。

## 路径与跨电脑迁移

完整复制整个工程后，运行新位置的 open_lab.m。paths.json 中所有非空相对路径均以该 JSON 所在的项目根目录为基准，不依赖当前工作目录、原用户名或原盘符。MATLAB 使用当前会话，无须填写本机安装路径；Python 使用包内解释器，无须设置系统 Python 或 pyenv。

| paths.json 中的键 | 用途 |
| --- | --- |
| app_dir | MATLAB 应用目录，默认 app；移动时应保持在项目内 |
| matlab_source_dir / helper_scripts_dir | MATLAB 底层函数和辅助脚本 |
| python_executable | 实际调用的 Python 解释器 |
| python_compiler / python_modules_dir | 波形编译脚本和 Python 算法源码 |
| path_resolver_script | 数据目录的规范化及越界检查脚本 |
| user_config_file / instruments_config_file | 当前参数与界面状态、仪器预设 |
| capabilities_file | 固件网口协议及波形能力描述 |
| data_dir / log_dir | 采集数据与运行日志 |
| models_dir / presets_dir | H 模型目录与波形预设目录 |
| temporary_dir | 编译临时目录；空字符串表示使用当前电脑的系统临时目录 |

一般换电脑不需要修改默认值。若需保存到另一块硬盘，可将 data_dir 改为该电脑的可写绝对路径，或者在界面“选择数据目录”；界面会更新 paths.json，项目内的目录自动保存为相对路径。手动修改 JSON 后须关闭旧界面并重新运行入口。

旧参数文件和预设中的 data_root 不再决定输出位置，也不再写入新保存的参数文件；统一使用 paths.json 的 data_dir。模型选择使用 @models/文件名.mat，由 models_dir 定位，历史 resources/models/ 相对引用仍兼容。导入新模型时复制到 models_dir。DDS_OFFLINE_PYTHON 不再覆盖解释器选择，定制解释器只修改 python_executable。

Python 标准库部分 .pyc 含有制作环境的源码位置，仅用于异常堆栈标识，不是文件加载路径；运行使用当前解释器及当前标准库。历史实验数据和校准 MAT 内的来源元数据不作为当前机器的目录设置。

## 使用

FPGA 上电等待 QSPI 自启动完成 → 打开界面 → 一键自检 → 配置实际 FPGA/示波器地址 → 连接全部 → 配置波形 → 生成预览 → 预加载 → 按需启动/采集 → 停止 → 分析和保存。

启动不会连接设备或输出 RF。软件只控制 FPGA 网口和示波器；外部触发源由操作者独立设置。CH2 辅助触发监视仍属于示波器采集功能，与 AWG 控制无关。

固件契约为 0x187D9B3C；连接时读取真实身份和状态。版本不匹配不能预加载。断网不代表 RF 已停止；停止未确认时输出状态为未知。自检只报告本地能力，不宣称硬件或 RF 性能通过。

## 分包

用户只需本运行包。烧录、PS/PL 源码及恢复镜像位于独立 DDS_FPGA_Maintenance_20261106，运行包没有对维护包的路径依赖。原始包保存在 DDS_MATLAB_Archive_20261106，不随用户分发。

自检仅检查 MATLAB、函数库、波形编译和数据保存，不检查本地 FPGA/PS 文件或文件哈希。config/firmware_capabilities.json 仅描述网口协议及波形参数能力，连接时仍核对设备实际返回的身份、版本和状态。

## 验证边界

2026-11-06 在本机 R2026b、无 JVM 环境下通过：真实驱动对象构造（不连接）、GUI 启动、四类波形离线编译、6.5–11.5 GHz 补偿 LFM 编译、模拟连接/预加载/先等待触发再启动/采集/停止、超时与旧数据保护、STFT 色轴、离线自检。真实硬件本轮未访问。

R2021a 起是静态 API 兼容目标，并非所有 MATLAB 版本已实测。交付到隔离电脑后仍应做当地离线自检和设备验收。

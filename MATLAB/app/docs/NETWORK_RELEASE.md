# 用户运行版

唯一入口：运行根目录 open_lab.m。根目录包含入口、paths.json 和 app 文件夹。

## 环境

64 位 Windows、MATLAB R2021a 或更新版本；LFM 的 LSY STFT 分析需要 Signal Processing Toolbox。MATLAB 许可应适合隔离电脑使用。完整复制本包，包括内置 Python。正常使用不需要 AMD/Vivado/Vitis、另装 Python、VISA 或 AWG 驱动，不需要联网下载。

主窗口采用 1440 × 760 逻辑像素的固定画布，仪器配置窗口采用 1040 × 700 逻辑像素。两个窗口都以普通窗口方式居中打开。显示空间不足时可以滚动到其余控件，画布和控件布局保持固定。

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

在 `app/config/firmware_capabilities.json` 中编辑 `selected_firmware`，保存后重新打开上位机。连接页显示本次打开时选中的版本和预期 PS build ID。

| 选择值 | 预期 PS build ID | 对应版本 |
| --- | --- | --- |
| `jtag_20261120` | `0x88FF40F6` | 2026-11-20 实验使用的 JTAG 配套 BIT 和 ELF，文件 SHA-256 见 JSON |
| `legacy_qspi` | `0x187D9B3C` | 历史 QSPI 固件 |

新增版本时，在 `firmware_versions` 中填写同一 LAB2 schema3 / CWQ2 接口的配套固件和已确认的 PS build ID，然后选择该条目。连接使用 HELLO 核验 PS build 与协议；PL 比特流的文件身份须按对应构建或烧录记录核对。选择版本只影响上位机匹配，不执行烧录。旧波形预设仍可在登记的兼容固件之间载入，连接始终使用 `selected_firmware`。

版本不匹配时禁止预加载。停止未确认时输出状态为未知。自检只报告本地能力。

### 切换示波器

在 `app/config/instruments.json` 的 `active.scope` 填 `UXR0134A` 或 `DSOZ592A`。保存后重新打开上位机，或者在「仪器配置」点击「从配置文件重载」再点击「应用并保存」。连接到哪一台示波器由所选预设的 `scope_host` 和 `scope_port` 决定。填写 `scope_serial` 可同时核对序列号。

初次配置时，将示例地址换成台架上的实际地址。每台仪器有单独的预设，可以分别保存地址、序列号和采集参数。

每个预设的 `scope_model` 提供通道数、输入模式和驱动查询的默认值，显式填写的值会继续使用并接受校验。主信号与监视通道、触发源和测量位置按实际接线填写。省略采样率、时间范围等可选项时使用型号默认值。加载波形预设时继续使用当前示波器设置。外部手动修改的仪器 JSON 会保留，关闭窗口不会以旧选择覆盖它。

## 分包

用户只需本运行包。烧录、PS/PL 源码及恢复镜像位于独立 DDS_FPGA_Maintenance_20261106，运行包没有对维护包的路径依赖。原始包保存在 DDS_MATLAB_Archive_20261106，不随用户分发。

自检仅检查 MATLAB、函数库、波形编译和数据保存，不检查本地 FPGA/PS 文件或文件哈希。config/firmware_capabilities.json 仅描述网口协议及波形参数能力，连接时仍核对设备实际返回的身份、版本和状态。

## 验证边界

2026-11-06 在本机 R2026b、无 JVM 环境下通过：真实驱动对象构造（不连接）、GUI 启动、四类波形离线编译、6.5–11.5 GHz 补偿 LFM 编译、模拟连接/预加载/先等待触发再启动/采集/停止、超时与旧数据保护、STFT 色轴、离线自检。真实硬件本轮未访问。

R2021a 起是静态 API 兼容目标，并非所有 MATLAB 版本已实测。交付到隔离电脑后仍应做当地离线自检和设备验收。

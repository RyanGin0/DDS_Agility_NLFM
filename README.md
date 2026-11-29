# DDS Agility NLFM

RFSoC 双通道波形发生器，支持 CW、LFM、二次 NLFM 和 CW 多频点跳频。Windows 双击 [Host/start_lab.cmd](Host/start_lab.cmd) 启动 Python 上位机。使用 uv 管理的 Python 3.12，首次运行按 Host/uv.lock 建立独立环境。

## 按问题找代码

| 要找的功能 | 入口 |
|---|---|
| GUI、连接、预览、预加载、启停、采集 | [上位机使用说明](Host/README.md) · [会话控制](Host/ddslab/session.py) |
| 路径、示波器、固件版本 | [paths.json](Host/paths.json) · [instruments.json](Host/app/config/instruments.json) 的 `active.scope` · [firmware_capabilities.json](Host/app/config/firmware_capabilities.json) 的 `selected_firmware` |
| 波形编译与主机协议 | [Python 编译器](Host/waveform_compiler/) · [FPGA 与示波器驱动](Host/ddslab/devices/)；[FPGA/python](FPGA/python/) 是同一编译器的兼容导入路径 |
| DAC 输出、外触发、时钟和引脚 | [功能与通道映射](FPGA/docs/CURRENT_FUNCTIONS.md) · [RTL](FPGA/fpga/rtl/) · [BD](FPGA/fpga/board/) · [XDC](FPGA/fpga/constraints/) |
| PS 网络、命令与邮箱 | [处理器源码](FPGA/processor/src/) · [协议审阅](FPGA/docs/PROCESSOR_PROTOCOL_AUDIT.md) |
| 离线回归、历史结果 | [跨层测试](tests/) · [FPGA 测试](FPGA/tests/) · [CI 命令](tools/ci/README.md) · [历次验证记录](audit/README.md) |

示波器预设中的示例地址需要按实际台架填写。HELLO 校验所选 PS 身份与协议；配套 BIT/ELF 以构建或烧录记录中的哈希核对。[独立分析脚本](Host/analysis/)的输入文件需指向实际采集数据。

## 硬件与处理器重建

工具链为 Vivado/Vitis **2025.2**，器件 `xczu47dr-ffve1156-2-e`。波形时钟 400 MHz，DAC 采样率 6.4 GS/s，每拍 16 个样本。以下 PowerShell 7 示例从仓库根目录运行，AMD 工具路径按本机安装位置设置。选全新的短输出路径，保留被引用的源码目录。

```powershell
$Repo = (Get-Location).Path
$Tools = 'D:\AMDDesignTools\2025.2'
$Vivado = "$Tools\Vivado\bin\vivado.bat"
$Python = (uv python find --managed-python --no-python-downloads 3.12)
$Build = 'C:\dds-build-new'
New-Item -ItemType Directory -Path $Build -ErrorAction Stop | Out-Null
```

只需工程时运行第一条命令。完整实现使用第二条命令，会在独立目录重新创建工程并运行到 route_design。第三条命令单独检查 setup、hold、pulse width 和 bus skew；还需审阅 DRC、CDC 和方法学报告。

```powershell
& $Vivado -mode batch -source "$Repo\FPGA\tools\create_vivado_project.tcl" -log "$Build\create.log" -journal "$Build\create.jou" -tclargs "$Build\project-only"
if ($LASTEXITCODE) { throw "Vivado project creation failed ($LASTEXITCODE)" }
& $Vivado -mode batch -source "$Repo\FPGA\tools\build_vivado.tcl" -log "$Build\route.log" -journal "$Build\route.jou" -tclargs "$Build\route"
if ($LASTEXITCODE) { throw "Vivado implementation failed ($LASTEXITCODE)" }
& $Python "$Repo\FPGA\tools\check_routed_timing.py" --route "$Build\route\route_01" --output "$Build\timing_gate.json"
if ($LASTEXITCODE) { throw "Timing gate failed. Inspect $Build\route\route_01" }
```

确认本次实现报告后，可在 Vivado Tcl Console 打开本次 XPR 并导出配套平台。

```tcl
open_project {C:/dds-build-new/route/project/waveform_generator.xpr}
launch_runs impl_1 -to_step write_bitstream -jobs 1
wait_on_run impl_1
if {![string match {write_bitstream Complete*} [get_property STATUS [get_runs impl_1]]]} {error {Bitstream generation failed}}
open_run impl_1
file mkdir {C:/dds-build-new/hardware}
write_hw_platform -fixed -include_bit -file {C:/dds-build-new/hardware/waveform_hardware.xsa}
```

回到 PowerShell，以含 BIT 的 XSA 构建配套软件。仅核对无 BIT 平台时使用 `PlatformProbe`。

```powershell
& "$Repo\FPGA\tools\build_processor.ps1" -Xsa "$Build\hardware\waveform_hardware.xsa" -Output "$Build\software" -Vitis "$Tools\Vitis\bin\vitis.bat" -Purpose MatchingCandidate
if ($LASTEXITCODE) { throw "Vitis build failed ($LASTEXITCODE)" }
```

## 验证

- **上位机**　在仓库根目录运行 `Host\start_lab.cmd --check` 与 `Host\start_lab.cmd --gui-smoke`。完整离线回归使用 `uv run --project Host --locked python -m unittest discover -s tests`。
- **Python 与原生 C**　依赖、完整性门槛和命令见[离线 CI](tools/ci/README.md)。
- **RTL**　Windows 使用 [verify_fpga_modules.ps1](FPGA/tools/verify_fpga_modules.ps1)，例如 `& "$Repo\FPGA\tools\verify_fpga_modules.ps1" -Vivado "$Tools\Vivado" -Python $Python -OutputDirectory "$Build\rtl"`。数字仿真覆盖模块和接口。板级时钟、接线与 RF 表现需要实测。

[逐项重构评估](docs/REFACTOR_REVIEW.md) · [贡献与验证要求](CONTRIBUTING.md) · [协作规则](AGENTS.md) · [main 分支保护](docs/MAIN_PROTECTION.md)

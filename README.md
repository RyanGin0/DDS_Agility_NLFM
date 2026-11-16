# DDS Agility NLFM

本仓库将 FPGA/Vitis 和 MATLAB 上位机分为两个主目录：

| 目录 | 作用 |
|---|---|
| `FPGA/` | RTL、约束、Vivado BD/IP 重建脚本、Vitis 处理器源码和硬件相关测试。 |
| `MATLAB/` | 当前上位机、启动入口、配置、模型、Python 编译器和独立分析脚本。 |
| `tests/`、`tools/ci/` | 跨模块协议回归和 CI 检查。 |
| `audit/`、`docs/` | 测试向量、必要验证证据和历史交接。 |

旧版 `waveform_generator/matlab` 与其历史测试已从当前源码树移除；历史版本仍可通过 Git 历史查询。`FPGA/python` 是测试使用的兼容入口，实际编译器只有 `MATLAB/app/source/python` 一份。

本轮源码审阅、离线回归与剩余风险见 [源码审阅记录](audit/SOURCE_REVIEW_20261116.md)。

## MATLAB 上位机

Windows 下双击 `MATLAB/start_lab.cmd`，或在仓库根目录的 MATLAB 中运行 `run('MATLAB/open_lab.m')`。配置由 `MATLAB/paths.json` 解析，采集数据和运行日志不纳入 Git。`MATLAB/analysis/` 中的独立分析脚本包含原实验数据的绝对路径，使用前需按实际数据位置修改。

## 重建硬件和软件

使用 Vivado/Vitis 2025.2，器件 `xczu47dr-ffve1156-2-e`，保持 400 MHz、6.4 GS/s 和 16 samples/word。构建输出必须是全新的短绝对路径；不要覆盖已有工程。以下示例在仓库根目录的 PowerShell 7 中运行：

```powershell
$Repo = (Get-Location).Path
$Vivado = 'D:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat'
$Build = 'C:\dds-build-new'
New-Item -ItemType Directory $Build | Out-Null
& $Vivado -mode batch -notrace -source "$Repo\FPGA\tools\create_vivado_project.tcl" -log "$Build\create.log" -journal "$Build\create.jou" -tclargs "$Build\project-only"
if ($LASTEXITCODE -ne 0) { throw 'Vivado project creation failed' }
```

完整综合和布线使用另一个全新输出目录：

```powershell
& $Vivado -mode batch -notrace -source "$Repo\FPGA\tools\build_vivado.tcl" -log "$Build\route.log" -journal "$Build\route.jou" -tclargs "$Build\route"
if ($LASTEXITCODE -ne 0) { throw 'Vivado implementation failed' }
$Python = (Resolve-Path 'MATLAB/app/runtime/python/python.exe').Path
& $Python "$Repo\FPGA\tools\check_routed_timing.py" --route "$Build\route\route_01" --output "$Build\timing_gate.json"
```

数值门禁非零表示未通过，必须保留失败结果。审阅报告后，可在 Vivado Tcl Console 中将以下示例路径改为本次构建路径，再生成 BIT 和 XSA：

```tcl
open_project {C:/dds-build-new/route/project/waveform_generator.xpr}
launch_runs impl_1 -to_step write_bitstream -jobs 1
wait_on_run impl_1
if {![string match {write_bitstream Complete*} [get_property STATUS [get_runs impl_1]]]} {error {Bitstream generation failed}}
open_run impl_1
file mkdir {C:/dds-build-new/hardware}
write_hw_platform -fixed -include_bit -file {C:/dds-build-new/hardware/waveform_hardware.xsa}
```

然后在 PowerShell 中构建配套 Vitis 工程：

```powershell
& "$Repo\FPGA\tools\build_processor.ps1" -Xsa "$Build\hardware\waveform_hardware.xsa" -Output "$Build\software" -Vitis 'D:\AMDDesignTools\2025.2\Vitis\bin\vitis.bat' -Purpose MatchingCandidate
if ($LASTEXITCODE -ne 0) { throw 'Vitis build failed' }
```

工程引用本仓库源码，应保持源码目录可访问。不要以旧构建报告或旧固件代替当前源码的验证。

## 离线验证和边界

```powershell
$Python = (Resolve-Path 'MATLAB/app/runtime/python/python.exe').Path
$Gcc = 'D:\AMDDesignTools\2025.2\tps\mingw\10.0.0\win64.o\nt\bin\gcc.exe'
& $Python -m unittest discover -s tests -p 'test_*.py' -v
$env:PYTHONPATH = (Resolve-Path 'FPGA/python').Path
& $Python -m unittest discover -s FPGA/tests/python -v
& $Python FPGA/tools/verify_processor.py "$Build\native" --cc $Gcc --vectors audit/vectors
& FPGA/tools/verify_fpga_modules.ps1 -Vivado 'D:\AMDDesignTools\2025.2\Vivado' -Python $Python -OutputDirectory "$Build\rtl"
```

MATLAB 运行 `addpath('tests'); r=runtests({'tests/test_host_transport.m','tests/test_host_lifecycle.m','tests/test_manual_lfm.m'}); assertSuccess(r);`。模拟和 mock 不代表板级或 RF 验收。先前桌面构建 setup WNS 为 −0.254 ns，CDC 有未评估的 critical 项；该记录不代表新的结构已经完成时序或硬件验收。禁止以降低时钟或放宽约束掩盖时序失败。

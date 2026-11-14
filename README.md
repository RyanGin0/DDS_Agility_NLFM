# DDS_Agility_NLFM

## 2026-11-14 本地重建记录

已从当前源码重建 Vivado/Vitis 工程并生成配套 BIT、XSA 和 ELF 候选；
setup 时序未闭合，CDC 等检查仍待审阅，未连接或验证板卡。结果、哈希
和局限见 [桌面构建记录](audit/DESKTOP_BUILD_20261114.md)，上位机
对照见 [发布版对照](audit/DESKTOP_HOST_COMPARISON_20261114.md)。
以下 2026-11-13 段落保留其当时的阶段和验收范围。

## 2026-11-13 阶段性集成

Verilog/SystemVerilog、Vitis C 和 MATLAB 控制界面已集中审阅。当前交付是**离线审阅与回归后的源码阶段，不是新固件或板级验收版**。

- 当前 MATLAB 界面：根目录 `open_lab.m`，或 Windows `start_lab.cmd`。打开和预览不连接硬件，不自动启动输出。
- `app/`：当前 GUI、主机协议、编译器、资源和 Python 运行时。
- `waveform_generator/fpga/`：15 个 RTL 文件、16 个模块，板级约束、DDS 配置和 BD 重建脚本。
- `waveform_generator/processor/src/`：Vitis/A53 TCP 服务、协议、邮箱及波形状态机。
- `waveform_generator/python/`：旧测试入口的兼容桥，实际只使用 `app/source/python/waveform_compiler` 一份编译器。
- `tests/`、`waveform_generator/tests/`：主机、原生 C、模块级及集成仿真测试。

保持 Vivado/Vitis **2025.2**、**xczu47dr-ffve1156-2-e**、波形时钟 **400 MHz**、DAC **6.4 GS/s**、**16 samples/word**。支持 CW/LFM、补偿 LFM、二次 NLFM 和最多 256 点 CW 码流/随机捷变频；波形组 AGILE 已移除。

审阅与测试记录：

- [阶段性结果及未关闭门禁](docs/INTEGRATION_REVIEW.md)
- [逐 FPGA 模块审阅](waveform_generator/docs/RTL_MODULE_AUDIT.md)
- [Vitis/通信协议审阅](waveform_generator/docs/PROCESSOR_PROTOCOL_AUDIT.md)
- [MATLAB/主机测试与完整源码清单](audit/README.md)
- [实施范围及分支来源](docs/INTEGRATION_PLAN.md)

主要修复包括 RTL 配置边界、TCP 发送失败后的对象生命周期、STOP 的 epoch/所有权、非法协议帧校验及未知命令结果的防重放。完整通过项与限制以各报告为准，不把 mock、数字仿真或历史报告等同于实际网络、RFDC 或模拟 RF 验收。

`app/config/firmware_capabilities.json` 的 `0x187D9B3C` 是历史配置中的 PS build ID，仅用于既有设备身份检查。本次没有生成匹配的新 BIT/XSA/ELF/BOOT.BIN，没有烧录、连接或启动板卡。修改后的源码必须重新构建并完成身份绑定与板测，才能作为新固件交付。

[FPGA 基线追溯](waveform_generator/docs/MATLAB_BITSTREAM_BASELINE.md)记录历史 BIT/XSA 的 SHA-256；旧实现 WNS **−0.031 ns**，setup 尚未完全收敛，本次离线功能通过不关闭此门禁。

`waveform_generator/matlab/` 保留不同接口的历史分析、校正与回归代码，不是当前 GUI 的运行路径；不要与 `app/source/matlab` 随意同时 `genpath`。旧 CW 交易 mock 未模拟当前 neutral LOAD，不能证明当前主机到 RTL 的兼容性。`waveform_generator/start_waveform_control.m` 已转到根目录当前界面。

原迁移 ZIP、SHA256SUMS、HANDOFF 和 implementation reports 保留供追溯，不能代表修改后源码的固件或验收结果。

## 下载后从哪里开始

[源码预览版变更说明](docs/releases/v0.1.0-source-preview.md)记录本阶段新增、修复与验证边界。

本仓库交付的是**可重建的源码**，不是已经烧好固件的通用 RFSoC 镜像。建议先完成不接板卡的工程生成和离线测试，再单独进入综合/实现与板级验收。不要把历史 ZIP、BIT 哈希或旧报告当成当前源码的构建结果。

推荐使用 Git 保留版本来源（私有仓库需要先取得访问权限）：

```sh
git clone https://github.com/RyanGin0/DDS_Agility_NLFM.git
cd DDS_Agility_NLFM
git switch main
git rev-parse HEAD
git status --short
```

复现某个 release 时，使用该 release 对应的 tag/commit，而不是持续变化的 `main`。例如 `git switch --detach <release-tag>`，并把 `git rev-parse HEAD` 的结果保存到实验记录中。也可以下载 GitHub 的 Source code ZIP 后完整解压；没有 `.git` 的普通源码包会记录为 `source_archive`，不虚构 commit，精确构建输入按 SHA-256 记录。不要展开仓库内旧迁移 ZIP 来替代当前源码。

| 目录/入口 | 用途 |
|---|---|
| `open_lab.m`、`start_lab.cmd` | 当前 MATLAB GUI 入口 |
| `app/source/matlab`、`app/source/python` | 当前主机控制与唯一一份波形编译器 |
| `waveform_generator/fpga/rtl` | 硬件源码，顶层 `waveform_generator_top` |
| `waveform_generator/fpga/board/create_waveform_system.tcl` | PS、RFDC、时钟及 AXI 的 BD 重建源 |
| `waveform_generator/fpga/constraints` | 引脚、时钟、CDC 约束；不能直接用于任意开发板 |
| `waveform_generator/tools` | Vivado/Vitis 构建和离线验证入口 |
| `tests`、`waveform_generator/tests` | 当前主机、原有协议、C mock 与 RTL 测试 |

### 依赖与适用硬件

- **Vivado 2025.2 与 Vitis 2025.2**，安装 `xczu47dr-ffve1156-2-e` 的 Zynq UltraScale+ RFSoC 器件支持，以及设计使用的 AMD IP。需要可用的相应工具/IP 许可。Vivado 创建脚本会拒绝其他版本，不能用升级 IP 来假装复现同一版本。
- BD 由源码重建，不依赖另一个人的 `.xpr`、IP cache 或旧工程目录。主要厂商 IP 包括 DDS Compiler 6.0、RF Data Converter 2.6、Zynq UltraScale+ PS 3.5、Clocking Wizard 6.0、AXI Interconnect 2.1、Processor System Reset 5.0 和 ILA 6.2。
- 设计固定为 **400 MHz、6.4 GS/s、16 samples/word**。XDC、PS DDR/MIO/GEM 配置、LMK/SYSREF 与 RFDC 设置对应原硬件。只使用相同 FPGA 型号，并不能证明另一块板的引脚、DDR、参考时钟和射频前端兼容。
- Windows：**PowerShell 7**（本次 7.6.9）、Git、Python 和 C 编译器。下面构建/回归命令在 `pwsh` 中执行，不使用系统旧版 Windows PowerShell 5.1。仓库自带 `app/runtime/python/python.exe`（本次使用 Python 3.12.15）；原生 C 测试需要支持 C11 的 GCC。本次使用 Vitis 附带的 MinGW GCC。Linux 需要 Bash、GNU coreutils、Git、本机 Python 3（建议与测试基线一致的 3.12）和 GCC，核心编译器只依赖 Python 标准库。
- MATLAB 启动代码要求 **R2021a 或更新**；本次实际测试为 **R2026b**，不表示所有中间版本均测试。LFM 时频分析需要 Signal Processing Toolbox，实际仪器通信还需安装所用仪器对应的支持软件。离线协议测试不连接仪器。
- 建议使用较短、无中文和空格的构建输出路径。所有构建输出目录都使用**新的绝对路径**，不要复用旧结果目录。完整实现的磁盘、内存和耗时远高于下面的工程生成检查。

### 1. Windows：只生成 FPGA 工程，先不综合、不接板

在仓库根目录打开 PowerShell 7（`pwsh`）。以下工具安装位置只是可修改的示例；`$Repo` 必须是这次下载的仓库：

```powershell
$Repo = (Get-Location).Path
$VivadoRoot = 'D:\AMDDesignTools\2025.2\Vivado'
$Vivado = Join-Path $VivadoRoot 'bin\vivado.bat'
$Python = (Resolve-Path '.\app\runtime\python\python.exe').Path
$BuildRoot = Join-Path (Split-Path $Repo -Parent) 'dds-build'
New-Item -ItemType Directory -Force $BuildRoot | Out-Null
$CreateOut = Join-Path $BuildRoot 'project-only-01' # 必须是全新路径

& $Vivado -version
& $Vivado -mode batch -notrace `
  -source "$Repo\waveform_generator\tools\create_vivado_project.tcl" `
  -log "$BuildRoot\create-01.log" -journal "$BuildRoot\create-01.jou" `
  -tclargs $CreateOut
if ($LASTEXITCODE -ne 0) { throw 'Vivado 工程生成失败，请检查 create-01.log' }
```

成功判据不是“窗口打开了”，而是进程返回 0，日志最后出现 `FUNCTIONAL_WAVEFORM_PROJECT_CREATED`，并生成以下内容：

- `$CreateOut/project/waveform_generator.xpr`：可直接在 Vivado 2025.2 打开的工程；仍引用仓库源码，不能只搬走 XPR 后删除源码。
- `$CreateOut/vendor_ip/`：重新生成的 DDS IP；BD 及其 IP 在项目生成目录中。
- `$CreateOut/source_closure.txt`、`bd_cells.tsv`、`regenerated_board_design.tcl`、`ip_status.rpt`：源码闭包、BD 单元与 IP 状态记录。

脚本会生成 IP/BD targets、wrapper，关闭再打开工程并验证 BD，还会拒绝 locked IP。**这一步没有执行综合、布局布线、生成 BIT 或连接硬件。**

Linux 的对应入口如下（先安装同版本工具，安装根按本机修改）：

```bash
REPO="$PWD"
VIVADO=/opt/AMDDesignTools/2025.2/Vivado/bin/vivado
BUILD_ROOT="$HOME/dds-build"
mkdir -p "$BUILD_ROOT"
"$VIVADO" -mode batch -notrace \
  -source "$REPO/waveform_generator/tools/create_vivado_project.tcl" \
  -log "$BUILD_ROOT/create-01.log" -journal "$BUILD_ROOT/create-01.jou" \
  -tclargs "$BUILD_ROOT/project-only-01"
```

Linux 命令按仓库脚本接口提供；本轮 clean 工程生成实测平台为 Windows，未重复进行 Linux 实机验收。

### 2. 综合、布局布线与数值时序门禁

这一步耗时较长。`build_vivado.tcl` 会从源码**再次新建工程**，不能把上一步的 `$CreateOut` 传给它。使用另一个全新输出目录：

```powershell
$RouteOut = Join-Path $BuildRoot 'route-01'
& $Vivado -mode batch -notrace `
  -source "$Repo\waveform_generator\tools\build_vivado.tcl" `
  -log "$BuildRoot\route-01.log" -journal "$BuildRoot\route-01.jou" `
  -tclargs $RouteOut
if ($LASTEXITCODE -ne 0) { throw '综合或实现失败，请检查 route-01.log' }

& $Python "$Repo\waveform_generator\tools\check_routed_timing.py" `
  --route "$RouteOut\route_01" --output "$RouteOut\timing_gate.json"
if ($LASTEXITCODE -ne 0) { throw '数值时序未通过，不能标为时序闭合' }
```

Linux 对应的完整命令（沿用前面的变量，输出目录必须是新的）：

```bash
"$VIVADO" -mode batch -notrace \
  -source "$REPO/waveform_generator/tools/build_vivado.tcl" \
  -log "$BUILD_ROOT/route-01.log" -journal "$BUILD_ROOT/route-01.jou" \
  -tclargs "$BUILD_ROOT/route-01" &&
python3 "$REPO/waveform_generator/tools/check_routed_timing.py" \
  --route "$BUILD_ROOT/route-01/route_01" \
  --output "$BUILD_ROOT/route-01/timing_gate.json"
```

Vivado 成功标记为 `WAVEFORM_GENERATOR_ROUTED`；结果在 `route_01/`，包括 `routed.dcp`、`timing_summary.rpt`、`bus_skew.rpt`、`drc.rpt`、`cdc.rpt`、`methodology.rpt` 与触发链报告。数值门禁返回 0 时状态为 `ROUTED_NUMERICAL_TIMING_PASS_REVIEW_PENDING`，仍需人工审阅 CDC、I/O 覆盖、methodology、MTS/SYSREF 等。

**route 完成不等于时序通过。** 历史实现 WNS 为 −0.031 ns，数值门禁应拒绝该结果。不要通过降频、扩大例外或降低告警级别来掩盖失败。本轮文档复现没有重跑完整综合/实现，也没有新的时序闭合结论。

### 3. 导出硬件与构建 Vitis 软件

`build_vivado.tcl` 默认停止在 route，不自动生成 BIT/XSA。若要生成供部署候选使用的硬件文件，先完成上述时序和设计审阅，再在尚未打开工程的 Vivado Tcl Console 执行以下步骤。这里的路径要改成自己的 `$RouteOut`；若该工程已打开，则跳过第一行：

```tcl
open_project {D:/dds-build/route-01/project/waveform_generator.xpr}
launch_runs impl_1 -to_step write_bitstream -jobs 1
wait_on_run impl_1
if {![string match {write_bitstream Complete*} [get_property STATUS [get_runs impl_1]]]} {
    error {Bitstream generation failed}
}
open_run impl_1
file mkdir {D:/dds-build/hardware-01}
write_hw_platform -fixed -include_bit -file {D:/dds-build/hardware-01/waveform_hardware.xsa}
```

BIT 通常位于项目的 `waveform_generator.runs/impl_1/waveform_generator_top.bit`。以上是后续构建操作说明，**本轮没有实测当前源码的 BIT 导出和带 BIT XSA**。请记录本次生成文件的 SHA-256，不要填入历史 BIT/XSA 的哈希。

只想验证 Vitis 平台接口时，可以在已生成且验证过的工程中用 `write_hw_platform -fixed -file <new-file.xsa>` 导出**无 BIT 的 XSA**，然后只使用 `PlatformProbe`。它不是可部署硬件交付物；不能改名冒充匹配 BIT 的 XSA。

Vitis 软件构建默认 `MatchingCandidate`：要求输入 XSA 包含 BIT，并构建 standalone A53 程序、FSBL 和 PMUFW。`PlatformProbe` 允许无 BIT XSA，但成功状态也明确标为 probe。两者都不连接板卡。

Windows PowerShell 7：

```powershell
& "$Repo\waveform_generator\tools\build_processor.ps1" `
  -Xsa 'D:\dds-build\hardware-01\waveform_hardware.xsa' `
  -Output 'D:\dds-build\software-01' `
  -Vitis 'D:\AMDDesignTools\2025.2\Vitis\bin\vitis.bat' `
  -Purpose MatchingCandidate
```

Linux Bash：

```bash
export WAVEFORM_VITIS=/opt/AMDDesignTools/2025.2/Vitis/bin/vitis
export WAVEFORM_GIT="$(command -v git)"
bash "$REPO/waveform_generator/tools/build_processor.sh" \
  "$BUILD_ROOT/hardware-01/waveform_hardware.xsa" \
  "$BUILD_ROOT/software-01" MatchingCandidate
```

输出目录必须原先不存在。检查进程退出码、`console.txt`、`build_result.json`，不能仅看 `artifacts/` 是否有文件。正常结果分别为 `MATCHING_VITIS_2025_2_BUILD_PASS` 或 `VITIS_2025_2_PLATFORM_PROBE_BUILD_PASS`。产物包含 `artifacts/waveform_server.elf`、`fsbl.elf`、`pmufw.elf`、`waveform_hardware.xsa` 及对应的 SHA-256、软件 build ID、地址与链接内存检查记录。

Windows 2025.2 的官方 `vitis.bat --version` 会打印正确版本但返回 1；包装器仅对这个**版本查询**兼容返回 0/1，并检查 2025.2 banner。实际构建仍必须返回 0，且 JSON 状态必须与请求的 `Purpose` 一致。普通工具失败不能靠一行 PASS 文本绕过。

**仓库目前不自动制作 BOOT.BIN，不自动烧录或提供已验收的启动镜像。** 后续 BOOT.BIN/BIF、启动方式、JTAG/SD、实际参考时钟和外触发接线必须按目标板确认。不要直接套用他人的分区地址或将旧 ELF 与新 BIT 混用。`app/config/firmware_capabilities.json` 的 `expected_build_id=0x187D9B3C` 是历史设备身份；新构建需依据自己的结果进行配套验证，不能为了通过连接检查而随意改 ID。

### 4. 不接板卡的本地回归

以下 Windows 命令仍在仓库根执行，并沿用上面的 `$Repo`、`$Python`、`$VivadoRoot`。输出目录使用新名字：

```powershell
& $Python -m unittest discover -s "$Repo\tests" -p 'test_*.py' -v
if ($LASTEXITCODE -ne 0) { throw '主机 Python 测试失败' }
$env:PYTHONPATH = "$Repo\waveform_generator\python"
& $Python -m unittest discover -s "$Repo\waveform_generator\tests\python" -v
if ($LASTEXITCODE -ne 0) { throw '原有 Python 测试失败' }

$Gcc = 'D:\AMDDesignTools\2025.2\tps\mingw\10.0.0\win64.o\nt\bin\gcc.exe'
& $Python "$Repo\waveform_generator\tools\verify_processor.py" `
  "$BuildRoot\native-01" --cc $Gcc --vectors "$Repo\audit\vectors"
if ($LASTEXITCODE -ne 0) { throw '原生 C 测试失败' }

& "$Repo\waveform_generator\tools\verify_fpga_modules.ps1" `
  -Vivado $VivadoRoot -Python $Python -OutputDirectory "$BuildRoot\rtl-01"
```

`-Python` 要传**绝对路径**，因为 RTL runner 会切换工作目录。该 runner 自动按仓库配置生成真实 AMD DDS 仿真 wrapper，使用 XPM/UNISIM，跑 12 个 bench，成功结果写入 `verification.json`。这不是完整 PS/RFDC 板级仿真。C runner 使用 mock lwIP/MMIO，以 `--vectors audit/vectors` 加入跨语言帧，总共 45 次调用；它不替代 Vitis 目标 ELF 构建。

Linux 可复现 Python/C 部分：

```bash
python3 -m unittest discover -s tests -p 'test_*.py' -v
PYTHONPATH="$PWD/waveform_generator/python" \
  python3 -m unittest discover -s waveform_generator/tests/python -v
python3 waveform_generator/tools/verify_processor.py "$BUILD_ROOT/native-01" \
  --cc "$(command -v gcc)" --vectors "$PWD/audit/vectors"
```

MATLAB 当前主机链路测试，在 MATLAB 中先 `cd` 到仓库根目录：

```matlab
addpath('tests');
r = runtests({'tests/test_host_transport.m', 'tests/test_host_lifecycle.m'});
assertSuccess(r);
```

本轮依据当前代码核验的结果与限制见下方“本轮复现记录”。原阶段完整的 12 RTL、45 C、32 Python、14 MATLAB 测试证据仍在 [集成审阅报告](docs/INTEGRATION_REVIEW.md)。新加的构建工具测试与旧数量分开记录，避免混计。

### 5. 打开 MATLAB 界面

Windows 可双击 `start_lab.cmd`，或在 MATLAB 中 `cd` 到仓库根目录后运行：

```matlab
open_lab
```

先检查预览和离线测试，打开界面不会自动连接板卡或启动输出。启动器找不到 MATLAB 时，在 `paths.json` 的 `matlab_startup.matlab_executable` 填本机完整路径。路径换电脑通常只需改这一项；模型、数据、Python 路径都由 `paths.json` 解析。

仓库附带的是 Windows Python 可执行文件。Linux 上打开 GUI 前，需要把 `paths.json` 的 `paths.python_executable` 改成**本机可用的 Python 3 绝对路径**。此 GUI/Linux 组合未在本轮实机验收。不要同时把旧 `waveform_generator/matlab` 和当前 `app/source/matlab` 全部 `genpath`，否则同名接口会互相覆盖。

### 本轮复现记录

2026-11-13：在 Windows 新输出目录，以 Vivado 2025.2（SW Build 6299465 / IP Build 6300035）从当前源码生成工程，退出码 0，生成 DDS/BD/IP、XPR 并重开验证；约 104 秒。没有依赖旧工程或旧 IP cache。另以新会话 `validate_bd_design -force`、重新生成 output products，再成功导出无 BIT XSA，所有 synth/impl run 均为 `Not started`。详情、警告、实测 Tcl 和证据哈希见 [FPGA 工程重建实测](audit/FPGA_REBUILD_VERIFICATION.md)。

已知建模告警：`IP_Flow 19-4751` 提示 module reference 的 `PL_CLK` 初始缺少 `FREQ_HZ`。BD 脚本随后明确设为 400000000，约束周期为 2.500 ns。这是工程生成阶段告警的记录，不代表该时钟已通过 STA；没有静默降级或屏蔽该告警。

软件侧以这份**无 BIT XSA**实际完成 Vitis `PlatformProbe`，返回 0，状态为 `VITIS_2025_2_PLATFORM_PROBE_BUILD_PASS`：生成 A53 平台、FSBL/PMUFW、`waveform_server.elf` 和 map，地址、ELF、64 KiB 栈与保留 epoch 页检查通过。使用的是启动时冻结的构建脚本快照；随后只修正来源追溯与包装器校验，C/H/XSA 输入未变。这不是最终 release 的 `MatchingCandidate` 固件构建，不修改 GUI 历史身份。详细快照和证据见 [软件复现实测](audit/SOFTWARE_REBUILD_VERIFICATION.md)。

最终离线回归：原有 32 项 Python 加新增 18 项构建入口测试，共 **50 项通过**；**45 次原生 C、14 项 MATLAB** 及五类波形编译 selfcheck 通过。本次没有再次全跑 12 个 RTL bench，相关基线证据见前述集成审阅。

**仍未完成：** 当前源码完整综合/布局布线及时序关闭、当前配套 BIT/带 BIT XSA/部署 ELF/BOOT.BIN、真实以太网通信、MTS/SYSREF、DAC0/1 触发与模拟 RF 测量。请以每一阶段真实日志与验收记录为准。

## 以下为原 main 的历史说明（2026-10-16）

当前 Linux 工程源代码位于 [waveform_generator/](waveform_generator/)，文件、模块和构建入口均按功能命名。Vivado/Vitis 2025.2，器件 xczu47dr-ffve1156-2-e，波形时钟 400 MHz。

- 普通 CW、LFM、补偿 LFM、二次 NLFM；MATLAB 配置 PRI 和可调脉宽，DAC0/DAC1 对应 RF 有效包络。
- 最多 256 点 CW 捷变频：码流循环或带种子的随机模式，外触发推进，触发间保持 CW；原波形组捷变已移除。
- [工程与构建入口](waveform_generator/README.md)、[功能说明](waveform_generator/docs/CURRENT_FUNCTIONS.md)、[命名依据](waveform_generator/docs/NAMING_GUIDE.md)。
- [本次收尾记录](waveform_generator/docs/BUILD_ACCEPTANCE.md)、[原生报告](waveform_generator/reports/accepted_implementation/)、[检查点与校验清单](waveform_generator/delivery/accepted_implementation.json)。

2026-10-16 保留用户认可的实现：WNS **−0.031 ns**、TNS **−3.455 ns**，setup 尚未完全收敛；hold、脉宽和 bus skew 检查通过，数字功能回归通过。本版没有新 bitstream 配套交付，未烧录、未进行板上 RF 验收。大型 routed DCP 与完整构建日志保留在原 Linux 构建目录，仓库中记录路径及 SHA-256。

此前的 `DDS_Agility_NLFM_minimal_20261015_122831.zip` 和 `SHA256SUMS.txt` 保留作迁移历史；其中的固件不代表当前新源码。新工程使用上面的源码目录；历史迁移步骤见 [HANDOFF.md](HANDOFF.md) 后续历史部分。

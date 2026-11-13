# FPGA 工程重建实测（2026-11-13）

本记录验证当前源码在 Windows + Vivado 2025.2 上能重建工程、生成 IP/BD、验证 BD，并导出不含 BIT 的固定平台 XSA。**没有运行综合、实现、时序签核、BIT 生成或板卡操作。** 不复用历史 implementation reports 声称当前源码通过。

## 环境和范围

- 源码：`C:/Users/RyanGin/Documents/DDS_Integration_20261113/waveform_generator`。
- 独立输出：`C:/Users/RyanGin/dds_rebuild_20261113`；没有覆盖旧工程。
- Vivado：`D:/AMDDesignTools/2025.2/Vivado/bin/vivado.bat`，2025.2，SW Build 6299465，IP Build 6300035，SharedData Build 6298862。
- 器件：`xczu47dr-ffve1156-2-e`；工程 `waveform_generator`，顶层 `waveform_generator_top`，BD `waveform_system`。
- 重建入口按脚本位置定位仓库内 RTL、约束和 BD，不依赖旧 `/home/ryangin/...` 工程、DCP、BIT、XSA 或用户 IP repository。`dds_sine_generator_config.json` 是配置记录；实际 DDS 创建参数在 `create_vivado_project.tcl` 内。
- 需要安装上述器件支持和 Vivado 2025.2 自带 IP。此次 IP 状态无锁定；不据此断言另一台机器已具备综合/实现许可。
- 源码 FPGA 文件及构建 Tcl 未作修改。测试脚本与二进制产物留在独立输出目录，不作为仓库固件发布。

## 工程创建：已执行，退出码 0

以下是实际调用。普通复现者将 `$src` 与 `$out` 改成自己的绝对路径，输出目录必须没有 `project/`。建议 Windows 使用短、无空格的输出路径。先创建目录并切换过去，避免日志和 `.Xil` 写入源码目录。

```powershell
$src = 'C:/Users/RyanGin/Documents/DDS_Integration_20261113/waveform_generator'
$out = 'C:/Users/RyanGin/dds_rebuild_20261113'
$vivado = 'D:/AMDDesignTools/2025.2/Vivado/bin/vivado.bat'
New-Item -ItemType Directory -Path $out
Set-Location $out
& $vivado -mode batch -source "$src/tools/create_vivado_project.tcl" `
  -log create.log -journal create.jou -tclargs $out
if ($LASTEXITCODE -ne 0) { throw "Vivado failed: $LASTEXITCODE" }
```

实际首轮运行于本机时间 15:21:32–15:23:16（UTC+08:00），约 104 秒。`create.exitcode` 为 `0`；日志最后包含 `FUNCTIONAL_WAVEFORM_PROJECT_CREATED`。

生成并检查：

- `project/waveform_generator.xpr`，源码仍引用仓库位置，不能只搬走 XPR 后删掉源码。
- `project/waveform_generator.srcs/sources_1/bd/waveform_system/waveform_system.bd`。
- `project/waveform_generator.gen/sources_1/bd/waveform_system/hdl/waveform_system_wrapper.v` 及 BD/IP output products。
- `vendor_ip/dds_sine_generator/dds_sine_generator.xci`，以及 `vendor_ip/dds_sine_generator/sim/dds_sine_generator.vhd`（AMD 原生 DDS 仿真 wrapper）。
- `source_closure.txt`（19 条编译顺序源路径，文件存在检查全部通过）、`bd_cells.tsv`、`regenerated_board_design.tcl`、`ip_status.rpt`。
- `report_ip_status` 共 17 个 IP，包括 module references；无锁定 IP。AXI Interconnect 2.1 和 Slice 1.0 标记为 `Up-to-date (discontinued)`，本次不升级 IP。

## 强制 BD 验证及无 BIT XSA：已执行，退出码 0

创建工程后，以新的 Vivado 会话执行以下 Tcl，并运行 `vivado.bat -mode batch -source verify_export_probe.tcl -log probe_fresh.log -journal probe_fresh.jou`：

```tcl
set out [file normalize [file dirname [info script]]]
open_project [file join $out project waveform_generator.xpr]
if {[get_property PART [current_project]] ne "xczu47dr-ffve1156-2-e"} {error "Wrong part"}
if {[get_property TOP [get_filesets sources_1]] ne "waveform_generator_top"} {error "Wrong top"}
open_bd_design [get_files */waveform_system.bd]
validate_bd_design -force
save_bd_design
generate_target all [get_files */waveform_system.bd]
set freq [get_property CONFIG.FREQ_HZ [get_bd_pins rf_reference_inputs/PL_CLK]]
if {$freq ne "400000000"} {error "Wrong reference clock: $freq"}
foreach ip [get_ips -quiet] {if {[get_property IS_LOCKED $ip]} {error "Locked IP: $ip"}}
puts "REFERENCE_CLOCK_HZ=$freq"
foreach r [get_runs] {puts "RUN_STATUS $r = [get_property STATUS $r]"}
write_hw_platform -fixed [file join $out waveform_generator_platform_probe_fresh.xsa]
puts PLATFORM_PROBE_XSA_EXPORTED_WITHOUT_BITSTREAM
close_project
```

`probe_fresh.exitcode` 为 `0`，日志确认 `REFERENCE_CLOCK_HZ=400000000` 和 `PLATFORM_PROBE_XSA_EXPORTED_WITHOUT_BITSTREAM`，所有 synthesis/implementation run 为 `Not started`。

`waveform_generator_platform_probe_fresh.xsa` 为 619292 字节，ZIP 内 11 个文件，含 `waveform_system.hwh`、`psu_init.*`、`xsa.xml`/`xsa.json`，**零个 `.bit` 文件**。它只用于 Vitis `PlatformProbe`，不是可部署固件，也不是 `MatchingCandidate`。

第一次额外探测在 `validate_bd_design -force` 后未重新生成 output products，虽然 export 退出码为 0，却出现 `[Vivado_Tcl 4-412]` stale 警告。因此弃用第一次 `waveform_generator_platform_probe.xsa`，加入 `save_bd_design` 和 `generate_target all` 后导出上述 `_fresh.xsa`。最终日志没有 stale、ERROR 或 CRITICAL WARNING。重新打开第一次探测后的工程时出现一个自动 protocol-converter XCI 缺失警告，随后 `generate_target all` 重建该文件并确认存在。

## 警告保留及解释

工程创建日志为 **0 条 ERROR、1 条 CRITICAL WARNING**，不能称为“零告警构建”：

- `[IP_Flow 19-4751] Bus Interface 'PL_CLK': FREQ_HZ bus parameter is missing for output clock interface.` 发生在创建 `rfdc_sysref_bridge` module reference 时，RTL 没有提供这个接口元数据。BD 脚本随后显式将 `rf_reference_inputs/PL_CLK` 的 `CONFIG.FREQ_HZ` 设成 `400000000`。独立强制验证确认该值；`pl_reference_clock.xdc` 另有 2.500 ns 物理时钟约束。这不等于 STA 已通过，也没有消除原始告警。
- `[BD 41-237]` 两条 AWUSER/ARUSER 位宽提示：PS `M_AXI_HPM0_LPD` 为 16，自动 AXI protocol converter 侧为 0。BD 验证返回成功，协议与实际综合仍需后续检查。
- `[BD 41-1306]` 8 条 SPI/debug interface 单独信号覆盖连接提示；脚本显式连接这些引脚。`[BD 41-2925]` 提醒重建 BD 所需 module references 必须可用。
- `[Runs 36-537]` 17 条 synthesis Tcl hook 未纳入 `utils_1` 的提示。正常重建使用仓库内 `tools/synthesis_threads.tcl`；仅归档/搬迁生成的工程而不带源码可能丢失 hook。
- `[BD 41-1753]` 提醒 Windows 长路径风险。另有 IP 生成时覆盖本次输出目录内的约束文件、时钟端口缺少 interface association 的提示。
- 本机 board repository 扫描出现 53 条 `[Board 49-26]`，涉及未安装的其他器件，以及空 `BOARD_PART` 的 `[Project 1-5713]`。此工程按 `-part xczu47dr-ffve1156-2-e` 创建，不依赖板卡 preset；目标器件成功加载。

## 综合、实现和交付边界

- `tools/build_vivado.tcl FRESH_ABSOLUTE_OUTPUT` 会从头重建，运行 `synth_1`，再把 `impl_1` 运行到 `route_design`，输出 `route_01/` 下的 timing、bus skew、CDC、DRC、methodology、clocks、trigger-route 报告和 `routed.dcp`。本次**未执行**该完整流程。
- 它不是在已有创建输出目录上继续运行的入口；先试过 create 脚本后，完整 batch 构建须换另一个新输出目录，或在已有 XPR 中显式运行 synth/impl。
- `tools/check_routed_timing.py --route OUTPUT/route_01 --output OUTPUT/timing_gate.json` 单独判断数值时序，失败返回 3。完整构建返回 0 不能替代这道 gate，也不能替代 CDC、未约束路径、DRC 和方法学人工检查。
- 仓库原有脚本不生成 BIT、带 BIT 的 XSA、BOOT.BIN，不连接 JTAG、不下载硬件。BIT/XSA 导出命令可参考所装 Vivado 2025.2 的 `doc/eng/man/write_bitstream`、`write_hw_platform`；README 的后续导出步骤需标注尚未在本次完整实现上实测。
- 历史实现 WNS −0.031 ns 仍是历史记录，不能归到这次工程创建测试；当前源码尚无新的时序或 RF 签核。

## 本机证据校验

日志和二进制只留在前述独立输出目录。SHA-256：

```text
bb400d77a9409bef839b6504d35e2d0494104f604c8fdec2d960fdd971303fb8  create.log
842460ffdcc9ebf1bc972bfb47e7e034d5d19207046e0c88a5865c6a354ae967  probe_fresh.log
f63fa1842c8949df96a5f776d8c4af094b22942cd2ad4b80f481e52d750a5b14  waveform_generator_platform_probe_fresh.xsa
ac55700460633c8ad5305e6a27114308c376572afba21c7863ec1292f1543b36  ip_status.rpt
afab7ad93a55a9015bece706cc03ebee62891a6758af5d50d3a41915183bfad2  tools/create_vivado_project.tcl
2090b5cc95d2d86c21b02da2e1b4651fd34454bc72c7b5299dee90f026731ea5  fpga/board/create_waveform_system.tcl
```

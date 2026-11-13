# FPGA RTL 逐模块审阅与离线验证

日期：2026-11-13。RTL 基线：main `ebec94797a1c4e1efd1630122e2173a194d3f1f3`；FPGA 追溯分支 `1a7deb73a61d2bafa87904156fc58c35004f6344` 的 RTL 与其相同。

## 结论与边界

15个RTL文件实际定义16个模块。新增测试使用 Vivado/XSim 2025.2、真实XPM模型及依据仓库JSON重新生成的 DDS Compiler 6.0 rev28 仿真模型，没有使用简化正弦stub。没有连接硬件、烧录或测量模拟RF。

发现并先复现、再修复了一个明确的冷配置入口缺陷：`waveform_engine` 的 opcode12 接受零通道使能、无效末词样本数及超出PRI的几何参数。新测试在原RTL上收到成功0而非错误35；修复后合法和非法边界均通过。修复不增减正常信号生成或物理触发路径的流水级，只在已有冷配置状态中校验。

**本报告不等于板级验收或“所有情况均无误”。** 顶层已删除32个未连接内部wire及6条悬空LMK别名assign，实际wrapper实例和LMK输出/MISO连接逐字保持不变并重新语法编译。顶层板级wrapper/RFDC/PS完整系统未在本次仿真中展开；未进行修改后综合、布局布线、setup/hold/CDC签核、MTS对齐或硬件验证。历史bit/ELF及其时序结论不能作为修改后源码的新构建结果。

## 模块清单

| 模块 | 作用与审阅结果 | 动态验证/限制 |
|---|---|---|
| clock_domain_session | 必需。异步断言、本地同步释放；远端reset请求保持至往返完成，防止停钟丢失短reset；protocol_ready负责会话隔离，不直接合并复位源驱动宽数据寄存器。 | 新独立bench：两端独立reset、双reset、分别停止另一端时钟后短reset及恢复。 |
| cw_hop_controller | 必需。256点/256序列表、16 lane Q60相位展开；START只武装，物理沿提交；busy沿不消费RNG；等待真实输出ack；故障撤销sealed。 | 原tb_hop_random独立oracle；原tb_frequency_hopping集成。参数位宽限定最多256点/序列和1..63 drain周期，本工程使用256/256/48。 |
| dac_stream_fanout | 必需。八DAC边界镜像、Tile0逐样本触发、局部零化。不是通用可排队AXIS：有有效RF时任一所需TREADY下降即停止并粘滞fault，不重放波形。 | 新独立bench检查镜像、逐lane门控、source_zero、stall零化与clear恢复；集成测试覆盖最终边界所有权。 |
| differential_clock_buffer | 必需。IBUFGDS+BUFG设备时钟输入封装。 | 新bench使用真实unisims验证差分高低电平传播；不能据此证明板端电气/抖动/约束。 |
| parallel_phase_generator | 必需。Q60相位模运算/舍入、幅度舍入饱和、16样本差分展开、启动cache、四槽预取和故障quarantine。CE下降不是无损暂停。 | 原tb_parallel_phase独立多项式oracle，长波形、缓存切换、准备/提交、非法START、幅度fault隔离。 |
| rf_envelope_gpio | 必需。debug[190]到GPIO的单级包络寄存器，异步复位同步释放。旧PULSE_CYCLES不再伸展包络，仅兼容BD参数。 | 新support bench明确检查单周期高电平不被拉长、复位；原包络集成bench。 |
| rf_trigger_gpio_adapter | 必需。IPI Verilog封装、pad0原始触发直通；同步发生在engine三级trigger_sync中。 | 新support bench检查方向和直通；engine/AXI集成触发检查。 |
| rfdc_sysref_bridge | 必需。PL参考时钟先采SYSREF，再到ADC/DAC域。当前是保留SYSREF相位关系的采样结构，不是通用两级异步脉冲同步器。 | 新bench只检查稳定高/低传播。目标时钟关系和采样setup/hold须在完整BD/STA/MTS中确认；未经时序证据不盲加同步级改变延迟。 |
| supervisor_debug_signals | 必需。确定宽度50-bit调试拼接。 | 新support bench逐字段核对。 |
| system_status_monitor | 必需。双级ASYNC_REG采样、heartbeat双沿计数、SYSREF上升沿计数、sticky。多bit状态只供调试，不保证原子快照；窄于clk100的脉冲可能漏采。 | 新support bench检查2级延迟、无重复计数、下降沿语义、sticky、复位。不是精确事件计数器。 |
| waveform_axi_adapter | 必需。Vivado IPI Verilog外壳，8路256-bit AXIS完整映射，旧quality输入显式绑0。 | 新AXI bench直接实例化adapter；ID、独立AW/W、B/R背压、非法请求、完整返回及远端reset。 |
| waveform_axi_registers | 必需。AXI-Lite AW/W独立缓存、32参数词、64响应词；1024-bit命令mailbox和两次1024-bit冻结响应跨域传送。远端reset不吞本地已承诺AXI响应。 | 新AXI bench与原RF/CW集成bench，含波形域reset和两chunk响应高字段。 |
| waveform_command_decoder | 必需。命令检查、CRC、profile/segment展开与上传状态；废弃opcode8/14/15必须拒绝。 | 新独立bench检查forward、2048-bit响应、CRC故障、清错和session中止；原包络集成覆盖合法表上传。 |
| waveform_engine | 必需。两个通道控制、命令状态机、DDS流水、校正、PRI/trigger、输出事件所有权。修复opcode12入口几何验证。 | 新独立边界bench；原RF/CW和新AXI集成。需要新实现时序验收。 |
| channel_correction_memory | 必需，定义在waveform_engine.sv中。16-bank XPM BRAM；生产LOCAL_COLD_COPIES写地址/数据先稳定一级再dispatch。 | 新独立bench65次读，16bank首尾、连续跨bank、cold优先级、runtime禁用、5边沿valid、clear丢弃在途token且保留RAM。 |
| waveform_generator_top | 必需。板级端口、LMK SPI、GPIO/RFDC接口和生成BD wrapper。 | xvlog语法检查与BD连接静态对照；未展开完整waveform_system_wrapper，因此没有单独板级动态通过声明。 |

## 修复证据

新增 `tb_engine_bounds_audit.sv` 在未修改RTL上失败：

`Fatal: bounds opcode=12 rc=0 expected=35 enable=00000000 packed=10100000 start=00000000`

最小修复：

- enable必须1..3，slot只能0，周期非零。
- packed fine/tail保留位必须零，两个tail均1..16，避免截断接受和非法位移。
- 对启用通道验证 `start*16 + (length-1)*16 + fine + tail <= period*16`，加法前扩为37位，防32位回绕；禁用通道不限制无效start。
- 沿用现有错误35和CMD_READ/CMD_CHECK延迟，没有更改有效数据路径。

修复后bench覆盖12种slot配置：正常、enable零/超范围、tail零/17、fine保留位、超过PRI、0xffffffff溢出、刚好末边界、细样本进位和禁用通道。

## ABI与分层边界

- MMIO 0x000 = `0x56313038`；0x004 = `0x00030003`。
- MMIO 0x014及响应word40 = `0x43575132`（CWQ2能力标识），不是PS软件构建哈希。
- 参数窗口0x100..0x17c为32词；响应0x200..0x2fc为64词。
- 当前在线普通波形每通道最多128段；CW点/序列表各256。历史512/4096容量不可用于此实现。
- 软件的caps 0x300和PS `expected_build_id=0x187D9B3C`必须在软件层分别验证，不得用CWQ2字段冒充软件build，或把历史build推定为本次新构建。
- 现有schema2/legacy_quality分支部分不可由当前生产BEGIN入口到达；legacy_quality从未置1。综合能剪掉常量分支。保留外部端口/BD兼容壳不等于重复硬件。彻底移除旧源接口须单独更改BD/HAL契约并回归，本次不做未经验证的批量删除。

## 复现

在Windows PowerShell运行：

`./tools/verify_fpga_modules.ps1 -Vivado D:\AMDDesignTools\2025.2\Vivado -Python ../app/runtime/python/python.exe`

输出默认到一个新的临时目录；可用 `-OutputDirectory` 指定新目录。脚本根据JSON生成真实DDS仿真IP，自动识别vendor库，编译真实XPM/全部RTL，生成5组包络fixtures及1,002,000条随机oracle，逐bench检查工具退出码、错误日志和唯一通过标记，写verification.json。`-Tests`可选子集；`-DdsWrapper`可复用已核对参数的wrapper。

原Linux脚本保留；新增Windows入口不修改其行为。新增runner自身已执行support+decoder烟测并得到verification.json PASS。所有验证日志保留在本地 `tests/rtl/audit_work` 和 `tests/rtl/runner_smoke`，这些生成目录不是源码交付物，不应提交Git。

## 本次实际运行记录

- 新模块测试：support、session、fanout、physical clocks、correction RAM、engine bounds、command decoder均通过。
- 相位：204,241词，6,535,712个值，798次读；hot/quality/非法START/fault隔离/local-start分项通过。
- CW AXI集成：256点，13次切换，2次环绕，故障reload；35次最终边界marker，491,272项检查通过。
- RF包络：5案例，774,656个样本，1,364,514项检查通过。
- 新AXI bench通过：独立AW/W、B/R背压、错误响应、两chunk完整快照、wave域reset后会话清空且不吞本地AXI响应。
- CW随机oracle通过1,002,000次跳频，覆盖2/3/5/127/129/255/256点、多seed、busy不消费RNG、seed重启、256序列回绕及fault reload。
- 合计12个行为bench全部获得预期通过标记，逐份日志排除Fatal/Error/$fatal。原RTL失败证据单独保留，不混入通过集合。汇总及16个模块所在15份RTL的SHA-256存于本地 `tests/rtl/audit_work/verification.json`。
- 全部15份RTL通过xvlog语法分析。板级顶层未展开，不计入动态覆盖通过。

## 工作记录

1. 读全局/仓库约束和15个RTL文件，补出第16个模块，核对BD/寄存器/软件几何校验。
2. 原样生成DDS仿真IP，先跑模块小bench与真实XPM RAM。
3. 用独立非法slot bench复现入口缺陷，最小修复，重新运行至通过。
4. 新增复位/停钟、AXI独立通道与背压、decoder故障/会话、fanout、物理时钟、GPIO/debug测试。
5. 执行原始相位/RF包络/CW集成/百万次随机oracle回归，记录限制，不以仿真替代硬件或实现时序。

# 逐项审阅与重构顺序

审阅对象为主线提交 `f624e1f247a77b556c605c98f6f09d53144614df`。附件中指向 main 的链接会移动，以下源码和报告名均以此提交为准。此次功能修改范围是 Python 上位机。PL、PS 和 XDC 的建议作为后续独立变更。

## 基线与时序

| 证据与附件意见 | 判断和拟实施的变更 | 验收依据 |
|---|---|---|
| 附件称 PR #5/#6/#7 均未重新布线 | 修正。仓库的 `FPGA/reports/accepted_implementation` 为历史实现，WNS −0.031 ns；`audit/DESKTOP_BUILD_20261114.md` 记录另一版本 −0.254 ns。本机 11 月 21 日的 build_manifest 记录 PR #6 的 `87589cc` 已综合、布线并导出 BIT/XSA。其 WNS −0.131 ns、TNS −24.831 ns、765 个失败端点，hold +0.006 ns、脉宽 +0.250 ns、bus skew +2.069 ns。上述三组结果都不能签核 #7。 | 使用 2025.2 从目标 SHA 新建工程，保存 checkpoint、报告、约束覆盖、版本和产物散列。 |
| 负 setup、冷配置路径、高扇出和时钟偏斜 | 接纳“时序未闭合”。历史 setup 前三条确实分别经过 compact_data 的使能、LUT 写地址、cache_written 的使能。建议先建立 #7 的失败路径分组，再逐项对译码 / 数据 / 提交使能配对打拍。不同提交、实现指令和布局会改变路径顺序。 | 相同器件与 400 MHz，比较 WNS/TNS、失败端点、hold、脉宽、bus skew、未约束路径和触发至 DAC 的实际拍数。 |

## 控制、时钟与复位

| 附件条目 | 决定与理由 |
|---|---|
| 每帧短 TCP、CWQ2 需要数百次握手 | 接纳性能测量；保留现有 PS 下短连接的生命周期。频点、索引、封存、状态检查确有多帧；耗时须按模式实测，不能把命令数直接当成实测握手数。后续先用环回及板上时间戳拆分建连、协议和 MMIO 延迟，再增可协商的批处理或长连接。断线、重启和 ACK 丢失必须保持结果未知并可核对。 |
| MATLAB 与 Python 通过临时文件 / 子进程交互 | 接纳。Python 上位机在进程内导入现有整数波形编译器；序列化格式、定点精度和对旧向量的兼容分别验证。 |
| 普通计划与 CWQ2 两套 PS 状态，接收回调忙等 | 接纳。见 `waveform_tcp_server.c` 的 cw_api_active/loaded 与 `waveform_hw_access.c` 的两个按毫秒计时的等待循环。建议增加统一所有权和可轮询命令，按请求 ID、epoch、结果分开记录。20 ms 是代码里的超时阈值，每笔事务实测延迟另测。用慢 MMIO、断线、STOP 抢占、迟到 ACK 和重复帧覆盖两种模式。 |
| 切换 HOP 前的零幅度普通预加载 | 有条件接纳删除。它在当前固件上清除旧补偿状态；Python 保留这一步。先由 PL 定义显式清除并回读，再让 PS 宣告能力、主机按能力选择路径。 |
| 启动日志误报 WP2_VALIDATE_ONLY | 接纳。`waveform_tcp_server.c` 根据 transaction_manager 选择文案，但普通波形运行时由 waveform_manager 提供。日志改为报告实际注册的两种处理器和就绪状态，用两种构建分别测试。 |
| 512 KiB LUT 与命令共用宽邮箱，建议 AXI 存储窗口 / DMA / FIFO | 接纳分开评估。每表 65,536 词，每条至多 29 词，满双表需要 4,520 次数据写命令，另外还有控制命令。先记录加载延迟和实际 FF 层级；原子切换活动表、CRC、写后校验及中断恢复须先定义。独立 AXI 存储窗口可先原型，DMA 与改窄邮箱留到吞吐数据支持时。 |
| Tile0 包络和 Tile1–3 镜像的 Nyquist / InvSinc 初值不一致 | 接纳。BD 显式指定 DAC_Nyquist02、DAC_Nyquist32 和 DAC_Invsinc_Ctrl32；PS set_dac_nyquist 逐块读回，但沿用各波形块现有的滤波开关。建议为八个物理输出建立明确启动表，统一 BD 和 PS 配置，在首次启动和切区后回读。模拟频响差异幅度仍需实测。 |
| PL_SYSREF 复用时钟缓冲电路、LVDS 声明不同 | 接纳核对并拆出专用差分数据接收。参考 `differential_clock_buffer.v`、`rfdc_sysref_bridge.v`、板级 XDC。以管脚实际 bank、电压和实现后的 IO 标准定案；对照板上 SYSREF 与参考时钟的关系约束输入并验证采样窗口。不要凭源文件的字符串差异声称 MTS 已实测失效。 |
| PL_CLK 经 BUFG 再入 MMCM、LATE 主时钟覆盖 | 接纳拓扑试验。历史 CLKC-28/56 为 Advisory。当前主时钟上移到外部管脚还覆盖了时钟向导上游的采样寄存器。重新绑定时钟后检查上游及派生时钟、jitter 和 generated clock 覆盖，再考虑删除 LATE XDC。 |
| ADC AXIS clk_out2、复位和 SYSREF 在 clk_out1；建议禁用四个 ADC | 接纳同域检查。两个 400 MHz 输出具有共同来源，建立实际相位和跨树偏差证据。ADC 数据未消费，但 PS 会启动、读状态并执行 MTS。建议先做单独的 DAC-only 构建选项，再联动 BD、PS、XSA、初始化诊断和板上 DAC/MTS 验证。节省 4,000 LUT 和消除 8 条告警均为待测。 |
| CDC-10 两条源端组合路径 | 接纳。clock_domain_session 对 reset 和 reset_seen 组合后进入 XPM。改为能保持请求直到对端确认的源端状态，维持停钟、单域短复位和公共输出立即失效语义。补做双域停钟、复位重叠和在途命令测试，再查 CDC-10。 |
| 12 条 CDC-11、4 条 CDC-13、监视器四位总线与 SYSREF 扇出 | 分项接纳。历史报告中有 RFDC IP 内部控制端点，也有复位与调试分支。逐条以起点、终点和接收语义分类。四位逐位同步只能作独立指示；需要同拍状态时用快照握手。单凭监控域采样不能计全窄脉冲。不能承诺关 ADC、删监视器即可消除特定数量。 |
| proc_sys_reset 的 ext_reset_in / dcm_locked 及 PS 软复位；监视器直接接 pl_resetn0 | 接纳设计审查。先导出 IP 的输入有效极性及未接脚默认值，明确 PS 何种复位应停止 PL 输出，再接入锁定信号和域内复位。监视器改用 100 MHz 域同步释放的复位。仿真覆盖启动、失锁、PS 独立复位和重新锁定。 |
| 32 路 DDS reset 从异步改为同步 | 条件接纳。检查 DDS IP 对 ARESETn 的持续周期、停钟时应否强制拉低和输出屏蔽；按控制集与复位扇出实测决定。 |
| TIMING-18 与 SYSREF / trigger1 / SPI 的 IO 约束 | 采纳约束覆盖检查。历史报告两个对象是 PL_SYSREF_P 和 trigger1。SPI 应以实际外部时钟与板级时序单独审核。缺少外设建立/保持时间和板走线数据时保留未定项，禁止填零凑通过。 |
| trigger0/1 用 inout、trigger1 输入无负载 | 原则接纳；先核对封装和板上双向复用。若方向固定，输入和输出分别建模，保持管脚、有效电平及原延迟不变，复查 BUFC-1 和输出约束。 |

## 资源、工具与仓库治理

| 附件条目 | 决定与理由 |
|---|---|
| DDS 单正弦 / LUT-only / Taylor，保证 16 位 SFDR 与少于 16 BRAM | 接纳单正弦和 LUT-only 对照试验，拒绝数值承诺。IP 原配置输出 14 位，使用相位偏置输入；16 位端口容器不能证明 16 位精度。固定相位、幅度、有效信号延迟和并行吞吐，分别合成基线、单正弦和 Taylor 变体，比较资源、位误差和谱线。 |
| 128 BRAM36 改成 16 URAM | 接纳原型。当前每通道 16 个 4096×32 bank；总容量下限不能代替单词写粒度、端口并发、地址映射、读延迟和布局试验。打包两个词还要证明半字更新不破坏相邻数据。以冷写回读与运行时读的完整向量和 routed timing 决策。 |
| 解码器常系数乘法、8 个 DSP 对应 32 条 DRC | 采纳对比试验。历史利用率与 DPIP-2/DPOP-3/DPOP-4 的数量吻合。移位加减与 DSP 内部流水两种方案均需检查符号、截断、延迟和事务完成顺序。保留更好的实现，不以消除告警数为目标。 |
| 大面积 KEEP/DONT_TOUCH、未使用 bank 位、高扇出、RTSTAT-10 | 采纳按网分组放开的试验。区分寄存器位宽、综合后二级复制和真正无负载的实例。用 routed checkpoint 确认扇出、拥塞、跨区和约束生效，逐组比较 phys_opt 自动复制；不能从属性文本直接得到可删除的 FF 数。 |
| 相位发生器算术移至 DSP、静态幅度路径删减 | 作为独立设计探索。历史双通道约占 88,569 LUT，值得剖析；要求固定采样吞吐、相位边界和启动延迟。没有比较实现支持节省 30–50%。 |
| 两套 ILA 固化 | 接纳独立构建开关。保留可诊断的 debug 配置；production/debug 输出各自的端口清单、探针、资源和时序，复核与触发输出关联的 debug_trace 信号。 |
| 用 SmartConnect 替换 AXI Interconnect | 暂缓。互联品牌和 IP 代际本身不足以证明瓶颈。先保留地址空间与访问语义，等总线延迟、资源或迁移需求支持后单独比较。 |
| q*_axis、legacy_quality、WAIT_QUALITY、b0[0:0]、correction_* | 条件接纳。逐项查 BD wrapper、协议拒绝分支、PS 的 transaction_manager 路由和 native 历史兼容测试。一元素数组本身不是死代码。先隔离历史构建和兼容入口，再在正反例覆盖后删除。 |
| 历史 ZIP、Python 运行时、验证治理 | 采纳由 uv 锁定 Python 依赖。保留现有 native、编译器和硬件向量作为独立判断依据。迁移 ZIP 含历史材料，依仓库规则保留追溯；以后可先发布带 SHA 的可恢复归档再单独决定移除。 |

实施顺序为 Python 等价迁移 → 对 #7 建立新的 routed 基线 → 时钟/复位/CDC 和 RFDC 初值 → 单变量资源对照 → 新协议。每一步独立验证、独立回退；接口或波形延迟变更必须同时覆盖 PL、PS 和主机。板级时钟与 MTS 的设计依据见 [AMD PG269 的 PL SYSREF 采样](https://docs.amd.com/r/en-US/pg269-rf-data-converter/PL-SYSREF-Capture) 和 [MTS 同步步骤](https://docs.amd.com/r/en-US/pg269-rf-data-converter/Synchronization-Steps)。


## 本机 Python 迁移验收

2026-11-29 在 Windows 上验证上述主线基线加本地迁移改动。运行环境为 uv 0.12.22 和 CPython 3.12.15，依赖锁见 Host/uv.lock。

| 验证对象 | 本次结果 |
|---|---|
| 项目与编译器回归 | 项目 120/120，FPGA 目录的独立编译器回归 21/21，均零跳过。原生 C/mock 的 45 个必需测试通过。 |
| MATLAB 编译对照 | 20 个样例与 R2026b 原版输出逐字节一致，覆盖普通模式、补偿 LFM、HOP 和随附预设。独立生成的 11 个 CWQ2 帧与仓库历史向量逐字节一致。 |
| 操作界面与采集 | 从项目之外启动真实 Tk 窗口，两款示波器预设与四种波形编译可用。离线字节端点覆盖武装、启动、完成、停止回读和下载。武装期间变更固件配置会阻止 START，完成回执丢失会进入清理流程。 |
| 分析与数据 | Python 可读历史 MAT v5/v7.3；新写的 raw_scope.mat 和 experiment.mat 可被 MATLAB R2026b 读取，核对了采样向量、采集 ID、补偿 cell 表和通道结构体。 |
| 未运行 | GitHub hosted CI、Vivado/Vitis 重建、物理 FPGA/示波器与射频测量。本次没有修改 RTL、XDC 或 PS 源码。 |

可在仓库根目录复核 Python 测试。Windows 已安装的 uv Python 3.12 即可运行。

~~~powershell
Host\start_lab.cmd --check
Host\start_lab.cmd --gui-smoke
uv run --project Host --locked --managed-python --no-python-downloads --python 3.12 python tools/ci/run_unittests.py --start-directory tests --minimum-tests 120
uv run --project Host --locked --managed-python --no-python-downloads --python 3.12 python tools/ci/run_unittests.py --start-directory FPGA/tests/python --import-path FPGA/python --minimum-tests 21
~~~

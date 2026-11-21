# 2026-11-13 集成交接入口

当前统一源码与界面入口见根目录 README 和 docs/INTEGRATION_REVIEW.md；MATLAB 运行根目录 open_lab.m。以下全部为历史阶段记录，不代表本次修改后的固件、时序或硬件验收。本次未部署或启动硬件。

# 历史工程：Linux 功能命名版本（2026-10-16）

当前源目录为 [waveform_generator/](waveform_generator/)，从 [README](waveform_generator/README.md) 开始。MATLAB 入口为 `waveform_generator/start_waveform_control.m`；Vivado 重建入口为 `waveform_generator/tools/build_vivado.tcl`。当前已移除波形组捷变，保留最多 256 点 CW 码流/随机捷变频及普通脉冲波形。

本次数字功能回归通过，400 MHz 所选实现 WNS −0.031 ns、TNS −3.455 ns，setup 尚未完全收敛；用户明确接受当前时序并要求保留收尾。hold、脉宽及 bus skew 检查通过。详见 [收尾记录](waveform_generator/docs/BUILD_ACCEPTANCE.md) 和 [原生报告](waveform_generator/reports/accepted_implementation/)。

源快照对应本地提交 `3cbcbad5678f50b520faeed7a46836ea0ced6a20`。本次上传作为远端现有 main 的后续提交，保留远端历史和迁移包，不将独立本地快照伪装为原历史的延续。当前没有新 bitstream、未烧录、未启动板上 RF，JTAG 连接继续留空；active/pending 文件仅为历史身份记录。大型 DCP 不纳入 Git，保存位置与 SHA-256 见 [清单](waveform_generator/delivery/accepted_implementation.json)。

以下均为先前迁移包的历史说明；目录、功能、固件、时序和运行状态以当前段及本次收尾记录为准。

---

# DDS_Agility_NLFM 最小迁移交接

本包导出于2026-10-15，来自 `D:\vivado_workspace\DDS_Agility_NLFM` 当前工作文件（包含未提交修改），不是旧Git提交的重放。以本文件和 `delivery/active_software.json` 为准；旧AGENTS、脚本注释或文档中的三槽位、_codex_k、旧IP等是历史。原目录未删除、未修改镜像。本包不包含.git。

## 1. 最先做的事

1. 解压为一个新的工作目录；项目根目录是本文件所在目录，Git工程子目录为 `project`。
2. 按 `FILES_SHA256.json` 验证每个文件。该清单不包含自身、HANDOFF和SOURCE_STATE。不要用旧源码覆盖本包。
3. 安装/定位 Vivado和Vitis **2025.2**、有效的xczu47dr许可、MATLAB（原机R2026b，需Signal Processing Toolbox）、Python3.12、uv。禁止自动下载镜像替代本包。
4. 搜索绝对路径 `D:/vivado_workspace`、`D:\vivado_workspace`、`C:/Users/RyanGin`、`D:/AMDDesignTools`、`D:/DevelopTools`，只在新副本中按实际位置修正。脚本和build_result中仍保留原机路径，不能直接盲跑。
5. `project/matlab/dds_analysis_track.m` 的 toolkit 路径改为包内 `analysis_toolkit`。这两份函数复制自用户工具包，保留作者版权注释；外部工具包其他分析功能未携带。
6. `project/_codex_cw5/artifacts/v106_hw.xsa` 为重复文件，未携带；从 `project/_codex_cw5_reboot8_20261014/candidate/myrftest.xsa` 复制恢复。修改build_result中的路径引用时保留原文件备份，不能修改镜像的身份哈希。
7. 在新MATLAB进程中，从根目录运行 `demo_waveform_control`。打开/预览不连设备；预览→预装→开始→停止。不要同时打开旧面板。

## 2. 保留内容与省略内容

- 当前MATLAB入口/依赖、RTL、PS应用源、协议/编译器、构建脚本、测试源、XPR原件、BD/XCI、原始HDL及约束。
- 当前匹配bit/LTX/含bit XSA、应用ELF/map、FSBL、PMUFW、构建身份及最终门禁结果。
- 当前机箱H补偿模型、现有五频点等幅校准文件（目录存在的已保留）。它们是旧链路实测校准，不保证换机箱/换接线后仍有效。
- 保留boot epoch journal与初始化标记；不保留锁文件。
- 不包含：示波器原始MAT/截图、实验分析报告、Vivado缓存/runs/OOC产物、Vitis生成workspace/BSP、旧版本镜像、DCP、工具安装/许可证、运行中的进程。
- `SOURCE_STATE.txt`记录原工程HEAD和未提交状态；因源文件可能有后续修改，不能仅据当前源码推断本包bit来自它，镜像身份以原始manifest为准。

## 3. 可直接复用的镜像

硬件：`project/_codex_cw5_reboot8_20261014/candidate/`。
软件：`project/_codex_cw5/artifacts/`。
活动选择：`project/delivery/active_software.json`，应用build ID **0x1E78F092**。
bit SHA256：`d0aa5af2834979172b7ecc1093907f5e70f236383b042d48780d385c27decdce`。
XSA SHA256：`6fb5837f722312da5972bcfc8f38427066bd09ee0f9f3da654800829a20dc996`。

最终路由：WNS **-0.866 ns**、TNS **-22498.881 ns**、setup失败87249；hold +0.001 ns、脉宽+0.250 ns、总线偏斜通过。此为用户接受用于实验的版本，**未时序收敛、未达到原数值门槛**。不要以旧版-0.483ns结果描述它。

## 4. 启动板卡与网口

- 原台架：FPGA `192.168.1.10:5001`；UXR0134A示波器 `.3:5025`；M8195A AWG `.2`，VXI-11 inst0。电脑原有线IP `.4`。在新电脑先确认网段/地址冲突。
- 先检查TCP及HELLO。程序已运行时不重烧。只有本次任务明确授权硬件操作时才执行下载。
- 冷启动入口：`project/scripts/v108/launch_lab.ps1 -Mode Boot`，参数可指定工具路径。它从active_software解析匹配硬件并串行下载。
- 保留 `.local_state/v108/boot_epoch_journal.json`；最后本聊天成功启动epoch **13**。迁移后不可重新初始化、不能重复使用已消费epoch。同一板卡只能有一个活动journal管理者；原电脑若再次启动，先同步最新journal。
- 下载只到APP_STARTED不够：用 `wavev1.bootHello`核对build ID，再查STOP/FAULT/epoch。最近2026-10-15实测网口1000Mbps、build一致、epoch13、停止无FAULT；这不是换电脑后的在线证明。
- 不操作QSPI/SD永久启动，不自动出波。用户界面关闭不会自动停止FPGA。

## 5. 机箱和波形语义

以下记录对应 2026-10-15 的历史导出。当前源码的 Tile0 两路标记映射见 [DAC0 和 DAC1 的输出触发](FPGA/docs/CURRENT_FUNCTIONS.md#dac0-和-dac1-的输出触发)。

- Tile0第一对DAC输出相同标记，scope CH4接DAC0；Tile1～3各对DAC0=CH0、DAC1=CH1，同组镜像。
- 两路信号均Nyq1。CH0与6.05GHz LO混频后滤波6.5～9GHz；CH1与8.55GHz LO混频后滤波9～11.5GHz；合路RF接scope CH1。
- FPGA10MHz→AWG；AWG CH2为100MHz参考→微波源；AWG REF OUT→示波器。AWG DATA1→FPGA trigger0，互补DATA1→scope CH2。AWG触发0.8Vpp、offset0.4V。确认实际接线，不能恢复旧18GHz下边带配置。
- 面板所有频率均为最终RF GHz。CW/直出LFM分通道；补偿LFM全局目标及H模型；二次NLFM全局目标；五频点CW加1～5循环码流。
- 独立每路≤500us；跨带二次NLFM总长≤500us；PRI目前≤1000us。补偿LFM不对称频段总长不一定能到1ms，按每路500us限制。例7→11.5GHz总长最多900us。
- 二次NLFM轨迹 `f=f0+(f1-f0)*(t/T)^2`；跨9GHz目前仅支持升频。
- CH4标记约10ns：普通模式首次START一次，捷变频每次有效切换一次；**普通波形每个PRI不会重复标记**。这是当前RTL行为，尚未修改。
- 五频点需要AWG实际RUN，只有OUTPUT ON不够。保持100MHz参考，不随意ABORT/重建AWG波形。最近实测码流1,4,2,5,3对应7,9.8,8,11,8.8GHz循环通过。
- 双路LO常相位可能漂移；不得声称接缝相位已长期稳定。当前补偿不启用相干渐变交接。

## 6. 最新MATLAB修复和分析

- `dds_waveform_panel`已修复五频点切回普通模式的协议所有权、GetResult返回旧值等问题。真实按钮流程及短脉冲CW/LFM/补偿LFM/NLFM/五频点已测试；不等于所有长度/指标全验收。
- `dds_rf_config`按采样点向上划分9GHz边界；`lfmquality.compilePairV108`仅对有效采样查询H，屏蔽末字填充引起的越界；不放宽模型频带。不对称升降频补偿短脉冲实测通过，800/900us编译通过。
- 根目录 `capture_scope([1 4])`冻结并保存当前示波器记录到根目录 `scope_时间.mat`；不启动FPGA、不产生新触发，示波器保持STOP。打印真实时间范围。
- `analyze_lfm(file,6.5,11.5,1000,0,1)`：参数为文件、RF起止GHz、脉宽us、示波器时间轴上的起点us、通道。采用指定工具包STFT峰值/dB插值，显示拟合残差和对理想轨迹误差。
- `analyze_nlfm(file,6.5,11.5,500,0,1)`：仅频率轨迹R²/RMS/归一化误差，不是相位相关度。
- 记录不足时只分析交集并显示coverage/complete=false，保持原理想时长、不移动时间。没有交集/过短/全零返回valid=false；LFM直流主峰不能评为完美线性度。metrics_valid也不是验收通过。
- 最新两份用户文件只有[-10,70)us，分别覆盖1ms的7%及500us的14%，本包未携带。完整评估必须重新采满目标脉冲。
- 离线验证：`project/tests/v108/test_simple_analysis.m`；不对称补偿：`test_quality_asymmetric.m`。模型测试路径在迁移后检查。结果不得当作真实RF证据。

## 7. 必须重建工程时

先恢复绝对路径及缺少的生成产品，再构建；不要直接运行历史continue/recovery脚本。
以 `47DR_ADDA_PS.xpr`的源文件列表、`47DR_ADDA_PS.srcs`的BD/XCI/HDL/XDC和`rtl`为依据重建Vivado工程。生成BD输出产品及wrapper、重建IP/OOC，检查module reference绑定。缓存和旧run引用不存在是预期现象；不能简单宣称此最小包的XPR已经可直接实现。
现有实现入口 `scripts/v108/build_main.ps1` / `.tcl`，保持400MHz及原约束，jobs最多8；不引用本包未携带的incremental DCP。源码门禁如依赖历史reports，先重跑对应源测试生成证据，不伪造PASS文件。
Vitis入口 `scripts/v1_06/build_vitis_2025.ps1 -Xsa <新XSA> -OutputDir <新目录> -Purpose MatchingCandidate`。PS源在 `PS/Test/src`。构建后核对bit/XSA/ELF及buildID，旧镜像不覆盖。
部分历史脚本还引用未导出的旧快照/数值模型。当前schema3补偿和面板不依赖完整旧仿真环境；确需跑该历史测试时，依据脚本和清单重建所需模型，不替换生产算法。
本次仅验证迁移包文件哈希、镜像配对及ZIP完整性；**未在另一台电脑执行工程重建或板测**。

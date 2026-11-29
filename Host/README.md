# Python 波形实验室

Windows 双击 `start_lab.cmd`。本机需有 uv 和已安装的 Python 3.12。启动器会使用本机 uv 解释器，按 `uv.lock` 准备项目环境。界面首次打开时两个设备都处于未连接状态。显示以 1440×760 逻辑像素为基准，小屏提供滚动。

## 运行和使用

首次运行采用 app/config/waveform_defaults.json 的波形参数。界面保存的 user_platform.json 只在本机使用。仪器地址和序列号由所选仪器预设提供。

在仓库根目录执行：

```powershell
Host\start_lab.cmd --check
Host\start_lab.cmd --gui-smoke
Host\start_lab.cmd
```

在 `app/config/firmware_capabilities.json` 设置 `selected_firmware`。在 `app/config/instruments.json` 设置 `active.scope` 并填写该预设的 IP、序列号（如需要）、信号、触发源与监视通道。仓库附带两个示波器的示例地址。FPGA 的 HELLO 回报 PS 身份，BIT 与 PS 的配对由构建清单核对。修改固件配置后重新打开界面。仪器 JSON 损坏时仍可离线预览，修复并重新应用预设后才能访问设备。

1. 选择基本波形、补偿或捷变频，填写单位明确的输入值并生成预览。双路 LFM 可选已有 H 模型、按目标 RF 分配或编辑两路参数。预设 JSON 支持导入和导出。
2. 确认仪器、接线和 FPGA 配套程序后，手动点击连接。读取停止状态、预加载本次预览、确认回读，再按需要启动。STOP 后核对状态。超时或断线后必须重新核对。
3. “读取已有记录”仅下载示波器已保存的记录；其与当前 FPGA 设置的对应关系未确认。“输出并采集”应用并回读采集设置、武装示波器、启动已预加载计划、确认新触发、停止 FPGA，之后读取对应记录。
4. 在“质量分析”查看轨迹、STFT 和指标，保存实验 MAT、事务与 PNG。两份独立分析入口在 `analysis/main_linear.py` 和 `analysis/NLFM_R2.py`，通过 `--help` 查看采样率、扫频端点、脉宽和通道参数。可读取 MATLAB 采集的 MAT v5/v7.3 文件。

## 维护入口

| 范围 | Python 实现 |
|---|---|
| GUI、配置、状态与事务 | `open_lab.py`、`ddslab/gui.py`、`ddslab/config.py`、`ddslab/session.py` |
| 离线规划、H 模型、补偿图像和预设 | `ddslab/planning/`、`waveform_compiler/` |
| PL/PS 网络协议、两款示波器 SCPI | `ddslab/devices/` |
| 采集完整性、历史 MAT、手动与 GUI 分析 | `ddslab/analysis/`、`analysis/` |

可从 `Host` 执行 `uv run --locked python -m unittest discover -s ../tests`。原有原生 C 及 FPGA 离线回归入口见仓库 README。硬件重构建议及其验收条件见 [逐项审阅](../docs/REFACTOR_REVIEW.md)。

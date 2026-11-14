# 贡献与合并流程

本仓库采用“任务分支 → draft PR → 检查与审阅 → 用户确认 → 合并”。**检查全绿不自动授权合并。** agent 的具体执行规则见 [AGENTS.md](AGENTS.md)。

## 开始工作

从最新 `main` 建立独立分支，记录基线 SHA。先检查目标子目录的规则和已有测试，不覆盖用户未提交修改，不直接推送 `main`。请将文档、构建工具、主机、PS、PL 的变更范围和跨层影响写入 PR。

## 自动检查与本地复现

GitHub Actions 工作流位于 `.github/workflows/offline-checks.yml`。它不连接硬件、不使用部署凭据、不生成发布资产，也不会执行合并。

自动检查覆盖 Python 主机/编译器、Linux 原生 C 与跨语言向量，以及 Windows/Bash 构建包装器。稳定汇总检查名为 **Offline checks**。所需 job 失败、取消或被跳过时，汇总检查必须失败，不靠路径过滤或 `continue-on-error` 放行。

普通测试入口（仓库根目录，Python 3.12、Git、GCC；Windows 包装器另需 PowerShell 7）：

```bash
python3 -B -m unittest discover -s tests -p 'test_*.py' -v
PYTHONPATH="$PWD/FPGA/python" python3 -B -m unittest discover -s FPGA/tests/python -v
python3 FPGA/tools/verify_processor.py /absolute/new/native-output --cc gcc --vectors "$PWD/audit/vectors"
```

输出目录必须是新的。原生 C runner 的期望调用数是45，使用 mock lwIP/MMIO；它不证明真实网络或目标 ARM ELF 已通过。Linux 只允许 `WindowsWrapperTests` 类的8项预期跳过，并核对数量，不能任意跳过；Windows job 要求包装器测试零跳过。工作流最终状态与实际执行记录以 PR 对应 head 的 Checks 页面为准，历史通过记录不替代当前检查。

## 按变更选择额外门禁

| 变更范围 | 必须说明的检查与边界 |
|---|---|
| 仅文档/规则/模板 | 内容与真实代码匹配、链接和流程审阅；说明不涉及硬件功能 |
| 构建工具或 CI | 正反例、失败退出码、版本/路径/新输出目录、无凭据及最小权限；真实工具运行与 fake launcher 分开 |
| 主机协议/GUI | Python 回归、MATLAB 当前 transport/lifecycle 与相关自检、非法帧和 unknown 状态；界面/仪器未测项单列 |
| PS C/协议 | native C/跨语言向量，并在目标 XSA/BSP 上做 Vitis 构建；mock 与实际板上通信分开 |
| RTL/约束/BD | 逐模块和集成仿真、时钟复位/CDC/背压、工程重建；涉及实现则验证时序/DRC/CDC/bus skew/MTS，不能降频或扩大例外获取通过 |
| 固件或硬件交付 | 配套 BIT/XSA/ELF/BOOT.BIN 的输入、身份与哈希，及另行授权的板测/RF 验收 |

Vivado/Vitis/MATLAB 不在普通 hosted CI 上冒充运行。完整指令和工具依赖见 [README](README.md)。未完成适用人工门禁时，PR 保持待处理；由用户明确决定是否缩小交付范围，不把未测项改标为通过。

## PR 与确认

使用 [PR 模板](.github/pull_request_template.md)，列出变化、复现、实测、未测、风险及回退方式。提出合并请求时给出 PR 链接与完整 head SHA，并确认适用检查通过、阻塞审阅意见解决、保护条件满足。

用户必须在这次汇报之后明确确认。此前对其他 PR 的同意、PR 内自勾确认框、CI 全绿或一般任务授权不算。新的提交或验证对象变化使旧确认失效。**本次规则/CI PR 也遵循该要求，不能自批自合并。**

## 服务端保护

main 已启用经典分支保护，当前策略和有日期的核验证据见 [main 保护说明](docs/MAIN_PROTECTION.md)。版本库内的 JSON 只是状态快照，不会自动配置 GitHub。当前未强制第二位非作者批准，但 agent 仍须取得用户对本次 PR/head 的明确确认。每次操作前重新核验实际保护，不能因遇到权限或检查问题而移除或降低既有保护。


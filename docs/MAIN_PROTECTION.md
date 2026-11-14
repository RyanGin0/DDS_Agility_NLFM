# main 保护：已启用配置与合并边界

## 当前状态与证据

2026-11-14 核验时，`main` 为 `18182aa36ff70c70836772201b2d249ea288d3cc`，**GitHub 服务端分支保护已启用**。这是一次有日期的状态记录，后续操作仍须重新读取实际设置。

### GitHub API 独立读回

- [main 分支接口](https://api.github.com/repos/RyanGin0/DDS_Agility_NLFM/branches/main)：`protected=true`，必需检查为 `Offline checks`，来源 `app_id=15368`（GitHub Actions），`enforcement_level=everyone`。
- [仓库接口](https://api.github.com/repos/RyanGin0/DDS_Agility_NLFM)：`allow_auto_merge=false`。
- [rulesets 接口](https://api.github.com/repos/RyanGin0/DDS_Agility_NLFM/rulesets)：列表为空。当前使用经典分支保护；rulesets 为空不等于没有保护。

### 设置页重新打开后的验证

[main 分支保护设置页](https://github.com/RyanGin0/DDS_Agility_NLFM/settings/branch_protection_rules/86335685) 已保存并重新打开核验，确认：

- 改动必须通过 Pull Request。
- 必需检查为 **Offline checks**，来源 **GitHub Actions**。
- 合并前分支必须与目标分支保持最新。
- 合并前必须解决所有讨论。
- 不允许绕过保护，管理员也受约束。
- 不允许 force push 或删除 `main`。
- **未强制要求另一位非作者批准 PR**。

这些设置页结论与上面的 API 字段分开记录。当前连接器不具备保护管理接口的完整读取/写入能力；不能把部分分支响应当成完整管理接口导出，也没有通过绕过权限读取或修改设置。

## 状态快照与旧提案

[main-protection.snapshot.json](../.github/main-protection.snapshot.json) 是本次核验的**文档快照**，分别记录 API 和设置页证据。它不是 GitHub API 请求体，不是自动执行配置，也不表示提交该文件会改变保护。

旧的 `main-protection.proposed.json` 已由快照替换。旧提案要求至少一位非作者批准及最后推送批准，不代表当前已启用的策略。其历史版本仍可从 Git 历史追溯，不应继续按旧提案宣称“尚未启用”或“必须先找第二位审核人”。

2026-11-13 的审阅确实曾发现 `protected=false`，保护管理接口返回 HTTP 403 `Resource not accessible by integration`。这是启用前的历史状态，不是当前结论。本次文档同步没有改变任何服务端保护设置。

## 用户确认仍是合并前提

**GitHub 没有要求第二位批准，不等于 agent 可以自行合并。** 根 [AGENTS.md](../AGENTS.md) 和 [CONTRIBUTING.md](../CONTRIBUTING.md) 的要求保持不变：

1. 使用任务分支和 PR，完成适用检查及独立审阅，处理阻塞意见。
2. 汇报当前 PR、完整 head SHA、检查证据、风险和未运行项，等待用户随后明确确认。
3. 新提交、目标分支变化导致验证对象改变，或出现新风险时，重新验证并重新确认。
4. 确认后再次核对 head、目标分支、检查、讨论和实际保护；使用带 expected head SHA 的正常合并路径。
5. 不直接推送 `main`，不 auto-merge、不进入 merge queue、不伪造批准或绕过保护。合并后读回确认实际结果。

GitHub 服务端不能验证私聊中的用户确认。技术门禁、PR 审阅和 agent 的用户确认要求各有作用，绿色检查不能代替确认。本次文档 PR 同样必须等待本次明确确认，旧 PR 的同意不适用。

## 后续核验与维护

- 每次合并前读取最新分支与 PR 状态；涉及保护调整时，再从设置页或有权限的管理接口逐项核验。保留已启用的保护，不为解决权限、检查或审核问题而降低要求。
- 核对检查名 **Offline checks** 和 GitHub Actions 来源，不能仅按名称信任任意状态发布者；本次实际 check run 与分支接口均确认 `app_id=15368`。
- 本文及 JSON 不完整替代 GitHub 管理接口。若设置发生变化或证据不足，报告差异与缺项，更新有日期的文档记录；不要盲目将快照提交给 API。
- 不通过尝试强推、删除 `main`、绕过保护或提前合并来测试保护。普通测试 PR 的观察不能被写成未经执行的阻断测试结果。
- 后续若要增加 GitHub 非作者审批要求，需另行确认可用审核身份和具体策略，不能自动恢复旧提案。

## CI 的作用和限制

`Offline checks` 只提供离线软件检查，不验证 Vivado/Vitis/MATLAB、RTL、板卡或 RF 的人工门禁。适用人工证据与未测项仍须分别报告，历史构建和 mock 不能冒充硬件验收。

工作流只读仓库，不具备写 contents/PR/deploy 权限，不读取 secrets，不使用 `pull_request_target`，不把 PR 标题/正文等不可信文本插入 shell 命令。测试会运行 PR 中的代码，因此使用隔离的 hosted runner，不接入自托管硬件或部署网络。CI 和规则文件的改变仍必须审阅。

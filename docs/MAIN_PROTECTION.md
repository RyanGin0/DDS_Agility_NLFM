# main 保护：提案与启用边界

## 本次只读审阅结果

2026-11-13，基线 `7f33b1b0a8f58dcfd1698bd339eb246b04d5e3b0`：分支接口报告 `protected=false`，rulesets 列表为空。分支 protection 管理接口返回 HTTP 403 `Resource not accessible by integration`；当前连接器也没有配置保护的写入操作。因此**本 PR 没有启用服务端 main 保护**，不能把 JSON 文件或规则文档当作保护已生效。

本次同时发现没有根 AGENTS、贡献准则、PR 模板或 workflow；子目录规则仍指向旧 Linux 目录、旧主机源码及历史单次任务授权。此 PR 新增协作门禁与离线 CI，并将子目录规则改为当前相对路径和长期工程约束，不触碰产品功能。

## 待管理员确认的严格配置

[main-protection.proposed.json](../.github/main-protection.proposed.json) 是供审阅的经典分支保护 API 请求体，**未应用**，没有自动执行脚本。

- main 的改动必须经 PR。
- 至少1个非 PR 作者的有效批准；新提交使旧批准失效，最后推送者不能批准自己的最新推送。
- 必需检查 **Offline checks**，来源限定 GitHub Actions（GitHub.com app ID `15368`），分支必须与目标保持最新，讨论必须解决。启用前仍需从本仓库实际 check run 读回 app ID 核对，不能仅按检查名称信任任意状态发布者。
- 管理员同样受保护；禁止 force push 和删除 main。
- 不设 bypass actor，不允许工作流自动合并。仓库级 Allow auto-merge 也应保持关闭。

### 必须先解决审核身份问题

GitHub 不允许 PR 作者批准自己的 PR。当前连接器以仓库所有者 `RyanGin0` 创建 PR，因此同一个账号在聊天里确认，并不能变成 GitHub 的独立批准。启用上述严格配置前，请指定可实际审核的另一位有权限的维护者，或使用已获授权的独立提交身份。不要为解决此问题随意创建 token、扩大权限或降低保护。

若希望仅以聊天确认而不设置 GitHub 独立批准，必须另外作明确选择；那只是一条 agent 协作规则，服务端无法验证私聊批准。该 JSON 保持严格提案，不在无人决定时悄悄改成零批准。

私有仓库能否使用相应保护也取决于 GitHub 账户计划。账户不支持或管理权限不足时应报告阻碍，不声称已经应用。

## 管理员启用顺序

1. 审阅本 PR、完整 head SHA、检查结果和待测项。**本 PR 也必须获得用户本次确认后才能合并；检查通过不会自动合并。**
2. 解决非作者审核身份和账户能力，等待这次 PR 的实际 workflow 完成。不要选择尚未产生的错误检查名，也不要把“没有 checks”当成功。
3. 在仓库 Settings 的 Rules/Branches 中配置针对 `main` 的规则，按上述 JSON 含义设置 required PR/review、required checks、更新分支、解决讨论、管理员约束和禁止删除/强推。若改用 ruleset，逐项核对等价行为，保留所有既有更严格保护。
4. 必需检查选择实际运行产生的 **Offline checks**，来源选 GitHub Actions。若使用 API，先读回当前配置再提交审核后的完整设置，不能覆盖未知的既有规则。
5. 读回保护配置，核实 protected 状态、检查来源、批准数及所有开关。用测试 PR 观察未批准/检查未完成时不能合并；不要通过尝试强推/删除 main 来测试保护。
6. 记录设置证据及时间。只有读回确认后，才将状态报告为“main 保护已启用”。不要在未重新审阅时复制本文件中的旧状态当最新结果。

## CI 的作用和限制

`Offline checks` 是技术检查，不是用户的合并许可，也不验证 Vivado/Vitis/MATLAB、板卡或 RF 的人工门禁。PR 规则要求对当前 head 明确确认，保护设置与 CI 的绿色结果都不能取消这一步。

工作流只读仓库，不具备写 contents/PR/deploy 权限，不读取 secrets，不使用 `pull_request_target`，不把 PR 标题/正文等不可信文本插入 shell 命令。测试本身会运行 PR 提交中的代码，因此只使用隔离的 hosted runner 和只读凭据，不接入自托管硬件或部署网络。CI/规则文件本身的改变仍必须审阅；没有配置 CODEOWNERS 自动批准或把 agent 自己列作独立审批者。

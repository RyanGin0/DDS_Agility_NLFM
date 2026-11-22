# main 分支保护

2026-11-22 通过 GitHub 分支保护 API 核对，main 采用经典保护规则。

| 条件 | 设置 |
|---|---|
| 合并路径 | 通过 PR，head 分支须包含最新 main，解决所有讨论 |
| 必需检查 | GitHub Actions（app ID 15368）发布的 `Offline checks` |
| GitHub 批准数 | 0。项目另要求用户对已汇报的 PR/head 明确确认，见[仓库规则](../AGENTS.md)。 |
| 管理员、强推与删除 | 管理员同样受保护，禁止强推或删除 main |

每次合并前读回[实时保护](https://api.github.com/repos/RyanGin0/DDS_Agility_NLFM/branches/main/protection)、PR 的 base/head、讨论和检查来源。管理接口需要权限；普通[分支接口](https://api.github.com/repos/RyanGin0/DDS_Agility_NLFM/branches/main)仅展示部分字段。遇到权限或检查问题应记录并处理，保留现有保护。

[2026-11-14 快照](../.github/main-protection.snapshot.json)记录当日 API 与设置页的观察值。修改快照不会更改服务端。保护调整须单独审阅，不用强推、删除分支或跳过检查来试验。CI 范围见[离线检查](../tools/ci/README.md)。

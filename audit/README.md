# 审阅证据与测试向量

`vectors/` 保存跨主机和 PS 协议的回归输入；这些文件被当前原生 C 测试和 CI 使用。`FPGA_REBUILD_VERIFICATION.md`、`SOFTWARE_REBUILD_VERIFICATION.md`、`source_inventory.json` 和保留的失败日志是 2026-11-13 历史证据，路径和结果只对应当时的源码结构，不代表当前分离结构通过了测试。

五份 `host_lifecycle_*.json` 是历史生命周期事件记录。重复的阶段日志和旧 MATLAB 树比较明细已从当前工作树清理；若需要完整历史，可从 Git 历史恢复。

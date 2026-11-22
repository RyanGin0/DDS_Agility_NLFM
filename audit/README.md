# 验证证据与输入

| 查找内容 | 文件与适用范围 |
|---|---|
| 当前 CI 的协议输入 | [vectors](vectors/) 中的 schema3 和 CWQ2 帧由 [Python 导出器](../tests/export_host_vectors.py)和 [MATLAB 导出器](../tests/export_cwq2_vectors.m)生成，供 [PS 原生回归](../FPGA/tools/verify_processor.py)读取。 |
| 2026-10-15 迁移包与旧台架 | [历史交接原文](https://github.com/RyanGin0/DDS_Agility_NLFM/blob/6f5ece58ffdb1b33ae3b7c6cfa38481738325160/HANDOFF.md)保留当时的镜像、接线、五频点实测和短记录覆盖率。仓库根目录 [SHA256SUMS.txt](../SHA256SUMS.txt) 可核对迁移 ZIP。 |
| 2026-11-13 源码集成 | [集成审阅](../docs/INTEGRATION_REVIEW.md)、[源码清单](source_inventory.json)、五份 `host_lifecycle_*.json` 和两份 `*_before.log` 保留当时的输入、事件和失败记录。 |
| 2026-11-13 工程重建 | [Vivado 工程和无 BIT XSA](FPGA_REBUILD_VERIFICATION.md)、[离线软件回归和 Vitis PlatformProbe](SOFTWARE_REBUILD_VERIFICATION.md)。 |
| 2026-11-14 桌面构建 | [实现报告、时序、BIT/XSA/ELF 哈希](DESKTOP_BUILD_20261114.md)及[主机版本对照](DESKTOP_HOST_COMPARISON_20261114.md)。 |
| 2026-11-16 源码审阅 | [PS/PL 状态边界、MATLAB/Python 修复及分层验证](SOURCE_REVIEW_20261116.md)。 |

报告中的路径、固件身份及结果属于各自被测快照。当前工程、配置和测试入口见[仓库首页](../README.md)。

# FPGA and processor sources

本目录包含 Vivado 和 Vitis 重建所需源码：`fpga/` 为 RTL、约束、BD/IP；`processor/src/` 为处理器程序；`tools/` 和 `tests/` 为构建与验证。创建工程、完整实现和软件构建的入口见[仓库说明](../README.md)。

`python/` 是离线测试的兼容入口，加载 `../MATLAB/app/source/python` 中的唯一波形编译器。历史 `matlab/` 及其专用测试已移出当前工作树；历史文件可以从 Git 记录恢复。

历史 `docs/`、`delivery/`、`reports/` 用于追溯，不代表本次源码的时序或板级验收。现有工程须从本目录重建，不能把旧 BIT/XSA/ELF 冒充当前源码的构建。

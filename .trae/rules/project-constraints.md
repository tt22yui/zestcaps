---
alwaysApply: true
---

# 项目专属硬性约束

## 构建与 CI

- 自动构建 workflow 需通过 `workflow_dispatch` 手动触发，或推送 `v*` 标签自动触发。
- 构建前必须运行 Yunit 单测（`test/run_all_tests.ahk`），非零退出码即中止构建。
- 版本号获取方式：tag 触发取 tag 名；手动触发从 `src/Config/Config.ahk` 读取 `APP_VERSION`。
- GUI 回归（`test/run_gui_tests.ahk`）在 CI 中是 `continue-on-error`（CI 桌面不稳），**发布前必须本地跑一次**并用其退出码判定，不得以 CI 绿灯代替。本地跑推荐走沙箱（`test\sandbox\run_tests_in_sandbox.ps1`，加 `-KeepOpen` 复用），沙箱内跑算本地跑。

## 版本与发布

- **构建版本号**只在 `src/Config/Config.ahk` 的 `APP_VERSION` 一处定义（启动日志、托盘标题、构建产物命名均自动同步）；除此之外只有 README 顶部横幅需手动同步（见下条），其余位置不得再硬编码版本号。
- 发布策略：打标签直接正式发布（不再存草稿）。
- 版本号变更时同步 README 顶部版本横幅（`README.md` 与 `README.en.md` 的 `> vX.Y.Z —`）；CI 会与 `APP_VERSION` 比对，不一致即构建失败。
- 发布日志（`CHANGELOG.md`）只记录用户可感知的变更：**收录**新增功能、bug 修复、行为变更、性能优化、移除/废弃；**不收录**重构、测试、CI/构建、依赖升级、AI 技能、文档等纯工程性内容。发布流程见 [release 技能](../skills/release/SKILL.md)。

## 仓库卫生

- `.gitignore` 需包含 `src/Log/` 目录以忽略日志文件。

---
alwaysApply: true
---

# 项目专属硬性约束

## 构建与 CI

- 自动构建 workflow **只在推送 `v*` 标签时触发**（无 `workflow_dispatch`，也无需手动触发）。
- **CI 只负责打包发布，不跑任何测试/校验门禁**：语法校验、Yunit 单测、加载冒烟、GUI 回归全部不在 CI 里跑。全部门禁由本地承担（见下一条），CI 失败只可能来自打包链路本身（下载解释器/编译/发布）。
- 版本号来源是 `src/Config/Config.ahk` 的 `APP_VERSION`（唯一真源），tag 触发时额外校验 tag 去掉 `v` 后与它一致，不一致直接失败（否则客户端会把同一版本反复当成「有新版本」）。
- **发布前必须本地跑回归**：`test\run_all_tests.ahk`（单测）+ `test\run_gui_tests.ahk`（GUI 回归，需要可交互桌面），两个退出码都要看，任一非 0 即中止发布。CI 没有这道门禁，不得以「CI 发了 Release」推断质量合格。本地跑推荐走沙箱（`test\sandbox\run_tests_in_sandbox.ps1`，加 `-KeepOpen` 复用），沙箱内跑算本地跑。
- README 版本横幅不一致不中止构建，只输出 `::warning::` 提示（CI 不承担门禁职责）。

## 版本与发布

- **构建版本号**只在 `src/Config/Config.ahk` 的 `APP_VERSION` 一处定义（启动日志、托盘标题、构建产物命名均自动同步）；除此之外只有 README 顶部横幅需手动同步（见下条），其余位置不得再硬编码版本号。
- 发布策略：打标签直接正式发布（不再存草稿）。
- 版本号变更时同步 README 顶部版本横幅（`README.md` 与 `README.en.md` 的 `> vX.Y.Z —`）；CI 会与 `APP_VERSION` 比对，不一致即构建失败。
- 发布日志（`CHANGELOG.md`）只记录用户可感知的变更：**收录**新增功能、bug 修复、行为变更、性能优化、移除/废弃；**不收录**重构、测试、CI/构建、依赖升级、AI 技能、文档等纯工程性内容。发布流程见 [release 技能](../skills/release/SKILL.md)。

## 仓库卫生

- `.gitignore` 需包含 `src/Log/` 目录以忽略日志文件。

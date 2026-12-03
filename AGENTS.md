# AGENTS.md

本文件是仓库的**跨工具常驻入口**（Claude Code、Trae、WorkBuddy 等）。这里**只做导航**，不维护规则正文——规则一律维护在 `.trae/rules/`，避免多处漂移。

## 开工自检（动手前先认领任务类型）

这张表是**门禁**，不是目录：命中哪一行，就必须先把对应文件读完再动手。
**只读索引不读正文 = 没读**——本仓库 2026-10-23 就发生过一次（只看了索引行，漏掉沙箱规则，直接在用户桌面上模拟键鼠）。

| 你要做的事 | 动手前必读 | 最容易被忘的那一条 |
|---|---|---|
| 改代码 / 新增模块 | [code-style.md](.trae/rules/code-style.md)、[directory-structure.md](.trae/rules/directory-structure.md) | 不主动造 `.md`；共享代码进 `Common/` |
| 跑测试、调试 GUI / 窗口 / 热键 / 截图类问题 | [debug-workflow.md](.trae/rules/debug-workflow.md) | **GUI 一律走 Windows Sandbox（`test\sandbox\`），不在用户桌面注入键鼠、不杀用户进程** |
| 发布 / 发版 / 打 tag / 更新发布日志 | [.trae/skills/release/SKILL.md](.trae/skills/release/SKILL.md) | 整份照做：更新日志 → 升版本号 → 提交 → 建本地 tag；**不 push、不跑测试** |
| git 提交 / 推送 / 处理未提交改动 | [agent-role.md](.trae/rules/agent-role.md)、[git-commit-message.md](.trae/rules/git-commit-message.md) | 「提交」≠「推送」授权 |
| 提交 / 推送前（含 AI 代提交） | [.trae/skills/privacy-guard/SKILL.md](.trae/skills/privacy-guard/SKILL.md) | **AI 代提交也必须先跑 `bash scripts/check-privacy.sh`，禁止凭肉眼判断没隐私问题** |
| 构建 / CI / 版本号 / 仓库卫生 | [project-constraints.md](.trae/rules/project-constraints.md) | README 版本横幅要与 `APP_VERSION` 一致 |
| 踩到怪现象（构建失败、AHK 行为不符预期） | [lessons-learned.md](.trae/rules/lessons-learned.md) | 先查有没有现成结论，别重复踩 |

## 规则

完整规则以 [`.trae/rules/`](.trae/rules/) 为权威（8 份，索引同见 [ai-engineering-practices.md](.trae/rules/ai-engineering-practices.md)）：
[ai-engineering-practices](.trae/rules/ai-engineering-practices.md) ·
[agent-role](.trae/rules/agent-role.md) ·
[code-style](.trae/rules/code-style.md) ·
[debug-workflow](.trae/rules/debug-workflow.md) ·
[directory-structure](.trae/rules/directory-structure.md) ·
[project-constraints](.trae/rules/project-constraints.md) ·
[lessons-learned](.trae/rules/lessons-learned.md) ·
[git-commit-message](.trae/rules/git-commit-message.md)

## 技能

仓库技能位于 `.trae/skills/`，遵循通用 Agent Skills 规范（`SKILL.md`），可整体拷贝或软链到任意 AI 工具的技能目录使用。

| 技能 | 位置 | 用途 | 触发 |
|------|------|------|------|
| release | [.trae/skills/release/SKILL.md](.trae/skills/release/SKILL.md) | 软件发布前置流程：更新发布日志、patch 版本号 +1、git 提交、建本地 `v*` tag（默认不推送） | 「发布 / 发版 / 打 tag / 更新发布日志 / 准备发新版本」 |
| privacy-guard | [.trae/skills/privacy-guard/SKILL.md](.trae/skills/privacy-guard/SKILL.md) | 提交前隐私门禁：跑 `scripts/check-privacy.sh` 扫暂存区（邮箱/个人路径/密钥/令牌/敏感文件名/口令），命中即中止提交 | 「提交 / commit / 提交前 / 隐私检查 / 敏感信息 / 发布前的检查」 |

发布类、提交类任务**都必须加载对应技能并按其步骤执行**，不得凭记忆简化——尤其「不自动 push」
「提交前隐私检查必须拿到 OK」两条。发布技能**不含回归测试**（跑不跑测试由人决定，见技能「硬性约束」）。

## 各工具的入口

- **Claude Code**：读 [CLAUDE.md](CLAUDE.md)。该文件用 `@` 导入把关键规则**真注入**上下文（链接不会被自动读取）。
- **Trae**：直接读本文件；`ai-engineering-practices.md` 带 `alwaysApply: true`，其余按需打开。
- **WorkBuddy / 其它**：本文件会被自动注入，`.trae/rules/*` **不会**——必须按上面「开工自检」主动读。

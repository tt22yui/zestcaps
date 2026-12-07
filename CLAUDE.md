# CLAUDE.md

本文件是 Claude Code 的**入口导航**。仓库规则以 [`.trae/rules/`](.trae/rules/) 为权威，跨工具总览见 [AGENTS.md](AGENTS.md)。

下面的 `@` 导入是 Claude Code 的**真注入**机制（不是链接）：这些文件启动即进上下文，不依赖「模型记得去打开」。
只留 [lessons-learned.md](.trae/rules/lessons-learned.md)（32KB）按需打开——踩到怪现象时先看它。

@.trae/rules/ai-engineering-practices.md
@.trae/rules/agent-role.md
@.trae/rules/code-style.md
@.trae/rules/debug-workflow.md
@.trae/rules/project-constraints.md
@.trae/rules/git-commit-message.md
@.trae/rules/directory-structure.md

## 高频红线（正文见上方被导入的规则文件）

- **GUI / 窗口 / 热键 / 截图类验证走 Windows Sandbox**（`test\sandbox\run_tests_in_sandbox.ps1`；默认复用已有沙箱、**跑完不关**，收尾 `-Stop`，跑完即关用 `-OneShot`），不在用户桌面注入键鼠、不杀用户进程；撞上「别人的沙箱」只打印诊断并退出，不替用户杀。
- **不自动 `git push`**；「提交」只等于本地 `git commit`。
- **发布类任务加载 [release 技能](.trae/skills/release/SKILL.md)** 并按步骤执行；发布流程**不跑测试**，回归测试的时机由人决定。

## 按需打开

- 经验教训（构建/CI 踩坑、AHK v2 实测陷阱）：[.trae/rules/lessons-learned.md](.trae/rules/lessons-learned.md)
- 发布技能：[.trae/skills/release/SKILL.md](.trae/skills/release/SKILL.md)

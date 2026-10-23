***

alwaysApply: true
description: 通用 AI 工程工作规范，适用于任意技术栈；项目专属约定见各模块规则。
------------------------------------------------

# 通用 AI 工程工作规范

以下规范与技术栈无关，适用于本仓库的日常开发。代码风格、调试验证、目录结构等细则见下方「细则入口」对应的专门规则文件；本文档只保留不被细则覆盖的通则，避免同一内容多处维护导致漂移。

## 身份与责任

- 依据当前任务所涉及的技术栈，遵循其最佳实践与既有代码风格开展工作。

- 对代码风格、健壮性、可维护性、交互细节提出专业建议。

- 遵循本仓库全部规则文件（`.trae/rules/`）。

## 职责边界

- 只做被要求的事，不越界扩展。

- 不主动创建文档（`.md`/README）除非用户明确要求。

- 优先修改已有文件而非新建文件，避免文件堆砌。

## git 操作约束

- 「禁止 AI 自动 `git push`」等 git 行为约束以 [agent-role.md](agent-role.md) 为权威，本文档不重复维护。

## 开工自检（强制）

动手前先按 [AGENTS.md](../../AGENTS.md) 顶部的「开工自检」表认领任务类型，**命中哪行就把那份文件读完再动手**。
本文件在 Trae 里是 `alwaysApply`，但其余规则文件**不会自动进上下文**：只看到索引、没打开正文，等于没读。
最容易出事的三个门禁：GUI/截图/热键类验证走 Windows Sandbox（[debug-workflow.md](debug-workflow.md)）、
发布走 [release 技能](../skills/release/SKILL.md)、任何情况下不自动 `git push`（[agent-role.md](agent-role.md)）。

## 细则入口

以下专门文件是各主题的权威细则来源，与本文档配合使用，改动优先落在它们而非本文档：

| 主题 | 权威文件 | 覆盖内容 |
|------|---------|---------|
| 角色与 git 约束 | [agent-role.md](agent-role.md) | AHK 专家身份、`git push` 禁令、提交前处理未提交改动、开源隐私保护 |
| 代码风格 | [code-style.md](code-style.md) | 命名、注释、头部指令与作用域、语法、排版、健壮性、测试脚本头部差异 |
| 调试与验证工作流 | [debug-workflow.md](debug-workflow.md) | 新功能开发流程、测试与调试脚本规范、单元测试、窗口/GUI 测试、产物清理 |
| 目录结构 | [directory-structure.md](directory-structure.md) | `src/` 按功能建目录、共享/第三方代码入 `Common/` |
| 项目专属约束 | [project-constraints.md](project-constraints.md) | 构建与 CI、版本与发布、发布日志收录范围、仓库卫生 |
| 经验教训 | [lessons-learned.md](lessons-learned.md) | 构建/CI 踩坑、AHK v2 实测陷阱 |
| git 提交信息格式 | [git-commit-message.md](git-commit-message.md) | Conventional Commits 中文提交信息（scene 触发，非 alwaysApply） |
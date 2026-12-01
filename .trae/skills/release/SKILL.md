---
name: "release"
description: "Executes a software release prep workflow: update the changelog, bump the patch version by one, sync the version shown in the READMEs, run the local unit + GUI regression suites, commit to git, and create a local v* tag, without pushing by default. Invoke when the user asks to release, tag a version, bump a version number, or update the release log."
---

# Release 发布技能

按步骤完成一次软件发布的前置工作：更新发布日志 → 升版本号 → git 提交 → 建本地 tag。**默认不推送远程**，推送仅在用户明确指示时执行。

## 触发时机

- 用户说「发布 / 发版 / 打 tag / 更新发布日志 / 准备发新版本」等。
- 用户要求把已提交的特性整理成一个新版本。

## 流程

### 1. 识别本项目约定

先确认两个位置，不同项目可能不同：

- **发布日志文件**：查找 `CHANGELOG.md`（或 README 中的版本记录、`RELEASES.md` 等）。
- **版本号定义文件**：常见于 `src/Config/Config.ahk` 的 `APP_VERSION`、`Cargo.toml` 的 `version`、`package.json` 的 `version` 等。以该项目实际为准。

> 版本号只应在**一处**定义；若发现多处，以项目约定处为准并保持一致。

### 2. 更新发布日志

- 在日志顶部的版本区按 **Keep a Changelog** 格式新增一节：

  ```markdown
  ## [x.y.z] - YYYY-MM-DD

  ### 新增
  - ...

  ### 修复
  - ...

  ### 变更
  - ...

  ### 性能
  - ...
  ```

- **收录范围（硬性）**——只记用户可感知的变更：
  - ✅ 收录：新增功能、**bug 修复**、行为变更、**性能优化**、移除 / 废弃。
  - ❌ 不收录：重构、测试（单测 / 回归）、CI / 构建、依赖升级、AI 技能（`.trae/` 等）、文档（README / 规则 / 注释等）、内部代码整理等**纯工程性内容**——这些只体现在 commit 里，不进发布日志。
- 条目从 `[Unreleased]` 的未发布内容或近期提交中提取，语言与项目主流语言一致。
- 版本号和日期先占位，第 3 步确定后再回填（日期用当前日期）。

### 3. 检查 tag 并升版本号

- 读取当前版本（版本定义文件 / 最新 tag `vX.Y.Z`）。
- **若用户没有明确指定新版本号** → 将当前版本 **patch 位 +1**：
  - `0.3.2 → 0.3.3`、`1.0.0 → 1.0.1`（`semver` 规则，不足位自动补 `0`）。
- **防冲突校验**：确认新版本对应的 tag `v<新版本>` 尚不存在（`git tag -l "v<新版本>"` 为空才继续）；若已存在，停下来询问用户（可能重复发布）。
- **同步版本定义文件**：把版本号改为新版本，保证构建读取到新版本（产物命名、启动日志等自动跟随）。
- **同步文档中的版本标识**：README 顶部的版本横幅（`README.md` 与 `README.en.md` 的 `> vX.Y.Z —`）一并改为新版本；顺带核对「文件结构」树与 `src/` 实际文件是否一致，新增模块补进去。这类手工维护的版本号最容易漂移（本项目曾落后 6 个版本），CI 已加一致性校验兜底。

### 4. 发布前回归（硬性，未通过不得建 tag）

**默认在 Windows Sandbox 里跑**（覆盖层/全局热键/托盘类 GUI 用例会抢鼠标、弹窗口、改写真实 `config.ini`，
不应占用户的桌面；这也是 `debug-workflow.md` 的既定要求）：

```powershell
# 开发期常驻：首次起沙箱并跑一轮，之后每轮只付代码同步的几秒，收尾务必 -Stop
powershell -NoProfile -ExecutionPolicy Bypass -File test\sandbox\run_tests_in_sandbox.ps1 -KeepOpen
powershell -NoProfile -ExecutionPolicy Bypass -File test\sandbox\run_tests_in_sandbox.ps1 -Stop
```

- 跑的是**两套**：GUI 回归 + 单元测试；两个退出码都要看（`GUI_EXIT` / `UNIT_EXIT`），任一非 0 即中止。
- 结果落在 `%TEMP%\zestcaps_sandbox\runs\<时间戳>\`：`RESULT.txt`（含 `SRC_HASH_MATCH`）、
  `gui_tests.log`、`unit_tests.log`、`tmpfiles\`（逐条 PASS/FAIL）、`junit\`。
- **先看 `SRC_HASH_MATCH`**：为 `no` 说明 guest 跑的不是当前工作区（同步期间改过文件），结果作废重跑，
  绝不能在哈希不一致的情况下出绿。
- 没启用 Windows 沙盒时退回**一次性模式**（去掉 `-KeepOpen`，脚本跑完自动关窗）；
  或直接在宿主桌面跑 `AutoHotkey64.exe test\run_gui_tests.ahk` + `test\run_all_tests.ahk`，
  但这是下策——会打断用户、污染其配置。
- GUI 套件在 CI 中是 `continue-on-error`（CI 桌面环境不稳定），**本地这一步才是真正的门禁**，失败即中止。
- 聚合器只回显 `>>> FAIL: <用例>`，逐条断言在 `tmpfiles\_tmp_<用例>.txt`；必要时单跑该用例定位。
- **长期存在的红不能"习惯性放行"**：若某个用例在多个版本上持续失败，要么本轮修掉，要么把结论写清楚
  并让用户拍板，不得自行当作已知失败跳过（发布门禁不接受"默认红"）。
- 回归过程中若改动了用户可感知的行为，回到第 2 步补记发布日志。
- 向用户汇报时给出两个套件的实际通过数/失败数（如「GUI 19/20、单测 15/15，失败项 X」），不要只说「跑过了」。

### 5. git 提交（本地）

- 暂存本次改动（发布日志 + 版本号变更等相关文件）。
- 提交前必须先执行 `bash scripts/check-privacy.sh`，拿到 `OK`（exit 0）才允许 `git commit`；命中即中止并按 `.trae/skills/privacy-guard/SKILL.md` 处理。
- 用 conventional commit 提交到**本地**：

  ```bash
  git commit -m "chore(release): 发布 v<新版本>"
  ```

### 6. 建本地 tag（不 push）

- 在本地创建 tag，**不得 push**：

  ```bash
  git tag "v<新版本>"
  ```

- 结尾向用户说明：剩余发布动作（`git push` 与 `git push --tags` 触发 CI 发布）**留给你主动执行**。

## 硬性约束

- **建 tag 前必须完成第 4 步回归**：GUI 套件在 CI 里是 `continue-on-error`，跳过即等于完全放弃这道门禁。
- **README 版本横幅须与 `APP_VERSION` 一致**（CI 有校验）：发布时一并更新，不允许只改代码不改文档。
- **不自动 `git push`**：除非用户在当前对话里明确要求推送，否则只提交、建本地 tag。
- **「提交」不等于「推送」**：用户说「提交 / commit / 提交吧」只表示本地 `git commit`，不得据此推断为推送授权；只有明确出现「推送 / push / 推到远程 / 发到远程」等表述，才执行 `git push`。
- 日志日期使用「今天」实际日期；若跨天，以执行当天为准。
- 新版本号未被明确指定时，只升 patch，不擅自升级 minor/major。
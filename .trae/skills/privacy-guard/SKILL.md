---
name: "privacy-guard"
description: "Runs the pre-commit privacy gate for this public repository: scan the staged changes for real email addresses, personal absolute paths, private keys, access tokens, sensitive filenames and hard-coded credentials, then allow or block the commit. Invoke before any git commit or push (提交 / commit / 提交前 / 隐私检查 / 敏感信息 / 发布、publish 前的检查), or whenever the AI is about to commit on the user's behalf."
---

# Privacy Guard 提交前隐私检查技能

本仓库是**公开开源项目**，且提交经常由 AI 代办。这个技能是「提交前必须先跑一次隐私检查」的
落地流程：跑脚本 → 看退出码 → 决定能不能提交。

**核心原则：判断权交给脚本，不交给肉眼。** 一旦命中，一律先中止、先问用户。

## 触发时机

- 任何 `git commit` 之前（无论用户自己提交、还是 AI 代提交）。
- 用户说「提交 / commit / 提交一下 / 提交前检查 / 隐私检查 / 敏感信息 / 发布前的检查」。
- 发布流程（`.trae/skills/release/SKILL.md` 第 5 步「git 提交」）的前置动作。
- 用户准备 `git push`、把仓库公开、或往 README/文档里贴示例之前，也可以跑 `--worktree` 预检。

## 流程

### 1. 在仓库根目录执行检查（唯一入口）

```bash
bash scripts/check-privacy.sh
```

- **默认扫暂存区**（`git diff --cached`）——这是提交前该看的东西：即将入库的内容。
- `--worktree` 覆盖**全部未提交改动**：已暂存 + 已跟踪的未暂存 + 未跟踪的新文件（被 `.gitignore` 忽略的不含）。提交前请用默认模式，`--worktree` 只用于「还没 `git add` 时想先看一眼」。
- 脚本只读，不改仓库、不暂存、不提交，可以随时重复跑。

### 2. 读退出码，不要读「感觉」

| 退出码 | 含义 | 下一步 |
|---|---|---|
| `0` | 可提交。干净时只输出一行 `OK`；若设置了 `PRIVACY_GUARD_WARN_ONLY=1` 且**仅 warn 级命中**，会打印降级提示行，同样算通过 | 才允许执行 `git commit` |
| `1` | 命中隐私项 | **立即中止**，见第 3 步 |
| `2` | 脚本自身执行失败（不在 git 仓库、git 命令报错等） | **同样中止**，先修环境/脚本，不得当作「通过」 |

### 3. 命中时：原样转述 + 问用户

脚本会打印一份中文清单，每条形如 `文件:行号  规则名  脱敏片段`：

```
✗ 隐私检查未通过：2 处命中
  src/Common/Contact.ahk:12  真实邮箱  s***@foxmail.com
  src/Common/Path.ahk:7      个人绝对路径  C:\Users\***\Desktop
→ 修正后重新暂存并重跑；确属误报请加入 .privacy-ignore
→ 不要跳过本检查直接提交
```

处理方式：

1. 把这份清单**原样**转述给用户（不要自己概括成「有几处敏感信息」），保留文件名、行号、规则名。
2. 问用户二选一：**改内容**（把邮箱换成 noreply、路径改成相对路径/`A_ScriptDir`、删掉密钥），
   还是**确认放行**（确属误报/确属公开信息）。
3. 改完重新 `git add` 并**重跑一次**，拿到 `OK` 才继续。
4. 用户确认放行 → 在 `.privacy-ignore` 里加对应的一行（格式见下），然后重跑。

### 4. 只有拿到 `OK` 才提交

```bash
git commit -m "feat(module): 中文提交信息"
```

提交信息规范见 `.trae/rules/git-commit-message.md`；「提交」不等于「推送」，推送仍须用户明确指示。

## 硬门禁（不可协商）

- **禁止在脚本未运行的情况下提交**：包括「改动很小」「只是改注释」「刚才跑过一次」——只要暂存内容
  在两次运行之间变过（哪怕只加了一个文件），就必须重跑。
- **禁止 `git commit --no-verify` 绕过**：本仓库没有装 git hook，那个开关在这里什么也挡不住，
  只会让检查彻底失效；绕过本技能的唯一正当路径是**用户明确同意 + `.privacy-ignore` 白名单**。
- **禁止凭肉眼判断「这条看起来不像隐私」就跳过**：判据只有脚本的退出码，不是 AI 的印象。
- **禁止自行开启 `PRIVACY_GUARD_WARN_ONLY=1`**：这个开关会把手机号/身份证降级放行，须**用户在当前
  对话中明确同意**才能用；AI 不得自行决定，也不得为了凑出一个 `exit 0` 而开启。
- **禁止把 `exit 2` 当成通过**：脚本报错（不在仓库内、git 命令失败、权限问题）必须当场解决，
  不得改跑别的命令凑一个 0 出来。
- **禁止自己改脚本规则来让检查变绿**：规则是门禁，改规则要单独提 PR 说明理由，不能夹在功能提交里。
- **命中即中止**：拿到 `1` 之后，除非用户已答复，不得继续暂存/提交/推送任何内容。

## 规则清单（脚本里就是这些，别记错）

| 级别 | 规则名（白名单键） | 说明 |
|---|---|---|
| block | `committer-email` | `git config user.email` 不是 `*@users.noreply.github.com` / `@example.*` / `@localhost` 就拦——本仓库曾发生 27 个提交带真实个人邮箱的事故 |
| block | `email` | 新增行里的真实邮箱（放行 noreply / example / test.com / localhost / shields.io；也放行 `git@github.com` 这类代码托管域的 SSH clone 地址） |
| block | `path` | 个人绝对路径：`C:\Users\<任意用户名>`（**含中文用户名**；用户名按「非空白、非路径非法字符 `\ / : * ? " < > 竖线`、非常见标点（`, ; = +` 、反引号、中文标点）」计）、`C:/Users/<名>`、`/c/Users/<名>`、`/Users/<名>`、`/home/<名>`（放行 Public / Administrator、`%USERNAME%` / `$user` / `{user}` 等模板占位与 `<user>` 占位） |
| block | `private-key` | `-----BEGIN ... PRIVATE KEY-----` |
| block | `token` | `ghp_` / `gho_` / `ghs_` / `github_pat_` / `sk-ant-` / `sk-proj-` / `AKIA…` / `xox[baprs]-` |
| block | `filename` | `.env*`（含 `.env`、`.env.local`、`.envrc`）、`*.env`、`*.env.*`、`config.ini`、`*.log`、`id_rsa*`、`*.pem`、`*.pfx`、`*.key`、`*.p12`、`*.keystore`，以及 `Data/`、`Log/`、`tmp/` 下的任何文件 |
| block | `secret` | `api_key/secret/token/password` 后接 `=` / `:=` / `==`，或单个冒号 `:`（YAML 写法 `secret: value`），再跟 8 位以上的值；无引号且长度 ≥8 也认。含 示例/example/xxx/占位/your 的行豁免 |
| warn | `phone` | 大陆手机号，要求前后不接字母数字 |
| warn | `idcard` | 18 位身份证，同样要求边界 |

- **block 级**：一律阻断。
- **warn 级**：默认同样阻断；只有显式设置 `PRIVACY_GUARD_WARN_ONLY=1` 才降级为「仅提示、不阻断」。
  这个开关是给「确实要把假号码写进测试夹具」的场景用的，**须用户在当前对话中明确同意**才能开启；
  **AI 不得自行决定开启**，更不得为了让检查变绿而开启。
- 输出里的片段已经脱敏（邮箱 `t***@foxmail.com`、令牌只留前 4 位、路径用户名打码），
  转述给用户时不用再处理。

## 已知限制（未覆盖，不要据此安心）

下面是这套规则**拦不住**或**会误拦**的形态。它们不是漏配，是正则方案本身的边界。看到这类内容不要以为
「脚本没报就是没问题」——该拦的还是要靠人看一眼；被误拦的用 `.privacy-ignore` 按路径放行。

| 形态 | 为什么拦不住或会误拦 |
|---|---|
| 变形邮箱 `someone [at] foxmail [dot] com`、`someone(at)foxmail.com` | 不含 `@`，无法与普通文本区分 |
| 全小写私钥头 `-----begin rsa private key-----` | 规则匹配大写 PEM 头；但小写头也不是合法 PEM，实际无法使用 |
| 带分隔符或区号的手机号 `138-1234-5678`、`+8613812345678`、`138 1234 5678` | 只认连续 11 位、且前后不接字母数字 |
| 去掉前缀的裸令牌体（只有 `ghp_` 后面那一段） | 无固定前缀，不具可识别特征 |
| **会误拦**：`if (变量 == "8 位以上字面量")` 这类比较式（变量名为 `token`、`password` 等关键词时） | 触发条件固定：分隔符是 `==` 且比较对象是 8 字符以上的字符串字面量。`==` 在 AHK 里兼作相等比较，正则无法区分「比较」与「赋值」，为此上语法分析代价远大于收益。遇到时把该行加 `.privacy-ignore` 放行，或改写该行 |
| 二进制文件里的内容（`.ico` / `.png` / `.dll` 等） | 脚本按二进制跳过，不读内容 |
| POSIX 形式下裸中文用户名、且后面没有再跟路径段，如 `HOME=/home/张三`、`cd /home/张三` | 为避开中文散文误报（「把文件放到/home/目录」），POSIX 形式只在「用户名后面还有 `/...`」或「用户名本身含 ASCII 字母数字」时才拦；**Windows 形式（`C:\Users\` + 中文用户名）不受此限制，裸写也照拦** |
| 整行只有十六进制字符的机器码行（如 `src/Lib/Gdip_All_v2.ahk` 里那些）里夹的号码 | 这些行没有「前后不接字母数字」的边界，号码规则整行跳过；**长度超过 40 字符的纯十六进制行一律按机器码处理**（长度快筛，否则 3182 行机器码要白付 trim + glob 的代价）；这是 Gdip 整份零误报的前提 |

## 白名单 `.privacy-ignore`

仓库根的 `.privacy-ignore` 用于放行「确属误报且必须入库」的位置，格式：

```
规则名:glob路径
```

- 规则名用上表的键（`email` / `path` / …），`*` 表示所有规则。
- `#` 开头是注释；路径相对仓库根，支持 glob（`test/Privacy/fixtures/*.ahk`）。
- **放行一条就要能说清为什么它能公开**；说不清就别放行，去改内容。
- 不要用它「先让提交通过、以后再改」——白名单会一直在那儿，没人回头看。

## 为什么是 bash 而不是 PowerShell

本仓库 `scripts/` 下的工具多是 `.ps1`，但这个脚本刻意用 bash：

- AI 在 **Git Bash** 里工作，`bash scripts/check-privacy.sh` 是零切换成本的调用；
- PowerShell 5.1 的 stdout 走管道时按控制台代码页（中文系统 936）编码，Git Bash 按 UTF-8 解码
  就是乱码，而本脚本的输出**要由 AI 读**来判断规则命中——乱码等于门禁失效；
- 这类「编码/输出通道」踩坑在本仓库 `lessons-learned.md` 里已有多条记录（如 `FileOpen` 默认按系统
  ANSI 写导致中文乱码），不要再往同一个坑里跳第二次。

对应地，`.gitattributes` 已强制 `*.sh text eol=lf`：CRLF 的 shebang 会让 Git Bash 报
`bad interpreter`。

## 自测

规则改动后必须跑：

```bash
bash test/Privacy/test_privacy_check.sh
```

覆盖阻断/放行/脱敏/`--worktree`/`WARN_ONLY`/白名单，以及硬指标
「整份 `src/Lib/Gdip_All_v2.ahk`（含大量内嵌十六进制机器码）零误报」。末尾应输出 `PASS n / FAIL 0`。

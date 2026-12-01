#!/usr/bin/env bash
# ==================================================================
# ZestCaps 提交前隐私检查
#
# 执行体：供 AI 技能 .trae/skills/privacy-guard/SKILL.md 调用，
#         也是人工预检的入口。
#
# 用途：在 git commit 之前扫一遍「将要入库的内容」，命中隐私/敏感信息
#       即 exit 1，由调用方（AI 或人）中止提交并修正。
#
# 用法（在仓库根目录执行）：
#   bash scripts/check-privacy.sh              # 扫暂存区（提交前用这个）
#   bash scripts/check-privacy.sh --worktree   # 扫工作区（手动预检用）
#
# 环境变量：
#   PRIVACY_GUARD_WARN_ONLY=1   warn 级（手机号 / 身份证）降为仅提示
#
# 退出码：
#   0 = 干净（唯一输出是 OK）；1 = 命中（阻断）；2 = 脚本自身执行失败
#
# 为什么用 bash 而不是 ps1：本脚本由 AI 在 Git Bash 里调用，
# PowerShell 5.1 的中文输出走管道时会落到控制台代码页（中文系统 936），
# 调用方按 UTF-8 解码就是乱码（同类「编码/输出通道」踩坑见
# .trae/rules/lessons-learned.md）。bash 在 msys2 下全程 UTF-8，最省事。
# ==================================================================

set -u

# ------------------------------------------------------------------
# 参数解析
# ------------------------------------------------------------------
MODE="staged"
for arg in "$@"; do
    case "$arg" in
        --worktree)
            MODE="worktree"
            ;;
        -h|--help)
            printf '用法: bash scripts/check-privacy.sh [--worktree]\n'
            printf '  默认：只扫暂存区（提交前用这个，多扫会误伤与本次提交无关的内容）\n'
            printf '  --worktree：扫「所有还没提交的改动」= 已暂存 + 未暂存 + 未跟踪文件（手动预检用）\n'
            printf '  PRIVACY_GUARD_WARN_ONLY=1 可把手机号/身份证降为仅提示\n'
            exit 0
            ;;
        *)
            printf '✗ 未知参数: %s（可用 --help 查看用法）\n' "$arg" >&2
            exit 2
            ;;
    esac
done

WARN_ONLY="${PRIVACY_GUARD_WARN_ONLY:-0}"

# ------------------------------------------------------------------
# 定位仓库根目录：所有 git 命令与 .privacy-ignore 都以它为基准
# 优先用 bash 自己向上找 .git（省掉一次 git 进程，实测约 150ms），
# 找不到再退回 git rev-parse（worktree / 特殊 layout 兜底）。
# ------------------------------------------------------------------
find_repo_root() {
    local d="$PWD"
    while [[ -n "$d" ]]; do
        if [[ -e "$d/.git" ]]; then
            REPO_ROOT="$d"
            return 0
        fi
        [[ "$d" == "/" ]] && break
        d="${d%/*}"
    done
    return 1
}

REPO_ROOT=""
if ! find_repo_root; then
    REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || REPO_ROOT=""
fi
if [[ -z "$REPO_ROOT" ]]; then
    printf '✗ 隐私检查无法运行：当前目录不在 git 仓库内\n' >&2
    exit 2
fi
cd "$REPO_ROOT" || {
    printf '✗ 隐私检查无法运行：无法进入仓库根目录 %s\n' "$REPO_ROOT" >&2
    exit 2
}

# ------------------------------------------------------------------
# 检测规则正则（统一 ERE；Windows Git Bash 的 grep -P 不可靠，故不用它）
# 说明：逐行匹配走 bash 内建 `[[ =~ ]]`（同样是 ERE 语义，且省掉每行
#       一次子进程，266 文件规模下能稳在 500ms 内）。
# ------------------------------------------------------------------

# ① 提交者邮箱：只认 noreply / example.* / test.com / localhost
RE_EMAIL_ALLOWED_DOMAIN='@(users\.noreply\.github\.com|example\.(com|org|net)|test\.(com|org)|localhost|shields\.io)$'

# ② 内容中的邮箱地址
RE_EMAIL='[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'

# ③ 个人绝对路径：
#    组 1 = 左边界，组 2 = 整条路径，组 3 = 前缀，组 4 = 用户名。
#    前缀四种写法：`C:\Users\<用户名>`、`/c/Users/<用户名>`、`/Users/<用户名>`、`/home/<用户名>`。
#
#    组 4 的字符集：`[^\\/:*?"<>|[:space:],;=+` + 反引号 + 中英文标点]`
#      - 必须能装下中文（中文 Windows 账户名是中文用户的默认形态）；
#      - 但要把常见标点排除掉：否则注释里写一个反引号包住的 `C:\Users\`、或散文里写
#        `C:\Users\, 泛指用户目录`，都会把那个标点当成用户名报出来。QA 实测这个误报
#        真的发作过一次（`--worktree` 扫到本脚本自己的注释，导致整个开发期不可用）。
#        `, ; = +` 本来也不是合法的 Windows 用户名字符，排除它们没有代价。
#      - 中文标点必须一起排除：不然「把文件放到`/home/目录」会被当成中文账户名误报`」`
#        这类散文字符会被贪婪吃进用户名，连后面的 `QA` 都算进来。
#      - **句点 `.` 必须保留**：`C:\Users\<名.姓>` 是真实存在的账户名形态，
#        用「剔除标点」代替「边界断言」最容易在这里翻车。
#      - 注意：**这里不能写 `\[\]`**。POSIX 方括号表达式里反斜杠不是转义符，写了会让
#        第一个 `]` 直接闭合字符类，整条正则静默失效（本次实测踩过）。
#    组 1 的左边界：POSIX 形式必须「不粘在前一个单词字符后面」，否则
#      `https://example.org/docs/home/index`、`#Include src/home/Utils.ahk`
#      都会被当成 `/home/<段>` 这种个人路径误报（都粘在单词字符后面，实测已修）。
#      ⚠ 本文件写注释时也受这条约束：路径示例后面紧跟 `<` 或空格，别写成裸路径。
RE_PATH='(^|[^0-9A-Za-z._/~-])(([A-Za-z]:[\\/]+[Uu][Ss][Ee][Rr][Ss][\\/]+|/[cC]/[Uu][Ss][Ee][Rr][Ss]/|/[Uu][Ss][Ee][Rr][Ss]/|/[Hh][Oo][Mm][Ee]/)([^\\/:*?"<>|[:space:],;=+`，、。；：？！（）【】「」『』《》〈〉“”‘’…]+))'

# ④ 私钥头
RE_PRIVATE_KEY='-----BEGIN (RSA |OPENSSH |EC |DSA |PGP )?PRIVATE KEY-----'

# ⑤ 已知令牌格式：组 1 = 左边界，组 2 = 令牌本体
RE_TOKEN='(^|[^0-9A-Za-z])(ghp_[A-Za-z0-9]{4,}|gho_[A-Za-z0-9]{4,}|ghs_[A-Za-z0-9]{4,}|github_pat_[A-Za-z0-9_]{4,}|sk-ant-[A-Za-z0-9_-]{4,}|sk-proj-[A-Za-z0-9_-]{4,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{4,})'

# ⑥ 赋值式口令：key/secret/token/password 后面跟 8 位以上的值。
#    分隔符是 `[:=]+` 而不是单个 `[:=]`，三个坑都踩过，别退回去：
#    - `ApiKey := "..."`：AHK 原生赋值符是 `:=`，单字符 `[:=]` 会整条漏掉（QA 实测全漏）；
#    - `secret: hunter2`：YAML 只有一个冒号，同样必须命中；
#    - `==`（比较式里写死口令）也一并覆盖。
#    引号版与非引号版分开写：`.env` / `.ini` / YAML 里的口令基本都不带引号。
RE_SECRET="(api[_-]?key|secret|token|passwd|password|passphrase)[[:space:]]*[:=]+[[:space:]]*['\"]([^'\"]{8,})"
RE_SECRET_BARE="(api[_-]?key|secret|token|passwd|password|passphrase)[[:space:]]*[:=]+[[:space:]]*([A-Za-z0-9/+_.-]{8,})([[:space:]]|$)"

# 逐行快筛用：任何一条规则要命中，行内必须先出现下列片段之一
# （大小写不敏感的部分用 [Xx] 字符类表达，避免为每行构造小写副本；
#   号码两条也必须进来，否则纯文本里的手机号会被快筛挡掉）
RE_ANY_HINT='@|[Uu][Ss][Ee][Rr][Ss]|[Hh][Oo][Mm][Ee]|[Pp][Rr][Ii][Vv][Aa][Tt][Ee]|ghp_|gho_|ghs_|github_pat_|sk-ant-|sk-proj-|AKIA|xox|[Kk][Ee][Yy]|[Ss][Ee][Cc][Rr][Ee][Tt]|[Tt][Oo][Kk][Ee][Nn]|[Pp][Aa][Ss][Ss]|1[3-9][0-9]{9}|[0-9]{17}[0-9Xx]'

# ⑦ 大陆手机号：组 1/3 = 边界，组 2 = 号码。
#    边界是硬要求——src/Lib/Gdip_All_v2.ahk 里有几百行内嵌十六进制机器码，
#    没有边界的 1[3-9]\d{9} 在该文件上实测误报 7 处。
RE_PHONE='(^|[^0-9A-Za-z])(1[3-9][0-9]{9})([^0-9A-Za-z]|$)'

# ⑧ 18 位身份证：同样要求边界，避免命中十六进制长串
RE_IDCARD='(^|[^0-9A-Za-z])([0-9]{17}[0-9Xx])([^0-9A-Za-z]|$)'

# 赋值式口令的豁免词：明显是说明/占位的行不报
SECRET_EXEMPT_WORDS='示例|范例|占位|example|placeholder|sample|dummy|your|xxx|<'

# 输出条目上限：命中很多时只列前 N 条，避免刷屏
MAX_REPORT_ROWS=20

# ------------------------------------------------------------------
# 通用小工具
#
# 约定：这里的小工具一律「写全局变量 + 返回码」，不用 printf 回传。
# 原因：msys2 的 `$(函数)` 会 fork 整个 bash 进程（实测约 63ms/次），
# 白名单十几行就能吃掉 600ms 以上——本脚本的 500ms 预算扛不住。
# ------------------------------------------------------------------

# 去掉首尾空白（含 CRLF 的 \r）→ 结果写 TRIMMED
trim_str() {
    local s="$1"
    s="${s%$'\r'}"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    TRIMMED="$s"
}

# 邮箱脱敏：保留首字符 + 完整域名（t***@foxmail.com）→ 结果写 MASKED
mask_email() {
    local addr="$1"
    local lpart="${addr%%@*}"
    local domain="${addr#*@}"
    MASKED="${lpart:0:1}***@${domain}"
}

# 令牌脱敏：只留前 4 位 → 结果写 MASKED
mask_token() {
    MASKED="${1:0:4}***"
}

# 判断邮箱是否属于允许公开的占位域名 / 非个人邮箱形态
is_allowed_email() {
    local addr="${1,,}"
    local lpart="${addr%%@*}"
    local domain="${addr#*@}"

    # SSH clone 地址（git@github.com:owner/repo.git）与 CI 机器人邮箱都不是个人邮箱。
    # 这条不修最危险：README 写 clone 命令极常见，一被拦人就会往 .privacy-ignore
    # 加 `email:README.md`，之后 README 里真的个人邮箱也就再也拦不住了。
    # 只放行「代码托管域 + 非个人 local part」，别放宽成任意域名。
    case "$lpart" in
        git|root|noreply|no-reply|donotreply|actions)
            case "$domain" in
                github.com|gitlab.com|bitbucket.org|codeberg.org)
                    return 0
                    ;;
            esac
            ;;
    esac

    if [[ "$addr" =~ $RE_EMAIL_ALLOWED_DOMAIN ]]; then
        return 0
    fi
    return 1
}

# 判断路径中的用户名是否是公共账户/占位符（这些不算隐私）
is_placeholder_user() {
    local name="${1,,}"
    case "$name" in
        public|default|defaultuser|administrator|admin|all|users|user|username|yourname|name|you|someone|xxx)
            return 0
            ;;
        # 环境变量/模板占位（RE_PATH 的用户名类现在允许 % $ { } 等字符）
        '%username%'|'%userprofile%'|'$user'|'$username'|'${user}'|'${username}'|'{user}'|'{username}'|'#{user}')
            return 0
            ;;
    esac
    return 1
}

# 赋值式口令的豁免判断（本行含说明/占位字样时不当成真口令）
has_secret_exempt_word() {
    local low="$1"
    local word
    local IFS='|'
    for word in $SECRET_EXEMPT_WORDS; do
        if [[ "$low" == *"$word"* ]]; then
            return 0
        fi
    done
    return 1
}

# ------------------------------------------------------------------
# 白名单 .privacy-ignore（仓库根）
# 格式：规则名:glob路径，规则名可用 * 表示所有规则，# 开头为注释
# ------------------------------------------------------------------
WLRULE=()
WLGLOB=()

load_whitelist() {
    local file="$REPO_ROOT/.privacy-ignore"
    [[ -f "$file" ]] || return 0
    local line rule glob
    while IFS= read -r line || [[ -n "$line" ]]; do
        trim_str "$line"
        line="$TRIMMED"
        [[ -z "$line" ]] && continue
        case "$line" in
            '#'*) continue ;;
        esac
        rule="${line%%:*}"
        glob="${line#*:}"
        if [[ -z "$rule" || "$glob" == "$line" || -z "$glob" ]]; then
            printf '⚠ .privacy-ignore 格式错误，已跳过：%s\n' "$line" >&2
            continue
        fi
        trim_str "$rule"
        WLRULE+=("$TRIMMED")
        trim_str "$glob"
        WLGLOB+=("$TRIMMED")
    done < "$file"
}

# 该文件的这条规则是否被白名单放行
is_ignored() {
    local rule="$1"
    local path="$2"
    local i
    local n=${#WLRULE[@]}
    (( n == 0 )) && return 1
    for (( i = 0; i < n; i++ )); do
        if [[ "${WLRULE[i]}" != "$rule" && "${WLRULE[i]}" != "*" ]]; then
            continue
        fi
        # 这里要的就是 glob 展开语义，不能给模式加引号
        # shellcheck disable=SC2254
        case "$path" in
            ${WLGLOB[i]})
                return 0
                ;;
        esac
    done
    return 1
}

# ------------------------------------------------------------------
# 命中记录
# ------------------------------------------------------------------
HIT_ROWS=()
SEEN_KEYS=" "
BLOCK_COUNT=0
WARN_COUNT=0

# record_hit 规则键 中文名 文件 行号 脱敏片段 级别
record_hit() {
    local rule="$1"
    local chinese="$2"
    local file="$3"
    local num="$4"
    local snippet="$5"
    local level="$6"
    local key="|${file}:${num}:${rule}|"

    # 同一处同一规则只报一次
    if [[ "$SEEN_KEYS" == *"$key"* ]]; then
        return 0
    fi
    if is_ignored "$rule" "$file"; then
        return 0
    fi
    SEEN_KEYS="${SEEN_KEYS}${key} "
    if [[ -n "$num" ]]; then
        HIT_ROWS+=("${file}:${num}  ${chinese}  ${snippet}")
    else
        HIT_ROWS+=("${file}  ${chinese}  ${snippet}")
    fi
    if [[ "$level" == "block" ]]; then
        BLOCK_COUNT=$(( BLOCK_COUNT + 1 ))
    else
        WARN_COUNT=$(( WARN_COUNT + 1 ))
    fi
}

# ------------------------------------------------------------------
# 规则 ①：提交者邮箱自检
# 本仓库曾发生 27 个提交带真实个人邮箱的事故，这条是防复发的主门禁。
# ------------------------------------------------------------------
check_committer_email() {
    local email="${1:-}"
    if [[ -z "$email" ]]; then
        # 退一步从 committer 身份里取（有些环境只配 EMAIL 变量）
        local ident=""
        ident="$(git var GIT_COMMITTER_IDENT 2>/dev/null)" || ident=""
        if [[ "$ident" =~ \<([^\>]*)\> ]]; then
            email="${BASH_REMATCH[1]}"
        fi
    fi
    if [[ -z "$email" ]]; then
        # 取不到邮箱时不臆断，git 自己会拦住没有身份的提交
        return 0
    fi
    if is_allowed_email "$email"; then
        return 0
    fi
    mask_email "$email"
    record_hit "committer-email" "提交者邮箱" "(git config user.email)" "" "$MASKED" "block"
}

# ------------------------------------------------------------------
# 规则 ⑥：敏感文件名（按路径判断，不读内容）
# ------------------------------------------------------------------
check_filename() {
    local path="$1"
    local base="${path##*/}"
    local lower="${base,,}"

    # 文件名规则（$lower 已小写，所以 CONFIG.INI 这类大写写法同样命中）。
    # `.env.local` / `.env.production` / `prod.env.local` 都是同一类本机机密文件，
    # 只写 `.env` 和 `*.env` 会全部漏掉，故补 `.env*` 与 `*.env.*`。
    case "$lower" in
        .env*|*.env|*.env.*|config.ini|*.log|*.pem|*.pfx|*.key|*.p12|*.keystore|id_rsa*|id_dsa*|id_ecdsa*|id_ed25519*)
            record_hit "filename" "敏感文件名" "$path" "" "拟入库文件：${base}" "block"
            ;;
    esac

    # 运行期目录：Data/（剪贴板历史）、Log/（日志）、tmp/（临时探针）。
    # 这里刻意区分大小写：test/data 是测试夹具目录，与运行期 Data/ 不是一回事。
    case "/$path" in
        */Data/*|*/Log/*|*/tmp/*)
            record_hit "filename" "敏感文件名" "$path" "" "运行期目录" "block"
            ;;
    esac
}

# ------------------------------------------------------------------
# 手机号 / 身份证的号码形态（fnmatch glob，用于「整行就是号码」的判定）
# ------------------------------------------------------------------
PHONE_NUM='1[3-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'     # 11 位，1[3-9] 开头
ID_NUM='[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9Xx]'  # 18 位

# ------------------------------------------------------------------
# 逐行内容检查（规则 ②③④⑤⑦ + warn 级手机号/身份证）
# check_text_line 文件 行号 行内容
# ------------------------------------------------------------------
check_text_line() {
    local file="$1"
    local num="$2"
    local text="$3"
    local rest cand full name prefix tail masked tok match lower trimmed value after

    # ---- 快筛（性能关键，两个坑都踩过）----
    # 坑 1：不要为每行造小写副本（${s,,}）——msys2 下 UTF-8 多字节转换很贵，
    #       3800 行机器码会因此多花 2 秒。大小写不敏感改用 [Xx] 字符类。
    # 坑 2：不要每行跑十几条 glob——msys2 下单条字符类 glob 约 30µs，
    #       十几条就是 500µs/行。合并成「一条 glob + 一条 ERE」后降到约 35µs/行。
    case "$text" in
        *[!0-9A-Fa-f[:space:]]*)
            # 普通行：合并 ERE 判「有没有可能命中任何规则」，命中才展开逐条规则
            if [[ ! "$text" =~ $RE_ANY_HINT ]]; then
                return 0
            fi
            ;;
        *)
            # 整行只有十六进制字符与空白（内嵌机器码 / 十六进制常量）：
            #   - 这种行不可能含邮箱/路径/密钥/令牌/口令的关键字（k、s、r、p 等都不是十六进制字符），
            #     号码也没有「非字母数字」边界，只可能是「整行就是号码」；
            #   - 先用长度快筛：手机号 11 位、身份证 18 位，长度不在 11~40 的机器码行直接出局。
            #     少掉两次 trim 与两次 glob，3800 行规模下能省 100~200ms。
            if (( ${#text} < 11 || ${#text} > 40 )); then
                return 0
            fi
            trimmed="$text"
            trimmed="${trimmed#"${trimmed%%[![:space:]]*}"}"
            trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
            case "$trimmed" in
                $PHONE_NUM|$ID_NUM)
                    ;;
                *)
                    return 0
                    ;;
            esac
            ;;
    esac

    # 只有可能命中的行才构造小写副本（规则 ③⑤⑦ 用它做大小写不敏感匹配）
    lower="${text,,}"

    # ---- 规则 ②：真实邮箱（必要条件：行内含 @）----
    if [[ "$text" == *@* ]]; then
        rest="$text"
        while [[ "$rest" =~ $RE_EMAIL ]]; do
            cand="${BASH_REMATCH[0]}"
            rest="${rest#*"$cand"}"
            if is_allowed_email "$cand"; then
                continue
            fi
            mask_email "$cand"
            record_hit "email" "真实邮箱" "$file" "$num" "$MASKED" "block"
        done
    fi

    # ---- 规则 ③：个人绝对路径（必要条件：含 users / home）----
    case "$lower" in
        *users*|*home*)
            rest="$text"
            while [[ "$rest" =~ $RE_PATH ]]; do
                full="${BASH_REMATCH[2]}"
                name="${BASH_REMATCH[4]}"
                rest="${rest#*"$full"}"
                if is_placeholder_user "$name"; then
                    continue
                fi
                # 右边界断言（只管 POSIX 形式 `/home/`、`/Users/`、`/c/Users/`）：
                # 用户名后面还有路径段（`/...`）→ 确定是路径，拦；
                # 没有后续路径段时，只有「整段都是 ASCII 名字字符」的用户名才算个人路径。
                # 理由：`/home/目录[1]`、`/home/目录2`、`/home/目录」QA` 这类散文字符串
                # 无法与真实账户名区分，宁可放过也不能让门禁在中文文档里天天误报。
                # 已拦的真阳性不受影响：`zhangzj`、`zhang.zj`、`zhang_zj`、以及 `/home/` + 中文名 + `/x`。
                if [[ "$full" != [A-Za-z]:* ]]; then
                    after="${text#*"$full"}"
                    if [[ "$after" != /* && "$name" == *[!A-Za-z0-9._-]* ]]; then
                        continue
                    fi
                fi
                # 用户名打码，保留后面的路径残段以便定位
                prefix="${full%"$name"}"
                tail="${text#*"$full"}"
                tail="${tail:0:24}"
                masked="${prefix}${name:0:1}***${tail}"
                record_hit "path" "个人绝对路径" "$file" "$num" "$masked" "block"
            done
            ;;
    esac

    # ---- 规则 ④：私钥头（必要条件：含 private）----
    case "$lower" in
        *private*)
            if [[ "$text" =~ $RE_PRIVATE_KEY ]]; then
                record_hit "private-key" "私钥头" "$file" "$num" "-----BEGIN *** PRIVATE KEY-----" "block"
            fi
            ;;
    esac

    # ---- 规则 ⑤：已知令牌（必要条件：含任一令牌前缀）----
    case "$text" in
        *ghp_*|*gho_*|*ghs_*|*github_pat_*|*sk-ant-*|*sk-proj-*|*AKIA*|*xox*)
            rest="$text"
            while [[ "$rest" =~ $RE_TOKEN ]]; do
                tok="${BASH_REMATCH[2]}"
                rest="${rest#*"$tok"}"
                mask_token "$tok"
                record_hit "token" "访问令牌" "$file" "$num" "$MASKED" "block"
            done
            ;;
    esac

    # ---- 规则 ⑦：赋值式口令（值一律不回显）----
    # 用小写副本匹配，`ApiKey` / `PASSWORD` 这类大小写变体同样命中；
    # `=`、`:=`（AHK 原生赋值）、`==` 都算；带引号与不带引号两种写法都认。
    # 两个必要豁免：
    #  1) 值里出现正则元字符 → 判为模式定义而非真口令（本脚本 RE_TOKEN='(^|...' 就是这种）；
    #  2) 值里一个字母数字都没有 → 判为掩码而非口令（`PasswordMask := "********"`）。
    case "$lower" in
        *key*|*secret*|*token*|*pass*)
            match=""
            if [[ "$lower" =~ $RE_SECRET ]]; then
                match="${BASH_REMATCH[0]}"
            elif [[ "$lower" =~ $RE_SECRET_BARE ]]; then
                match="${BASH_REMATCH[0]}"
            fi
            if [[ -n "$match" ]]; then
                name="${BASH_REMATCH[1]}"
                value="${BASH_REMATCH[2]}"
                if ! has_secret_exempt_word "$lower"; then
                    case "$match" in
                        *'('*|*'|'*|*'^'*|*'$'*|*'\'*|*'['*|*'{'*) ;;
                        *)
                            if [[ "$value" =~ [A-Za-z0-9] ]]; then
                                record_hit "secret" "硬编码口令" "$file" "$num" "${name} = \"***\"" "block"
                            fi
                            ;;
                    esac
                fi
            fi
            ;;
    esac

    # ---- warn 级：手机号 ----
    if [[ "$text" =~ $RE_PHONE ]]; then
        cand="${BASH_REMATCH[2]}"
        masked="${cand:0:3}****${cand:7}"
        record_hit "phone" "手机号" "$file" "$num" "$masked" "warn"
    fi

    # ---- warn 级：18 位身份证 ----
    if [[ "$text" =~ $RE_IDCARD ]]; then
        cand="${BASH_REMATCH[2]}"
        masked="${cand:0:4}**********${cand:14}"
        record_hit "idcard" "身份证号" "$file" "$num" "$masked" "warn"
    fi
}

# ------------------------------------------------------------------
# 二进制判定：BINARY_FILES 由主流程从 numstat 填好（计数为 "-" 的文件）
# ------------------------------------------------------------------
BINARY_FILES=()

is_binary_path() {
    local p="$1"
    local i
    local n=${#BINARY_FILES[@]}
    (( n == 0 )) && return 1
    for (( i = 0; i < n; i++ )); do
        if [[ "${BINARY_FILES[i]}" == "$p" ]]; then
            return 0
        fi
    done
    return 1
}

# ------------------------------------------------------------------
# 扫描 diff：只取新增行（-U0），同时拿到它在「新文件」里的真实行号
# ------------------------------------------------------------------
scan_diff() {
    local current_file=""
    local in_hunk=0
    local lineno=0
    local state=0        # 0=等 diff 头，1=等 --- 头，2=等 +++ 头，3=文件体内
    local rawline hdr newpart newstart

    while IFS= read -r rawline; do
        # 每个文件的起点
        if [[ "$rawline" == "diff --git "* ]]; then
            state=1
            in_hunk=0
            continue
        fi

        # 头部区：吞掉 index / mode / similarity 等行，直到 --- 与 +++
        if (( state == 1 )); then
            if [[ "$rawline" == "--- "* ]]; then
                state=2
            elif [[ "$rawline" == "@@ "* ]]; then
                state=0
            fi
            continue
        fi
        if (( state == 2 )); then
            if [[ "$rawline" == "+++ "* ]]; then
                current_file="${rawline#+++ }"
                current_file="${current_file#b/}"
                # 二进制文件不扫内容（numstat 计数为 "-"）
                if is_binary_path "$current_file"; then
                    current_file=""
                fi
                state=3
            else
                state=0
            fi
            continue
        fi

        # 块头：@@ -旧,长 +新,长 @@
        if [[ "$rawline" == "@@ "* ]]; then
            in_hunk=1
            hdr="${rawline#@@ }"
            hdr="${hdr%% @@*}"
            newpart="${hdr##*+}"
            newstart="${newpart%%,*}"
            if [[ ! "$newstart" =~ ^[0-9]+$ ]]; then
                newstart=0
            fi
            lineno=$(( newstart - 1 ))
            continue
        fi

        (( in_hunk == 1 )) || continue

        case "$rawline" in
            '+'*)
                # 新增行：行号自增后检查（current_file 为空 = 二进制，跳过）
                lineno=$(( lineno + 1 ))
                if [[ -n "$current_file" ]]; then
                    check_text_line "$current_file" "$lineno" "${rawline#+}"
                fi
                ;;
            '-'*)
                # 删除行不扫（它不进新版本）
                :
                ;;
            *)
                # 上下文行 / "\ No newline at end of file" 之类，均不扫
                :
                ;;
        esac
    done
}

# ------------------------------------------------------------------
# 主流程
# ------------------------------------------------------------------
load_whitelist

# 两种输入源的语义：
#   staged（默认）  → git diff --cached，只看「这次要提交的内容」
#   worktree        → git diff HEAD（已暂存 + 未暂存）+ 未跟踪文件，
#                     即「所有还没提交的改动」。
#                     （早先实现是 `git diff` 不带 --cached，只比索引与工作区，
#                       会漏掉已暂存内容和未跟踪新文件，QA 实测两处盲区。）
if [[ "$MODE" == "worktree" ]]; then
    if git rev-parse --verify --quiet HEAD >/dev/null 2>&1; then
        GIT_DIFF=(git -c core.quotepath=false diff HEAD)
    else
        # 还没有任何提交（unborn HEAD）：只能看索引
        GIT_DIFF=(git -c core.quotepath=false diff --cached)
    fi
else
    GIT_DIFF=(git -c core.quotepath=false diff --cached)
fi

# 规则 ①：提交者邮箱自检（与 diff 无关，每次都要查）
COMMITTER_EMAIL="$(git config --get user.email 2>/dev/null)" || COMMITTER_EMAIL=""
check_committer_email "$COMMITTER_EMAIL"

# 变更文件清单（ACMR：新增/复制/修改/重命名；删除的文件不进新版本）
STAGED_FILES=()
BINARY_FILES=()
NUMSTAT_OUT="$("${GIT_DIFF[@]}" --numstat --no-ext-diff --diff-filter=ACMR 2>/dev/null)"
NUMSTAT_RC=$?
if (( NUMSTAT_RC != 0 )); then
    printf '✗ 隐私检查无法运行：git diff --numstat 执行失败（退出码 %s）\n' "$NUMSTAT_RC" >&2
    exit 2
fi
if [[ -n "$NUMSTAT_OUT" ]]; then
    while IFS=$'\t' read -r add_cnt del_cnt path; do
        path="${path%$'\r'}"
        [[ -z "$path" ]] && continue
        STAGED_FILES+=("$path")
        # 二进制文件的增删计数是 "-"，不读内容（.ico / .png 等）
        if [[ "$add_cnt" == "-" || "$del_cnt" == "-" ]]; then
            BINARY_FILES+=("$path")
        fi
    done <<< "$NUMSTAT_OUT"
fi

# worktree 模式：把未跟踪新文件也纳入（git diff 天然看不到它们）
UNTRACKED_FILES=()
if [[ "$MODE" == "worktree" ]]; then
    UNTRACKED_OUT="$(git -c core.quotepath=false ls-files --others --exclude-standard 2>/dev/null)"
    if [[ -n "$UNTRACKED_OUT" ]]; then
        while IFS= read -r untracked_path; do
            untracked_path="${untracked_path%$'\r'}"
            [[ -z "$untracked_path" ]] && continue
            UNTRACKED_FILES+=("$untracked_path")
        done <<< "$UNTRACKED_OUT"
    fi
fi

# 规则 ⑥：文件名/目录判断不看内容，二进制同样要判
if (( ${#STAGED_FILES[@]} > 0 )); then
    for staged_file in "${STAGED_FILES[@]}"; do
        check_filename "$staged_file"
    done
fi
if (( ${#UNTRACKED_FILES[@]} > 0 )); then
    for untracked_file in "${UNTRACKED_FILES[@]}"; do
        check_filename "$untracked_file"
    done
fi

# 规则 ②③④⑤⑦⑧⑨：扫新增行的内容（二进制在 scan_diff 内跳过）
PATCH_OUT="$("${GIT_DIFF[@]}" -U0 --no-color --no-ext-diff --diff-filter=ACMR 2>/dev/null)"
PATCH_RC=$?
if (( PATCH_RC != 0 )); then
    printf '✗ 隐私检查无法运行：git diff 执行失败（退出码 %s）\n' "$PATCH_RC" >&2
    exit 2
fi
scan_diff <<< "$PATCH_OUT"

# worktree 模式：未跟踪文件没有 diff，直接按行读（-I 让 grep 把二进制判为不匹配，
# 一次 grep 就能筛出其中的文本文件，避免逐文件起进程）
if (( ${#UNTRACKED_FILES[@]} > 0 )); then
    TEXT_UNTRACKED=()
    while IFS= read -r untracked_text; do
        [[ -z "$untracked_text" ]] && continue
        TEXT_UNTRACKED+=("$untracked_text")
    done < <(grep -lI -e '' -- "${UNTRACKED_FILES[@]}" 2>/dev/null)
    if (( ${#TEXT_UNTRACKED[@]} > 0 )); then
        for untracked_text in "${TEXT_UNTRACKED[@]}"; do
            untracked_lineno=0
            while IFS= read -r untracked_line || [[ -n "$untracked_line" ]]; do
                untracked_lineno=$(( untracked_lineno + 1 ))
                check_text_line "$untracked_text" "$untracked_lineno" "$untracked_line"
            done < "$untracked_text"
        done
    fi
fi

# ------------------------------------------------------------------
# 输出
# ------------------------------------------------------------------
TOTAL=$(( BLOCK_COUNT + WARN_COUNT ))

if (( TOTAL == 0 )); then
    printf 'OK\n'
    exit 0
fi

# 只有 block 级全空、且显式开了降级开关，才算「仅提示」
BLOCKING=1
if (( BLOCK_COUNT > 0 )); then
    printf '✗ 隐私检查未通过：%d 处命中\n' "$TOTAL"
elif [[ "$WARN_ONLY" == "1" ]]; then
    BLOCKING=0
    printf '⚠ 隐私检查发现 %d 处提示（PRIVACY_GUARD_WARN_ONLY=1，已降级不阻断）\n' "$WARN_COUNT"
else
    printf '✗ 隐私检查未通过：%d 处命中\n' "$TOTAL"
fi

shown=0
for row in "${HIT_ROWS[@]}"; do
    if (( shown >= MAX_REPORT_ROWS )); then
        break
    fi
    printf '  %s\n' "$row"
    shown=$(( shown + 1 ))
done
if (( TOTAL > MAX_REPORT_ROWS )); then
    printf '  …另有 %d 处未列出\n' "$(( TOTAL - MAX_REPORT_ROWS ))"
fi

if (( BLOCKING == 1 )); then
    printf '→ 修正后重新暂存并重跑；确属误报请加入 .privacy-ignore\n'
    printf '→ 不要跳过本检查直接提交\n'
    exit 1
fi

# 仅剩 warn 级，且已降级
printf '→ 已按 PRIVACY_GUARD_WARN_ONLY=1 降级为提示，请自行确认上面几处是否确属误报\n'
exit 0

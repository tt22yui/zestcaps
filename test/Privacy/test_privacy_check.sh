#!/usr/bin/env bash
# ==================================================================
# scripts/check-privacy.sh 自测
#
# 做法：用临时目录 + git init 造真实场景，把被测脚本与 .privacy-ignore
#       拷进去，逐条 staging 后运行，断言退出码与输出。
#
# 用法（仓库根目录）：bash test/Privacy/test_privacy_check.sh
# 退出码：全绿 0，有失败 1
#
# 注意：本文件必须以 LF 换行入库（.gitattributes 已对 *.sh 强制 eol=lf），
#       CRLF 会导致 `bad interpreter`。
# ==================================================================

set -u

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || REPO_ROOT=""
if [[ -z "$REPO_ROOT" ]]; then
    printf '✗ 找不到仓库根目录，请在仓库内执行\n' >&2
    exit 1
fi
REPO_ROOT="$(cd "$REPO_ROOT" && pwd)"
CHECK_SCRIPT="$REPO_ROOT/scripts/check-privacy.sh"
IGNORE_FILE="$REPO_ROOT/.privacy-ignore"
GDIP_FILE="$REPO_ROOT/src/Lib/Gdip_All_v2.ahk"

for need in "$CHECK_SCRIPT" "$IGNORE_FILE" "$GDIP_FILE"; do
    if [[ ! -f "$need" ]]; then
        printf '✗ 缺少依赖文件：%s\n' "$need" >&2
        exit 1
    fi
done

# ------------------------------------------------------------------
# 测试夹具的字面量集中在这里拼装
#
# 为什么要拆成变量：本文件既是「夹具」又是「被测对象」——它自己也要提交，
# 提交前同样要过隐私检查。如果源码里直接写完整的真实邮箱 / 个人路径 /
# 密钥头 / 令牌 / 号码，本文件就会被 scripts/check-privacy.sh 拦下来。
# 拆分拼装不是混淆，是让「测试数据」与「被检出的明文」在文本层面分开。
# ------------------------------------------------------------------
FX_AT='@'
FX_BS='\'
FX_KEY_TAIL='PRIVATE KEY-----'

FX_EMAIL="someone${FX_AT}foxmail.com"                          # 应被拦截的真实邮箱
FX_BAD_COMMITTER="real.person${FX_AT}foxmail.com"              # 应被拦截的提交者邮箱
FX_NOREPLY="tt22yui${FX_AT}users.noreply.github.com"           # 仓库公开使用的 noreply 邮箱
FX_EXAMPLE="test${FX_AT}example.com"                           # 占位域名，应放行
FX_LOCALHOST="user${FX_AT}localhost"                           # 本地域名，应放行
FX_WIN_PATH="C:${FX_BS}Users${FX_BS}ZhangZj${FX_BS}Desktop${FX_BS}zc"
FX_PRIVATE_KEY="-----BEGIN OPENSSH ${FX_KEY_TAIL}"
FX_TOKEN_BODY='abcdefghijklmnopqrstuvwxyz0123456789'
FX_TOKEN="ghp_${FX_TOKEN_BODY}"
FX_PHONE_REST='12345678'
FX_PHONE="138${FX_PHONE_REST}"
FX_IDCARD_REST='19491231002X'
FX_IDCARD="110105${FX_IDCARD_REST}"
FX_SECRET_VALUE='abcd1234efgh5678'
FX_CN_PATH="C:${FX_BS}Users${FX_BS}张三${FX_BS}Desktop"        # 中文用户名是中文 Windows 的默认形态
FX_BQ='`'                                                      # 反引号：注释里包路径用

WORK="$(mktemp -d)"
REPO="$WORK/repo"

cleanup() {
    [[ -d "$WORK" ]] && rm -rf "$WORK"
    return 0
}
trap cleanup EXIT

PASS=0
FAIL=0
FAIL_DETAIL=()

# ------------------------------------------------------------------
# 断言与记录
# ------------------------------------------------------------------
pass_case() {
    PASS=$(( PASS + 1 ))
    printf '  PASS  %s\n' "$1"
}

fail_case() {
    FAIL=$(( FAIL + 1 ))
    FAIL_DETAIL+=("$1 :: $2")
    printf '  FAIL  %s\n         %s\n' "$1" "$2"
}

# 期望被拦截：rc != 0，输出含指定规则名，且不含指定明文
expect_block() {
    local name="$1"
    local needle="$2"
    local secret="${3:-}"
    if (( RC == 0 )); then
        fail_case "$name" "期望拦截，实际放行（输出：$OUT）"
        return 0
    fi
    if [[ "$OUT" != *"$needle"* ]]; then
        fail_case "$name" "输出里没有「$needle」（实际：$OUT）"
        return 0
    fi
    if [[ -n "$secret" && "$OUT" == *"$secret"* ]]; then
        fail_case "$name" "脱敏失败，输出里出现明文「$secret」"
        return 0
    fi
    pass_case "$name"
}

# 期望放行：rc == 0，且唯一输出是 OK
expect_clear() {
    local name="$1"
    if (( RC != 0 )); then
        fail_case "$name" "期望放行，实际拦截（输出：$OUT）"
        return 0
    fi
    if [[ "$OUT" != "OK" ]]; then
        fail_case "$name" "干净时应只输出 OK，实际：$OUT"
        return 0
    fi
    pass_case "$name"
}

# ------------------------------------------------------------------
# 临时仓库操作
# ------------------------------------------------------------------
init_repo() {
    rm -rf "$REPO"
    mkdir -p "$REPO/scripts"
    cp "$CHECK_SCRIPT" "$REPO/scripts/check-privacy.sh"
    cp "$IGNORE_FILE" "$REPO/.privacy-ignore"
    (
        cd "$REPO" || exit 1
        git init -q .
        git config user.email "$FX_NOREPLY"
        git config user.name "privacy-guard-test"
        git config commit.gpgsign false
        # 关掉换行转换，避免 CRLF 警告污染输出
        git config core.autocrlf false
        git config core.safecrlf false
    )
}

# 清空这条用例留下的暂存与文件（保留被测脚本、白名单、.git）
reset_case() {
    rm -f "$REPO/.git/index"
    find "$REPO" -mindepth 1 -maxdepth 1 \
        ! -name scripts ! -name .git ! -name .privacy-ignore \
        -exec rm -rf {} +
}

# 写文件并暂存
stage_file() {
    local rel="$1"
    local content="$2"
    mkdir -p "$REPO/$(dirname "$rel")"
    printf '%s\n' "$content" > "$REPO/$rel"
    ( cd "$REPO" && git add -- "$rel" )
}

# 只写文件不暂存
write_file() {
    local rel="$1"
    local content="$2"
    mkdir -p "$REPO/$(dirname "$rel")"
    printf '%s\n' "$content" > "$REPO/$rel"
}

run_check() {
    OUT="$( cd "$REPO" && bash scripts/check-privacy.sh "$@" 2>&1 )"
    RC=$?
}

run_check_warn_only() {
    OUT="$( cd "$REPO" && PRIVACY_GUARD_WARN_ONLY=1 bash scripts/check-privacy.sh 2>&1 )"
    RC=$?
}

printf '\n== 隐私检查自测（scripts/check-privacy.sh）==\n'
printf -- '-- 基础行为 --\n'

# ------------------------------------------------------------------
# 0. 干净仓库：exit 0，且只输出 OK
# ------------------------------------------------------------------
init_repo
run_check
expect_clear "干净仓库只输出 OK"

# ------------------------------------------------------------------
# 1. 真实邮箱（阻断 + 脱敏）
# ------------------------------------------------------------------
stage_file "src/Common/Contact.ahk" "; 有问题联系 $FX_EMAIL"
run_check
expect_block "内容含真实邮箱" "真实邮箱" "$FX_EMAIL"
if [[ "$OUT" == *"s***${FX_AT}foxmail.com"* ]]; then
    pass_case "邮箱脱敏为首字符 + 域名"
else
    fail_case "邮箱脱敏为首字符 + 域名" "实际输出：$OUT"
fi
reset_case

# ------------------------------------------------------------------
# 2. 个人绝对路径（阻断 + 用户名打码）
# ------------------------------------------------------------------
stage_file "src/Common/Path.ahk" "; 我的桌面：$FX_WIN_PATH"
run_check
expect_block "内容含个人绝对路径" "个人绝对路径" "ZhangZj"
if [[ "$OUT" == *"Z***"* ]]; then
    pass_case "路径中的用户名打码为 Z***"
else
    fail_case "路径中的用户名打码为 Z***" "实际输出：$OUT"
fi
reset_case

# 占位与公共账户不应被拦
stage_file "src/Common/Path2.ahk" "; 公共目录 C:${FX_BS}Users${FX_BS}Public${FX_BS}shared"
( cd "$REPO" && git add -- src/Common/Path2.ahk )
run_check
expect_clear "放行 C:\\Users\\Public 公共目录"
reset_case

# ------------------------------------------------------------------
# 3. 私钥头
# ------------------------------------------------------------------
stage_file "keys/notes.md" "$FX_PRIVATE_KEY"
run_check
expect_block "内容含 OPENSSH 私钥头" "私钥头"
reset_case

# ------------------------------------------------------------------
# 4. 敏感文件名 / 运行期目录
# ------------------------------------------------------------------
stage_file "config.ini" 'Theme=dark'
run_check
expect_block "新增 config.ini" "敏感文件名"
reset_case

stage_file "id_rsa" 'not-a-real-key'
run_check
expect_block "新增 id_rsa" "敏感文件名"
reset_case

stage_file "Data/clip_history.txt" 'copied text'
run_check
expect_block "新增 Data/ 下的文件" "敏感文件名"
reset_case

stage_file "Log/debug.log" 'log line'
run_check
expect_block "新增 Log/ 下的日志" "敏感文件名"
reset_case

# ------------------------------------------------------------------
# 5. 已知令牌（阻断 + 只留前 4 位）
# ------------------------------------------------------------------
stage_file "src/Common/Api.ahk" "token=$FX_TOKEN"
run_check
expect_block "内容含 ghp_ 令牌" "访问令牌" "$FX_TOKEN"
if [[ "$OUT" == *"ghp_***"* ]]; then
    pass_case "令牌只保留前 4 位"
else
    fail_case "令牌只保留前 4 位" "实际输出：$OUT"
fi
reset_case

# ------------------------------------------------------------------
# 6. 赋值式口令（阻断；含说明字样的行放行）
# ------------------------------------------------------------------
stage_file "src/Common/Settings.ahk" "ApiKey = \"${FX_SECRET_VALUE}\""
run_check
expect_block "赋值式硬编码口令" "硬编码口令" "$FX_SECRET_VALUE"
reset_case

stage_file "docs/config-sample.md" 'api_key = "your_api_key_here"  ; 示例占位'
run_check
expect_clear "含 your/示例 的赋值行放行"
reset_case

# ------------------------------------------------------------------
# 7. 提交者邮箱自检（防事故复发的主门禁）
# ------------------------------------------------------------------
( cd "$REPO" && git config user.email "$FX_BAD_COMMITTER" )
run_check
expect_block "提交者邮箱不是 noreply 形态" "提交者邮箱" "$FX_BAD_COMMITTER"
( cd "$REPO" && git config user.email "$FX_NOREPLY" )
reset_case

printf -- '-- 放行场景 --\n'

# ------------------------------------------------------------------
# 8. 允许的邮箱形态
# ------------------------------------------------------------------
stage_file "src/Common/Noreply.ahk" "; 作者 $FX_NOREPLY"
run_check
expect_clear "放行 noreply 邮箱"
reset_case

stage_file "docs/example.md" "联系方式：$FX_EXAMPLE"
run_check
expect_clear "放行 example.com 占位邮箱"
reset_case

stage_file "docs/dev.md" "local dev: $FX_LOCALHOST"
run_check
expect_clear "放行 localhost 邮箱"
reset_case

# ------------------------------------------------------------------
# 9. Gdip 内嵌机器码：硬指标，零误报
# ------------------------------------------------------------------
printf -- '  （硬指标）src/Lib/Gdip_All_v2.ahk 全文件零误报\n'
mkdir -p "$REPO/src/Lib"
cp "$GDIP_FILE" "$REPO/src/Lib/Gdip_All_v2.ahk"
( cd "$REPO" && git add -- src/Lib/Gdip_All_v2.ahk )
HEX_LINES="$(grep -cE '^[[:space:]]*[0-9A-Fa-f]{40,}[[:space:]]*$' "$GDIP_FILE")"
GDIP_START="$(date +%s%N)"
run_check
GDIP_MS=$(( ( $(date +%s%N) - GDIP_START ) / 1000000 ))
expect_clear "Gdip 全文件（${HEX_LINES} 行十六进制）不误报"
printf '        耗时 %sms\n' "$GDIP_MS"
# 这台机器上 git 进程本身约 150ms、bash 读 3800 行循环约 1s，加上杀毒软件
# 干扰，同一份代码的实测值会在 1~3s 之间浮动。这里只做「没有卡死」的兜底，
# 真实性能结论以人工 min-of-N 测量为准。
if (( GDIP_MS < 6000 )); then
    pass_case "Gdip 全文件扫描未卡死（${GDIP_MS}ms）"
else
    fail_case "Gdip 全文件扫描未卡死（${GDIP_MS}ms）" "超过 6000ms，疑似退化成逐行全量正则"
fi
reset_case

# ------------------------------------------------------------------
# 10. 正常 AHK 源码 + 中文注释
# ------------------------------------------------------------------
write_file_tmp="$(mktemp)"
cat > "$write_file_tmp" <<'AHK'
#Requires AutoHotkey v2.0
#SingleInstance Force

; ==== 示例模块：只做加法 ====
; 说明：这里放一段正常中文注释，不应触发任何隐私规则。
AddOne(n) {
    return n + 1
}

; ----- 版本号与超时 -----
APP_VERSION := "0.4.2"
CAPS_COOLDOWN_MS := 400
AHK
mkdir -p "$REPO/src/Common"
cat "$write_file_tmp" > "$REPO/src/Common/Sample.ahk"
rm -f "$write_file_tmp"
( cd "$REPO" && git add -- src/Common/Sample.ahk )
run_check
expect_clear "放行正常 AHK 源码与中文注释"
reset_case

# ------------------------------------------------------------------
# 11. 二进制文件跳过（.ico 里即便有邮箱字节也不该读）
# ------------------------------------------------------------------
mkdir -p "$REPO/resources"
printf '\x00\x01\x02%s\xff\xfe\x00' "$FX_EMAIL" > "$REPO/resources/logo.ico"
( cd "$REPO" && git add -- resources/logo.ico )
BIN_COUNT="$( cd "$REPO" && git diff --cached --numstat -- resources/logo.ico | cut -f1 )"
if [[ "$BIN_COUNT" == "-" ]]; then
    pass_case "测试夹具 .ico 确实被 git 判为二进制"
else
    fail_case "测试夹具 .ico 确实被 git 判为二进制" "numstat 计数为 $BIN_COUNT"
fi
run_check
expect_clear "二进制 .ico 不读内容"
reset_case

printf -- '-- 模式与环境变量 --\n'

# ------------------------------------------------------------------
# 12. --worktree：扫工作区（已跟踪文件的未暂存改动）
# ------------------------------------------------------------------
stage_file "src/Common/Note.ahk" '; 初始内容'
( cd "$REPO" && git commit -q -m "初始化测试用提交" )
write_file "src/Common/Note.ahk" "; 改成 $FX_WIN_PATH"
run_check
expect_clear "未暂存改动不影响默认（暂存区）检查"
run_check --worktree
expect_block "--worktree 能扫到未暂存改动" "个人绝对路径"
reset_case

# ------------------------------------------------------------------
# 13. warn 级：手机号（默认阻断 / WARN_ONLY 降级）
# ------------------------------------------------------------------
stage_file "docs/contact.md" "手机 $FX_PHONE 备用"
run_check
expect_block "手机号默认同样阻断" "手机号" "$FX_PHONE"
run_check_warn_only
if (( RC == 0 )) && [[ "$OUT" == *"降级"* ]]; then
    pass_case "PRIVACY_GUARD_WARN_ONLY=1 降级为提示"
else
    fail_case "PRIVACY_GUARD_WARN_ONLY=1 降级为提示" "rc=$RC，输出：$OUT"
fi
if [[ "$OUT" == *"138****${FX_PHONE_REST:4}"* ]]; then
    pass_case "手机号脱敏为 138****＋后 4 位"
else
    fail_case "手机号脱敏为 138****＋后 4 位" "实际输出：$OUT"
fi
reset_case

# ------------------------------------------------------------------
# 14. warn 级：身份证（默认阻断，且不得命中十六进制）
# ------------------------------------------------------------------
stage_file "docs/id.md" "证件 $FX_IDCARD 留档"
run_check
expect_block "18 位身份证默认阻断" "身份证号" "$FX_IDCARD"
reset_case

stage_file "src/Lib/Hex.ahk" 'hex := 3A8B1C9D2E4F6A7B8C9D0E1F2A3B4C5D'
run_check
expect_clear "长十六进制串不误报手机号/身份证"
reset_case

# ------------------------------------------------------------------
# 15. 白名单 .privacy-ignore
# ------------------------------------------------------------------
printf 'email:test/fixture.md\n' >> "$REPO/.privacy-ignore"
stage_file "test/fixture.md" "夹具邮箱 $FX_EMAIL"
run_check
expect_clear "白名单可放行指定规则的指定路径"
reset_case

# 换成不相关路径后应重新拦截，确认白名单没有放大成全局
stage_file "test/other.md" "夹具邮箱 $FX_EMAIL"
run_check
expect_block "白名单不影响其他路径" "真实邮箱"
reset_case

# ------------------------------------------------------------------
# 16. 真实仓库：干净树 + 性能
# ------------------------------------------------------------------
START_MS="$(date +%s%N)"
REAL_OUT="$( cd "$REPO_ROOT" && bash scripts/check-privacy.sh 2>&1 )"
REAL_RC=$?
REAL_MS=$(( ( $(date +%s%N) - START_MS ) / 1000000 ))
if (( REAL_RC == 0 )); then
    pass_case "真实仓库当前暂存区通过检查（${REAL_MS}ms）"
else
    printf '  NOTE  真实仓库当前有命中（可能是你自己的未提交改动）：\n'
    printf '%s\n' "$REAL_OUT" | sed 's/^/         /'
    fail_case "真实仓库当前暂存区通过检查" "rc=$REAL_RC"
fi

# ------------------------------------------------------------------
# 17. Round 1 复核打出的 5 类真实缺陷（每条都是「当时真漏了」，别再退回去）
# ------------------------------------------------------------------
printf -- '-- Round 1 缺陷回归 --\n'

# 17a. AHK 原生赋值 `:=`：本项目最可能真实发生的泄露形态。
#      夹具里的引号写成 \" 转义，既避免本文件被自己的 secret 规则拦住，
#      又不影响被测内容（stage_file 写进文件的就是正常的双引号）。
stage_file "src/Common/Cred.ahk" "ApiKey := \"${FX_SECRET_VALUE}\""
run_check
expect_block "AHK := 赋值口令" "硬编码口令" "$FX_SECRET_VALUE"
reset_case

stage_file "src/Common/Cred2.ahk" "PASSWORD := \"${FX_SECRET_VALUE}\""
run_check
expect_block "AHK := 大写 PASSWORD" "硬编码口令"
reset_case

stage_file "conf/app.yml" "secret: ${FX_SECRET_VALUE}"
run_check
expect_block "YAML 冒号无引号口令" "硬编码口令"
reset_case

# 17b. 中文用户名路径（ASCII 用户名的机器上测不出来，必须单独钉一条）
stage_file "src/Common/CnPath.ahk" "; 桌面 $FX_CN_PATH"
run_check
expect_block "中文用户名绝对路径" "个人绝对路径"
reset_case

# 17c. .env 家族：.env.local / .env.production / app.env / prod.env.local
for envfile in ".env.local" ".env.production" "app.env" "prod.env.local"; do
    stage_file "conf/$envfile" 'FOO=bar'
    run_check
    expect_block "敏感文件名 ${envfile}" "敏感文件名"
    reset_case
done

# 17d. git@ 代码托管域 SSH 地址必须放行——误报会逼人去加 `email:README.md`，
#      白名单一旦被这么腐蚀，README 里真的个人邮箱也就再也拦不住了。
stage_file "README.md" 'git clone git@github.com:tt22yui/zestcaps.git'
run_check
expect_clear "放行 git@github.com SSH 地址"
reset_case

# 17e. --worktree 两处盲区：已暂存内容、未跟踪新文件
stage_file "src/Common/W1.ahk" "; 联系 $FX_EMAIL"
run_check --worktree
expect_block "--worktree 能看到已暂存内容" "真实邮箱"
reset_case

write_file "src/Common/W2.ahk" "; 联系 $FX_EMAIL"     # 故意不 git add
run_check
expect_clear "未跟踪文件不影响默认（暂存区）模式"
run_check --worktree
expect_block "--worktree 能看到未跟踪新文件" "真实邮箱"
reset_case

# 17f. 放宽用户名字符类引出的标点误报（QA Round 2 实测真的发作过一次：
#      当时 --worktree 扫到脚本自己注释里反引号包住的路径前缀，整个开发期都不可用）
stage_file "src/Common/Punct.ahk" "; 前缀 ${FX_BQ}C:${FX_BS}Users${FX_BS}${FX_BQ}、四种写法"
run_check
expect_clear "放行注释里反引号包住的路径前缀"
reset_case

stage_file "src/Common/Punct2.ahk" "; C:${FX_BS}Users${FX_BS}, 泛指用户目录"
run_check
expect_clear "放行 C:\\Users\\ 后接逗号"
reset_case

# 中文散文里紧贴的 POSIX 路径段：没有后续路径段、也不含 ASCII 时不算用户名，
# 否则「把文件放到某目录」这种句子会被当成中文账户名误报。
stage_file "src/Common/Prose.ahk" '把文件放到/home/目录'
run_check
expect_clear "放行中文散文里紧贴的 home 段"
reset_case

# 17g. POSIX 形式粘在单词字符后面时不算个人路径（URL 或 #Include 里的 home 段，
#      注意注释里也别把 home 那段写成裸路径，否则本文件自己会被 path 规则拦住）
stage_file "src/Common/Url.ahk" '; 见 https://example.org/docs/home/index'
run_check
expect_clear "放行 URL 里的 /home/ 段"
reset_case

stage_file "src/Common/Inc.ahk" '#Include src/home/Utils.ahk'
run_check
expect_clear "放行 #Include src/home/Utils.ahk"
reset_case

# 17h. CI 机器人邮箱不是个人邮箱
stage_file ".github/workflows/ci.yml" 'git config user.email "actions@github.com"'
run_check
expect_clear "放行 actions@github.com CI 机器人"
reset_case

# ------------------------------------------------------------------
# 汇总
# ------------------------------------------------------------------
printf '\nPASS %d / FAIL %d\n' "$PASS" "$FAIL"
if (( FAIL > 0 )); then
    printf '失败明细：\n'
    for detail in "${FAIL_DETAIL[@]}"; do
        printf '  - %s\n' "$detail"
    done
    exit 1
fi
printf '全部通过\n'
exit 0

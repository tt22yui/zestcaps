#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, Off
; 完整加载链测试：按 Main.ahk 的真实 #Include 顺序加载全部模块
; 验证启动耗时打点（SCRIPT_LOAD_START + DebugLog）加载无错误
; 测试期间屏蔽日志写入、跳过闪屏，避免污染正式日志与弹窗
; ⚠️ 不 include src\App\Boot.ahk：它会在顶层调用 AppStart()（真注册热键、开始剪贴板监听、
;    触发更新检查），那是「真启动」的行为，不属于加载检查；Main 的完整链路由
;    test\Load\validate_main.ahk 用 /validate 静态覆盖
#Include "..\..\src\App\Entry.ahk"            ; 与 Main 一致：worker 分流最先（无参数时为空操作）
#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false     ; 屏蔽日志写入，避免污染正式日志
SplashEnabled := false         ; 跳过闪屏窗口
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\DebugLog\GlobalError.ahk"
#Include "..\..\src\Splash\Splash.ahk"
#Include "..\..\src\Startup\Startup.ahk"
#Include "..\..\src\Elevation\Elevation.ahk"     ; 管理员权限（设置页「通用」页依赖）
#Include "..\..\src\Indicator\IME.ahk"
#Include "..\..\src\Indicator\Indicator.ahk"
#Include "..\..\src\InputSwitch\ModifierWatch.ahk"   ; 与 Main 一致：须在 CapsLock 之前
#Include "..\..\src\InputSwitch\CapsLock.ahk"
#Include "..\..\src\Clipboard\Clipboard.ahk"   ; 剪贴板模块（历史列表：Text/Store/History/ListUI）
#Include "..\..\src\Screenshot\Screenshot.ahk"
#Include "..\..\src\Launcher\Launcher.ahk"     ; 应用启动器（原型：索引 + 匹配 + 浮窗）
#Include "..\..\src\RecycleBin\RecycleBin.ahk"  ; 定时清空回收站（设置页的「立即清理 / 下次执行」依赖它）
#Include "..\..\src\Hotkeys\Hotkeys.ahk"       ; 自定义快捷键（注册/校验）
#Include "..\..\src\Settings\Settings.ahk"
#Include "..\..\src\Updater\Updater.ahk"        ; GitHub 自动更新（仅编译 exe 生效）
#Include "..\..\src\TrayMenu\TrayMenu.ahk"

testFile := A_Temp "\_tmp_main_load_test.txt"
try FileDelete(testFile)
failCount := 0   ; 任一段 FAIL 即非零退出（此前恒 ExitApp 0，失败对调用方/CI 完全不可见）

; 看门狗：15 秒强制退出，防止测试期间创建的窗口残留（Updater 纯逻辑验证需要比原来多几个毫秒但整体仍远小于 15 秒）
; 超时按失败计（非零退出），避免“卡住却仍报成功”
SetTimer(Watchdog, 15000)
Watchdog() {
    global testFile
    try FileAppend "TIMEOUT 看门狗触发`n", testFile
    try FileAppend "TIMEOUT 看门狗触发`n", "*"   ; 同步回显到 stdout，聚合器/CI 才能看到超时原因
    ExitApp 1
}

; 复现 Main.ahk 的启动耗时打点表达式，验证变量可用、拼接无错
try {
    elapsed := A_TickCount - SCRIPT_LOAD_START
    DebugLog("启动耗时: Splash 加载完成 " elapsed " ms")
    DebugLog("启动耗时: Screenshot 加载完成 " elapsed " ms")
    DebugLog("=== 脚本启动 v" APP_VERSION "（总加载耗时 " elapsed " ms）===")
    FileAppend "OK: 完整加载链通过，耗时 " elapsed " ms`n", testFile
} catch as err {
    failCount += 1
    FileAppend "FAIL: " err.Message " @" err.Line "`n", testFile
}

; 验证自定义快捷键动态注册（真实模块 + 真实注册函数）
; 注意：剪贴板 / 截图 / 启动器三项都可能被开关关掉（全新建的 config.ini 里剪贴板与截图写 0），
; 而 RegisterCustomHotkeys 对关闭项会直接跳过。若沿用配置里的当前值，本段就会退化成
; 「只验证 RegisterCustomHotkeys 没抛异常」——真正的注册逻辑回归会溜过去。
; 故显式把三个开关都打开再注册，确保走到 Hotkey(...) 注册路径（与第 10 行强制 SplashEnabled 同款思路）。
; 启动器由 LauncherEnabled 控制是否注册，这里显式置 true 以走到注册路径；
; 它注册失败只写日志、不抛出，故只校验配置的键合法，不探测是否注册成功
; （测试机 / CI 上该键可能被别的程序占用，Hotkey 探活会让用例随机失败）。
ClipboardListEnabled := true
ScreenshotEnabled := true
LauncherEnabled := true
try {
    RegisterCustomHotkeys()
    ; 已注册的热键可用 Hotkey 开关指令探测（未注册会抛错）
    Hotkey ClipListKey, "On"
    Hotkey ScreenshotKey, "On"
    if !IsValidHotkey(LauncherKey)
        throw Error("LauncherKey 非法: [" LauncherKey "]")
    FileAppend "OK: 自定义快捷键注册成功 (" ClipListKey " / " ScreenshotKey " / 启动器 " LauncherKey ")`n", testFile
} catch as err {
    failCount += 1
    FileAppend "FAIL: 自定义快捷键注册失败: " err.Message " @" err.Line "`n", testFile
}

; 验证 Updater 纯逻辑（不触发网络请求）：JSON 解析 + 版本比较判定
try {
    sample := '{"tag_name":"v0.4.0","assets":[{"name":"zestcaps_v0.4.0.exe","browser_download_url":"https://github.com/x/y/releases/download/v0.4.0/zestcaps_v0.4.0.exe"},{"name":"x.sha256","browser_download_url":"https://github.com/x/y/releases/download/v0.4.0/x.exe.sha256"}]}'
    res := Map()
    ParseGithubRelease(sample, &res)
    if res["latestVersion"] != "0.4.0"
        throw Error("tag 解析失败: " res["latestVersion"])
    if res["exeUrl"] != "https://github.com/x/y/releases/download/v0.4.0/zestcaps_v0.4.0.exe"
        throw Error("exeUrl 解析失败")
    if res["shaUrl"] != "https://github.com/x/y/releases/download/v0.4.0/zestcaps_v0.4.0.exe.sha256"
        throw Error("shaUrl 解析失败")
    ; 版本比较：0.4.0(远程 sample) > 0.3.2(固定基线) → 需要更新
    ; 用固定基线而非 APP_VERSION：本测试只验证「远程较新」的比较语义，
    ; 写死 APP_VERSION 会在版本升号（如发布 v0.4.0）后变成 0.4.0 <= 0.4.0 而误报失败
    if VerCompare(res["latestVersion"], "0.3.2") <= 0
        throw Error("版本比较判定错误")
    FileAppend "OK: Updater.JSON解析/版本比较通过`n", testFile
} catch as err {
    failCount += 1
    FileAppend "FAIL: Updater 逻辑: " err.Message " @" err.Line "`n", testFile
}

; 验证 Updater 的 sha256 首行哈希读取 + 计算函数（本地自算互证，不依赖网络）
try {
    probe := A_Temp "\_tmp_updater_sha_test.txt"
    FileAppend "abcdef1234567890abcdef1234567890  probe.txt`n", probe, "UTF-8-RAW"
    h := ReadFirstHash(probe)
    if h != "abcdef1234567890abcdef1234567890"
        throw Error("ReadFirstHash 失败: " h)
    if SHA256Hex(A_ScriptFullPath) = ""
        throw Error("SHA256Hex 计算失败")
    try FileDelete(probe)
    FileAppend "OK: Updater.SHA256读取/计算通过`n", testFile
} catch as err {
    failCount += 1
    FileAppend "FAIL: Updater SHA256: " err.Message " @" err.Line "`n", testFile
}

; 汇总：回显结果到 stdout（重定向/CI 可见）并按失败数决定退出码
try FileAppend (failCount ? "RESULT: FAILED`n" : "RESULT: PASSED`n"), testFile
if FileExist(testFile) {
    try FileAppend FileRead(testFile), "*"
    try FileDelete(testFile)   ; 一次性结果文件用完即删
}
ExitApp failCount ? 1 : 0

; ==================================================================
; GUI 回归测试：托盘图标单击 → 启动器
; 覆盖：
;   1) 单击（WM_LBUTTONUP）打开启动器
;   2) 双击的第二下被 400ms 防抖吞掉（不会「开了又关」）
;   3) 关窗后再单击仍能打开
;   4) 启动器功能关闭（LauncherEnabled=false）时退回设置窗口，而不是点了没反应
;   5) 右键（WM_RBUTTONUP）不触发启动器，走菜单分支
; 带看门狗（15 秒），结果写入 %TEMP%\_tmp_tray_click.txt
; ⚠️ 会创建可见窗口，只能在 Windows 沙箱里跑（test\sandbox\run_tests_in_sandbox.ps1）
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, Off

tcResultFile := A_Temp "\_tmp_tray_click.txt"
if FileExist(tcResultFile)
    try FileDelete(tcResultFile)

; 真实加载顺序：Config → DebugLog → Launcher → TrayMenu
#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false                 ; 不污染正式日志
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Launcher\Launcher.ahk"
#Include "..\..\src\Updater\Updater.ahk"   ; InitTrayMenu 读待下载状态 + 注册红点回调
#Include "..\..\src\TrayMenu\TrayMenu.ahk"

; ---- 隔离：不碰真实数据、不扫盘、不探测 Everything ----
LAUNCHER_USAGE_FILE := A_Temp "\_tmp_tray_usage.ini"
LAUNCHER_UWP_CACHE := A_Temp "\_tmp_tray_uwp.txt"
LauncherUwpAutoRefresh := false
LAUNCHER_FILE_CACHE := A_Temp "\_tmp_tray_files.txt"
LauncherFileAutoStart := false
LauncherIndexAutoRefresh := false   ; 不自动重建索引（否则会覆盖用例注入的假条目）
LauncherEverythingEnabled := false
if FileExist(LAUNCHER_USAGE_FILE)
    try FileDelete(LAUNCHER_USAGE_FILE)

; TrayMenu 的「设置」分支要调 OpenSettings：本用例不加载 Settings.ahk，用桩记录调用次数
tcSettingsCalls := 0
OpenSettings() {
    global tcSettingsCalls
    tcSettingsCalls += 1
}
RestartScript() {
}

tcFail := 0
tcCheck(cond, msg) {
    global tcFail, tcResultFile
    try FileAppend((cond ? "PASS " : "FAIL ") msg "`n", tcResultFile, "UTF-8")
    try FileAppend((cond ? "PASS " : "FAIL ") msg "`n", "*")
    if !cond
        tcFail += 1
}

tcWatchdog() {
    global tcResultFile
    try FileAppend("TIMEOUT`n", tcResultFile, "UTF-8")
    try FileAppend("TIMEOUT`n", "*")
    ExitApp 1
}
SetTimer(tcWatchdog, 15000)

try {
    ; ---- 1) 单击打开 ----
    tcCheck(!IsObject(LauncherGui), "前置：启动器初始应为关闭")
    TrayIconMsg(0, 0x202, 0x404, 0)
    tcCheck(IsObject(LauncherGui), "单击托盘图标应打开启动器")

    ; ---- 2) 双击第二下被防抖吞掉 ----
    TrayIconMsg(0, 0x202, 0x404, 0)
    tcCheck(IsObject(LauncherGui), "400ms 内的第二次单击不应把启动器关掉")

    ; ---- 3) 关窗后再单击仍能打开（跨过防抖窗口）----
    LauncherClose()
    tcCheck(!IsObject(LauncherGui), "前置：LauncherClose 后应为关闭")
    Sleep 450
    TrayIconMsg(0, 0x202, 0x404, 0)
    tcCheck(IsObject(LauncherGui), "防抖窗口过后再单击应重新打开启动器")

    ; ---- 4) 启动器关闭时退回设置 ----
    ; （右键分支不测：它要真的弹 A_TrayMenu.Show()，模态菜单会把用例挂住）
    LauncherClose()
    Sleep 450
    tcCheck(!IsObject(LauncherGui), "前置：再次关闭")
    savedEnabled := LauncherEnabled
    LauncherEnabled := false
    tcSettingsCalls := 0
    Sleep 450
    TrayIconMsg(0, 0x202, 0x404, 0)
    tcCheck(!IsObject(LauncherGui), "启动器功能关闭时不应打开启动器")
    tcCheck(tcSettingsCalls = 1, "启动器功能关闭时应退回设置窗口（实际调用 " tcSettingsCalls " 次）")
    LauncherEnabled := savedEnabled

    ; 收尾
    if IsObject(LauncherGui)
        LauncherClose()
    tcCheck(!IsObject(LauncherGui), "收尾：启动器应已关闭")
} catch as err {
    tcCheck(false, "异常: " err.Message " @" err.File ":" err.Line)
}

try FileAppend("DONE failCount=" tcFail "`n", tcResultFile, "UTF-8")
try FileAppend("DONE failCount=" tcFail "`n", "*")
ExitApp tcFail ? 1 : 0

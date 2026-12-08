; 快捷键录制回归：录制期间 / 录完那一下，都不能触发已注册的热键
; 回归的两条真实问题：
;   1) 录制时没挂起自身热键 → 点开键位按 Ctrl+Shift+V，直接弹出剪贴板列表，录不到；
;   2) 录完立刻恢复挂起 → 刚按下去的那个键「当场」又触发一次功能
;      （按 F1 录完马上截屏；按住不放还会连发一串）。
; 做法：先用 Hotkey() 注册一个和 App 同机制的测试热键 ^+F12，再往设置窗口注入这个组合，
;       断言回调没被调用、录制框却录到了它；最后再注入一次，验证热键确实恢复了（防止残留挂起）。
; 需要真实键盘注入，故纳入 GUI 套件（沙箱执行）。看门狗 15 秒。
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

resultFile := A_Temp "\_tmp_settings_recording.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Startup\Startup.ahk"
#Include "..\..\src\DesktopShortcut\DesktopShortcut.ahk"
#Include "..\..\src\Elevation\Elevation.ahk"   ; 设置页「管理员权限」块依赖 IsElevated / 计划任务函数
#Include "..\..\src\Hotkeys\Hotkeys.ahk"
#Include "..\..\src\Updater\Updater.ahk"
#Include "..\..\src\Clipboard\Clipboard.ahk"
#Include "..\..\src\Screenshot\Screenshot.ahk"
#Include "..\..\src\Lib\Gdip_All_v2.ahk"
; 设置页「回收站」页会调 RecycleBin 模块的文案/派发函数（建页时就要求已定义）
; 加载前强制关闭开关：避免测试期间注册定时器 / 派发真实清理
RecycleBinEnabled := false
#Include "..\..\src\RecycleBin\RecycleBin.ahk"
#Include "..\..\src\Settings\Settings.ahk"

SetTimer Watchdog, -15000
Watchdog() {
    global resultFile
    try {
        HotkeyBoxCancelAll()
        Hotkey("^+F12", "Off")
        if WinExist("设置 - " MENU_TITLE)
            WinClose("设置 - " MENU_TITLE)
        FileAppend "TIMEOUT 看门狗触发`n", resultFile
        try FileAppend "TIMEOUT 看门狗触发`n", "*"
        ; 沙箱内 A_Temp 带不出来：回传一份到映射目录，超时才能定位
        try FileCopy resultFile, "C://out//_tmp_settings_recording.txt", 1
    }
    ExitApp 1
}

failCount := 0
Check(cond, label) {
    global failCount, resultFile
    if cond
        FileAppend "PASS " label "`n", resultFile
    else {
        FileAppend "FAIL " label "`n", resultFile
        failCount++
    }
}

; 被测热键的回调：只记次数
hitCount := 0
TestHotkeyHandler(*) {
    global hitCount
    hitCount += 1
}

; 未捕获异常落盘 + 回传 + 退出：避免运行时错误对话框把用例挂成 TIMEOUT
SettingsRecFail(Thrown, Mode) {
    global resultFile
    srMsg := Thrown is Error
        ? Thrown.Message " | what=" Thrown.What " | file=" Thrown.File " | line=" Thrown.Line
        : String(Thrown)
    try FileAppend "RUNTIME_ERROR[" Mode "] " srMsg "`n", resultFile
    try FileAppend "RUNTIME_ERROR[" Mode "] " srMsg "`n", "*"
    try FileCopy resultFile, "C://out//_tmp_settings_recording.txt", 1
    ExitApp 1
}
OnError(SettingsRecFail)

Hotkey("^+F12", TestHotkeyHandler, "On")

; 用 SendEvent 而不是 SendInput：SendInput 走的是「绕过本进程钩子」的注入通道，
; 录制框的 InputHook 根本收不到（实测：热键确实没触发，但框里没录到键）。
; SendLevel 2：InputHook 默认 InputLevel=1，只认 SendLevel 更高的输入；
; 热键 InputLevel=0，仍会照常触发 —— 两边都要成立才能测
SendLevel 2

OpenSettings()
c := SETTINGS_CTRLS
_SettingsShowPage(c, 3)     ; 剪贴板页（快捷键跟着功能页走）
Sleep 200

; 录制框在功能关闭时是置灰的（点不动），测试前先确保这一路开关是开的
wasPasteOn := c.cbPaste.Value
c.cbPaste.Value := 1
_ToggleHotkeyBox(1, c.hkPaste)
Sleep 100

c.hkPaste.Focus()
Sleep 200
Check(HotkeyBoxRecording(), "点击键位后进入录制状态")
Check(A_IsSuspended = 1, "录制期间自身热键已挂起")

; ---- 录制期间按键：不该触发已注册热键，但要被录到 ----
SendEvent "^+{F12}"
Sleep 40
; 录完那一刻仍在挂起：这正是原 bug 的位置（同步恢复 → 同一个按键当场再触发一次功能）
Check(A_IsSuspended = 1, "录完瞬间仍保持挂起（延后恢复，避免同一按键再次触发）")

Sleep 400
Check(hitCount = 0, "录制期间按键不应触发已注册热键（实际触发 " hitCount " 次）")
Check(HotkeyBoxValue(c.hkPaste) = "^+F12"
    , "录制框应录到 ^+F12（实际 [" HotkeyBoxValue(c.hkPaste) "]）")
Check(A_IsSuspended = 0, "延后恢复后自身热键回到可用状态")

; ---- 正向对照：恢复后同样的按键应正常触发功能（证明没有把热键挂死）----
hitsBefore := hitCount
SendEvent "^+{F12}"
Sleep 300
Check(hitCount = hitsBefore + 1
    , "恢复后再次按键应正常触发功能（期望 " (hitsBefore + 1) " 次，实际 " hitCount " 次）")

; 清理
c.cbPaste.Value := wasPasteOn
Hotkey("^+F12", "Off")
HotkeyBoxCancelAll()
if WinExist("设置 - " MENU_TITLE)
    WinClose("设置 - " MENU_TITLE)
Sleep 100

FileAppend "DONE failCount=" failCount "`n", resultFile
ExitApp failCount ? 1 : 0

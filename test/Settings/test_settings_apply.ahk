; 设置「即时生效」GUI 回归：
;   - 开关改动立刻写 config.ini 并作用于运行时（以截图开关为例：热键注册/释放）
;   - 非法数值不写配置、不改运行时，并给出错误
;   - 快捷键冲突时拒绝应用，录制框回滚到当前已生效的键
; 显式备份并还原 config.ini，测试结束后不留下任何配置改动。
; 看门狗 20 秒；结果写 %TEMP%\_tmp_settings_apply.txt（并回传 C:\out 供沙箱收集）
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

resultFile := A_Temp "\_tmp_settings_apply.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

; 按 Main.ahk 的真实加载顺序引入（含各模块的运行时启停入口）
#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Startup\Startup.ahk"
#Include "..\..\src\DesktopShortcut\DesktopShortcut.ahk"
#Include "..\..\src\Elevation\Elevation.ahk"   ; 设置页「管理员权限」块依赖 IsElevated / 计划任务函数
#Include "..\..\src\Indicator\IME.ahk"
#Include "..\..\src\Indicator\Indicator.ahk"
#Include "..\..\src\InputSwitch\ModifierWatch.ahk"
#Include "..\..\src\InputSwitch\CapsLock.ahk"
#Include "..\..\src\InputSwitch\AutoResetEnglish.ahk"
#Include "..\..\src\Clipboard\Clipboard.ahk"
#Include "..\..\src\Screenshot\Screenshot.ahk"
#Include "..\..\src\Launcher\Launcher.ahk"
#Include "..\..\src\RecycleBin\RecycleBin.ahk"
#Include "..\..\src\Hotkeys\Hotkeys.ahk"
#Include "..\..\src\Settings\Settings.ahk"
#Include "..\..\src\Updater\Updater.ahk"   ; 「关于」页按钮依赖 UpdateButtonLabel/HasPendingUpdate

; ---- config.ini 备份（测试会真实写配置，结束必须还原）----
configBackup := A_Temp "\_tmp_settings_apply_config.ini"
configBackedUp := false
BackupConfig() {
    global CONFIG_FILE, configBackup, configBackedUp
    if configBackedUp
        return
    try {
        FileCopy CONFIG_FILE, configBackup, 1
        configBackedUp := true
    }
}
RestoreConfig() {
    global CONFIG_FILE, configBackup, configBackedUp
    if !configBackedUp
        return
    try FileCopy configBackup, CONFIG_FILE, 1
}

SetTimer Watchdog, -20000
Watchdog() {
    global resultFile
    try {
        if WinExist("设置 - " MENU_TITLE)
            WinClose("设置 - " MENU_TITLE)
        RestoreConfig()
        FileAppend "TIMEOUT 看门狗触发`n", resultFile
        try FileAppend "TIMEOUT 看门狗触发`n", "*"
        try FileCopy resultFile, "C://out//_tmp_settings_apply.txt", 1
    }
    ExitApp 1
}

; 未捕获异常：还原配置 + 落盘 + 立即退出（避免模态框卡住套件）
ApplyFail(Thrown, Mode) {
    global resultFile
    msg := Thrown is Error
        ? Thrown.Message " | what=" Thrown.What " | file=" Thrown.File " | line=" Thrown.Line
        : String(Thrown)
    try {
        RestoreConfig()
        FileAppend "RUNTIME_ERROR[" Mode "] " msg "`n", resultFile
        FileAppend "RUNTIME_ERROR[" Mode "] " msg "`n", "*"
        FileCopy resultFile, "C://out//_tmp_settings_apply.txt", 1
    }
    ExitApp 1
}
OnError(ApplyFail)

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

BackupConfig()
OpenSettings()
winHwnd := WinExist("设置 - " MENU_TITLE)
Check(winHwnd != 0, "设置窗口已创建")
c := SETTINGS_CTRLS
Check(IsObject(c), "SETTINGS_CTRLS 可用")

; ---- 1. 开关即时生效：截图开 → 注册热键 + 写配置；关 → 释放热键 ----
oldShotOn := ScreenshotEnabled
c.cbScreenshot.Value := 1
err := SettingsApplyItem(c, "Screenshot")
Check(err = "", "开启截图应成功（实际 [" err "]）")
Check(ScreenshotEnabled = 1, "截图全局开关立即变为开")
Check(HOTKEY_REGISTERED["Screenshot"] = ScreenshotKey, "截图热键立即注册（实际 [" HOTKEY_REGISTERED["Screenshot"] "]）")
Check(IniRead(CONFIG_FILE, "Features", "ScreenshotEnabled", "") = "1", "开关立即写入 config.ini")
Check(c.hkShot.Enabled = 1, "键位框随开关启用")

c.cbScreenshot.Value := 0
err := SettingsApplyItem(c, "Screenshot")
Check(err = "", "关闭截图应成功（实际 [" err "]）")
Check(ScreenshotEnabled = 0, "截图全局开关立即变为关")
Check(HOTKEY_REGISTERED["Screenshot"] = "", "关闭后热键立即释放（不吞键）")
Check(IniRead(CONFIG_FILE, "Features", "ScreenshotEnabled", "") = "0", "关闭立即写入 config.ini")
Check(c.hkShot.Enabled = 0, "键位框随开关置灰")
c.cbScreenshot.Value := oldShotOn
SettingsApplyItem(c, "Screenshot")

; ---- 2. 非法数值：不写配置、不改运行时 ----
oldLimit := ClipListLimit
oldIni := IniRead(CONFIG_FILE, "Clipboard", "Limit", "")
c.editClipLimit.Text := "600"
err := SettingsApplyItem(c, "ClipLimit")
Check(err != "", "超出上限应报错（实际 [" err "]）")
Check(ClipListLimit = oldLimit, "非法值不改变运行时上限（仍为 " oldLimit "）")
Check(IniRead(CONFIG_FILE, "Clipboard", "Limit", "") = oldIni, "非法值不写入 config.ini")
c.editClipLimit.Text := Format("{}", oldLimit)

; ---- 3. 快捷键冲突：拒绝并回滚录制框 ----
oldClipOn := ClipboardListEnabled
ClipboardListEnabled := true
c.cbPaste.Value := 1
oldShotKey := ScreenshotKey
HotkeyBoxSet(c.hkShot, ClipListKey)
err := SettingsApplyItem(c, "ScreenshotKey")
Check(err != "", "与剪贴板使用同一个键应报冲突（实际 [" err "]）")
Check(HotkeyBoxValue(c.hkShot) = oldShotKey, "冲突后录制框回滚到已生效的键（实际 [" HotkeyBoxValue(c.hkShot) "]）")
Check(ScreenshotKey = oldShotKey, "冲突后全局键位不变")
ClipboardListEnabled := oldClipOn
c.cbPaste.Value := oldClipOn

; ---- 清理：关窗、释放测试中注册的热键、还原配置 ----
HotkeyRelease("Screenshot")
if WinExist("设置 - " MENU_TITLE)
    WinClose("设置 - " MENU_TITLE)
Sleep 100
RestoreConfig()
if FileExist(configBackup)
    try FileDelete configBackup

FileAppend "DONE failCount=" failCount "`n", resultFile
try FileCopy resultFile, "C://out//_tmp_settings_apply.txt", 1
ExitApp failCount ? 1 : 0

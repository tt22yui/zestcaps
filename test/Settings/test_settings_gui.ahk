; 设置窗口 GUI 回归测试：
;   - Settings.ahk 能正常加载、OpenSettings 能创建窗口
;   - 左侧导航 + 页面显隐（替代原 Tab3）：默认停在「通用」，切到「快捷键」页时有内容
;   - 「快捷键」页：三个录制框显示可读写法（Ctrl + Shift + V），不再出现原始 AHK 串输入框
;   - 录制收尾：开始录制会挂起自身热键，取消后必须恢复（历史坑：窗口一关热键永远挂起）
;   - 功能开关关闭时对应键位置灰并标注「（已关闭）」
;   - 「关于」页更新按钮：默认「检查更新」；登记待下载更新后必须就地变成「下载并更新 vX.Y.Z」
; 看门狗 15 秒强制关闭窗口并退出，结果写入 %TEMP%\_tmp_settings_gui.txt
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

resultFile := A_Temp "\_tmp_settings_gui.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

; 按 Main.ahk 的真实加载顺序引入（含 Gdip 链），避免独立加载时的跨模块静态告警
; （DebugLog / ClipboardListToggle / SelectRegionToCapture / SetStartup / SetDesktopShortcut 等）
#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false                 ; 屏蔽日志写入
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Startup\Startup.ahk"
#Include "..\..\src\DesktopShortcut\DesktopShortcut.ahk"
#Include "..\..\src\Elevation\Elevation.ahk"   ; 设置页「管理员权限」块依赖 IsElevated / 计划任务函数
#Include "..\..\src\Hotkeys\Hotkeys.ahk"   ; 设置页的快捷键显示名/录制策略/校验
#Include "..\..\src\Updater\Updater.ahk"   ; 更新按钮依赖待下载状态与按钮文字
#Include "..\..\src\Clipboard\Clipboard.ahk"
#Include "..\..\src\Screenshot\Screenshot.ahk"
#Include "..\..\src\Lib\Gdip_All_v2.ahk"
; 设置页「回收站」页提供「立即清理」与「下次执行」→ 依赖 RecycleBin 模块
; 加载前强制关闭开关：避免测试期间注册定时器 / 派发真实清理
RecycleBinEnabled := false
#Include "..\..\src\RecycleBin\RecycleBin.ahk"
#Include "..\..\src\InputSwitch\ModifierWatch.ahk"   ; 「诊断」页的开关调 ModifierWatchSetEnabled
#Include "..\..\src\Settings\Settings.ahk"

; 看门狗：15 秒强制关闭窗口并退出（防止窗口残留/卡死打扰用户）
SetTimer Watchdog, -15000
Watchdog() {
    global resultFile
    try {
        if WinExist("设置 - " MENU_TITLE)
            WinClose("设置 - " MENU_TITLE)
        FileAppend "TIMEOUT 看门狗触发`n", resultFile
        try FileAppend "TIMEOUT 看门狗触发`n", "*"   ; 同步回显到 stdout，聚合器/CI 才能看到超时原因
        ; 沙箱里 A_Temp 在虚拟机内部、带不出来：顺手往映射目录回传一份，超时才能看到卡在哪一行
        try FileCopy resultFile, "C://out//_tmp_settings_gui.txt", 1
    }
    ExitApp 1   ; 超时按失败计（非零退出，聚合器/CI 可见）
}

; 未捕获异常：默认会弹运行时错误对话框，看门狗只能看到 TIMEOUT、拿不到行号。
; GUI 套件里统一改成「落盘 + 回传 + 立即退出」，异常原因才是可读的。
SettingsGuiFail(Thrown, Mode) {
    global resultFile
    sgMsg := Thrown is Error
        ? Thrown.Message " | what=" Thrown.What " | file=" Thrown.File " | line=" Thrown.Line
        : String(Thrown)
    try FileAppend "RUNTIME_ERROR[" Mode "] " sgMsg "`n", resultFile
    try FileAppend "RUNTIME_ERROR[" Mode "] " sgMsg "`n", "*"
    try FileCopy resultFile, "C://out//_tmp_settings_gui.txt", 1
    ExitApp 1
}
OnError(SettingsGuiFail)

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

; 在窗口内按控件文字查找控件（返回 GuiControl 对象；找不到返回 ""）
FindCtrlByText(winHwnd, text) {
    for h in WinGetControlsHwnd("ahk_id " winHwnd) {
        ctrl := ""
        try ctrl := GuiCtrlFromHwnd(h)
        if !IsObject(ctrl)
            continue
        t := ""
        try t := ctrl.Text
        if t = text
            return ctrl
    }
    return ""
}

; 按内容查找 Edit（.Text 对 Edit 不保证返回内容，用 .Value 比）
FindEditByValue(winHwnd, value) {
    for h in WinGetControlsHwnd("ahk_id " winHwnd) {
        ctrl := ""
        try ctrl := GuiCtrlFromHwnd(h)
        if !IsObject(ctrl)
            continue
        v := ""
        try v := ctrl.Value
        if (ctrl.Type = "Edit" && v = value)
            return ctrl
    }
    return ""
}

OpenSettings()
winHwnd := WinExist("设置 - " MENU_TITLE)
Check(winHwnd != 0, "设置窗口已创建")

; ---- 即时生效底栏：恢复默认设置 / 关闭；「保存并重启」必须消失 ----
Check(IsObject(FindCtrlByText(winHwnd, "恢复默认设置")), "底栏存在「恢复默认设置」按钮")
Check(IsObject(FindCtrlByText(winHwnd, "关闭")), "底栏存在「关闭」按钮")
Check(!IsObject(FindCtrlByText(winHwnd, "保存并重启")), "不再有「保存并重启」按钮")

; ---- 左侧导航：存在且默认停在「通用」----
navCtrl := ""
for navHwnd in WinGetControlsHwnd("ahk_id " winHwnd) {
    navTry := ""
    try navTry := GuiCtrlFromHwnd(navHwnd)
    if IsObject(navTry) && navTry.Type = "ListBox"
        navCtrl := navTry
}
Check(IsObject(navCtrl), "存在左侧导航列表（ListBox）")
if IsObject(navCtrl)
    Check(navCtrl.Value = 1, "默认停在「通用」页（实际 " navCtrl.Value "）")

; ---- 切页显隐：页内「按状态显隐」的控件（更新进度条）不能被切页重新点亮 ----
; 历史坑：_SettingsShowPage 无条件把页内控件 Visible := show，覆盖了关于页
; 「进度条默认隐藏」的意图，每次进关于页都多出一条 300×8 的空进度条
if IsObject(SETTINGS_CTRLS) {
    setCtrls := SETTINGS_CTRLS
    _SettingsShowPage(setCtrls, 7)                        ; 关于页（最后一页）
    Sleep 60
    Check(!setCtrls.updProg.Visible, "切到「关于」页后更新进度条应仍隐藏")
    Check(!setCtrls.hkPaste.Visible, "停在「关于」页时剪贴板页的键位框应隐藏")
    _SettingsShowPage(setCtrls, 3)                        ; 剪贴板页
    Sleep 60
    Check(setCtrls.hkPaste.Visible, "切到「剪贴板」页后键位框应可见")
    Check(!setCtrls.updProg.Visible, "离开「关于」页后进度条仍应隐藏")
    _SettingsShowPage(setCtrls, 1)                        ; 复原到「通用」页
    Sleep 60
    Check(!setCtrls.hkPaste.Visible, "停在「通用」页时剪贴板页键位框应隐藏")
    Check(navCtrl.Value = 1, "切页后导航选中项应同步（实际 " navCtrl.Value "）")
}

; ---- 各页关键控件仍在（改布局没有把内容弄丢）----
expectKeep := CLIP_KEEP_DAYS_LABELS[ClipKeepDaysIndex(ClipKeepDays)]
Check(IsObject(FindCtrlByText(winHwnd, expectKeep)), "剪贴板页存在「保留时间」下拉且回显 [" expectKeep "]")
expectReset := AUTO_RESET_SECONDS_LABELS[AutoResetSecondsIndex(AutoResetIdleSeconds)]
Check(IsObject(FindCtrlByText(winHwnd, expectReset)), "指示器页存在「空闲时间」下拉且回显 [" expectReset "]")
Check(!IsObject(FindCtrlByText(winHwnd, "冻结屏幕画面（按下热键即定格）")), "截图页不再提供「冻结屏幕画面」开关")
launcherToggleCtrl := FindCtrlByText(winHwnd, "启用应用启动器")
Check(IsObject(launcherToggleCtrl), "启动器页存在「启用应用启动器」复选框")
if IsObject(launcherToggleCtrl) {
    Check(launcherToggleCtrl.Type = "CheckBox", "「启用应用启动器」应为复选框（实际 " launcherToggleCtrl.Type "）")
    Check(launcherToggleCtrl.Value = LauncherEnabled
        , "「启用应用启动器」应回显当前配置 [" (LauncherEnabled ? 1 : 0) "]，实际 [" launcherToggleCtrl.Value "]")
}

; ---- 回收站页：结果区（立即清理 / 下次执行）压进框内，框外不再有提示文案 ----
Check(IsObject(FindCtrlByText(winHwnd, "立即清理")), "回收站页存在「立即清理」按钮")
if IsObject(SETTINGS_CTRLS) {
    rbc := SETTINGS_CTRLS
    Check(IsObject(rbc.rbNext) && InStr(rbc.rbNext.Value, "下次执行：") = 1
        , "回收站页显示「下次执行」文案（实际 [" (IsObject(rbc.rbNext) ? rbc.rbNext.Value : "") "]）")
    ; 2026-12 用户口径：框外提示文案（上次结果 + 参数说明）整块删除
    Check(!rbc.HasProp("rbStatus"), "回收站页不再有框外的「上次清理 / 参数说明」状态行")
    ; 源码模式点「立即清理」会退化为进程内清理卡住界面，故只在编译版可点
    Check(rbc.btnRecycleNow.Enabled = A_IsCompiled, "「立即清理」可用性应跟随编译状态")
    ; 两者都在 GroupBox（y40..212）之内，且不越过底部按钮 y=264
    rbc.btnRecycleNow.GetPos(&bx, &by, &bw, &bh)
    Check(by >= 40 && by + bh <= 212, "「立即清理」应落在框内（y " by ".." (by + bh) "），框为 y40..212")
    Check(by + bh <= 264, "「立即清理」底部 " (by + bh) " 不应越过底部按钮 y=264")
    rbc.rbNext.GetPos(&nx, &ny, &nw, &nh)
    Check(ny >= 40 && ny + nh <= 212, "「下次执行」应落在框内（y " ny ".." (ny + nh) "），框为 y40..212")
}

; ---- 快捷键：跟着功能页走，录制框显示可读写法，不再是原始 AHK 串 ----
Check(SETTINGS_PAGE_NAMES.Length = 8, "导航应有 8 项（「更新」页已并入「关于」，无单独的「快捷键」页，2026-12 新增「诊断」页），实际 " SETTINGS_PAGE_NAMES.Length)
Check(SETTINGS_PAGE_NAMES[8] = "关于", "第 8 页应为「关于」（更新按钮在其内），实际 [" SETTINGS_PAGE_NAMES[8] "]")
Check(IsObject(SETTINGS_CTRLS), "OpenSettings 暴露控件集合（供测试直接操作）")
if IsObject(SETTINGS_CTRLS) {
    c := SETTINGS_CTRLS

    ; 三个功能页各自带一个录制框，显示名都按可读写法
    Check(HotkeyBoxValue(c.hkPaste) = ClipListKey
        , "剪贴板录制框持有原始串 [" ClipListKey "]，实际 [" HotkeyBoxValue(c.hkPaste) "]")
    Check(c.hkPaste.Value = HotkeyLabel(ClipListKey)
        , "剪贴板录制框显示 [" HotkeyLabel(ClipListKey) "]，实际 [" c.hkPaste.Value "]")
    Check(c.hkShot.Value = HotkeyLabel(ScreenshotKey), "截图录制框显示 [" HotkeyLabel(ScreenshotKey) "]")
    Check(c.hkLauncher.Value = HotkeyLabel(LauncherKey), "启动器录制框显示 [" HotkeyLabel(LauncherKey) "]")

    ; 快捷键不再集中在一页，而是散在各自页：窗口里三处都能找到可读写法
    Check(IsObject(FindEditByValue(winHwnd, HotkeyLabel(ClipListKey))), "剪贴板页能按显示名找到键位框")
    Check(IsObject(FindEditByValue(winHwnd, HotkeyLabel(ScreenshotKey))), "截图页能按显示名找到键位框")
    Check(IsObject(FindEditByValue(winHwnd, LauncherKey = "" ? "" : HotkeyLabel(LauncherKey))), "启动器页能按显示名找到键位框")

    ; 原始串不应再作为任何输入框的内容出现（老实现是手填 ^+v 的文本框）
    Check(!IsObject(FindEditByValue(winHwnd, LauncherKey))
        , "不再有直接填 [" LauncherKey "] 原始热键串的输入框")

    ; 固定热键 CapsLock 的说明挂在「指示器」页
    Check(IsObject(FindCtrlByText(winHwnd, HOTKEY_RESERVED " 单击切换中/英（固定热键，不可修改）"))
        , "指示器页标注 CapsLock 为固定热键")

    ; 写入 / 读回
    HotkeyBoxSet(c.hkShot, "^+F1")
    Check(HotkeyBoxValue(c.hkShot) = "^+F1", "HotkeyBoxSet 后能读回新值")
    Check(c.hkShot.Value = "Ctrl + Shift + F1", "写入后显示名随值更新（实际 [" c.hkShot.Value "]）")
    HotkeyBoxSet(c.hkShot, ScreenshotKey)

    ; 跨页冲突：剪贴板与截图设成同一个键要当场报出来（两行在不同页，比较逻辑必须跨页）
    wasPasteOn := c.cbPaste.Value
    c.cbPaste.Value := 1
    HotkeyBoxSet(c.hkPaste, HotkeyBoxValue(c.hkShot))
    Check(_HotkeyConflict(c) != "", "跨页键位相同时应检出冲突（实际 [" _HotkeyConflict(c) "]）")
    HotkeyBoxSet(c.hkPaste, ClipListKey)
    Check(_HotkeyConflict(c) = "", "改回不同键位后不应再有冲突")

    ; 开关关闭 → 该行键位置灰（页面内的联动函数）
    wasShot := c.cbScreenshot.Value
    _ToggleHotkeyBox(0, c.hkShot)
    Check(!c.hkShot.Enabled, "截图功能关闭时截图键位置灰")
    _ToggleHotkeyBox(wasShot, c.hkShot)
    Check(c.hkShot.Enabled = wasShot, "恢复开关后键位可用性跟随复原")
    c.cbPaste.Value := wasPasteOn

    ; 录制收尾：开始录制要挂起自身热键，取消后必须恢复
    ; （真实按键录制见 test_settings_recording.ahk，这里钉住挂起-恢复这条最危险的路径）
    beforeDisplay := c.hkPaste.Value
    HotkeyBoxStart(HOTKEY_BOX_STATES[c.hkPaste.Hwnd])
    Check(A_IsSuspended = 1, "录制期间挂起自身热键")
    HotkeyBoxCancel()
    Check(A_IsSuspended = 0, "取消录制后必须恢复自身热键")
    Check(c.hkPaste.Value = beforeDisplay, "取消录制保留原键位 [" beforeDisplay "]")
    Check(!HotkeyBoxRecording(), "取消后不再处于录制状态")
}

; ---- 默认态：无待下载更新时按钮为「检查更新」----
; 注意：本文件顶层变量都是脚本级全局（与 src 内所有模块同处一个作用域），
; 命名必须避开 src 里的局部变量名（如 btn），否则触发 #Warn 的 LocalSameAsGlobal 告警
updBtnCtrl := FindCtrlByText(winHwnd, "检查更新")
Check(IsObject(updBtnCtrl), "「关于」页存在「检查更新」按钮")

if IsObject(updBtnCtrl) {
    ; ---- 发现新版本 → 按钮就地变下载入口（本次修复的核心行为）----
    SetPendingUpdate("9.9.9", "https://example.invalid/zestcaps_v9.9.9.exe", "")
    Check(HasPendingUpdate(), "登记待下载更新后 HasPendingUpdate 为真")
    RefreshUpdateButton(updBtnCtrl)
    Check(updBtnCtrl.Text = "下载并更新 v9.9.9", "按钮应就地变为「下载并更新 v9.9.9」(实际 [" updBtnCtrl.Text "])")

    ; ---- 清除待下载状态 → 回到「检查更新」----
    ClearPendingUpdate()
    RefreshUpdateButton(updBtnCtrl)
    Check(updBtnCtrl.Text = "检查更新", "清除待下载状态后按钮应回到「检查更新」(实际 [" updBtnCtrl.Text "])")
}

; 清理：关闭窗口，避免残留
if WinExist("设置 - " MENU_TITLE)
    WinClose("设置 - " MENU_TITLE)
Sleep 100

FileAppend "DONE failCount=" failCount "`n", resultFile
ExitApp failCount ? 1 : 0

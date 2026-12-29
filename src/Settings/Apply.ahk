; ==================================================================
; Settings 子模块：设置即时应用
; 由 Settings.ahk #Include。
;
; 产品口径（2026-12-03 起）：设置窗口不再有「保存并重启」。
;   任何控件变化 → 校验 → 写 config.ini → 让运行时立刻跟上；
;   成功静默（极简反馈），失败只在底栏显示一行红字，并且**不写入配置**。
;
; 为什么单独一层：即时生效不是「把 SaveSettings 拆成逐项写 ini」——
;   功能开关背后有热键注册/释放、监听启停、定时器重排，散在 Window.ahk 里会失控。
;   这里按「设置项」聚合，一个 item 一个函数，Window 只负责把控件事件转发过来。
;
; item 命名与控件对应关系见 SettingsApplyItemRaw 的 switch。
; ==================================================================

; ------------------------------------------------------------------
; 默认值表（「恢复默认设置」与单测共用，避免默认值散落两处）
; 取值全部引用 Config.ahk / Hotkeys.ahk 里已有的默认常量
; ------------------------------------------------------------------
SettingsDefaultValues() {
    global CLIP_LIMIT_DEFAULT, CLIP_KEEP_DAYS_DEFAULT, AUTO_RESET_DEFAULT_SECONDS
    global RB_DEFAULT_KEEP_DAYS, RB_DEFAULT_TIME
    global CLIP_LIST_KEY_DEFAULT, SCREENSHOT_KEY_DEFAULT, LAUNCHER_KEY_DEFAULT
    return Map(
        "Startup", 0,
        "Splash", 0,
        "DesktopShortcut", 0,
        "AdminStartup", 0,
        "Indicator", 0,
        "AutoReset", 0,
        "AutoResetSeconds", AUTO_RESET_DEFAULT_SECONDS,
        "Clipboard", 0,
        "ClipLimit", CLIP_LIMIT_DEFAULT,
        "ClipKeepDays", CLIP_KEEP_DAYS_DEFAULT,
        "Screenshot", 0,
        "RecycleBin", 0,
        "RBKeepDays", RB_DEFAULT_KEEP_DAYS,
        "RBTime", RB_DEFAULT_TIME,
        "Launcher", 1,
        "Diagnostic", 1,
        "ClipListKey", CLIP_LIST_KEY_DEFAULT,
        "ScreenshotKey", SCREENSHOT_KEY_DEFAULT,
        "LauncherKey", LAUNCHER_KEY_DEFAULT
    )
}

; ------------------------------------------------------------------
; 底栏错误行：空串 = 隐藏（成功一律静默，符合「极简无反馈」选型）
; 按 item 记错误：修好 A 项不会顺手把 B 项还没生效的错误擦掉
; ------------------------------------------------------------------
global SETTINGS_ERRORS := Map()

SettingsStatus(c, text) {
    if IsObject(c) && IsObject(c.statusErr)
        c.statusErr.Value := text
}

SettingsFirstError() {
    global SETTINGS_ERRORS
    for item, msg in SETTINGS_ERRORS
        return msg
    return ""
}

; 数值输入框的红色提示（原生 Edit 改不了边框，只能改文字色）
SettingsMarkField(ctrl, bad) {
    if !IsObject(ctrl)
        return
    try ctrl.SetFont(bad ? "cC42B1C" : "cDefault")
}

; ------------------------------------------------------------------
; 写配置：成功空串，失败返回可展示文案
; ------------------------------------------------------------------
SettingsWriteIni(section, key, value) {
    global CONFIG_FILE
    try {
        IniWrite value, CONFIG_FILE, section, key
        return ""
    } catch as err {
        return "写入配置失败（" section "/" key "）：" err.Message
    }
}

; ------------------------------------------------------------------
; 统一入口：应用一项并负责把结果显示到底栏
; ------------------------------------------------------------------
SettingsApplyItem(c, item) {
    global SETTINGS_ERRORS
    err := SettingsApplyItemRaw(c, item)
    if (err = "") {
        ; Map.Delete 对不存在的键会抛 "Item has no value."，必须先 Has
        if SETTINGS_ERRORS.Has(item)
            SETTINGS_ERRORS.Delete(item)
    } else
        SETTINGS_ERRORS[item] := err
    SettingsStatus(c, SettingsFirstError())
    return err
}

; 不带底栏副作用的应用（「恢复默认设置」要一次跑很多项，最后只报第一条错误）
SettingsApplyItemRaw(c, item) {
    switch item {
        case "Startup":          return SettingsApplyStartup(c)
        case "Splash":           return SettingsApplySplash(c)
        case "DesktopShortcut":  return SettingsApplyDesktopShortcut(c)
        case "AdminStartup":     return SettingsApplyAdminStartup(c)
        case "Indicator":        return SettingsApplyIndicator(c)
        case "AutoReset":        return SettingsApplyAutoReset(c)
        case "AutoResetSeconds": return SettingsApplyAutoResetSeconds(c)
        case "Clipboard":        return SettingsApplyClipboard(c)
        case "ClipLimit":        return SettingsApplyClipLimit(c)
        case "ClipKeep":         return SettingsApplyClipKeep(c)
        case "ClipListKey":      return SettingsApplyHotkey(c, "ClipList")
        case "Screenshot":       return SettingsApplyScreenshot(c)
        case "ScreenshotKey":    return SettingsApplyHotkey(c, "Screenshot")
        case "RecycleBin":       return SettingsApplyRecycleBin(c)
        case "RBKeepDays":       return SettingsApplyRBKeepDays(c)
        case "RBTime":           return SettingsApplyRBTime(c)
        case "Launcher":         return SettingsApplyLauncher(c)
        case "LauncherKey":      return SettingsApplyHotkey(c, "Launcher")
        case "Diagnostic":       return SettingsApplyDiagnostic(c)
    }
    return "未知设置项：" item
}

; ==================================================================
; 通用页
; ==================================================================
; ------------------------------------------------------------------
; 「开机启动」与「开机以管理员启动」互斥 —— 纯函数，返回拒绝文案（空串 = 放行）
;
; 为什么必须互斥：两者同开会在登录时起两个实例，而且一个是普通权限、一个是提权。
;   普通权限的新实例关不掉提权实例（UIPI 会拦掉跨完整性级别的窗口消息），于是每次登录
;   都弹 #SingleInstance 的「Could not close the previous instance of this script.
;   Keep waiting?」（2026-12-11 实测；当时用户是「先开管理员启动、后开普通启动」踩到的，
;   反方向检查此前一直缺失，而 SettingsApplyAdminStartup 那一半早就有）。
;
; 这里选「拒绝 + 提示」而不是自动删计划任务：删任务等于把程序降回普通权限，会让 CapsLock
;   在提权窗口里失效（见 Elevation.ahk 头部），不能替用户悄悄做这个决定。
;   抽成纯函数是为了能单测（与 Elevation.ahk 的命令行拼装同一思路）。
; ------------------------------------------------------------------
StartupConflictMessage(wantStartupOn, adminStartupOn) {
    if (wantStartupOn && adminStartupOn)
        return "已启用「开机以管理员启动」，两者只能选一个：要改回普通权限开机启动，请先取消上面那一项。"
    return ""
}

SettingsApplyStartup(c) {
    global StartupEnabled, AdminStartupEnabled
    on := c.cbStartup.Value
    msg := StartupConflictMessage(on, AdminStartupEnabled)
    if (msg != "") {
        c.cbStartup.Value := false      ; 勾要弹回去：界面不能显示一个没生效的状态
        return msg
    }
    err := SettingsWriteIni("Features", "StartupEnabled", on ? 1 : 0)
    if (err != "") {
        c.cbStartup.Value := !on
        return err
    }
    SetStartup(on)          ; 内部只记日志，不抛
    StartupEnabled := on
    return ""
}

SettingsApplySplash(c) {
    global SplashEnabled
    on := c.cbSplash.Value
    err := SettingsWriteIni("Features", "SplashEnabled", on ? 1 : 0)
    if (err != "") {
        c.cbSplash.Value := !on
        return err
    }
    SplashEnabled := on     ; 只在下次启动生效，本次不动任何运行时
    return ""
}

SettingsApplyDesktopShortcut(c) {
    global DesktopShortcutEnabled
    on := c.cbDesktopShortcut.Value
    err := SettingsWriteIni("Features", "DesktopShortcutEnabled", on ? 1 : 0)
    if (err != "") {
        c.cbDesktopShortcut.Value := !on
        return err
    }
    SetDesktopShortcut(on)
    DesktopShortcutEnabled := on
    return ""
}

; 开机以管理员启动：建/删「最高权限 + 登录时触发」的计划任务。
; 与启动文件夹快捷方式互斥——同开会起两个实例，所以开启本项时顺手把 StartupEnabled 关掉并同步勾选，
; 关闭本项时若用户本来要开机启动，就把快捷方式补回来。失败一律回滚勾选并给底栏红字。
SettingsApplyAdminStartup(c) {
    global AdminStartupEnabled, StartupEnabled
    on := c.cbAdminStartup.Value
    if on {
        if !AdminStartupTaskExists() {
            err := AdminStartupTaskCreate()
            if (err != "") {
                c.cbAdminStartup.Value := 0
                return err
            }
        }
        if StartupEnabled {
            SetStartup(false)
            StartupEnabled := false
            c.cbStartup.Value := 0
            SettingsWriteIni("Features", "StartupEnabled", 0)
            DebugLog("开机提权: 已改用计划任务，启动文件夹快捷方式已移除")
        }
    } else {
        ; 任务本来就不存在（手删过 / 从没建过）时不报错，否则「恢复默认设置」在普通权限下会莫名飘红
        if AdminStartupTaskExists() {
            err := AdminStartupTaskDelete()
            if (err != "") {
                c.cbAdminStartup.Value := 1
                return err
            }
        }
        if StartupEnabled
            SetStartup(true)        ; 用户仍要开机启动：退回启动文件夹快捷方式（普通权限）
    }
    err := SettingsWriteIni("Features", "AdminStartupEnabled", on ? 1 : 0)
    if (err != "") {
        c.cbAdminStartup.Value := !on
        return err
    }
    AdminStartupEnabled := on
    return ""
}

; ==================================================================
; 指示器页
; ==================================================================
SettingsApplyIndicator(c) {
    global IndicatorEnabled
    on := c.cbIndicator.Value
    err := IndicatorSetEnabled(on)
    if (err != "") {
        c.cbIndicator.Value := !on
        return err
    }
    err := SettingsWriteIni("Indicator", "IndicatorEnabled", on ? 1 : 0)
    if (err != "") {
        IndicatorSetEnabled(!on)
        c.cbIndicator.Value := !on
        return err
    }
    IndicatorEnabled := on
    ; 自动复位依赖指示器提供中/英状态：指示器关掉时相关控件置灰，定时器同步停掉
    c.cbAutoReset.Enabled := on
    c.ddlReset.Enabled := on
    try AutoResetEnglishSync()
    return ""
}

SettingsApplyAutoReset(c) {
    global AutoResetEnglishEnabled
    on := c.cbAutoReset.Value
    err := SettingsWriteIni("Features", "AutoResetEnglishEnabled", on ? 1 : 0)
    if (err != "") {
        c.cbAutoReset.Value := !on
        return err
    }
    AutoResetEnglishEnabled := on
    try AutoResetEnglishSetEnabled(on)
    return ""
}

SettingsApplyAutoResetSeconds(c) {
    global AutoResetIdleSeconds, AUTO_RESET_SECONDS_OPTIONS
    idx := c.ddlReset.Value
    if (idx < 1 || idx > AUTO_RESET_SECONDS_OPTIONS.Length) {
        c.ddlReset.Value := AutoResetSecondsIndex(AutoResetIdleSeconds)
        return "空闲时间档位无效"
    }
    secs := AUTO_RESET_SECONDS_OPTIONS[idx]
    err := SettingsWriteIni("AutoReset", "IdleSeconds", secs)
    if (err != "") {
        c.ddlReset.Value := AutoResetSecondsIndex(AutoResetIdleSeconds)
        return err
    }
    AutoResetIdleSeconds := secs   ; 定时器每拍现读，无需重排
    return ""
}

; ==================================================================
; 剪贴板页
; ==================================================================
SettingsApplyClipboard(c) {
    global ClipboardListEnabled, ClipListKey
    on := c.cbPaste.Value
    ; 开启前先看键位是否已被其他启用中的功能占用（否则错误会显示成「被其他程序占用」）
    if on {
        conflict := SettingsHotkeyConflict("ClipList", ClipListKey)
        if (conflict != "") {
            c.cbPaste.Value := 0
            return conflict
        }
    }
    err := HotkeyApply("ClipList", ClipListKey, on)
    if (err != "") {
        c.cbPaste.Value := !on
        return err
    }
    ClipboardSetEnabled(on)
    err := SettingsWriteIni("Features", "ClipboardListEnabled", on ? 1 : 0)
    if (err != "") {
        HotkeyApply("ClipList", ClipListKey, !on)
        ClipboardSetEnabled(!on)
        c.cbPaste.Value := !on
        return err
    }
    c.hkPaste.Enabled := on
    try TrayMenuRebuild()  ; 托盘「剪贴板」入口的启用/禁用状态即时同步（未加载托盘模块的单测跳过）
    return ""
}

SettingsApplyClipLimit(c) {
    global ClipListLimit, CLIP_LIMIT_MIN, CLIP_LIMIT_MAX
    raw := NormalizeDigits(c.editClipLimit.Text)
    ok := IsIntText(raw)
    n := ok ? Integer(raw) : 0
    if !ok || n < CLIP_LIMIT_MIN || n > CLIP_LIMIT_MAX {
        SettingsMarkField(c.editClipLimit, true)
        return "保留条数需在 " CLIP_LIMIT_MIN "-" CLIP_LIMIT_MAX " 之间，未生效（仍为 " ClipListLimit "）"
    }
    SettingsMarkField(c.editClipLimit, false)
    err := SettingsWriteIni("Clipboard", "Limit", n)
    if (err != "")
        return err
    ClipListLimit := n
    ClipNormalize()                 ; 立即按新上限裁剪
    try ClipListRefreshIfOpen()     ; 浮窗开着时同步刷新（条数变少会少几行）
    return ""
}

SettingsApplyClipKeep(c) {
    global ClipKeepDays, CLIP_KEEP_DAYS_OPTIONS
    idx := c.ddlClipKeep.Value
    if (idx < 1 || idx > CLIP_KEEP_DAYS_OPTIONS.Length) {
        c.ddlClipKeep.Value := ClipKeepDaysIndex(ClipKeepDays)
        return "保留时间档位无效"
    }
    days := CLIP_KEEP_DAYS_OPTIONS[idx]
    err := SettingsWriteIni("Clipboard", "KeepDays", days)
    if (err != "") {
        c.ddlClipKeep.Value := ClipKeepDaysIndex(ClipKeepDays)
        return err
    }
    ClipKeepDays := days
    ClipExpireNow()                 ; 按新保留时间立即裁剪并落盘
    try ClipListRefreshIfOpen()
    return ""
}

; ==================================================================
; 快捷键（三个功能页共用）
; ==================================================================
; 冲突判定只和「启用中的功能」比：关闭的功能不注册热键，也不该拿它拦别人
SettingsHotkeyConflict(item, key) {
    global ClipListKey, ScreenshotKey, LauncherKey
    global ClipboardListEnabled, ScreenshotEnabled, LauncherEnabled
    if !IsValidHotkey(key)
        return "「" HotkeyLabel(key) "」不是可用的快捷键"
    if (item != "ClipList" && ClipboardListEnabled && key = ClipListKey)
        return "与「剪贴板列表」使用了相同的快捷键"
    if (item != "Screenshot" && ScreenshotEnabled && key = ScreenshotKey)
        return "与「区域截图」使用了相同的快捷键"
    if (item != "Launcher" && LauncherEnabled && key = LauncherKey)
        return "与「应用启动器」使用了相同的快捷键"
    return ""
}

; 应用一个录制框里的键位；失败时把框恢复成当前已生效的键，旧键继续有效
SettingsApplyHotkey(c, item) {
    global ClipListKey, ScreenshotKey, LauncherKey
    global ClipboardListEnabled, ScreenshotEnabled, LauncherEnabled
    box := "", cur := "", enabled := false, iniKey := "", label := ""
    switch item {
        case "ClipList":
            box := c.hkPaste, cur := ClipListKey, enabled := ClipboardListEnabled
            iniKey := "ClipList", label := "剪贴板列表"
        case "Screenshot":
            box := c.hkShot, cur := ScreenshotKey, enabled := ScreenshotEnabled
            iniKey := "Screenshot", label := "区域截图"
        default:
            box := c.hkLauncher, cur := LauncherKey, enabled := LauncherEnabled
            iniKey := "Launcher", label := "应用启动器"
    }
    key := HotkeyBoxValue(box)
    if (key = "") {
        ; 行内已没有「恢复默认」按钮：清空即视为无效输入，原键继续生效
        HotkeyBoxSet(box, cur)
        return "「" label "」不能为空，请直接录制一个组合键"
    }
    conflict := SettingsHotkeyConflict(item, key)
    if (conflict != "") {
        HotkeyBoxSet(box, cur)
        return conflict
    }
    if enabled {
        err := HotkeyApply(item, key, true)
        if (err != "") {
            HotkeyBoxSet(box, cur)
            return err
        }
    }
    err := SettingsWriteIni("Hotkeys", iniKey, key)
    if (err != "") {
        if enabled
            HotkeyApply(item, cur, true)
        HotkeyBoxSet(box, cur)
        return err
    }
    ; 配置变量同步（HotkeyApply 只管注册表，不改这几个全局）
    switch item {
        case "ClipList":  ClipListKey := key
        case "Screenshot": ScreenshotKey := key
        default:          LauncherKey := key
    }
    return ""
}

; ==================================================================
; 截图页
; ==================================================================
SettingsApplyScreenshot(c) {
    global ScreenshotEnabled, ScreenshotKey
    on := c.cbScreenshot.Value
    if on {
        conflict := SettingsHotkeyConflict("Screenshot", ScreenshotKey)
        if (conflict != "") {
            c.cbScreenshot.Value := 0
            return conflict
        }
    }
    err := HotkeyApply("Screenshot", ScreenshotKey, on)
    if (err != "") {
        c.cbScreenshot.Value := !on
        return err
    }
    err := SettingsWriteIni("Features", "ScreenshotEnabled", on ? 1 : 0)
    if (err != "") {
        HotkeyApply("Screenshot", ScreenshotKey, !on)
        c.cbScreenshot.Value := !on
        return err
    }
    ScreenshotEnabled := on
    c.hkShot.Enabled := on
    try TrayMenuRebuild()  ; 托盘「截图」入口的启用/禁用状态即时同步（未加载托盘模块的单测跳过）
    return ""
}

; ==================================================================
; 回收站页
; ==================================================================
SettingsApplyRecycleBin(c) {
    global RecycleBinEnabled, RBTime
    on := c.rbCheck.Value
    err := SettingsWriteIni("Features", "RecycleBinEnabled", on ? 1 : 0)
    if (err != "") {
        c.rbCheck.Value := !on
        return err
    }
    RecycleBinSetEnabled(on)
    ; 开关变化后重算「下次执行」：窗口可能开了很久，旧文案已经过期
    if on
        try c.rbNext.Value := "下次执行：" RecycleBinNextRunText(RBTime, A_Now)
    return ""
}

SettingsApplyRBKeepDays(c) {
    global RecycleBinKeepDays, RBKeepDays
    raw := NormalizeDigits(c.editKeepDays.Text)
    if !IsIntText(raw) || Integer(raw) < 1 {
        SettingsMarkField(c.editKeepDays, true)
        return "保留天数需为 ≥1 的整数，未生效（仍为 " RecycleBinKeepDays "）"
    }
    n := Integer(raw)
    SettingsMarkField(c.editKeepDays, false)
    err := SettingsWriteIni("RecycleBin", "KeepDays", n)
    if (err != "")
        return err
    RecycleBinKeepDays := n
    RBKeepDays := n
    return ""
}

SettingsApplyRBTime(c) {
    global RecycleBinTime, RBTime
    built := BuildClockTime(c.editTimeHour.Value, c.editTimeMin.Value)
    ; 口径与手改 ini / 单测共用 ValidateClockTime，避免两处范围判断漂移；
    ; 但底栏只有一行，回报用短文案（校验函数原文带「读到什么」与换行，适合弹窗）
    if (ValidateClockTime(built) != "") {
        SettingsMarkField(c.editTimeHour, true)
        SettingsMarkField(c.editTimeMin, true)
        return "执行时刻需为 00:00 - 23:59，未生效（仍为 " RecycleBinTime "）"
    }
    SettingsMarkField(c.editTimeHour, false)
    SettingsMarkField(c.editTimeMin, false)
    err := SettingsWriteIni("RecycleBin", "Time", built)
    if (err != "")
        return err
    RecycleBinTime := built
    RBTime := built
    try RecycleBinReschedule()
    try c.rbNext.Value := "下次执行：" RecycleBinNextRunText(built, A_Now)
    return ""
}

; ==================================================================
; 启动器页
; ==================================================================
SettingsApplyLauncher(c) {
    global LauncherEnabled, LauncherKey
    on := c.cbLauncher.Value
    if on {
        conflict := SettingsHotkeyConflict("Launcher", LauncherKey)
        if (conflict != "") {
            c.cbLauncher.Value := 0
            return conflict
        }
    }
    err := HotkeyApply("Launcher", LauncherKey, on)
    if (err != "") {
        c.cbLauncher.Value := !on
        return err
    }
    err := SettingsWriteIni("Features", "LauncherEnabled", on ? 1 : 0)
    if (err != "") {
        HotkeyApply("Launcher", LauncherKey, !on)
        c.cbLauncher.Value := !on
        return err
    }
    LauncherSetEnabled(on)
    c.hkLauncher.Enabled := on
    try TrayMenuRebuild()  ; 托盘「启动器」入口的启用/禁用状态即时同步（未加载托盘模块的单测跳过）
    return ""
}

; ==================================================================
; 诊断页
; ==================================================================
; 诊断日志总开关：写配置 + 立即启停看门狗（关掉时连采样都停，不是只不写日志）
SettingsApplyDiagnostic(c) {
    on := c.cbDiag.Value
    err := SettingsWriteIni("Diagnostics", "Enabled", on ? 1 : 0)
    if (err != "") {
        c.cbDiag.Value := !on
        return err
    }
    ; 全局变量由 ModifierWatchSetEnabled 一并同步，这里不重复赋值（两处写容易漂移）
    ModifierWatchSetEnabled(on)
    return ""
}

; ==================================================================
; 「恢复默认设置」：确认 → 控件回默认 → 逐项即时应用
; 范围是全部设置（含开机启动 / 桌面快捷方式），但不删除剪贴板历史与回收站文件
; ==================================================================
SettingsRestoreDefaults(gui, c) {
    global SETTINGS_ERRORS
    ; 设置窗口是 +AlwaysOnTop，确认框若被它盖住就会「点不到也关不掉」。
    ; 打开确认框前先临时取消置顶，关闭后再恢复（AHK v2 的 MsgBox 不接受 owner 参数）
    try gui.Opt("-AlwaysOnTop")
    res := MsgBox("所有设置将恢复为出厂默认值并立即生效。`n"
        . "包括快捷键、功能开关、开机启动与桌面快捷方式。`n"
        . "不会删除剪贴板历史与回收站中的文件。`n`n是否继续？"
        , "恢复默认设置", "YesNo Icon! Default2")
    try gui.Opt("+AlwaysOnTop")
    if (res != "Yes")
        return
    ; 先取消未执行的输入防抖，避免还原后又被旧值覆盖
    SettingsCancelPending()
    SETTINGS_ERRORS := Map()
    d := SettingsDefaultValues()

    ; ---- 控件回默认（不触发事件）----
    c.cbStartup.Value := d["Startup"]
    c.cbSplash.Value := d["Splash"]
    c.cbDesktopShortcut.Value := d["DesktopShortcut"]
    c.cbAdminStartup.Value := d["AdminStartup"]
    c.cbIndicator.Value := d["Indicator"]
    c.cbAutoReset.Value := d["AutoReset"]
    c.cbPaste.Value := d["Clipboard"]
    c.cbScreenshot.Value := d["Screenshot"]
    c.rbCheck.Value := d["RecycleBin"]
    c.cbLauncher.Value := d["Launcher"]
    c.cbDiag.Value := d["Diagnostic"]
    HotkeyBoxSet(c.hkPaste, d["ClipListKey"])
    HotkeyBoxSet(c.hkShot, d["ScreenshotKey"])
    HotkeyBoxSet(c.hkLauncher, d["LauncherKey"])
    c.editClipLimit.Text := Format("{}", d["ClipLimit"])
    c.ddlClipKeep.Value := ClipKeepDaysIndex(d["ClipKeepDays"])
    c.ddlReset.Value := AutoResetSecondsIndex(d["AutoResetSeconds"])
    c.editKeepDays.Text := Format("{}", d["RBKeepDays"])
    h := Integer(SubStr(d["RBTime"], 1, 2))
    mi := Integer(SubStr(d["RBTime"], 4, 2))
    c.uddTimeHour.Value := h
    c.uddTimeMin.Value := mi
    c.editTimeHour.Text := Format("{:02}", h)
    c.editTimeMin.Text := Format("{:02}", mi)
    ; 联动可用性
    c.cbAutoReset.Enabled := d["Indicator"]
    c.ddlReset.Enabled := d["Indicator"]
    c.hkPaste.Enabled := d["Clipboard"]
    c.hkShot.Enabled := d["Screenshot"]
    c.hkLauncher.Enabled := d["Launcher"]
    SettingsMarkField(c.editClipLimit, false)
    SettingsMarkField(c.editKeepDays, false)
    SettingsMarkField(c.editTimeHour, false)
    SettingsMarkField(c.editTimeMin, false)
    ; 清掉三行快捷键的旧提示（红字/冲突文案），避免还原后还挂着上一轮的报错
    _HotkeyStatus(c.hkPasteStatus, "")
    _HotkeyStatus(c.hkShotStatus, "")
    _HotkeyStatus(c.hkLauncherStatus, "")

    ; ---- 逐项应用：先开关（决定热键是否注册），再数值与键位 ----
    order := ["Startup", "Splash", "DesktopShortcut", "AdminStartup",
        "Indicator", "AutoReset", "AutoResetSeconds",
        "Clipboard", "ClipLimit", "ClipKeep", "ClipListKey",
        "Screenshot", "ScreenshotKey",
        "RecycleBin", "RBKeepDays", "RBTime",
        "Launcher", "LauncherKey", "Diagnostic"]
    firstErr := ""
    for item in order {
        err := SettingsApplyItemRaw(c, item)
        if (err != "") {
            SETTINGS_ERRORS[item] := err
            if (firstErr = "")
                firstErr := err
        }
    }
    SettingsStatus(c, firstErr)
}

; ==================================================================
; 输入防抖：数值框每敲一位就写盘会很吵，400ms 内的连续修改合并成一次
; 关窗口 / 失焦时立刻冲刷，保证「改完直接关」也不丢
; ==================================================================
global SETTINGS_PENDING := Map()

SettingsDebounce(c, item, ms := 400) {
    global SETTINGS_PENDING
    SettingsCancelItem(item)
    fn := () => SettingsDebounceFire(item)
    SETTINGS_PENDING[item] := {Fn: fn, C: c}
    SetTimer fn, -ms
}

SettingsDebounceFire(item) {
    global SETTINGS_PENDING
    if !SETTINGS_PENDING.Has(item)
        return
    rec := SETTINGS_PENDING[item]
    SETTINGS_PENDING.Delete(item)
    SettingsApplyItem(rec.C, item)
}

SettingsCancelItem(item) {
    global SETTINGS_PENDING
    if !SETTINGS_PENDING.Has(item)
        return
    try SetTimer SETTINGS_PENDING[item].Fn, 0
    SETTINGS_PENDING.Delete(item)
}

; 失焦：不等防抖，立刻应用
SettingsFlushItem(c, item) {
    SettingsCancelItem(item)
    SettingsApplyItem(c, item)
}

; 关窗口前：把所有未到点的防抖立刻跑完（此时窗口还没销毁）
SettingsFlushPending() {
    global SETTINGS_PENDING
    jobs := []
    for item, rec in SETTINGS_PENDING
        jobs.Push({Item: item, C: rec.C})
    SETTINGS_PENDING := Map()
    for job in jobs
        SettingsApplyItem(job.C, job.Item)
}

; 恢复默认前：丢弃未到点的防抖（否则旧值会在还原后覆盖回来）
SettingsCancelPending() {
    global SETTINGS_PENDING
    for item, rec in SETTINGS_PENDING {
        try SetTimer rec.Fn, 0
    }
    SETTINGS_PENDING := Map()
}

; ==================================================================
; Settings 子模块：保存与校验
; 由 Settings.ahk #Include。含 SaveSettings 与参数校验、时刻/秒数解析。
; ==================================================================

; ==================================================================
; 每日清空时刻：两个「时/分」Edit + UpDown（0-23 / 0-59）组成的纯时间输入
; 用原生 AHK 控件，完全受 Tab3 页签与布局管理，不会像 Win32 裸控件那样
; 切页不跟随/错位；无日历、无日期，仅有上下微调 + 直接键入，杜绝非法时刻
; 越界输入由 UpDown 的 Range 自动钳制到合法区间
; ==================================================================

; 由「时」「分」两栏文本拼 24 时制 "HH:mm"（补零）；非法返回空串（纯函数，便于单测）
; ⚠️ 判断「是不是数字」统一用 IsIntText（正则，只认可选负号的十进制整数）：
;    不要用内置 IsNumber()——它接受 "1.5"/"1e3" 等写法；且历史上 Gdip 库同名覆盖过内置版本
;    （现已改名 Gdip_IsNumber 修复），曾导致「保存设置总是报清空时刻格式错误」。
; 归一化（去空白 + 全角转半角）先行：中文输入法下很容易把 ０９ 这种全角数字打进框里
BuildClockTime(hourText, minuteText) {
    h := NormalizeDigits(hourText)
    mi := NormalizeDigits(minuteText)
    if !IsIntText(h) || !IsIntText(mi)
        return ""
    return Format("{:02}:{:02}", Integer(h), Integer(mi))
}

; 读取「时/分」两个 Edit（UpDown 伴生框）并拼成时刻；非法时写日志（原始内容）便于排查
ReadRBTime(hourEdit, minEdit) {
    built := BuildClockTime(hourEdit.Value, minEdit.Value)
    if built = ""
        DebugLog("设置: 时刻控件值非法 hour=[" hourEdit.Value "] min=[" minEdit.Value "]")
    return built
}

; 保存设置并重启脚本（「保存并重启」按钮回调）
; 参数统一收成控件集合 c（由 Settings\Window.ahk 的各页签构建器填充）。
; 为什么不再用位置参数：原来 18 个形参、调用点又按同一顺序手写一遍，新增一个开关要同时改
;   签名、注释与调用点，任一处漏改都会静默错位（比如把「保留天数」写进「执行时刻」）。
;   收成对象后，新增开关 = 构建器里加控件 + 这里加一行别名 + 一行 IniWrite。
; 别名映射（控件 → 本地值）：
;   cbIndicator/cbPaste/cbScreenshot/cbStartup/cbSplash/cbDesktopShortcut/cbAutoUpdate/cbAutoReset 开关
;   cbLauncher 启动器开关
;   hkPaste/hkShot/hkLauncher 快捷键录制框（值用 HotkeyBoxValue 取 AHK 原生串，如 ^v / F1 / ^+Space）
;   rbCheck 回收站开关；editKeepDays 保留天数；editTimeHour/editTimeMin 每日清空时刻（时/分）
;   ddlReset 空闲复位档位；editClipLimit 剪贴板条数；ddlClipKeep 剪贴板保留时间档位
SaveSettings(GuiObj, c) {
    global CONFIG_FILE
    global CLIP_LIMIT_MIN, CLIP_LIMIT_MAX, CLIP_KEEP_DAYS_OPTIONS, AUTO_RESET_SECONDS_OPTIONS
    IndicatorOn := c.cbIndicator.Value
    PasteOn := c.cbPaste.Value
    ScreenshotOn := c.cbScreenshot.Value
    StartupOn := c.cbStartup.Value
    SplashOn := c.cbSplash.Value
    DesktopShortcutOn := c.cbDesktopShortcut.Value
    AutoUpdateOn := c.cbAutoUpdate.Value
    LauncherOn := c.cbLauncher.Value
    FileSearchOn := c.cbFileSearch.Value
    pasteKey := HotkeyBoxValue(c.hkPaste)      ; 录制框内部存 AHK 原生串，框内文字只是可读写法
    shotKey := HotkeyBoxValue(c.hkShot)
    launcherHotkey := HotkeyBoxValue(c.hkLauncher)
    rbOn := c.rbCheck.Value
    editKeepDays := c.editKeepDays
    editTimeHour := c.editTimeHour
    editTimeMin := c.editTimeMin
    autoResetOn := c.cbAutoReset.Value
    ddlReset := c.ddlReset
    editClipLimit := c.editClipLimit
    ddlClipKeep := c.ddlClipKeep
    ; 快捷键冲突校验（空值 / 非法 / CapsLock / 互相重复均在此拦截）
    ; ⚠️ 校验集合按开关动态拼：启动器关闭时不注册它的热键，也不该拿它去和别的键判重 ——
    ;    否则「关掉启动器 → 把截图改成 ^+Space → 保存」会被拦（提示和启动器冲突），
    ;    而那时快捷键框已置灰，用户没法就地改，只能先重新打开开关。
    ;    剩余两项恒 ≥2，满足 ValidateHotkeySet 的参数要求。
    keys := [pasteKey, shotKey]
    labels := ["剪贴板列表", "区域截图"]
    if LauncherOn {
        keys.Push(launcherHotkey)
        labels.Push("应用启动器")
    }
    ; 空键位（录制框里按退格清除）单独提示：注册链路要求有一个可用的串，
    ; 让它带着空串重启只会静默不注册，用户看不到任何反馈
    for i, key in keys {
        if (key = "") {
            MsgBox "「" labels[i] "」还没有快捷键，请点击键位录制，或点「恢复默认」。", "设置", "IconX"
            return
        }
    }
    err := ValidateHotkeySet(keys, labels)
    if err != "" {
        MsgBox err, "设置", "IconX"
        return
    }
    ; 剪贴板条数校验：非数字 / 越界都在保存前拦下并明确提示，而不是静默改成别的值
    ; 归一化先行：中文输入法下很容易把 ０９ 这种全角数字打进框里
    clipLimit := NormalizeDigits(editClipLimit.Text)
    if !IsIntText(clipLimit) {
        MsgBox "历史条数需填写 " CLIP_LIMIT_MIN "-" CLIP_LIMIT_MAX " 之间的整数。", "设置", "IconX"
        return
    }
    clipLimit := Integer(clipLimit)
    if (clipLimit < CLIP_LIMIT_MIN || clipLimit > CLIP_LIMIT_MAX) {
        MsgBox "历史条数需在 " CLIP_LIMIT_MIN "-" CLIP_LIMIT_MAX " 之间（当前 " clipLimit "）。", "设置", "IconX"
        return
    }
    ; 保留时间：下拉为固定档位，按选中索引取回天数（索引异常时退回第 1 档，绝不写出未定义档位）
    keepIdx := ddlClipKeep.Value
    if (keepIdx < 1 || keepIdx > CLIP_KEEP_DAYS_OPTIONS.Length)
        keepIdx := 1
    clipKeepDaysVal := CLIP_KEEP_DAYS_OPTIONS[keepIdx]
    ; 空闲时间取下拉选中档位（索引异常时退回第 1 档，绝不写出未定义档位）
    resetIdx := ddlReset.Value
    if (resetIdx < 1 || resetIdx > AUTO_RESET_SECONDS_OPTIONS.Length)
        resetIdx := 1
    autoResetSecs := AUTO_RESET_SECONDS_OPTIONS[resetIdx]
    ; 回收站参数校验（清空时刻格式与范围 / 保留天数合法性）
    ; 包 try：保留天数与时刻来自可自由键入的控件，非数字时整数转换会抛异常；
    ; 不包的话异常会被全局兜底吞掉，用户点「保存并重启」将毫无反应也无提示
    try {
        err := ValidateRecycleBin(editKeepDays.Text, ReadRBTime(editTimeHour, editTimeMin))
    } catch as e {
        err := "保留天数 / 执行时刻需填写有效数字（" e.Message "）"
    }
    if err != "" {
        MsgBox err, "设置", "IconX"
        return
    }
    try {
        IniWrite (IndicatorOn ? 1 : 0), CONFIG_FILE, "Indicator", "IndicatorEnabled"
        IniWrite (PasteOn ? 1 : 0), CONFIG_FILE, "Features", "ClipboardListEnabled"
        IniWrite (ScreenshotOn ? 1 : 0), CONFIG_FILE, "Features", "ScreenshotEnabled"
        IniWrite (StartupOn ? 1 : 0), CONFIG_FILE, "Features", "StartupEnabled"
        IniWrite (DesktopShortcutOn ? 1 : 0), CONFIG_FILE, "Features", "DesktopShortcutEnabled"
        IniWrite (SplashOn ? 1 : 0), CONFIG_FILE, "Features", "SplashEnabled"
        IniWrite (rbOn ? 1 : 0), CONFIG_FILE, "Features", "RecycleBinEnabled"
        IniWrite (AutoUpdateOn ? 1 : 0), CONFIG_FILE, "Features", "AutoUpdateEnabled"
        IniWrite (autoResetOn ? 1 : 0), CONFIG_FILE, "Features", "AutoResetEnglishEnabled"
        ; 启动器开关写回（重启后由 Config.ahk 读取，Hotkeys.ahk 据此决定是否注册热键）
        IniWrite (LauncherOn ? 1 : 0), CONFIG_FILE, "Features", "LauncherEnabled"
        ; 文件搜索开关写回（只影响启动器内的文件模式，不影响启动器本身）
        IniWrite (FileSearchOn ? 1 : 0), CONFIG_FILE, "Features", "FileSearchEnabled"
        ; 回收站参数配置写回（重启后由 Config.ahk 读取，RecycleBin.ahk 生效）
        IniWrite Integer(editKeepDays.Text), CONFIG_FILE, "RecycleBin", "KeepDays"
        IniWrite ReadRBTime(editTimeHour, editTimeMin), CONFIG_FILE, "RecycleBin", "Time"
        ; 自动复位空闲时长写回（重启后由 Config.ahk 读取并归一化到合法档位）
        IniWrite autoResetSecs, CONFIG_FILE, "AutoReset", "IdleSeconds"
        ; 剪贴板普通历史条数写回（重启后由 Config.ahk 读取并夹取到合法区间）
        IniWrite clipLimit, CONFIG_FILE, "Clipboard", "Limit"
        ; 剪贴板保留时间写回（重启后由 Config.ahk 读取并归一化到合法档位）
        IniWrite clipKeepDaysVal, CONFIG_FILE, "Clipboard", "KeepDays"
        ; 快捷键配置写回（重启后由 Hotkeys.ahk 读取并动态注册）
        IniWrite pasteKey, CONFIG_FILE, "Hotkeys", "ClipList"
        IniWrite shotKey, CONFIG_FILE, "Hotkeys", "Screenshot"
        IniWrite launcherHotkey, CONFIG_FILE, "Hotkeys", "Launcher"
        ; 同步开机启动快捷方式（config.ini 状态与系统启动项保持一致）
        SetStartup(StartupOn)
        ; 同步桌面快捷方式（config.ini 状态与桌面快捷方式保持一致）
        SetDesktopShortcut(DesktopShortcutOn)
    } catch as err {
        MsgBox "保存设置失败：" err.Message, "设置", "IconX"
        return
    }
    ; 配置写回成功后重启脚本，使新配置全部生效
    ; 先销毁设置窗口再重启：Reload 需等旧实例完成 OnExit 清理才退出，
    ; 若窗口残留会显得"页面没关闭"，先关窗口可立即反馈
    GuiObj.Destroy()
    RestartScript()
}

; 校验「定时清空回收站」参数：每日清空时刻 HH:mm（含 0-23 / 0-59 范围校验）+ 保留天数 ≥ 1
; 合法返回空串，非法返回错误信息
ValidateRecycleBin(keepDays, time) {
    if !RegExMatch(time, "^(\d{1,2}):(\d{2})$", &m)
        ; 报错带上实际读到的内容：便于用户/排查者一眼看出是空、全角数字还是别的字符
        return "清空时刻格式错误：当前读到 [" time "]，请用 24 小时制 HH:mm（如 12:30）`n「时」「分」两栏请填半角数字（0-23 与 0-59），勿留空"
    ; 仅校验格式无法拦截 99:99，超出范围会排出错误的定时（RecycleBin.ahk 按字符串拼接执行时刻）
    if (Integer(m[1]) > 23 || Integer(m[2]) > 59)
        return "清空时刻超出范围，请填写 00:00 - 23:59"
    ; 同样用 IsIntText 而非内置 IsNumber（统一只认十进制整数写法，避免 "1.5" 等被误收）
    if !IsIntText(keepDays)
        return "保留天数需为数字"
    if Integer(keepDays) < 1
        return "保留天数需至少为 1 天"
    return ""
}

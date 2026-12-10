; ==================================================================
; Settings 子模块：设置窗口构建
; 由 Settings.ahk #Include。OpenSettings 负责窗口/左侧导航/底部按钮，
; 各页控件由 _SettingsBuild<页> 构建器加入，控件引用收集到 c。
;
; 自 2026-12-03 起设置**即时生效**：控件事件直接转发给 Settings\Apply.ahk，
; 不再有「保存并重启」；底部只剩「恢复默认设置 / 错误行 / 关闭」。
; 成功不提示（极简反馈），失败在底栏与对应控件旁提示，且不写入配置。
;
; 为什么从 Tab3 页签改成左侧竖排导航：页签在 390px 宽下已经要压到 8pt 才塞得下，
; 竖排导航一行一个，页数增长只是往下排，不会挤。
; 快捷键**跟着功能走**：每个功能页里「开关 + 快捷键」成对出现，不再单开一页——
; 用户改某个功能的键时不用先想「它在哪一页」。跨页冲突由 _HotkeyConflict 统一判定。
; 做法：不用 Tab 控件管理页面，各页控件建好后由 _SettingsShowPage 统一显隐——
;   页签控件会禁用非活动页的控件（读回来 Enabled 恒为 0），显隐法没有这个副作用。
;
; 坐标约定：各页构建器仍按老的「页内坐标」写（x28 起、宽 332），
; SettingsPage 包装对象在 Add 时统一右移 SETTINGS_PAGE_DX，避免逐行改坐标。
; ==================================================================

SETTINGS_PAGE_NAMES := ["通用", "指示器", "剪贴板", "截图", "回收站", "启动器", "诊断", "关于"]
SETTINGS_PAGE_DX := 118        ; 页内坐标整体右移量（留出左侧 120px 导航栏）
global SETTINGS_CTRLS := ""    ; 最近一次打开窗口的控件集合（供 GUI 回归测试直接操作，正式流程不读）

; 页面包装：给 Add 出来的控件统一右移，并记住本页所有控件（供显隐切换）
class SettingsPage {
    __New(gui, dx) {
        this.Gui := gui
        this.DX := dx
        this.Controls := []
        this.Hidden := []      ; 页内「按状态显隐」的控件：切页时一律保持隐藏（见 _SettingsShowPage）
    }

    Add(type, options, text := "") {
        ctrl := this.Gui.Add(type, _SettingsOffsetX(options, this.DX), text)
        this.Controls.Push(ctrl)
        return ctrl
    }

    ; 构建器里的加粗小标题仍按 gui.SetFont(...) 写，这里转发给底层 Gui
    SetFont(options, fontName := "") {
        if (fontName = "")
            this.Gui.SetFont(options)
        else
            this.Gui.SetFont(options, fontName)
    }
}

; 只处理开头的 "xNNN"（各页构建器的选项串都以绝对 x 开头）。
; UpDown 之类没有 x 的选项原样返回——它靠紧跟上一个 Edit 自动对齐，Edit 移了它跟着移。
_SettingsOffsetX(options, dx) {
    if RegExMatch(options, "i)^x(-?\d+)(?=\s|$)", &m)
        options := "x" (Integer(m[1]) + dx) SubStr(options, m.Len + 1)
    return options
}

; 页面显隐：只显示第 index 页的控件
_SettingsShowPage(c, index) {
    for i, page in c.pages {
        show := (i = index)
        for ctrl in page.Controls
            ctrl.Visible := show
        for ctrl in page.Hidden
            ctrl.Visible := false      ; 页内「按状态显隐」的控件：切页时一律保持隐藏
    }
    c.nav.Value := index
}

; 按页名取页码（找不到回退第 1 页）：供「有新版本」等入口直达指定页
SettingsPageIndexByName(name) {
    global SETTINGS_PAGE_NAMES
    for i, n in SETTINGS_PAGE_NAMES
        if (n = name)
            return i
    return 1
}

; 按页名打开设置（托盘「有新版本」入口用）
OpenSettingsPage(name) {
    OpenSettings(SettingsPageIndexByName(name))
}

; 打开设置窗口（托盘菜单调用；窗口已存在时仅前置显示）
; page：要直接打开的页码（1 起，对应 SETTINGS_PAGE_NAMES）；0 = 用上次/第一页。
; 供托盘「有新版本」入口直达「关于」页（OpenSettingsPage），其余调用点不传即可。
OpenSettings(page := 0) {
    global MENU_TITLE
    global APP_VERSION
    global SETTINGS_PAGE_NAMES, SETTINGS_PAGE_DX
    global SETTINGS_CTRLS, SETTINGS_ERRORS

    ; 窗口已打开时前置显示，避免重复创建
    if WinExist("设置 - " MENU_TITLE) {
        WinActivate("设置 - " MENU_TITLE)
        ; 已开着时也要能响应「跳到某一页」（例如从托盘红点点进来）
        if (page >= 1 && IsObject(SETTINGS_CTRLS) && page <= SETTINGS_CTRLS.pages.Length)
            _SettingsShowPage(SETTINGS_CTRLS, page)
        return
    }

    settingsGui := Gui("+AlwaysOnTop", "设置 - " MENU_TITLE)
    settingsGui.OnEvent("Close", (*) => CloseSettings(settingsGui))
    ; Esc：正在录制快捷键时先取消录制，不要顺手把窗口关掉
    settingsGui.OnEvent("Escape", (*) => HotkeyBoxTakeEsc() ? 0 : CloseSettings(settingsGui))
    settingsGui.SetFont("s9", "Microsoft YaHei")

    SETTINGS_ERRORS := Map()   ; 新窗口不继承上次会话的底栏错误

    ctrls := {}   ; 控件引用集合：各页构建器写入，事件回调与「恢复默认设置」读取

    ; ---- 左侧竖排导航（替代原 Tab3 页签）----
    ctrls.nav := settingsGui.Add("ListBox", "x8 y12 w120 r11", SETTINGS_PAGE_NAMES)
    ctrls.nav.OnEvent("Change", (*) => _SettingsShowPage(ctrls, ctrls.nav.Value))

    ; ---- 各页内容：每页一个 SettingsPage 包装，控件记在 page.Controls ----
    ctrls.pages := []
    for build in [_SettingsBuildGeneral, _SettingsBuildIndicator, _SettingsBuildClipboard
        , _SettingsBuildScreenshot, _SettingsBuildRecycleBin, _SettingsBuildLauncher
        , _SettingsBuildDiagnostic, _SettingsBuildAbout] {
        ; ⚠️ 循环变量别叫 page：AHK v2 的 for 变量会泄漏到函数作用域，会把上面同名参数 page 覆盖掉
        ;（症状：打开设置窗口直接抛 "Expected a Number but got a SettingsPage."，窗口根本出不来）
        pg := SettingsPage(settingsGui, SETTINGS_PAGE_DX)
        ctrls.pages.Push(pg)
        build.Call(pg, ctrls)
    }

    ; ---- 底部栏（不属于任何页，始终可见）：恢复默认设置 / 错误行 / 关闭 ----
    ; 成功一律静默（产品选型：极简反馈），只有失败才占这一行
    btnReset := settingsGui.Add("Button", "x12 y264 w112 h28", "恢复默认设置")
    btnReset.OnEvent("Click", (*) => SettingsRestoreDefaults(settingsGui, ctrls))
    ctrls.statusErr := settingsGui.Add("Text", "x130 y270 w270 h18", "")
    ctrls.statusErr.SetFont("s8 cC42B1C")
    btnCancel := settingsGui.Add("Button", "x408 y264 w80 h28", "关闭")
    btnCancel.OnEvent("Click", (*) => CloseSettings(settingsGui))

    settingsGui.Show("w500 h300")
    _SettingsShowPage(ctrls, (page >= 1 && page <= ctrls.pages.Length) ? page : 1)
    SETTINGS_CTRLS := ctrls
    ; 沉浸式深色标题栏（Win11）：对齐应用暗色品牌，让窗口标题栏与暗色图标/工具栏同源；
    ; DWM 属性(20=DWMWA_USE_IMMERSIVE_DARK_MODE)在 Win10 或显卡不支持时静默失效，try 兜底不弹错
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", settingsGui.Hwnd, "UInt", 20, "Int*", true, "UInt", 4)
}

; ---- 通用页：启动相关设置 ----
; 几何（2026-12 整理）：两框统一 104 高、行距 24px，页面底部收在 y256（底栏 y264 之上留 8px）。
; 原来「启动选项」高 140 只放三行、下半截空了 48px，而「管理员权限」挤在 68 里（8pt 状态字
; 贴着框边、按钮与复选框基线差 2px），两个框的疏密完全不对等。
_SettingsBuildGeneral(gui, c) {
    global StartupEnabled, SplashEnabled, DesktopShortcutEnabled, AdminStartupEnabled
    gui.Add("GroupBox", "x28 y40 w332 h104", "启动选项")
    c.cbStartup := gui.Add("CheckBox", "x44 y64 w306", "开机自动启动")
    c.cbStartup.Value := StartupEnabled
    c.cbSplash := gui.Add("CheckBox", "x44 y88 w306", "启动闪屏动画")
    c.cbSplash.Value := SplashEnabled
    c.cbDesktopShortcut := gui.Add("CheckBox", "x44 y112 w306", "创建桌面快捷方式")
    c.cbDesktopShortcut.Value := DesktopShortcutEnabled

    ; 即时生效：点一下立刻写配置并同步系统（启动项 / 桌面 .lnk）
    c.cbStartup.OnEvent("Click", (*) => SettingsApplyItem(c, "Startup"))
    c.cbSplash.OnEvent("Click", (*) => SettingsApplyItem(c, "Splash"))
    c.cbDesktopShortcut.OnEvent("Click", (*) => SettingsApplyItem(c, "DesktopShortcut"))

    ; ---- 管理员权限：CapsLock 在「以管理员身份运行」的窗口里（WorkBuddy / 任务管理器等）
    ;      按键会被 UIPI 挡在普通权限进程之外，只有本程序也提权才能接管（详见 Elevation.ahk）
    ;      开机启动与提权开机启动二选一：同开会起两个实例，开提权时由 Apply 自动关掉启动文件夹快捷方式
    ;      这条互斥在 Apply 里是静默发生的（勾管理员启动会顺手把「开机自动启动」取消勾选），
    ;      界面上必须写出来，否则用户只会看到上面那个框自己变空
    gui.Add("GroupBox", "x28 y152 w332 h104", "管理员权限")
    c.txtElevation := gui.Add("Text", "x44 y174 w306 h16"
        , IsElevated() ? "当前：已以管理员身份运行" : "当前：普通权限 · 管理员窗口里 CapsLock 不生效")
    c.txtElevation.SetFont("s8 c60646C")
    ; 按钮 y198 h24（中心 210）；复选框 y200 h20（中心 210）—— 两者基线对齐
    c.btnElevate := gui.Add("Button", "x44 y198 w132 h24", "以管理员身份重启")
    c.btnElevate.Enabled := !IsElevated()          ; 已提权时置灰：没有可重启的目标
    c.btnElevate.OnEvent("Click", _SettingsElevate)
    c.cbAdminStartup := gui.Add("CheckBox", "x186 y200 w160 h20", "开机以管理员启动")
    c.cbAdminStartup.Value := AdminStartupEnabled
    c.cbAdminStartup.OnEvent("Click", (*) => SettingsApplyItem(c, "AdminStartup"))
    ; 互斥说明：8pt 灰字，压在框内最后一行（框底 256，留 14px 呼吸）
    c.txtAdminHint := gui.Add("Text", "x44 y226 w306 h16", "勾选后接管「开机自动启动」，两者二选一")
    c.txtAdminHint.SetFont("s8 c60646C")
}

; ---- 提权重启：成功时旧进程已经 ExitApp（新实例接管），只有失败才回到这里 ----
_SettingsElevate(*) {
    global SETTINGS_CTRLS
    err := ElevationRestart()
    if (err != "")
        SettingsStatus(SETTINGS_CTRLS, err)
}

; ---- 启动器页：开关 + 快捷键 ----
_SettingsBuildLauncher(gui, c) {
    global LauncherEnabled, LauncherKey

    ; 框内只有「开关 + 快捷键」两件事：原来下面还有两段用法说明（输入应用名 / 网址直达 /
    ; 搜索磁贴），2026-12 用户口径删掉，框高跟着收到和截图页一致的 112
    gui.Add("GroupBox", "x28 y40 w332 h112", "应用启动器")
    c.cbLauncher := gui.Add("CheckBox", "x44 y62 w306", "启用应用启动器")
    c.cbLauncher.Value := LauncherEnabled

    c.hkLauncherStatus := gui.Add("Text", "x44 y116 w306 h14")
    gui.Add("Text", "x44 y90 w64 h20", "快捷键")
    ; 行内不再放「恢复默认」按钮：恢复出厂值统一走左下角「恢复默认设置」
    c.hkLauncher := HotkeyBoxAdd(gui, "x110 y86 w240", LauncherKey
        , (*) => _SettingsHotkeyChanged(c, c.hkLauncher, c.hkLauncherStatus, "Launcher"), c.hkLauncherStatus)
    c.hkLauncher.Enabled := LauncherEnabled
    c.cbLauncher.OnEvent("Click", (*) => SettingsApplyItem(c, "Launcher"))
}

; ---- 指示器页 ----
_SettingsBuildIndicator(gui, c) {
    global IndicatorEnabled, AutoResetEnglishEnabled, AutoResetIdleSeconds
    global AUTO_RESET_SECONDS_LABELS, HOTKEY_RESERVED
    gui.Add("GroupBox", "x28 y40 w332 h164", "功能开关")
    c.cbIndicator := gui.Add("CheckBox", "x44 y64 w306", "输入状态指示器")
    c.cbIndicator.Value := IndicatorEnabled
    ; 空闲自动复位到英文：依赖指示器提供中/英状态，指示器关闭时联动禁用
    c.cbAutoReset := gui.Add("CheckBox", "x44 y92 w306", "自动复位到英文")
    c.cbAutoReset.Value := AutoResetEnglishEnabled
    gui.Add("Text", "x44 y124 w64 h20", "空闲时间")
    ; 空闲时间：固定 3 档下拉，回显当前档位（档位与标签见 Config.ahk 的 AUTO_RESET_SECONDS_OPTIONS/LABELS）
    c.ddlReset := gui.Add("DropDownList", "x110 y120 w80", AUTO_RESET_SECONDS_LABELS)
    c.ddlReset.Value := AutoResetSecondsIndex(AutoResetIdleSeconds)
    c.cbAutoReset.Enabled := IndicatorEnabled
    c.ddlReset.Enabled := IndicatorEnabled
    ; 即时生效：开关联动（自动复位置灰/定时器启停）由 SettingsApplyIndicator 统一处理
    c.cbIndicator.OnEvent("Click", (*) => SettingsApplyItem(c, "Indicator"))
    c.cbAutoReset.OnEvent("Click", (*) => SettingsApplyItem(c, "AutoReset"))
    c.ddlReset.OnEvent("Change", (*) => SettingsApplyItem(c, "AutoResetSeconds"))
    ; CapsLock 是写死在 Boot.ahk 的固定热键：只在这里说明，不可改（原来在「快捷键」页单独列一行）
    gui.Add("Text", "x44 y156 w306 h34", HOTKEY_RESERVED " 单击切换中/英（固定热键，不可修改）")
}

; ---- 剪贴板页：开关 + 快捷键 + 保留条数 / 保留时间 ----
_SettingsBuildClipboard(gui, c) {
    global ClipboardListEnabled, ClipListKey
    global CLIP_KEEP_DAYS_LABELS, ClipKeepDays

    gui.Add("GroupBox", "x28 y40 w332 h168", "剪贴板历史")
    c.cbPaste := gui.Add("CheckBox", "x44 y62 w306", "启用剪贴板历史列表")
    c.cbPaste.Value := ClipboardListEnabled

    ; 快捷键：状态行放在框下面，录制中/冲突都在这里出提示
    c.hkPasteStatus := gui.Add("Text", "x44 y122 w306 h14")
    gui.Add("Text", "x44 y96 w64 h20", "快捷键")
    c.hkPaste := HotkeyBoxAdd(gui, "x110 y92 w240", ClipListKey
        , (*) => _SettingsHotkeyChanged(c, c.hkPaste, c.hkPasteStatus, "ClipList"), c.hkPasteStatus)
    c.hkPaste.Enabled := ClipboardListEnabled
    c.cbPaste.OnEvent("Click", (*) => SettingsApplyItem(c, "Clipboard"))

    ; 保留条数：可编辑下拉（常用档位可点选，也允许直接键入区间内任意值）
    gui.Add("Text", "x44 y150 w64 h20", "保留条数")
    c.editClipLimit := gui.Add("ComboBox", "x110 y146 w64", ["10", "30", "50", "100", "500"])
    c.editClipLimit.Text := Format("{}", ClipListLimit)
    ; 输入过程中 400ms 防抖应用；失焦立刻应用（改完直接关窗口也不丢）
    c.editClipLimit.OnEvent("Change", (*) => SettingsDebounce(c, "ClipLimit"))
    c.editClipLimit.OnEvent("LoseFocus", (*) => SettingsFlushItem(c, "ClipLimit"))
    ; 保留时间：固定 4 档下拉，回显当前档位（档位与标签见 Config.ahk 的 CLIP_KEEP_DAYS_OPTIONS/LABELS）
    gui.Add("Text", "x44 y178 w64 h20", "保留时间")
    c.ddlClipKeep := gui.Add("DropDownList", "x110 y174 w80", CLIP_KEEP_DAYS_LABELS)
    c.ddlClipKeep.Value := ClipKeepDaysIndex(ClipKeepDays)
    c.ddlClipKeep.OnEvent("Change", (*) => SettingsApplyItem(c, "ClipKeep"))
}

; ---- 截图页：区域截图（开关 + 快捷键）----
_SettingsBuildScreenshot(gui, c) {
    global ScreenshotEnabled, ScreenshotKey

    gui.Add("GroupBox", "x28 y40 w332 h116", "区域截图")
    c.cbScreenshot := gui.Add("CheckBox", "x44 y62 w306", "启用区域截图")
    c.cbScreenshot.Value := ScreenshotEnabled

    c.hkShotStatus := gui.Add("Text", "x44 y122 w306 h14")
    gui.Add("Text", "x44 y96 w64 h20", "快捷键")
    c.hkShot := HotkeyBoxAdd(gui, "x110 y92 w240", ScreenshotKey
        , (*) => _SettingsHotkeyChanged(c, c.hkShot, c.hkShotStatus, "Screenshot"), c.hkShotStatus)
    c.hkShot.Enabled := ScreenshotEnabled
    c.cbScreenshot.OnEvent("Click", (*) => SettingsApplyItem(c, "Screenshot"))
    ; 冻结画面为 Config.ahk 内置配置，设置页不展示开关或说明文字
}

; ---- 快捷键（跟着功能页走）：点击键位即录制 ----
; 三个功能页各放一个录制框 + 一行 8pt 状态提示，共用下面这几个小工具。
; 冲突可能跨页（剪贴板 / 截图 / 启动器各在一页），所以比较时把三处一起看。

; 录制出新键位后：立即应用（失败会回滚框内键位），其余行的旧提示一并清掉
_SettingsHotkeyChanged(c, box, statusCtl, item) {
    err := SettingsApplyItem(c, item)
    _HotkeyStatus(statusCtl, err, err != "")
    ; 成功时清掉其他行的旧提示，避免冲突解除后别处还留着红字
    for ctl in [c.hkPasteStatus, c.hkShotStatus, c.hkLauncherStatus] {
        if (ctl.Hwnd != statusCtl.Hwnd)
            _HotkeyStatus(ctl, "")
    }
}

; 三个可配置热键两两比对，返回第一条冲突提示（空串 = 无冲突）
; 功能关闭的行不参与：那行本来就不注册热键，与 Save.ahk 的校验集合保持一致
_HotkeyConflict(c) {
    items := [
        {Label: "剪贴板历史", Key: HotkeyBoxValue(c.hkPaste), On: c.cbPaste.Value},
        {Label: "区域截图", Key: HotkeyBoxValue(c.hkShot), On: c.cbScreenshot.Value},
        {Label: "应用启动器", Key: HotkeyBoxValue(c.hkLauncher), On: c.cbLauncher.Value}
    ]
    Loop items.Length {
        i := A_Index
        Loop items.Length {
            j := A_Index
            if (j <= i || !items[i].On || !items[j].On || items[i].Key = "" || items[j].Key = "")
                continue
            if (items[i].Key = items[j].Key)
                return "与「" items[j].Label "」使用了相同的快捷键"
        }
    }
    return ""
}

; 一行的小字状态（灰色中性 / 红色告警）
_HotkeyStatus(ctl, text, isError := false) {
    if !IsObject(ctl)
        return
    ctl.Value := text
    try ctl.SetFont(isError ? "cC42B1C" : "c60646C")
}

; 功能开关关闭 → 该行键位置灰（不注册热键，填了也不会生效）
; 仅测试与「恢复默认设置」的初始化路径会直接调用；正常点击由 Apply 统一设置 Enabled
_ToggleHotkeyBox(On, box) {
    box.Enabled := On
}

; ---- 回收站页：定时清空回收站（开关 + 保留天数 + 每日清空时刻 + 立即清理）----
; 布局对齐其他页签：标签左缘 x44、输入框统一起点 x110，两行按同网格排列
; 结果区（立即清理 + 下次执行）压在框内最后一行：框外不再有任何提示文字，
; 页面上只剩「设定参数」与「立即执行」两件事（2026-12 用户口径：其他提示文案去掉）
_SettingsBuildRecycleBin(gui, c) {
    global RecycleBinEnabled, RBKeepDays, RBTime
    gui.Add("GroupBox", "x28 y40 w332 h172", "定时清空回收站")
    c.rbCheck := gui.Add("CheckBox", "x44 y62 w306", "自动清理回收站")
    c.rbCheck.Value := RecycleBinEnabled
    ; 保留天数：可编辑下拉框（7/15/30 常用档位可点选，也允许直接键入任意 ≥1 的值）
    ; 初值用 .Text 回显 config 当前值（含非档位值）——旧实现用 DropDownList 固定档位，
    ; 当前值不在档位时默认落到第一档，保存时把用户的保留天数静默改掉
    RB_KEEP_OPTIONS := ["7", "15", "30"]
    gui.Add("Text", "x44 y94 w64 h20", "保留天数")
    c.editKeepDays := gui.Add("ComboBox", "x110 y90 w64", RB_KEEP_OPTIONS)
    c.editKeepDays.Text := Format("{}", RBKeepDays)
    gui.Add("Text", "x44 y126 w64 h20", "执行时刻")
    ; 纯时间输入：时/分两个 Edit + UpDown 微调（Range 0-23 / 0-59），越界自动钳制；
    ; 用原生 AHK 控件，天然受页签与布局管理，无日历、无日期、不串位
    c.editTimeHour := gui.Add("Edit", "x110 y122 w40")
    c.uddTimeHour := gui.Add("UpDown", "Range0-23")
    gui.Add("Text", "x152 y126", ":")
    c.editTimeMin := gui.Add("Edit", "x164 y122 w40")
    c.uddTimeMin := gui.Add("UpDown", "Range0-59")
    ; 初始值由 RBTime 还原：先设 UpDown.Value（Range 会钳制非法值），再补齐两位显示
    c.uddTimeHour.Value := Integer(SubStr(RBTime, 1, 2))
    c.uddTimeMin.Value  := Integer(SubStr(RBTime, 4, 2))
    c.editTimeHour.Text := Format("{:02}", c.uddTimeHour.Value)
    c.editTimeMin.Text  := Format("{:02}", c.uddTimeMin.Value)

    ; ---- 结果区（框内最后一行）：立即清理 + 下次执行 ----
    ; 「立即清理」走后台 worker，参数一律读已保存的 config.ini（不读本页未保存的输入框）；
    ; 源码模式下 worker 退化为进程内执行会卡住界面，因此该按钮只在编译版可用
    c.btnRecycleNow := gui.Add("Button", "x44 y172 w88 h24", "立即清理")
    c.btnRecycleNow.Enabled := A_IsCompiled
    c.btnRecycleNow.OnEvent("Click", (*) => _RecycleBinRunNow(c))
    c.rbNext := gui.Add("Text", "x140 y174 w220 h20", "下次执行：" RecycleBinNextRunText(RBTime, A_Now))

    ; 即时生效：开关 = 启停每日定时；天数/时刻变化后重排下一次触发
    c.rbCheck.OnEvent("Click", (*) => SettingsApplyItem(c, "RecycleBin"))
    c.editKeepDays.OnEvent("Change", (*) => SettingsDebounce(c, "RBKeepDays"))
    c.editKeepDays.OnEvent("LoseFocus", (*) => SettingsFlushItem(c, "RBKeepDays"))
    c.editTimeHour.OnEvent("Change", (*) => SettingsDebounce(c, "RBTime"))
    c.editTimeMin.OnEvent("Change", (*) => SettingsDebounce(c, "RBTime"))
    c.editTimeHour.OnEvent("LoseFocus", (*) => SettingsFlushItem(c, "RBTime"))
    c.editTimeMin.OnEvent("LoseFocus", (*) => SettingsFlushItem(c, "RBTime"))
}

; 「立即清理」按钮：派发一次后台清理（结果不弹框、本页也没有状态行）
; 反馈只走两条既有通道：① 按钮文案变「已派发」并禁用 —— 连点会让新 worker 按单实例
; 把正在跑的那个顶掉，等于从头再来；② 失败写底栏错误行（与其它设置项同一条通道）。
_RecycleBinRunNow(c) {
    err := RecycleBinRunNow()
    if (err != "") {
        SettingsStatus(c, err)
        return
    }
    SettingsStatus(c, "")
    c.btnRecycleNow.Text := "已派发"
    c.btnRecycleNow.Enabled := false
}

; ---- 诊断页：诊断日志总开关 ----
; 这一页只干一件事：把「排查输入异常」那类辅助记录一次开/关掉。
;   记录内容 = 修饰键看门狗（卡住 / 长时间按住）+ 按键注入探针 + 粘贴埋点，见 DebugLog.ahk 的 DiagLog。
;   关掉后看门狗连采样都停（不是只不写日志），见 InputSwitch\ModifierWatch.ahk。
; 为什么不放进「通用」：这类日志只在出事时才有人关心，混在常用开关里反而容易被误关；
;   单独一页也方便以后把「导出日志 / 清理日志」一并放进来。
_SettingsBuildDiagnostic(gui, c) {
    global DiagnosticLogEnabled
    gui.Add("GroupBox", "x28 y40 w332 h120", "诊断")
    c.cbDiag := gui.Add("CheckBox", "x44 y62 w306", "启用诊断日志")
    c.cbDiag.Value := DiagnosticLogEnabled
    gui.SetFont("s8 c60646C")
    ; 只写「这个开关干什么」：细节（采样周期、判据、自愈）都在 ModifierWatch.ahk 的注释里，
    ; 界面上多写会撑爆 306px 的行宽（8pt 下一行约 26 字）
    gui.Add("Text", "x44 y88 w306 h32", "记录按键异常，用于排查「修饰键卡住」等问题。")
    gui.SetFont("s9 cDefault")
    c.btnLogDir := gui.Add("Button", "x44 y126 w110 h24", "打开日志目录")
    c.btnLogDir.OnEvent("Click", _SettingsOpenLogDir)
    ; 即时生效：写配置 + 启停看门狗（不必重启）
    c.cbDiag.OnEvent("Click", (*) => SettingsApplyItem(c, "Diagnostic"))
}

; 「打开日志目录」：诊断时第一件事就是找日志，省得用户自己翻安装目录
_SettingsOpenLogDir(*) {
    global DEBUG_LOG_FILE
    try {
        SplitPath DEBUG_LOG_FILE, , &dir
        Run 'explorer.exe "' dir '"'
    } catch as err {
        DebugLog("打开日志目录失败: " err.Message)
    }
}

; ---- 关于页：版本信息 + 检查/下载更新 ----
; 更新入口不再单独占一页（0.6.0 独立、现并回本页）：状态行与自动检查说明都收进框里，
; 框外不再有任何文字（2026-12 用户口径）；说明只对编译版成立，源码版整句不建，框跟着变矮。
_SettingsBuildAbout(gui, c) {
    global APP_VERSION
    ; 状态行初始文案：有待下载更新时直接给出结论，否则提示可以手动检查
    status := A_IsCompiled ? "点击上方按钮检查 GitHub 上的最新版本" : "自动更新仅编译版可用（源码运行不检查网络）"
    if A_IsCompiled && HasPendingUpdate()
        status := "发现新版本 v" PendingUpdateField("version") "，点按钮即可下载"

    ; 框高按「有没有那句自动检查说明」算：编译版 188（含 8pt 灰字），源码版 168
    gui.Add("GroupBox", "x28 y40 w332 h" (A_IsCompiled ? 188 : 168), "版本信息")
    gui.Add("Text", "x44 y62 w56 h20", "版本")
    gui.Add("Text", "x104 y62 w240 h20", "v" APP_VERSION)
    gui.Add("Text", "x44 y88 w56 h20", "许可")
    gui.Add("Text", "x104 y88 w240 h20", "AGPL-3.0 · AutoHotkey v2")
    gui.Add("Text", "x44 y114 w56 h20", "项目")
    gui.Add("Text", "x104 y114 w240 h20", "github.com/tt22yui/zestcaps")
    ; 按钮宽度按最长的「下载并更新 vX.Y.Z」留足，避免中文标签被截断
    c.btnUpdate := gui.Add("Button", "x104 y140 w150 h26", "检查更新")
    ; 进度条与按钮同一基线：只在检查时脉冲，不另占一行纵向空间
    c.updProg := gui.Add("Progress", "x264 y149 w80 h8", 0)
    c.updProg.Visible := false                       ; 默认隐藏，点击后才显示脉冲
    ; 登记为「按状态显隐」：_SettingsShowPage 切页时会把页内控件全部置可见，
    ; 不登记的话每次进关于页都会多出一条空的进度条
    gui.Hidden.Push(c.updProg)

    c.updStatus := gui.Add("Text", "x44 y176 w300 h18", status)
    ; 自动检查说明：8pt 灰字一行，源码版不显示（「非编译模式不显示」）
    if A_IsCompiled {
        gui.SetFont("s8 c60646C")
        gui.Add("Text", "x44 y200 w300 h18", "启动时自动检查，有新版本托盘亮红点，更新后自动重启。")
        gui.SetFont("s9 cDefault")
    }

    c.btnUpdate.OnEvent("Click", (*) => HandleUpdateClick(c.btnUpdate, c.updProg, c.updStatus))
    ; 已有待下载更新时（例如启动检查刚发现新版本）直接显示下载入口，不用再点一次检查
    RefreshUpdateButton(c.btnUpdate)
    c.updProg.Visible := false                       ; 建页时的脉冲占位恢复隐藏
}

; ==================================================================
; Settings 子模块：设置窗口构建
; 由 Settings.ahk #Include。OpenSettings 负责窗口/页签骨架与底部按钮，
; 各页签控件由 _SettingsBuild<页签> 构建器加入，控件引用收集到 c（供保存按钮回调）。
; ==================================================================

; 打开设置窗口（托盘菜单调用；窗口已存在时仅前置显示）
OpenSettings() {
    global MENU_TITLE
    global APP_VERSION

    ; 窗口已打开时前置显示，避免重复创建
    if WinExist("设置 - " MENU_TITLE) {
        WinActivate("设置 - " MENU_TITLE)
        return
    }

    settingsGui := Gui("+AlwaysOnTop", "设置 - " MENU_TITLE)
    settingsGui.OnEvent("Close", (*) => CloseSettings(settingsGui))
    settingsGui.OnEvent("Escape", (*) => CloseSettings(settingsGui))
    settingsGui.SetFont("s9", "Microsoft YaHei")

    ; 页签分组：通用（启动相关）/ 指示器 / 剪贴板（粘贴）/ 截图（开关）/ 回收站 / 启动器 / 关于
    ; 各功能模块开关归入各自页签，对应快捷键跟随所在页签，新增模块只需加页签
    ; ⚠️ 页签条单独用 8pt：7 个页签在 9pt 下实测总宽 392px > 控件宽 360px，末尾的「关于」会被裁掉；
    ;    8pt 实测 350px 可放下。页签内控件立刻恢复 9pt，正文观感不变。
    settingsGui.SetFont("s8", "Microsoft YaHei")
    tabCtl := settingsGui.Add("Tab3", "x14 y12 w360 h240", ["通用", "指示器", "剪贴板", "截图", "回收站", "启动器", "关于"])
    settingsGui.SetFont("s9", "Microsoft YaHei")

    c := {}   ; 控件引用集合：各页签构建器写入，底部「保存并重启」按钮回调读取
    _SettingsBuildGeneral(settingsGui, tabCtl, c)
    _SettingsBuildIndicator(settingsGui, tabCtl, c)
    _SettingsBuildClipboard(settingsGui, tabCtl, c)
    _SettingsBuildScreenshot(settingsGui, tabCtl, c)
    _SettingsBuildRecycleBin(settingsGui, tabCtl, c)
    _SettingsBuildLauncher(settingsGui, tabCtl, c)
    _SettingsBuildAbout(settingsGui, tabCtl, c)

    ; ---- 页签外：底部按钮 ----
    tabCtl.UseTab()    ; 回到页签外，底部按钮不受页签切换影响
    btnSave := settingsGui.Add("Button", "x210 y264 w116 h28", "保存并重启")
    btnSave.OnEvent("Click", (*) => SaveSettings(settingsGui, c))
    btnCancel := settingsGui.Add("Button", "x326 y264 w56 h28", "取消")
    btnCancel.OnEvent("Click", (*) => CloseSettings(settingsGui))

    settingsGui.Show("w390 h300")
    ; 沉浸式深色标题栏（Win11）：对齐应用暗色品牌，让窗口标题栏与暗色图标/工具栏同源；
    ; DWM 属性(20=DWMWA_USE_IMMERSIVE_DARK_MODE)在 Win10 或显卡不支持时静默失效，try 兜底不弹错
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", settingsGui.Hwnd, "UInt", 20, "Int*", true, "UInt", 4)
}

; ---- 通用页：启动相关设置 ----
_SettingsBuildGeneral(gui, tabCtl, c) {
    global StartupEnabled, SplashEnabled, DesktopShortcutEnabled
    tabCtl.UseTab(1)
    gui.Add("GroupBox", "x28 y40 w332 h140", "启动选项")
    c.cbStartup := gui.Add("CheckBox", "x44 y64 w306", "开机自动启动")
    c.cbStartup.Value := StartupEnabled
    c.cbSplash := gui.Add("CheckBox", "x44 y88 w306", "启动闪屏动画")
    c.cbSplash.Value := SplashEnabled
    c.cbDesktopShortcut := gui.Add("CheckBox", "x44 y112 w306", "创建桌面快捷方式")
    c.cbDesktopShortcut.Value := DesktopShortcutEnabled
}

; ---- 启动器页：开关 + 快捷键 + 文件搜索（开关关闭时快捷键输入框置灰）----
_SettingsBuildLauncher(gui, tabCtl, c) {
    global LauncherKey, LauncherEnabled, FileSearchEnabled
    tabCtl.UseTab(6)
    gui.Add("GroupBox", "x28 y40 w332 h196", "应用启动器")
    c.cbLauncher := gui.Add("CheckBox", "x44 y62 w306", "启用应用启动器")
    c.cbLauncher.Value := LauncherEnabled
    gui.Add("Text", "x44 y94 w64 h20", "快捷键")
    ; 文本框直接填 AHK 原生格式（默认 ^+Space），保存后由 Hotkeys.ahk 重新注册
    c.editLauncherKey := gui.Add("Edit", "x110 y90 w208 h22", LauncherKey)
    gui.Add("Text", "x44 y122 w300 h18", "输入应用名运行；以 > 开头直接执行命令")
    gui.Add("Text", "x44 y144 w300 h18", "AHK 原生格式（如 ^+Space），保存后重启生效")
    ; 文件搜索：独立开关（关闭只影响 ' 前缀，不影响启动器本身的搜索/运行）
    c.cbFileSearch := gui.Add("CheckBox", "x44 y168 w306", "启用文件搜索")
    c.cbFileSearch.Value := FileSearchEnabled
    ; 小字说明：文案较长（约 33 个汉字宽），给两行高度让它自然折行，避免被裁掉
    gui.Add("Text", "x44 y190 w306 h34", "' 开头搜索文件；索引范围与深度在 config.ini 的 [FileSearch] 段")
    ; 关闭时把快捷键输入框置灰：不注册热键，填了也不会生效（与指示器页的联动同款写法）
    c.editLauncherKey.Enabled := LauncherEnabled
    c.cbLauncher.OnEvent("Click", (*) => _ToggleLauncherEnabled(c.cbLauncher.Value, c.editLauncherKey))
}

; ---- 指示器页 ----
_SettingsBuildIndicator(gui, tabCtl, c) {
    global IndicatorEnabled, AutoResetEnglishEnabled, AutoResetIdleSeconds
    global AUTO_RESET_SECONDS_LABELS
    tabCtl.UseTab(2)
    gui.Add("GroupBox", "x28 y40 w332 h150", "功能开关")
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
    c.cbIndicator.OnEvent("Click", (*) => _ToggleAutoResetEnabled(c.cbIndicator.Value, c.cbAutoReset, c.ddlReset))
}

; ---- 剪贴板页：历史列表（开关 + 快捷键 + 保留条数 + 保留时间）----
_SettingsBuildClipboard(gui, tabCtl, c) {
    global ClipboardListEnabled, ClipListKey
    global CLIP_KEEP_DAYS_LABELS, ClipKeepDays
    tabCtl.UseTab(3)
    gui.Add("GroupBox", "x28 y40 w332 h136", "功能开关")
    c.cbPaste := gui.Add("CheckBox", "x44 y62 w306", "剪贴板历史列表")
    c.cbPaste.Value := ClipboardListEnabled
    gui.Add("Text", "x44 y92 w64 h20", "快捷键")
    c.editPasteKey := gui.Add("Edit", "x110 y88 w208 h22", ClipListKey)
    ; 保留条数：可编辑下拉（常用档位可点选，也允许直接键入区间内任意值）
    gui.Add("Text", "x44 y120 w64 h20", "保留条数")
    c.editClipLimit := gui.Add("ComboBox", "x110 y116 w64", ["10", "30", "50", "100", "500"])
    c.editClipLimit.Text := Format("{}", ClipListLimit)
    ; 保留时间：固定 4 档下拉，回显当前档位（档位与标签见 Config.ahk 的 CLIP_KEEP_DAYS_OPTIONS/LABELS）
    gui.Add("Text", "x44 y148 w64 h20", "保留时间")
    c.ddlClipKeep := gui.Add("DropDownList", "x110 y144 w80", CLIP_KEEP_DAYS_LABELS)
    c.ddlClipKeep.Value := ClipKeepDaysIndex(ClipKeepDays)
}

; ---- 截图页：区域截图（开关 + 跟随页签的快捷键文本框）----
_SettingsBuildScreenshot(gui, tabCtl, c) {
    global ScreenshotEnabled, ScreenshotKey
    tabCtl.UseTab(4)
    gui.Add("GroupBox", "x28 y40 w332 h84", "截图开关")
    c.cbScreenshot := gui.Add("CheckBox", "x44 y62 w306", "区域截图")
    c.cbScreenshot.Value := ScreenshotEnabled
    gui.Add("Text", "x44 y92 w64 h20", "快捷键")
    c.editShotKey := gui.Add("Edit", "x110 y88 w208 h22", ScreenshotKey)
    ; 冻结画面为 Config.ahk 内置配置，设置页不展示开关或说明文字
}

; ---- 回收站页：定时清空回收站（开关 + 保留天数 + 每日清空时刻）----
; 布局对齐其他页签：标签左缘 x44、输入框统一起点 x110，两行按同网格排列
_SettingsBuildRecycleBin(gui, tabCtl, c) {
    global RecycleBinEnabled, RBKeepDays, RBTime
    tabCtl.UseTab(5)
    gui.Add("GroupBox", "x28 y40 w332 h150", "定时清空回收站")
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
    ; 用原生 AHK 控件，天然受 Tab3 页签与布局管理，无日历、无日期、不串位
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
}

; ---- 关于页：版本信息 + 自动更新（精简文字，沿用 x28/x44 对齐网格）----
_SettingsBuildAbout(gui, tabCtl, c) {
    global APP_VERSION, AutoUpdateEnabled
    tabCtl.UseTab(7)
    ; 版本信息分组（一行精简）
    gui.Add("GroupBox", "x28 y40 w332 h64", "版本信息")
    gui.Add("Text", "x44 y62 w44 h20", "版本")
    gui.Add("Text", "x88 y62 w240 h20", "v" APP_VERSION "（AutoHotkey v2 · AGPL-3.0）")
    ; 自动更新分组：开关 + 下载/检查按钮（点击即反馈：不确定进度条脉冲 + 状态文本，不依赖 TrayTip）
    gui.Add("GroupBox", "x28 y128 w332 h116", "自动更新")
    c.cbAutoUpdate := gui.Add("CheckBox", "x44 y146 w220 h22", "启动时自动检查更新")
    c.cbAutoUpdate.Value := AutoUpdateEnabled
    if !A_IsCompiled
        c.cbAutoUpdate.Enabled := false              ; 源码运行不支持自动更新，禁用避免误导
    ; 按钮宽度按最长的「下载并更新 vX.Y.Z」留足，避免中文标签被截断
    c.btnUpdate := gui.Add("Button", "x44 y176 w150 h26", "检查更新")
    gui.Add("Text", "x202 y182 w150 h18", "自动从 GitHub 更新")
    c.updProg := gui.Add("Progress", "x44 y208 w300 h8", 0)
    c.updProg.Visible := false                       ; 默认隐藏，点击后才显示脉冲
    c.updStatus := gui.Add("Text", "x44 y222 w300 h20", (A_IsCompiled ? "点击「检查更新」查看 GitHub 是否发布新版本" : "自动更新仅编译版可用（源码运行不检查网络）"))
    c.btnUpdate.OnEvent("Click", (*) => HandleUpdateClick(c.btnUpdate, c.updProg, c.updStatus))
    ; 已有待下载更新时（例如启动检查刚发现新版本）直接显示下载入口，不用再点一次检查
    RefreshUpdateButton(c.btnUpdate)
    if A_IsCompiled && HasPendingUpdate()
        c.updStatus.Text := "发现新版本 v" PendingUpdateField("version") "，点按钮即可下载"
}

; 指示器开关联动：关闭指示器时禁用「空闲自动复位到英文」相关控件（中/英状态检测不再运行）
_ToggleAutoResetEnabled(On, cbAutoReset, ddlReset) {
    cbAutoReset.Enabled := On
    ddlReset.Enabled := On
}

; 启动器开关联动：关闭时禁用快捷键输入框（不注册热键，填了也不会生效）
_ToggleLauncherEnabled(On, editLauncherKey) {
    editLauncherKey.Enabled := On
}

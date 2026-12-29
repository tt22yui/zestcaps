; ==================================================================
; 托盘菜单初始化 —— 「启动器 / 截图 / 剪贴板 / 设置 / 重启 / 退出」常驻入口；
; 有新版本时在最上面多插一条「有新版本 vX — 点击更新」（见 TrayBadge.ahk）
; 托盘图标左键单击打开启动器（与热键同一入口；启动器功能关闭时退回设置窗口），右键仍弹菜单
; 启动器/截图/剪贴板三项与各自热键同一入口，功能关闭时禁用灰显（设置页切换开关即时重建菜单）
; 各功能开关已统一收进设置界面（Settings.ahk）
; ==================================================================

#Include "TrayBadge.ahk"   ; 红点图标合成 + 悬停提示 + 「有新版本」菜单入口
#Include "MenuIcons.ahk"   ; 三项功能直达入口的内嵌 16×16 小图标
                         ; 加载前提：Main.ahk 里本文件排在 Config / Settings / Updater 之后
                         ;（InitTrayMenu 会读待下载状态、并为红点注册 Updater 的回调）

InitTrayMenu() {
    global APP_VERSION, LauncherEnabled, ScreenshotEnabled, ClipboardListEnabled
    global MENU_TITLE, MENU_LAUNCHER, MENU_SCREENSHOT, MENU_CLIPBOARD, MENU_SETTINGS, MENU_RESTART, MENU_EXIT
    ; 托盘图标悬停提示（多行）：产品简介（一句定位）
    ; 提权态要能一眼看出来：管理员窗口里的 CapsLock 只在提权实例上生效（见 Elevation.ahk）
    tip := "ZestCaps v" APP_VERSION (IsElevated() ? "（管理员）" : "") "`n输入法切换 · 截图标注 · 效率工具"
    A_IconTip := tip
    ; 红点模块记下原始提示（关红点时还原），并清掉上次会话的临时图
    TrayBadgeInit(tip)
    ; 删除AHK自带的全部默认菜单项（本函数会被 TrayMenuRebuild 重复调用）
    A_TrayMenu.Delete()
    ; 顶部标题（禁用态，不可点击）
    A_TrayMenu.Add(MENU_TITLE, (*) => 0)
    A_TrayMenu.Disable(MENU_TITLE)
    A_TrayMenu.Add()
    ; 有新版本：一条直达「设置 → 关于」的入口（更新按钮在关于页，比让用户自己找更省一步）
    ; 用 try 兜一层：本文件在 Main.ahk 里排在 Updater 之后，但单测/include 少带 Updater 时
    ; 裸调未定义函数会抛运行时错误、把调用方（加载测试）挂成超时；这里退化为「无更新」即可
    hasPending := false
    try hasPending := HasPendingUpdate()
    if hasPending {
        ver := PendingUpdateField("version")
        A_TrayMenu.Add("有新版本 v" ver " — 点击更新", (*) => OpenSettingsPage("关于"))
        A_TrayMenu.Add()
    }
    ; 功能直达入口（与各自热键同一入口：启动器 → 应用浮窗，截图 → 选区，剪贴板 → 历史列表浮窗）
    ; 功能关闭时禁用菜单项，避免点了没反应；设置页切换开关后会调 TrayMenuRebuild 同步状态
    A_TrayMenu.Add(MENU_LAUNCHER, (*) => TrayMenuOpenLauncher())
    A_TrayMenu.Add(MENU_SCREENSHOT, (*) => TrayMenuOpenScreenshot())
    A_TrayMenu.Add(MENU_CLIPBOARD, (*) => TrayMenuOpenClipboard())
    if !LauncherEnabled
        A_TrayMenu.Disable(MENU_LAUNCHER)
    if !ScreenshotEnabled
        A_TrayMenu.Disable(MENU_SCREENSHOT)
    if !ClipboardListEnabled
        A_TrayMenu.Disable(MENU_CLIPBOARD)
    A_TrayMenu.Add()
    ; 设置窗口入口（lambda 写法，避免函数体内裸函数名被解析为未赋值局部变量）
    A_TrayMenu.Add(MENU_SETTINGS, (*) => OpenSettings())
    ; 重启（先隐藏托盘图标避免 Reload 后幻影图标残留，见 Settings.ahk RestartScript）
    A_TrayMenu.Add(MENU_RESTART, (*) => RestartScript())
    A_TrayMenu.Add(MENU_EXIT, (*) => ExitApp())
    ; 功能直达三项挂内嵌小图标（必须在全部 Add 之后：菜单项重建会清掉旧图标）
    TrayMenuIconsApply()
    ; 托盘图标左键单击：打开启动器（右键仍弹出菜单）。
    ; AHK v2 的 Menu 对象没有 OnEvent 方法，托盘点击需用 OnMessage(0x404) 监听内部托盘消息：
    ; 回调 lParam 为鼠标消息，WM_LBUTTONUP(0x202) 时处理并返回非零阻止默认菜单，其余放行
    OnMessage(0x404, TrayIconMsg)
    ; 挂上「待下载状态变化 → 更新红点」的回调。Updater 不反向依赖托盘模块，
    ; 由这里单向注册（单跑 TrayMenu 的加载测试没带 Updater 时只跳过，不影响菜单构建）
    try RegisterUpdaterBadgeHook(TrayBadgeSetAvailable)
}

; 重建托盘菜单（红点状态变化时调用：菜单里那条「有新版本」入口要跟着出现/消失；
; 设置页切换启动器/截图/剪贴板开关后也调它同步禁用状态）
TrayMenuRebuild() {
    InitTrayMenu()
}

; 托盘「启动器」入口：与热键及托盘左键同一入口（已打开则关闭）
TrayMenuOpenLauncher() {
    LauncherToggle()
}

; 托盘「截图」入口：延迟进入选区，与热键同一入口（选区截图）
; 菜单项回调触发时，托盘菜单仍在关闭动画/桌面重绘途中，直接抓冻结帧会把
; 蓝色高亮菜单条定格进画面（实测残影）。挂一次性定时器，等菜单彻底消失后再抓。
TrayMenuOpenScreenshot() {
    global TRAY_SHOT_DELAY_MS
    SetTimer(TrayMenuScreenshotDeferred, 0)  ; 连点只保留最后一次，避免叠加多次截图
    SetTimer(TrayMenuScreenshotDeferred, -TRAY_SHOT_DELAY_MS)
}

; 托盘「截图」延迟回调：此时菜单已关闭、桌面已重绘，进入选区流程
TrayMenuScreenshotDeferred() {
    SelectRegionToCapture()
}

; 托盘「剪贴板」入口：与热键同一入口（历史列表浮窗）
TrayMenuOpenClipboard() {
    ClipboardListToggle()
}

; 托盘图标消息回调（wParam=图标ID，lParam=鼠标消息，msg=0x404，hwnd=脚本主窗口）
TrayIconMsg(wParam, lParam, msg, hwnd) {
    global LauncherEnabled
    ; 双击会连发两次 WM_LBUTTONUP：不加防抖就变成「打开→关闭」，看起来像没反应。
    ; 400ms 内的第二次抬起直接吞掉（第一次已经把启动器打开了）。
    static lastClickTick := 0
    if (lParam = 0x202) {  ; WM_LBUTTONUP：左键单击抬起
        now := A_TickCount
        if (now - lastClickTick < 400)
            return 1
        lastClickTick := now
        ; 与热键同一入口（已打开则关闭）；启动器被关掉时退回设置窗口，
        ; 否则单击会变成「点了没反应」
        if LauncherEnabled
            LauncherToggle()
        else
            OpenSettings()
        return 1  ; 返回非零阻止默认行为（单击不再弹出菜单）
    }
    if (lParam = 0x205) {  ; WM_RBUTTONUP：右键单击抬起 → 显式弹出原右键菜单
        A_TrayMenu.Show()  ; 注册 0x404 回调后默认菜单可能被抑制，显式弹出确保保留
        return 1
    }
    return 0  ; 其他托盘事件：放行默认行为
}

InitTrayMenu()

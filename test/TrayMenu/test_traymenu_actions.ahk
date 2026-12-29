; ==================================================================
; 托盘菜单动作测试：验证「启动器 / 截图 / 剪贴板」三项的构建、启用/禁用与入口路由
; 覆盖：
;   1) 菜单常驻项数（无更新 / 有更新）与条目存在性
;   2) 关闭对应功能时菜单项灰显、重开后恢复（设置页切换开关同步重建）
;   3) 点击「启动器」路由到 LauncherToggle
;   4) 点击「截图」延迟到菜单关闭后再路由到 SelectRegionToCapture（连点只触发一次）
;   5) 点击「剪贴板」路由到 ClipboardListToggle
; 无窗口、不注入键鼠：三个真实入口用桩函数替换，防止弹出全屏蒙版/浮窗
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\..\src\Config\Config.ahk"
#Include "..\..\src\Elevation\Elevation.ahk"   ; InitTrayMenu 读 IsElevated
#Include "..\..\src\TrayMenu\TrayMenu.ahk"

; ---- 桩：接管真实功能入口与 Updater / Settings 依赖 ----
tmLaunchCalls := 0
tmShotCalls := 0
tmClipCalls := 0
tmPending := false
tmHookFn := 0
TRAY_SHOT_DELAY_MS := 1  ; 测试期缩短菜单关闭延迟，仍走真实 SetTimer 路径

SelectRegionToCapture() {
    global tmShotCalls
    tmShotCalls += 1
}
ClipboardListToggle() {
    global tmClipCalls
    tmClipCalls += 1
}
OpenSettings() {
}
OpenSettingsPage(name) {
}
RestartScript() {
}
LauncherToggle() {
    global tmLaunchCalls
    tmLaunchCalls += 1
}
HasPendingUpdate() {
    global tmPending
    return tmPending
}
PendingUpdateField(name) {
    return "0.0.0"
}
RegisterUpdaterBadgeHook(fn) {
    global tmHookFn
    tmHookFn := fn
}

; ---- Win32 菜单查询（AHK v2 Menu 对象不暴露 Count / 启用态，走 Handle） ----
tmFindItem(hMenu, text) {
    count := DllCall("user32\GetMenuItemCount", "Ptr", hMenu, "Int")
    Loop count {
        pos := A_Index - 1
        buf := Buffer(512)
        DllCall("user32\GetMenuStringW", "Ptr", hMenu, "UInt", pos, "Ptr", buf, "Int", 256, "UInt", 0x400, "Int")
        if (StrGet(buf, "UTF-16") = text)
            return pos
    }
    return -1
}

tmItemEnabled(hMenu, pos) {
    state := DllCall("user32\GetMenuState", "Ptr", hMenu, "UInt", pos, "UInt", 0x400, "UInt")
    return (state & 0x3) = 0  ; MF_GRAYED(0x1) / MF_DISABLED(0x2) 均未置位
}

; 查询菜单项是否挂了图标（MENUITEMINFOW.hbmpItem，64 位偏移 72）
tmItemHasBitmap(hMenu, pos) {
    info := Buffer(80, 0)
    NumPut("UInt", 80, info, 0)
    NumPut("UInt", 0x80, info, 4)  ; MIIM_BITMAP
    if !DllCall("user32\GetMenuItemInfoW", "Ptr", hMenu, "UInt", pos, "Int", 1, "Ptr", info)
        return false
    return NumGet(info, 72, "Ptr") != 0
}

; 读取菜单项的 hbmpItem / dwItemData（需 MIIM_BITMAP | MIIM_DATA）
tmItemIconInfo(hMenu, pos, &hbmp, &data) {
    info := Buffer(80, 0)
    NumPut("UInt", 80, info, 0)
    NumPut("UInt", 0x80 | 0x20, info, 4)
    hbmp := 0, data := 0
    if !DllCall("user32\GetMenuItemInfoW", "Ptr", hMenu, "UInt", pos, "Int", 1, "Ptr", info)
        return false
    hbmp := NumGet(info, 72, "Ptr")
    data := NumGet(info, 48, "UPtr")
    return true
}

; 校验图标蒙版：全透明像素 RGB 必须为 0（否则菜单会把整块图标画成实心方块）
tmIconTransparentClean(id) {
    b64 := TrayMenuIconBgra(id)
    if (b64 = "")
        return false
    size := 0
    if !DllCall("crypt32\CryptStringToBinaryW", "wstr", b64, "uint", 0, "uint", 0x01
        , "ptr", 0, "uint*", &size, "ptr", 0, "ptr", 0)
        return false
    if (size != 1024)
        return false
    px := Buffer(size, 0)
    if !DllCall("crypt32\CryptStringToBinaryW", "wstr", b64, "uint", 0, "uint", 0x01
        , "ptr", px, "uint*", &size, "ptr", 0, "ptr", 0)
        return false
    Loop 256 {
        off := (A_Index - 1) * 4
        if (NumGet(px, off + 3, "UChar") = 0
            && (NumGet(px, off, "UChar") || NumGet(px, off + 1, "UChar") || NumGet(px, off + 2, "UChar")))
            return false
    }
    return true
}

tmResultFile := A_Temp "\_tmp_traymenu_actions.txt"
if FileExist(tmResultFile)
    try FileDelete(tmResultFile)

tmFail := 0
tmCheck(cond, msg) {
    global tmFail, tmResultFile
    try FileAppend((cond ? "PASS " : "FAIL ") msg "`n", tmResultFile, "UTF-8")
    if !cond
        tmFail += 1
}

; 轮询等待 SetTimer 回调，避免固定短 Sleep 在聚合负载下偶发超时误判
tmWaitShot(expected, maxMs := 1500) {
    global tmShotCalls
    t0 := A_TickCount
    while (tmShotCalls < expected && A_TickCount - t0 < maxMs)
        Sleep 20
    return tmShotCalls = expected
}

try {
    hMenu := A_TrayMenu.Handle
    ; 加载期 InitTrayMenu 已执行一次；无更新时：标题 + 分隔线 + 启动器 + 截图 + 剪贴板 + 分隔线 + 设置 + 重启 + 退出
    tmCheck(DllCall("user32\GetMenuItemCount", "Ptr", hMenu, "Int") = 9, "无更新时菜单项数应为 9")
    pLaunch := tmFindItem(hMenu, MENU_LAUNCHER)
    pShot := tmFindItem(hMenu, MENU_SCREENSHOT)
    pClip := tmFindItem(hMenu, MENU_CLIPBOARD)
    tmCheck(pLaunch >= 0, "菜单应包含「" MENU_LAUNCHER "」项")
    tmCheck(pShot >= 0, "菜单应包含「" MENU_SCREENSHOT "」项")
    tmCheck(pClip >= 0, "菜单应包含「" MENU_CLIPBOARD "」项")
    tmCheck(tmFindItem(hMenu, MENU_SETTINGS) >= 0, "菜单应保留「设置...」项")
    tmCheck(tmItemHasBitmap(hMenu, pLaunch), "「启动器」应带内嵌小图标")
    tmCheck(tmItemHasBitmap(hMenu, pShot), "「截图」应带内嵌小图标")
    tmCheck(tmItemHasBitmap(hMenu, pClip), "「剪贴板」应带内嵌小图标")
    tmCheck(!tmItemHasBitmap(hMenu, tmFindItem(hMenu, MENU_SETTINGS)), "「设置...」不应带图标")
    tmCheck(TrayMenuIconThemeColor() = 0x333333 || TrayMenuIconThemeColor() = 0xFFFFFF, "图标主题色应为深灰或白色")
    tmCheck(TrayMenuIconThemeColor() = (DllCall("user32\GetSysColor", "Int", 4, "UInt") > 0x808080 ? 0x333333 : 0xFFFFFF)
        , "图标主题色应按实际菜单背景色选取")
    tmCheck(TrayMenuIconDib("launcher", 0x333333) && TrayMenuIconDib("launcher", 0xFFFFFF)
        && TrayMenuIconDib("launcher", 0x333333) != TrayMenuIconDib("launcher", 0xFFFFFF)
        , "深浅主题色应生成各自独立的图标源位图")
    tmCheck(tmIconTransparentClean("launcher") && tmIconTransparentClean("screenshot")
        && tmIconTransparentClean("clipboard")
        , "三枚图标蒙版的全透明像素 RGB 应为 0（避免实心方块）")
    tmCheck(TrayMenuIconDib("launcher", 0x333333) && TrayMenuIconDib("screenshot", 0x333333)
        && TrayMenuIconDib("clipboard", 0x333333)
        , "三枚图标源位图应能成功创建")

    ; ---- 回调位图（HBMMENU_CALLBACK）与自绘消息 ----
    tmCheck(TrayMenuIconIndexOf(TRAY_MENU_ICON_MAGIC | 1) = 1
        && TrayMenuIconIndexOf(TRAY_MENU_ICON_MAGIC | 2) = 2
        && TrayMenuIconIndexOf(TRAY_MENU_ICON_MAGIC | 3) = 3
        && TrayMenuIconIndexOf(0) = 0
        && TrayMenuIconIndexOf(TRAY_MENU_ICON_MAGIC | 4) = 0
        && TrayMenuIconIndexOf(0x123400 | 1) = 0
        , "itemData 魔数应只认领本模块的 1..3 号图标")
    tmCheck(TrayMenuIconDib("launcher", 0x333333) = TrayMenuIconDib("launcher", 0x333333)
        , "同一主题色的图标源位图应命中缓存")
    for pair in [[pLaunch, 1], [pShot, 2], [pClip, 3]] {
        hbmp := 0, data := 0
        ok := tmItemIconInfo(hMenu, pair[1], &hbmp, &data)
        tmCheck(ok && hbmp = -1 && data = (TRAY_MENU_ICON_MAGIC | pair[2])
            , "三项菜单应挂 HBMMENU_CALLBACK 回调位图与对应序号（第 " pair[2] " 项）")
    }
    ; WM_MEASUREITEM：本模块项把图标槽宽设 16 并返回 1；别的项不动并返回 0
    mi := Buffer(32, 0)
    NumPut("UInt", 1, mi, 0)                     ; ODT_MENU
    NumPut("UInt", 16, mi, 8)
    NumPut("UInt", 0, mi, 12)                    ; itemWidth 起始 0
    NumPut("UInt", 20, mi, 16)                   ; 系统默认行高
    NumPut("UPtr", TRAY_MENU_ICON_MAGIC | 2, mi, 24)
    r := TrayMenuIconMeasureItem(0, mi, 0x2C, A_ScriptHwnd)
    tmCheck(r = 1 && NumGet(mi, 12, "UInt") = 16 && NumGet(mi, 16, "UInt") = 20
        , "WM_MEASUREITEM 应把图标槽宽设为 16 且保留系统行高")
    mi2 := Buffer(32, 0)
    NumPut("UInt", 1, mi2, 0)
    NumPut("UInt", 7, mi2, 12)
    NumPut("UInt", 20, mi2, 16)
    NumPut("UPtr", 0x123400 | 1, mi2, 24)
    r := TrayMenuIconMeasureItem(0, mi2, 0x2C, A_ScriptHwnd)
    tmCheck(r = 0 && NumGet(mi2, 12, "UInt") = 7
        , "WM_MEASUREITEM 不处理非本模块菜单项")
    di := Buffer(64, 0)
    NumPut("UInt", 1, di, 0)                     ; ODT_MENU
    NumPut("UPtr", 0x123400 | 1, di, 56)         ; 非本模块 itemData
    tmCheck(TrayMenuIconDrawItem(0, di, 0x2B, A_ScriptHwnd) = 0
        , "WM_DRAWITEM 不处理非本模块菜单项")

    ; ---- 功能开启时三项可用 ----
    LauncherEnabled := true
    ScreenshotEnabled := true
    ClipboardListEnabled := true
    TrayMenuRebuild()
    tmCheck(tmItemEnabled(hMenu, pLaunch), "启动器功能开启时菜单项应可用")
    tmCheck(tmItemEnabled(hMenu, pShot), "截图功能开启时菜单项应可用")
    tmCheck(tmItemEnabled(hMenu, pClip), "剪贴板功能开启时菜单项应可用")

    ; ---- 功能关闭：菜单仅灰显、不删项；重建后路由不变 ----
    LauncherEnabled := false
    ScreenshotEnabled := false
    ClipboardListEnabled := false
    TrayMenuRebuild()
    tmCheck(DllCall("user32\GetMenuItemCount", "Ptr", hMenu, "Int") = 9, "开关全关时仍保留 9 项（禁用而非隐藏）")
    tmCheck(!tmItemEnabled(hMenu, tmFindItem(hMenu, MENU_LAUNCHER)), "启动器功能关闭时菜单项应灰显")
    tmCheck(!tmItemEnabled(hMenu, tmFindItem(hMenu, MENU_SCREENSHOT)), "截图功能关闭时菜单项应灰显")
    tmCheck(!tmItemEnabled(hMenu, tmFindItem(hMenu, MENU_CLIPBOARD)), "剪贴板功能关闭时菜单项应灰显")
    tmCheck(tmItemEnabled(hMenu, tmFindItem(hMenu, MENU_SETTINGS)), "设置项不应受功能开关影响")

    tmLaunchCalls := 0
    tmShotCalls := 0
    tmClipCalls := 0
    TrayMenuOpenLauncher()
    TrayMenuOpenScreenshot()
    TrayMenuOpenClipboard()
    tmCheck(tmLaunchCalls = 1, "「启动器」应调用 LauncherToggle（实际 " tmLaunchCalls " 次）")
    tmCheck(tmShotCalls = 0, "「截图」应延迟到菜单关闭后再抓屏（不应立即触发）")
    tmCheck(tmClipCalls = 1, "「剪贴板」应调用 ClipboardListToggle（实际 " tmClipCalls " 次）")
    tmCheck(tmWaitShot(1), "延迟结束后「截图」应调用 SelectRegionToCapture（实际 " tmShotCalls " 次）")
    ; 连点只保留最后一次，避免叠加多次截图
    TrayMenuOpenScreenshot()
    TrayMenuOpenScreenshot()
    tmCheck(tmWaitShot(2), "连点两次「截图」只应触发一次（实际累计 " tmShotCalls " 次）")
    Sleep 100
    tmCheck(tmShotCalls = 2, "连点后不应有额外延迟触发（实际累计 " tmShotCalls " 次）")

    ; ---- 重新开启后恢复可用 ----
    LauncherEnabled := true
    ScreenshotEnabled := true
    ClipboardListEnabled := true
    TrayMenuRebuild()
    tmCheck(tmItemEnabled(hMenu, tmFindItem(hMenu, MENU_LAUNCHER)), "启动器功能重开后菜单项应恢复可用")
    tmCheck(tmItemEnabled(hMenu, tmFindItem(hMenu, MENU_SCREENSHOT)), "截图功能重开后菜单项应恢复可用")
    tmCheck(tmItemEnabled(hMenu, tmFindItem(hMenu, MENU_CLIPBOARD)), "剪贴板功能重开后菜单项应恢复可用")
    tmCheck(tmItemHasBitmap(hMenu, tmFindItem(hMenu, MENU_LAUNCHER)), "重建菜单后「启动器」图标应保留")
    tmCheck(tmItemHasBitmap(hMenu, tmFindItem(hMenu, MENU_SCREENSHOT)), "重建菜单后「截图」图标应保留")
    tmCheck(tmItemHasBitmap(hMenu, tmFindItem(hMenu, MENU_CLIPBOARD)), "重建菜单后「剪贴板」图标应保留")

    ; ---- 有更新时额外插入「有新版本」+ 分隔线 ----
    tmPending := true
    TrayMenuRebuild()
    tmCheck(DllCall("user32\GetMenuItemCount", "Ptr", hMenu, "Int") = 11, "有更新时菜单项数应为 11")
    tmPending := false
    TrayMenuRebuild()
} catch as err {
    tmCheck(false, "异常: " err.Message " @" err.File ":" err.Line)
}

try FileAppend("DONE failCount=" tmFail "`n", tmResultFile, "UTF-8")
ExitApp tmFail ? 1 : 0

; ==================================================================
; Screenshot 选区子模块：WindowFind（窗口拾取 + 可见边界）
;   拾取逻辑 2026-11 起改为「每会话枚举一次 + 候选链」，见 WindowList.ahk；
;   本文件只保留对外的两个入口：GetWindowRegionFromMouse（选区）与 GetWindowVisibleRect（可见边界）
; ==================================================================

; 取鼠标下的选区：候选链的当前层级（子窗口 / 窗口 / 显示器）
; 说明：窗口列表在会话开始枚举一次（WindowListRefresh，见 Select.ahk 的 _SelectionCreate），
;       这里是纯算术命中，不再每次位移 EnumWindows。
;       滚轮切层级后由 HoverLevelStep 复用同一套「取链 → 应用 → 移动覆盖层」流程。
GetWindowRegionFromMouse(region) {
    MouseGetPos &mx, &my
    WindowChainRefresh(mx, my)
    WindowChainApply(region, mx, my)
}

; 构造本次截图覆盖层（冻结层 + 蒙版 + 4 条边框 + 拦截层 + HUD/角标）的 hwnd 跳过集合
; 供 WindowListRefresh 在枚举阶段一次性排除，避免把自家覆盖层当成可吸附的窗口
_BuildOverlaySkipSet() {
    global ScreenshotMaskHwnds, ScreenshotSelHwnd, ScreenshotBorderHwnds, ScreenshotFreeze
    global SelectionHud, SelectionHandles
    skip := Map()
    for h in ScreenshotMaskHwnds
        skip[h] := true
    for h in ScreenshotBorderHwnds
        skip[h] := true
    skip[ScreenshotSelHwnd] := true
    if IsObject(ScreenshotFreeze)
        skip[ScreenshotFreeze.hwnd] := true
    ; HUD（徽标/坐标两个 Gui）与四角角标：悬停阶段虽未显示，仍统一登记，
    ; 避免以后调整显示时机时把自家窗口当成可吸附目标
    if IsObject(SelectionHud) {
        for key in ["badge", "main", "sub"]
            try skip[SelectionHud.%key%.Hwnd] := true
    }
    if IsObject(SelectionHandles) {
        for h in SelectionHandles
            try skip[h.Hwnd] := true
    }
    return skip
}

; 取窗口的「可见边界」：优先 DWM 扩展帧边界（DWMWA_EXTENDED_FRAME_BOUNDS，排除 Win10/11
; 不可见的调整边框与投影阴影，与 ShareX 取窗口区域的做法一致）；DWM 不可用、
; 查询失败或返回空矩形时回退 GetWindowRect（含不可见边框，行为与旧实现一致）。
; 返回 true=成功（l/t/r/b 为物理像素屏幕坐标，与截图线程 DPI 上下文一致）；false=窗口已失效。
GetWindowVisibleRect(hwnd, &l, &t, &r, &b) {
    static DWMWA_EXTENDED_FRAME_BOUNDS := 9
    rect := Buffer(16)
    hr := 0
    try hr := DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd
        , "UInt", DWMWA_EXTENDED_FRAME_BOUNDS, "Ptr", rect.Ptr, "UInt", rect.Size, "Int")
    if (hr = 0) {
        l := NumGet(rect, 0, "Int"), t := NumGet(rect, 4, "Int")
        r := NumGet(rect, 8, "Int"), b := NumGet(rect, 12, "Int")
        if (r > l && b > t)
            return true
    }
    if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rect.Ptr)
        return false
    l := NumGet(rect, 0, "Int"), t := NumGet(rect, 4, "Int")
    r := NumGet(rect, 8, "Int"), b := NumGet(rect, 12, "Int")
    return (r > l && b > t)
}

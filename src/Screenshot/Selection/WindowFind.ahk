; ==================================================================
; Screenshot 选区子模块：WindowFind（由 Screenshot.ahk 机械拆分，仅搬运、逻辑不变）
; ==================================================================

; 获取鼠标下的窗口区域（跳过蒙版/边框/拦截层；桌面则返回整个显示器）
GetWindowRegionFromMouse(region) {
    global ScreenshotMaskHwnds, ScreenshotSelHwnd, ScreenshotBorderHwnds, ScreenshotFreeze
    MouseGetPos &mx, &my, &overWin, , 2
    ; 蒙版/边框/拦截层置顶会挡住鼠标检测，命中它们时改为取 z-order 下层的真实窗口
    if (overWin = ScreenshotSelHwnd) {
        overWin := GetWindowBelowPoint(mx, my, _BuildOverlaySkipSet())
    } else {
        for h in ScreenshotMaskHwnds {
            if (overWin = h) {
                overWin := GetWindowBelowPoint(mx, my, _BuildOverlaySkipSet())
                break
            }
        }
        if overWin {
            for h in ScreenshotBorderHwnds {
                if (overWin = h) {
                    overWin := GetWindowBelowPoint(mx, my, _BuildOverlaySkipSet())
                    break
                }
            }
        }
    }
    ; 冻结层理论上被蒙版/拦截层完全遮住，不会成为光标下的窗口；仍统一跳过，
    ; 避免以后调整覆盖层层级后把快照窗口当成「目标窗口」
    if (overWin && IsObject(ScreenshotFreeze) && overWin = ScreenshotFreeze.hwnd)
        overWin := GetWindowBelowPoint(mx, my, _BuildOverlaySkipSet())
    if overWin {
        ; overWin 来自刚枚举的窗口，仍可能在枚举与查询之间消失（AHK v2 抛 TargetError，
        ; 而本函数跑在 10ms 悬停定时器里）→ 兜底按「非桌面」处理，不中断截图会话
        cls := ""
        try cls := WinGetClass("ahk_id " overWin)
        if (cls = "WorkerW" || cls = "Progman")
            overWin := 0  ; 桌面
    }
    if overWin {
        region.SetWinID(overWin)
    } else {
        idx := MonitorIndexAt(mx, my)
        MonitorGet(idx, &ml, &mt, &mr, &mb)
        region.SetRegionByPos(ml, mt, mr, mb)
    }
}

; 构造本次截图覆盖层（冻结层 + 蒙版 + 边框 4 条 + 拦截层）的 hwnd 跳过集合
_BuildOverlaySkipSet() {
    global ScreenshotMaskHwnds, ScreenshotSelHwnd, ScreenshotBorderHwnds, ScreenshotFreeze
    skip := Map()
    for h in ScreenshotMaskHwnds
        skip[h] := true
    for h in ScreenshotBorderHwnds
        skip[h] := true
    skip[ScreenshotSelHwnd] := true
    if IsObject(ScreenshotFreeze)
        skip[ScreenshotFreeze.hwnd] := true
    return skip
}

; 屏幕坐标下最顶层的真实窗口（跳过蒙版/边框/拦截层，按 z-order 从上往下找矩形包含该点的可见顶层窗口）
; 说明：GetWindow 的 GW_HWNDNEXT 只遍历同类型窗口，置顶链末尾返回 NULL 无法进入普通窗口，
;       因此改用 EnumWindows 枚举全部顶层窗口（按 z-order 从上到下回调），命中即返回。
; 性能：本函数在选区悬停路径被 10ms 定时器反复调用，改为回调只创建一次复用
;       （原实现每次 CallbackCreate/CallbackFree 一个闭包机器码 thunk）；查询上下文经模块级全局传递。
GetWindowBelowPoint(mx, my, skipSet) {
    global _GFP_mx, _GFP_my, _GFP_skip, _GFP_found
    _GFP_mx := mx, _GFP_my := my, _GFP_skip := skipSet, _GFP_found := 0
    DllCall("EnumWindows", "Ptr", _GetWindowBelowPointCb(), "Ptr", 0)
    return _GFP_found
}

; 复用同一个枚举回调（首次调用时创建，进程内不再释放）
_GetWindowBelowPointCb() {
    static cb := 0
    if !cb
        cb := CallbackCreate(_EnumWinFn)
    return cb
}

; EnumWindows 回调：命中第一个（z-order 最上）矩形包含该点且非跳过的可见窗口后停止枚举
_EnumWinFn(h) {
    global _GFP_mx, _GFP_my, _GFP_skip, _GFP_found
    static r := Buffer(16)
    if _GFP_skip.Has(h)
        return true
    if !DllCall("IsWindowVisible", "Ptr", h)
        return true
    if !DllCall("GetWindowRect", "Ptr", h, "Ptr", r.Ptr)
        return true
    l := NumGet(r, 0, "Int"), t := NumGet(r, 4, "Int")
    rt := NumGet(r, 8, "Int"), b := NumGet(r, 12, "Int")
    if (_GFP_mx >= l && _GFP_mx < rt && _GFP_my >= t && _GFP_my < b) {
        ; GetWindowRect 含 Win10/11 不可见的调整边框与投影（比可见窗口外扩约 7~8px），
        ; 命中后再按可见边界（DWM 扩展帧边界）确认，避免悬停在窗口外沿的不可见边框上误选中
        if GetWindowVisibleRect(h, &vl, &vt, &vr, &vb)
            && _GFP_mx >= vl && _GFP_mx < vr && _GFP_my >= vt && _GFP_my < vb {
            _GFP_found := h
            return false  ; 停止枚举
        }
    }
    return true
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

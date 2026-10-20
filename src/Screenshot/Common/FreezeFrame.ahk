; ==================================================================
; 截图冻结帧（ShareX 式「按下截图键即定格画面」）
;
; 机制：按下截图热键的瞬间抓取整个虚拟桌面位图，再铺到一个无边框全屏分层窗口上；
;       选区蒙版/边框/拦截层都在这张静态图之上工作，因此用户看到的是「定格的瞬间」，
;       而不是实时桌面。最终截图直接从这张快照裁剪，保证所见即所得。
;
; 与实时画面模式的差异：
;   - 好处：右键菜单、tooltip、视频帧等按下热键时存在的内容不会在选区过程中消失；
;   - 代价：快照占用内存（32 位位图：虚拟桌面宽 × 高 × 4 字节），且选区期间桌面不刷新。
;
; 生命周期：
;   FreezeFrameBegin（热键入口）→ 选区流程 → CaptureRegion 从快照裁剪
;   → FreezeFrameEnd（确认/取消后立即恢复实时画面）
;   保存对话框期间由 ConfirmSelectionSave 暂时隐藏，取消保存再恢复。
;
; 依赖：Config.ahk（内置开关 SCREENSHOT_FREEZE）、Gdip 库、Overlay.ahk（GetAllMonitorsBounds /
;       LayeredWindowFromBitmap）
; ==================================================================

; 当前冻结帧会话：{gui, hwnd, pBmp, x, y, w, h}；无冻结时为 0
global ScreenshotFreeze := 0

; ------------------------------------------------------------------
; 开始冻结：抓取整个虚拟桌面并铺满屏幕
; 返回 true=冻结已生效；false=未开启或抓取/呈现失败（调用方按实时画面继续，不报错）
; ------------------------------------------------------------------
FreezeFrameBegin() {
    global SCREENSHOT_FREEZE, ScreenshotFreeze
    FreezeFrameEnd()  ; 幂等：先清理上一次会话的异常残留
    if !SCREENSHOT_FREEZE
        return false
    GetAllMonitorsBounds(&vx, &vy, &vw, &vh)
    if (vw < 1 || vh < 1)
        return false
    ; CAPTUREBLT：把分层窗口（输入指示器等）一并纳入快照，与现有实时抓屏保持一致
    pBmp := Gdip_BitmapFromScreen(vx "|" vy "|" vw "|" vh, 0x40CC0020)
    if (!pBmp || pBmp = -1)
        return false
    ; +E0x80000(WS_EX_LAYERED)：整张快照一次呈现，避免普通窗口逐块重绘的闪烁；
    ; +E0x08000000(WS_EX_NOACTIVATE)：不抢焦点（否则会关闭右键菜单、改变前台窗口）；
    ; +ToolWindow：不进 Alt+Tab
    g := Gui("-Caption +ToolWindow +AlwaysOnTop -DPIScale +E0x08000000 +E0x80000")
    try {
        g.Show("NA x" vx " y" vy " w" vw " h" vh)
        if !LayeredWindowFromBitmap(g.Hwnd, pBmp) {
            g.Destroy()
            Gdip_DisposeImage(pBmp)
            return false
        }
    } catch {
        ; 分层窗口创建/呈现失败：释放位图并退回实时画面，绝不让截图功能整体不可用
        try g.Destroy()
        Gdip_DisposeImage(pBmp)
        return false
    }
    ScreenshotFreeze := {gui: g, hwnd: g.Hwnd, pBmp: pBmp, x: vx, y: vy, w: vw, h: vh}
    return true
}

; ------------------------------------------------------------------
; 结束冻结：销毁窗口并释放快照（幂等）
; 调用后 CaptureRegion 自动回落到实时抓屏
; ------------------------------------------------------------------
FreezeFrameEnd() {
    global ScreenshotFreeze
    if !IsObject(ScreenshotFreeze)
        return
    s := ScreenshotFreeze
    ScreenshotFreeze := 0
    ; 先释放位图再销毁窗口：窗口不再重绘（静态图、无动画），不会与销毁流程互等
    if s.pBmp
        try Gdip_DisposeImage(s.pBmp)
    try s.gui.Destroy()
}

; ------------------------------------------------------------------
; 暂时隐藏冻结层（保存对话框等需要用户看到实时桌面的场景）
; ------------------------------------------------------------------
FreezeFrameHide() {
    global ScreenshotFreeze
    if IsObject(ScreenshotFreeze)
        try ScreenshotFreeze.gui.Hide()
}

; ------------------------------------------------------------------
; 重新显示冻结层；belowHwnd 为选区蒙版窗口时，把冻结层压到蒙版之下
; （Show 会把置顶窗口提到置顶组最前，必须显式压回蒙版下方，否则蒙版挖洞会失效）
; ------------------------------------------------------------------
FreezeFrameShow(belowHwnd := 0) {
    global ScreenshotFreeze
    if !IsObject(ScreenshotFreeze)
        return
    try ScreenshotFreeze.gui.Show("NA")
    if belowHwnd
        ; SetWindowPos 的 hWndInsertAfter 传蒙版句柄：冻结层保持置顶，只排到蒙版之后
        DllCall("SetWindowPos", "Ptr", ScreenshotFreeze.hwnd, "Ptr", belowHwnd
            , "Int", 0, "Int", 0, "Int", 0, "Int", 0
            , "UInt", 0x0013)  ; SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE
}

; ------------------------------------------------------------------
; 从冻结快照裁剪选区，返回 GDI+ bitmap（调用方负责释放）；无冻结/裁剪失败返回 0
; 区域与虚拟桌面求交后再裁：选区越界时返回交集（不返回 0，避免整次截图失败）
; ------------------------------------------------------------------
FreezeFrameCrop(region) {
    global ScreenshotFreeze
    if !IsObject(ScreenshotFreeze) || !ScreenshotFreeze.pBmp
        return 0
    region.GetRegionRect(&x, &y, &w, &h)
    if (w < 1 || h < 1)
        return 0
    x0 := Max(x, ScreenshotFreeze.x)
    y0 := Max(y, ScreenshotFreeze.y)
    x1 := Min(x + w, ScreenshotFreeze.x + ScreenshotFreeze.w)
    y1 := Min(y + h, ScreenshotFreeze.y + ScreenshotFreeze.h)
    if (x1 <= x0 || y1 <= y0)
        return 0
    return Gdip_CloneBitmapArea(ScreenshotFreeze.pBmp
        , x0 - ScreenshotFreeze.x, y0 - ScreenshotFreeze.y, x1 - x0, y1 - y0)
}

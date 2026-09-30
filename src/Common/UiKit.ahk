; ==================================================================
; 通用窗口消息小工具（截图工具栏 / 剪贴板列表浮窗 共用）
;   - CursorPos       ：取当前光标屏幕坐标（GetCursorPos 一行封装）
;   - TrackMouseLeave ：预约 WM_MOUSELEAVE（TRACKMOUSEEVENT 结构体填充 + TrackMouseEvent）
; 为什么只共享这两层、而不共享「悬停」整体：
;   两边的悬停**机制**本就不同 —— 截图工具栏按缓存矩形做命中测试、只改单个控件的底色
;   （ToolbarUI.ahk ToolbarHoverState.HitTestAndRefresh），剪贴板浮窗按消息自带的控件 hwnd
;   反查行槽位、整行重绘（ListUI.ahk ClipListOnMouseMove），且窗口生命周期也不同（工具栏
;   常驻注册 OnMessage，浮窗按会话装卸）。硬抽一个通用悬停框架只会把两边都改成四不像；
;   真正逐字相同、又与本模块无关的只有下面这两个消息层手法，故只共享到这一层。
; 放在 src\Common\ 而非某个业务模块下：跨模块共用，不应挂在某个业务模块下（同 Monitor.ahk）。
; 仅依赖 AHK 内置 DllCall，无其它模块依赖。
; ==================================================================

; 取当前光标的屏幕坐标（物理像素），返回是否取到（取不到时不动 &x / &y）。
; 参数用 &out 与 MonitorGetWorkArea 风格保持一致。
; 为什么不用 MouseGetPos：它受全局 CoordMode 影响，而 CoordMode "Mouse","Screen" 是
;   Indicator 模块设的副作用，调用方不该依赖别处的设置（ListUI.ahk 曾有同样注释）。
CursorPos(&x, &y) {
    pt := Buffer(8, 0)
    if !DllCall("GetCursorPos", "ptr", pt)
        return false
    x := NumGet(pt, 0, "Int"), y := NumGet(pt, 4, "Int")
    return true
}

; 让系统在鼠标移出 hwnd 时补发一条 WM_MOUSELEAVE(0x2A3)。
; 为什么需要：光标一移出窗口，鼠标消息就全归别的窗口，窗口再也等不到「清除悬停」那一拍 ——
;   不做这件事，最后划过的那一处高亮会一直留在屏幕上。
; ⚠️ TRACKMOUSEEVENT 的 cbSize 必须按目标架构给（含 DWORD 后的对齐填充：x64 = 24、x86 = 16），
;   给错结构大小会被直接拒绝，表现为「预约了却从不来消息」。
; ⚠️ 一次预约只管一次移出：每次 WM_MOUSEMOVE 都要重新预约。
; 预约失败（极罕见）只应表现为收不到 WM_MOUSELEAVE，不该把悬停本身一起拖垮，故吞掉异常并返回 0。
TrackMouseLeave(hwnd) {
    static TME_LEAVE := 0x00000002
    static size := A_PtrSize = 8 ? 24 : 16
    tme := Buffer(size, 0)
    NumPut("uint", size, tme, 0)        ; cbSize
    NumPut("uint", TME_LEAVE, tme, 4)   ; dwFlags（hoverTime 保持 0：不关心悬停超时）
    NumPut("ptr", hwnd, tme, 8)         ; hwndTrack
    try
        return DllCall("TrackMouseEvent", "ptr", tme)
    catch
        return 0
}

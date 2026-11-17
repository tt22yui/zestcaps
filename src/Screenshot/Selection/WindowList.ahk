; ==================================================================
; 选区窗口列表：每会话枚举一次，悬停只做算术
;
; 为什么要有这个文件：
;   1) 原实现每次鼠标位移都 EnumWindows 一遍（每个窗口一次 AHK 解释器回调），
;      开销正好压在拖框最需要跟手的时候；
;   2) 没有过滤「看不见的窗口」，会吸附到别的工具的全屏穿透层、全透明分层窗口、
;      被切走的虚拟桌面窗口上 —— 高亮框出现在一片空处，看起来像程序出错。
;
; 做法（参考 sniplite 的 enum_cb / collect_windows / update_chain，MIT）：
;   - 会话开始 EnumWindows 一次，按 z-order（顶→底）缓存窗口的「可见边界」；
;   - 悬停 = 数组里做矩形包含判断（纯算术，零系统调用）；
;   - 命中的窗口再枚举一次子窗口（窗口变了才重枚举），把包含光标的子窗口按面积
;     从小到大排成候选链，末尾接显示器；滚轮在链上游走，可精确选到按钮/输入框这类小块。
;
; 缓存只在会话开始建一次：选区期间新弹出的窗口选不到（可接受），已关闭的窗口由
; RegionSetting.check_win_id 回退兜底，不会画出错误选区。
; ==================================================================

; 顶层窗口列表：[{hwnd, l, t, r, b}]，z-order 从顶到底
global WindowList := []
; 本次会话要跳过的自家覆盖层（蒙版/边框/拦截层/冻结帧/HUD/角标）hwnd -> true
global WindowListSkip := Map()
; 枚举过程中的临时容器（回调里累积，结束后转交 WindowList）
global _WinEnumList := []

; 候选链：[{hwnd, area}]，最小（最深层子窗口）→ 顶层窗口 → 显示器（hwnd=0）
; 默认层级停在「顶层窗口」那一项（见 WindowChainRefresh），滚轮向上才进到子控件
global WindowChain := [{hwnd: 0, area: 0}]
global WindowChainLevel := 1
global WindowChainTop := 0
; 当前顶层窗口的子窗口矩形：hwnd -> [l, t, r, b]
global WindowChildRects := Map()

; 子窗口枚举上限：Chromium 这类窗口子窗口很多，够用即可，防止极端情况下枚举过久
global WINDOW_CHILD_MAX := 300

; ------------------------------------------------------------------
; 会话开始枚举一次顶层窗口。skipMap：自家覆盖层 hwnd 集合（Map），命中的一律跳过
; ------------------------------------------------------------------
WindowListRefresh(skipMap := 0) {
    global WindowList, WindowListSkip, _WinEnumList, WindowChainTop
    WindowListSkip := (skipMap = 0) ? Map() : skipMap
    _WinEnumList := []
    try DllCall("EnumWindows", "Ptr", _WinEnumCb(), "Ptr", 0)
    WindowList := _WinEnumList
    _WinEnumList := 0
    WindowChainTop := 0
}

; EnumWindows 回调复用（首次调用创建，进程内不再释放）
_WinEnumCb() {
    static cb := 0
    if !cb
        cb := CallbackCreate(_WinEnumFn)
    return cb
}

; EnumWindows 回调：筛掉不该吸附的窗口，其余连同可见边界按 z-order 收进列表
_WinEnumFn(hwnd) {
    global WindowListSkip, _WinEnumList
    ; 自己的覆盖层（蒙版/边框/拦截层/冻结帧/HUD/角标）
    if WindowListSkip.Has(hwnd)
        return true
    if !DllCall("IsWindowVisible", "Ptr", hwnd)
        return true
    if DllCall("IsIconic", "Ptr", hwnd)
        return true
    ex := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -20, "Int")   ; GWL_EXSTYLE
    ; WS_EX_TRANSPARENT：点击穿透层（别的截图工具的蒙版就长这样）
    if (ex & 0x20)
        return true
    ; WS_EX_LAYERED + LWA_ALPHA + alpha=0：全透明窗口，屏幕上什么都没有
    if (ex & 0x80000) {
        crKey := 0, alphaBuf := Buffer(4, 0), flags := 0
        got := DllCall("GetLayeredWindowAttributes", "Ptr", hwnd, "UInt*", &crKey, "Ptr", alphaBuf, "UInt*", &flags)
        if (got && (flags & 0x2) && (NumGet(alphaBuf, 0, "UChar") = 0))
            return true
    }
    ; DWMWA_CLOAKED(14)：被 DWM 摘掉的窗口（切走的虚拟桌面、挂起的 UWP）
    cloaked := 0
    if !DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4) && cloaked
        return true
    ; 桌面（Progman/WorkerW）不参与吸附，候选链末尾的「显示器」负责兜底
    nameBuf := Buffer(64, 0)
    if DllCall("GetClassNameW", "Ptr", hwnd, "Ptr", nameBuf, "Int", 32) {
        cls := StrGet(nameBuf, "UTF-16")
        if (cls = "Progman" || cls = "WorkerW")
            return true
    }
    ; 可见边界（DWM 扩展帧，排除 Win10/11 不可见的调整边框与投影）
    if !GetWindowVisibleRect(hwnd, &l, &t, &r, &b)
        return true
    if (r <= l || b <= t)
        return true
    _WinEnumList.Push({hwnd: hwnd, l: l, t: t, r: r, b: b})
    return true
}

; ------------------------------------------------------------------
; 光标下的顶层窗口（z-order 顶到底，第一个命中的即最顶层）；无命中返回 0
; ------------------------------------------------------------------
WindowHitTest(mx, my) {
    global WindowList
    for w in WindowList {
        if (mx >= w.l && mx < w.r && my >= w.t && my < w.b)
            return w
    }
    return 0
}

; ------------------------------------------------------------------
; 子窗口缓存：只在命中的顶层窗口变化时重枚举（EnumChildWindows 递归含所有后代）
; ------------------------------------------------------------------
WindowChildrenReload(top) {
    global WindowChildRects
    WindowChildRects := Map()
    try DllCall("EnumChildWindows", "Ptr", top, "Ptr", _WinChildCb(), "Ptr", 0)
}

_WinChildCb() {
    static cb := 0
    if !cb
        cb := CallbackCreate(_WinChildFn)
    return cb
}

; 子窗口回调：只要可见、非穿透、有正面积的后代；超过上限就停止枚举
_WinChildFn(hwnd) {
    global WindowChildRects, WINDOW_CHILD_MAX
    if (WindowChildRects.Count >= WINDOW_CHILD_MAX)
        return false
    if !DllCall("IsWindowVisible", "Ptr", hwnd)
        return true
    ex := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -20, "Int")
    if (ex & 0x20)
        return true
    r := Buffer(16, 0)
    if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", r.Ptr)
        return true
    l := NumGet(r, 0, "Int"), t := NumGet(r, 4, "Int")
    rr := NumGet(r, 8, "Int"), bb := NumGet(r, 12, "Int")
    if (rr <= l || bb <= t)
        return true
    WindowChildRects[hwnd] := [l, t, rr, bb]
    return true
}

; ------------------------------------------------------------------
; 按光标重建候选链（顶层窗口变了才重枚举子窗口；换窗口才回到「整个窗口」层）
; ------------------------------------------------------------------
WindowChainRefresh(mx, my) {
    global WindowChain, WindowChainLevel, WindowChainTop
    global WindowChildRects
    resetLevel := false
    w := WindowHitTest(mx, my)
    if !w {
        WindowChain := [{hwnd: 0, area: 0}]
        WindowChainTop := 0
        WindowChainLevel := 1
        return
    }
    if (w.hwnd != WindowChainTop) {
        WindowChildrenReload(w.hwnd)
        WindowChainTop := w.hwnd
        resetLevel := true
    }
    ; 命中光标的子窗口（面积小的排前面 = 层级更深）
    hits := []
    for h, rc in WindowChildRects {
        if (mx >= rc[1] && mx < rc[3] && my >= rc[2] && my < rc[4])
            hits.Push({hwnd: h, area: (rc[3] - rc[1]) * (rc[4] - rc[2])})
    }
    ; 插入排序：子窗口命中数很少（通常 < 3），比 Sort 回调省
    i := 2
    while (i <= hits.Length) {
        j := i, cur := hits[i]
        while (j > 1 && hits[j - 1].area > cur.area) {
            hits[j] := hits[j - 1]
            j--
        }
        hits[j] := cur
        i++
    }
    ; 末尾接顶层窗口与显示器
    nkid := hits.Length
    hits.Push({hwnd: w.hwnd, area: (w.r - w.l) * (w.b - w.t)})
    hits.Push({hwnd: 0, area: 0})
    ; 层级策略：换到另一个窗口 → 回到「整个窗口」这一层（= 子控件数 + 1）；
    ; 同一窗口内移动 → 保留用户滚轮选出的层级，只做越界钳制（与 sniplite 的
    ; CLAMPI(level, 0, nchain-1) 同思路：滚到子控件后换一处继续选，不必重新滚）。
    ; 默认停在窗口而不是最深子控件：与既有「单击窗口截图」的手感一致，
    ; 子控件是滚轮滚出来的精细档，不该成为默认。
    WindowChain := hits
    if resetLevel
        WindowChainLevel := nkid + 1
    WindowChainLevel := Max(1, Min(WindowChainLevel, WindowChain.Length))
}

; ------------------------------------------------------------------
; 滚轮切层级：d<0 往更深（更小的子窗口），d>0 往更外（父窗口/显示器）
; 返回 true 表示层级确实变了
; ------------------------------------------------------------------
WindowChainStep(d) {
    global WindowChain, WindowChainLevel
    lv := WindowChainLevel + (d < 0 ? -1 : 1)
    lv := Max(1, Min(lv, WindowChain.Length))
    if (lv = WindowChainLevel)
        return false
    WindowChainLevel := lv
    return true
}

; ------------------------------------------------------------------
; 把候选链当前层级写进选区对象；显示器项（hwnd=0）回落到光标所在显示器
; ------------------------------------------------------------------
WindowChainApply(region, mx, my) {
    global WindowChain, WindowChainLevel
    e := (WindowChainLevel >= 1 && WindowChainLevel <= WindowChain.Length) ? WindowChain[WindowChainLevel] : 0
    if (!e || !e.hwnd) {
        idx := MonitorIndexAt(mx, my)
        MonitorGet(idx, &ml, &mt, &mr, &mb)
        region.SetRegionByPos(ml, mt, mr, mb)
        return
    }
    region.SetWinID(e.hwnd)
}

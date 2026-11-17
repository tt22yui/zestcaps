; ==================================================================
; GUI 回归：选区窗口列表（缓存 + 过滤 + 候选链）
;
; 为什么需要：2026-11 把「每次鼠标位移都 EnumWindows」改成「每会话枚举一次 + 候选链」，
;   同时补了三条过滤（穿透层 / 全透明分层窗口 / 被 DWM cloaked）。这两件事错了不会报错，
;   只会表现为「高亮框吸附到一片空处」或「拖框时发涩」——肉眼很难稳定复现。
;   本用例把每条规则钉成断言：全部窗口放在 x-3000 的离屏区，屏幕上不出现任何东西，
;   也不注入键鼠（坐标由 GetPos 现算，不依赖光标位置）。
;
; 断言：
;   1) 普通窗口进列表；WS_EX_TRANSPARENT 穿透层、LWA_ALPHA=0 的全透明分层窗口不进列表
;   2) 悬停命中取 z-order 最上者（同样点压在两个窗口上时返回被置于顶层那个）
;   3) 候选链 = 子控件 → 顶层窗口 → 显示器，层级切换在两端不越界
;   4) 应用层级：窗口项写入 win_id，显示器项回落到光标所在显示器矩形
;   5) 命中耗时：纯算术，单次 < 0.5ms（原实现每次都要枚举全部顶层窗口）
;
; 看门狗 8 秒；结果写 %TEMP%\_tmp_window_list.txt（运行方读取）
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 独立加载 Screenshot 模块链时跨模块全局静态误报，按项目约定屏蔽

resultFile := A_Temp "\_tmp_window_list.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Screenshot\Screenshot.ahk"

fails := 0
Check(name, ok, detail := "") {
    global resultFile, fails
    if !ok
        fails++
    line := (ok ? "PASS " : "FAIL ") name (detail != "" ? " :: " detail : "") "`n"
    try FileAppend line, resultFile
    try FileAppend line, "*"
}

SetTimer Watchdog, -8000
Watchdog() {
    global resultFile, gA, gB, gC, gD
    for g in [gA, gB, gC, gD]
        try g.Destroy()
    try FileAppend "TIMEOUT 看门狗触发`n", resultFile
    try FileAppend "TIMEOUT 看门狗触发`n", "*"
    ExitApp 1
}

; ------------------------------------------------------------------
; 测试窗口（全部离屏）
;   gA：普通窗口（参照物）
;   gB：普通窗口 + 一个 Button 子控件（压在 gA 上，用来测 z-order 与候选链）
;   gC：WS_EX_TRANSPARENT 穿透层（别的截图工具的蒙版就长这样）
;   gD：分层窗口 + 全透明（alpha=0）
; ------------------------------------------------------------------
global gA := 0, gB := 0, gC := 0, gD := 0
gA := Gui("-Caption +ToolWindow")
gA.BackColor := "112233"
gA.Show("NA x-3000 y-3000 w200 h120")

gB := Gui("-Caption +ToolWindow")
gB.BackColor := "445566"
gBtn := gB.Add("Button", "x40 y30 w80 h30", "child")
gB.Show("NA x-2900 y-2960 w200 h120")

gC := Gui("-Caption +ToolWindow +E0x20")     ; WS_EX_TRANSPARENT
gC.BackColor := "778899"
gC.Show("NA x-2900 y-2940 w200 h100")

gD := Gui("-Caption +ToolWindow +E0x80000")  ; WS_EX_LAYERED
gD.BackColor := "99AABB"
gD.Show("NA x-2940 y-2980 w200 h100")
try WinSetTransparent 0, gD

Sleep 250   ; 等窗口句柄/位置落定

; 让 gB 处于普通窗口组最前（不激活、不抢焦点）
DllCall("SetWindowPos", "Ptr", gB.Hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)

; ------------------------------------------------------------------
; 1) 过滤规则
; ------------------------------------------------------------------
WindowListRefresh()
hasA := HasWindow(gA.Hwnd)
hasB := HasWindow(gB.Hwnd)
hasC := HasWindow(gC.Hwnd)
hasD := HasWindow(gD.Hwnd)
Check("list-normal", hasA && hasB, Format("A={} B={}", hasA, hasB))
Check("list-skip-transparent", !hasC, hasC ? "穿透层被收进列表" : "")
Check("list-skip-alpha0", !hasD, hasD ? "全透明分层窗口被收进列表" : "")

; ------------------------------------------------------------------
; 2) 命中 z-order
; ------------------------------------------------------------------
hitOverlap := WindowHitTest(-2890, -2950)   ; 同时落在 gA / gB 上
hitOnlyA := WindowHitTest(-2990, -2990)     ; 只落在 gA 上
Check("hit-topmost", IsObject(hitOverlap) && hitOverlap.hwnd = gB.Hwnd
    , IsObject(hitOverlap) ? Format("命中 0x{:X}，期望 gB 0x{:X}", hitOverlap.hwnd, gB.Hwnd) : "无命中")
Check("hit-exclusive", IsObject(hitOnlyA) && hitOnlyA.hwnd = gA.Hwnd, "")

; ------------------------------------------------------------------
; 3) 候选链：子控件 → 顶层窗口 → 显示器
; ------------------------------------------------------------------
gB.GetPos(&bx, &by)
gBtn.GetPos(&cx, &cy, &cw, &ch)
px := bx + cx + cw // 2, py := by + cy + ch // 2   ; 子控件中心（屏幕坐标）
WindowChainRefresh(px, py)
n := WindowChain.Length
Check("chain-len", n >= 3, Format("链长 {}", n))
Check("chain-deepest-is-child", n >= 3 && WindowChain[1].hwnd = gBtn.Hwnd
    , n >= 1 ? Format("最深层 0x{:X}，期望控件 0x{:X}", WindowChain[1].hwnd, gBtn.Hwnd) : "空链")
Check("chain-has-top", HasChainHwnd(gB.Hwnd), "")
Check("chain-ends-monitor", WindowChain[n].hwnd = 0, Format("末项 hwnd={}", WindowChain[n].hwnd))
; 默认层级 = 整个窗口（子控件数 + 1）：与既有「单击窗口截图」的手感一致
Check("level-default-window", WindowChainLevel = n - 1 && WindowChain[WindowChainLevel].hwnd = gB.Hwnd
    , Format("level={}/{}，hwnd=0x{:X}", WindowChainLevel, n, WindowChain[WindowChainLevel].hwnd))

; ------------------------------------------------------------------
; 4) 滚轮切层级：向上收到子控件，向下放大到显示器，两端不越界
; ------------------------------------------------------------------
stepIn := WindowChainStep(-1)
Check("step-deeper", stepIn && WindowChainLevel = 1 && WindowChain[1].hwnd = gBtn.Hwnd
    , Format("level={}", WindowChainLevel))
Check("step-clamp-deep", !WindowChainStep(-1), "")
while WindowChainStep(1) {
    ; 一直放大到显示器项（空循环体：靠条件推进层级）
}
Check("step-to-monitor", WindowChainLevel = WindowChain.Length && WindowChain[WindowChainLevel].hwnd = 0
    , Format("level={}/{}", WindowChainLevel, WindowChain.Length))
Check("step-clamp-outer", !WindowChainStep(1), "")

; ------------------------------------------------------------------
; 5) 应用层级
; ------------------------------------------------------------------
rs := RegionSetting()
WindowChainLevel := WindowChain.Length - 1   ; 停在「整个窗口」这一层
WindowChainApply(rs, px, py)
Check("apply-window", rs.win_id = gB.Hwnd, Format("win_id=0x{:X}", rs.win_id))

WindowChain := [{hwnd: 0, area: 0}]
WindowChainLevel := 1
MonitorGet(1, &m1l, &m1t, &m1r, &m1b)
WindowChainApply(rs, m1l + 10, m1t + 10)
sameRect := (rs.left = m1l && rs.top = m1t && rs.right = m1r && rs.bottom = m1b)
Check("apply-monitor", sameRect, Format("选区 {}x{}，显示器 {}x{}", rs.right - rs.left, rs.bottom - rs.top, m1r - m1l, m1b - m1t))

; ------------------------------------------------------------------
; 6) 命中耗时（纯算术）：20000 次取平均
; ------------------------------------------------------------------
t0 := A_TickCount
Loop 20000
    WindowHitTest(-2890, -2950)
dt := A_TickCount - t0
avg := dt / 20000
Check("hit-fast", avg < 0.5, Format("单次 {:.3f} ms（{} 次共 {} ms）", avg, 20000, dt))

for g in [gA, gB, gC, gD]
    try g.Destroy()
if fails {
    try FileAppend "RESULT: FAIL (" fails ")`n", resultFile
    ExitApp 1
}
try FileAppend "RESULT: PASS`n", resultFile
ExitApp 0

; ==================================================================
HasWindow(h) {
    global WindowList
    for w in WindowList {
        if (w.hwnd = h)
            return true
    }
    return false
}

HasChainHwnd(h) {
    global WindowChain
    for e in WindowChain {
        if (e.hwnd = h)
            return true
    }
    return false
}

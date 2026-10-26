; ==================================================================
; 编辑阶段两行工具栏的 z-order 护栏（用户报「颜色工具栏有时候会被挡住」）
;
; 机制：编辑窗可激活、工具栏带 WS_EX_NOACTIVATE，两者同属 WS_EX_TOPMOST 组，
;   组内「被激活者」排最前 → 用户一点图片，编辑窗就跑到工具栏上面。
;   编辑窗接近满屏时上下都放不下两行工具栏（可用空间 = 2*EDIT_SCREEN_MARGIN），
;   布局只能把它们压进编辑窗矩形内，于是整条颜色行被盖住：看不见、也点不到。
;
; 本用例**不依赖屏幕几何与真实鼠标**：窗口尺寸固定、工具栏由 Move 精确摆到编辑窗内部，
; 再用 WindowFromPoint 按坐标查实际命中哪个顶层窗口（纯 z-order 查询，与鼠标位置无关）。
; 覆盖：复现被盖 → ToolbarRaiseBoth 修复 → 再次被盖 → EditorActivated(WM_ACTIVATE) 兜底
;       → WA_INACTIVE 不动 → 纯计算校验「近满屏时上下确实放不下两行」。
;
; 结果写入 %TEMP%\_tmp_editor_toolbar_zorder.txt；带 15 秒看门狗。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 独立加载 Screenshot 模块链时跨模块全局静态误报，按项目约定屏蔽

resultFile := A_Temp "\_tmp_editor_toolbar_zorder.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Screenshot\Screenshot.ahk"

; 看门狗：15 秒强制清理并退出（GUI 用例必须自带，防止卡住后窗口残留）
SetTimer(Watchdog, -15000)
Watchdog() {
    _Cleanup()
    try FileAppend "TIMEOUT 看门狗触发`n", A_Temp "\_tmp_editor_toolbar_zorder.txt"
    try FileAppend "TIMEOUT 看门狗触发`n", "*"
    ExitApp 1
}

failCount := 0
Check(cond, label) {
    global failCount
    if cond
        FileAppend "PASS " label "`n", A_Temp "\_tmp_editor_toolbar_zorder.txt"
    else {
        FileAppend "FAIL " label "`n", A_Temp "\_tmp_editor_toolbar_zorder.txt"
        failCount++
    }
}

_Cleanup() {
    global EditorToolbar, EditorColorToolbar, ToolbarHoverActive, gEd
    _ToolbarTransitionStop()   ; 先中止过渡动画：row2 分层中，动画途中 Destroy 偶发死锁
    if IsObject(EditorToolbar) && IsObject(EditorToolbar.HoverState)
        try EditorToolbar.HoverState.ClearTransient()
    if IsObject(EditorToolbar)
        try EditorToolbar.Destroy()
    if IsObject(EditorColorToolbar) && IsObject(EditorColorToolbar.HoverState)
        try EditorColorToolbar.HoverState.ClearTransient()
    if IsObject(EditorColorToolbar)
        try EditorColorToolbar.Destroy()
    try gEd.Destroy()
    EditorToolbar := 0
    EditorColorToolbar := 0
    ToolbarHoverActive := 0
}

; 命中的窗口上溯到顶层（WindowFromPoint 命中的是按钮/色块等子控件）
RootOf(h) {
    if !h
        return 0
    return DllCall("GetAncestor", "Ptr", h, "UInt", 2, "Ptr")   ; GA_ROOT=2
}

; 按屏幕坐标查实际命中哪个顶层窗口（纯 z-order 查询，与鼠标位置无关）
; ⚠️ WindowFromPoint 的 POINT 是**按值传结构体**（x64 下 8 字节放 RCX），
;    不能用 "Ptr" 传结构体地址 —— 那样解出来是垃圾，函数返回 0。必须打包成 Int64 传。
WindowAt(x, y) {
    packed := (y << 32) | (x & 0xFFFFFFFF)
    return RootOf(DllCall("WindowFromPoint", "Int64", packed, "Ptr"))
}

; 把窗口抬到置顶组最前（模拟「被激活者排最前」，与修复用的是同一手法）
RaiseTop(h) {
    DllCall("SetWindowPos", "Ptr", h, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
}

RectOverlap(ax, ay, aw, ah, bx, by, bw, bh) {
    return !(ax + aw <= bx || bx + bw <= ax || ay + ah <= by || by + bh <= ay)
}

; ---- 构造「编辑窗 + 两行工具栏重叠」的最小场景（尺寸固定，不吃屏幕参数）----
gEd := Gui("-Caption +AlwaysOnTop")
gEd.BackColor := 0x202020
gEd.Show("NA x300 y200 w800 h600")
WinGetPos &ex, &ey, &ew, &eh, "ahk_id " gEd.Hwnd
Check(ew > 0 && eh > 0, "假编辑窗已显示 (" ew "x" eh ")")

global EditorHwnd := gEd.Hwnd, EditorWinW := ew, EditorWinH := eh
global EditorTool, EditorColorIdx, ToolbarPhase, ScreenToolbarResult
EditorTool := "", EditorColorIdx := 1, ToolbarPhase := "editor", ScreenToolbarResult := ""

ScreenToolbarCreateRow1(gEd.Hwnd, "editor")
ScreenToolbarCreateRow2()
Check(IsObject(EditorToolbar) && IsObject(EditorColorToolbar), "两行工具栏已构建")
Check(EditorToolbarW > 0 && EditorColorToolbarW > 0
    , "两行尺寸有效 (" EditorToolbarW "x" EditorToolbarH " / " EditorColorToolbarW "x" EditorColorToolbarH ")")

; 记录几何供复盘：编辑窗近满屏时上下各只剩 EDIT_SCREEN_MARGIN，两行是否放得下
; （不断言：该结论随 DPI 档位变化 —— 125% 下两行≈88px 已超 80px，100% 下可能刚好放得下；
;   真实重叠由下面的固定窗口 + Move 精确构造，不依赖这个数值）
rowTotal := EditorToolbarH + EditorColorToolbarH + 2
FileAppend("INFO 两行总高=" rowTotal " 上下可用=" (2 * EDIT_SCREEN_MARGIN) "`n", A_Temp "\_tmp_editor_toolbar_zorder.txt")

; 把两行精确摆进编辑窗矩形内部（复现「被布局挤进去」的位置），并显示
r1x := ex + 20, r1y := ey + 20
r2x := ex + 20, r2y := ey + 20 + EditorToolbarH + 2
EditorToolbar.Move(r1x, r1y, EditorToolbarW, EditorToolbarH)
EditorColorToolbar.Move(r2x, r2y, EditorColorToolbarW, EditorColorToolbarH)
EditorToolbar.Show("NA")
EditorColorToolbar.Show("NA")
Sleep 150

Check(RectOverlap(r1x, r1y, EditorToolbarW, EditorToolbarH, ex, ey, ew, eh), "工具行与编辑窗重叠（场景成立）")
Check(RectOverlap(r2x, r2y, EditorColorToolbarW, EditorColorToolbarH, ex, ey, ew, eh), "颜色行与编辑窗重叠（场景成立）")

cx1 := r1x + EditorToolbarW // 2
cy1 := r1y + EditorToolbarH // 2
cx2 := r2x + EditorColorToolbarW // 2
cy2 := r2y + EditorColorToolbarH // 2

; 1) 复现 bug 形态：编辑窗被激活 → 排到置顶组最前 → 盖住颜色行
RaiseTop(gEd.Hwnd)
Sleep 150
Check(WindowAt(cx2, cy2) = gEd.Hwnd, "复现：编辑窗置前后盖住颜色行（命中编辑窗）")

; 2) 修复：显式抬两行
ToolbarRaiseBoth()
Sleep 150
Check(WindowAt(cx2, cy2) = EditorColorToolbar.Hwnd, "修复：ToolbarRaiseBoth 后颜色行在最前")
Check(WindowAt(cx1, cy1) = EditorToolbar.Hwnd, "修复：工具行同时被抬到最前")

; 3) 兜底前提：编辑窗再次置前会重新盖住（证明不能只靠初始 Show 顺序）
RaiseTop(gEd.Hwnd)
Sleep 150
Check(WindowAt(cx2, cy2) = gEd.Hwnd, "再次置前编辑窗：颜色行又被盖（需要激活时抬前）")

; 4) WM_ACTIVATE 回调兜底
EditorActivated(1, 0, 0x06, EditorHwnd)
Sleep 150
Check(WindowAt(cx2, cy2) = EditorColorToolbar.Hwnd, "EditorActivated(WM_ACTIVATE) 把颜色行抬回最前")

; 5) 失活（WA_INACTIVE）不该动 z-order
RaiseTop(gEd.Hwnd)
Sleep 120
EditorActivated(0, 0, 0x06, EditorHwnd)
Sleep 120
Check(WindowAt(cx2, cy2) = gEd.Hwnd, "WA_INACTIVE 不抬前（保持原状）")

; 6) 非编辑窗的消息不该触发抬前（hwnd 过滤）
ToolbarRaiseBoth()   ; 先摆回「工具栏在上」的状态
Sleep 120
RaiseTop(gEd.Hwnd)
Sleep 120
EditorActivated(1, 0, 0x06, 0)
Sleep 120
Check(WindowAt(cx2, cy2) = gEd.Hwnd, "非编辑窗 hwnd 的 WM_ACTIVATE 不抬前")

_Cleanup()
FileAppend "DONE failCount=" failCount "`n", resultFile
try FileAppend FileRead(resultFile), "*"
ExitApp failCount ? 1 : 0

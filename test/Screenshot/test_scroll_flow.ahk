; ==================================================================
; GUI 回归：滚动截图主流程（手动滚动模式）
;
; 验证（收尾后的返回契约是**字符串**，见 ScrollCapture.ahk 顶部）：
;   1) 静态区域（画面始终不变）：不投递任何输入，画面静止到阈值后自动收尾，
;      提示条切到「结果态」—— 「完成」隐藏、「复制」「保存」「取消」可见，
;      状态文字带拼好的尺寸；点「取消」→ 返回 "cancel"；
;   2) 再跑一遍点「复制」→ 返回 "copy"，且剪贴板里真的有图（CF_DIB，格式 8）；
;   3) Esc 取消路径仍然成立：ScreenshotEscCancel 触发后返回 "cancel"；
;   4) 三条路径都**没有创建标注编辑窗**，结束后 Esc 回调复位、提示条/缩略条不残留。
;   5) 提示条两态布局（ControlGetPos 读真实控件矩形，替代肉眼看截图）：
;      拼接态「完成|取消」紧邻（间距 6px；修复前是 138px 的空洞）；
;      结果态「复制|保存|取消」不重叠、顺序正确、「取消」排最右且不出提示条；
;      「保存」正好占用拼接态「取消」那一格（建序 done→copy→cancel→save 的直接推论）。
;
; 未覆盖：「保存」按钮的落盘路径 —— 它会弹系统另存为对话框（阻塞、需人工），
;   由 ScrollResultSave 的纯逻辑部分各自保证；本用例只走「取消」与「复制」两条无对话框路径。
;
; 「没有创建编辑窗」的判据（ShowEditor 无法直接 spy，用可判定的等价断言）：
;   a) ShowEditor 是**阻塞**的（内部 while 等到用户操作才返回），一旦被调用本用例
;      只会卡到看门狗超时 —— 所以「三条路径都正常返回」本身已是强证据；
;   b) Editor.ahk 的全局 EditorHwnd 只有 ShowEditor 会赋值，断言它仍为 0；
;   c) 本进程不存在 WS_EX_LAYERED 的 AutoHotkeyGUI 窗口：编辑窗是「无标题 + 分层」
;      的自绘大窗（Editor.ahk: Gui("-Caption +AlwaysOnTop -DPIScale +E0x80000")），
;      缩略进度条也是分层窗口 —— 流程结束后两种都不该存在。
;
; 只覆盖「主循环 + 收尾 + 结果态」；拼接正确性由纯逻辑单测
; test_unit_scroll.ahk（合成位图，无窗口）负责，两者分工不重叠。
;
; 本用例会创建可见窗口并抓屏 → 必须走 Windows Sandbox（test\sandbox\），
; 不在用户桌面跑。看门狗 15 秒；结果写 %TEMP%\_tmp_scroll_flow.txt
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 独立加载 Screenshot 模块链时跨模块全局静态误报，按项目约定屏蔽

resultFile := A_Temp "\_tmp_scroll_flow.txt"
tmpPng := A_Temp "\_tmp_scroll_flow.png"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Screenshot\Screenshot.ahk"

failCount := 0
Check(cond, label) {
    global failCount, resultFile
    if cond
        FileAppend "PASS " label "`n", resultFile
    else {
        FileAppend "FAIL " label "`n", resultFile
        failCount++
    }
    try FileAppend (cond ? "PASS " : "FAIL ") label "`n", "*"
}

SetTimer Watchdog, -15000
Watchdog() {
    global resultFile
    _Cleanup()
    try FileAppend "TIMEOUT 看门狗触发`n", resultFile
    try FileAppend "TIMEOUT 看门狗触发`n", "*"
    ExitApp 1
}

; 运行时错误一律写结果文件并退出，绝不弹窗（#ErrorStdOut 不覆盖运行时错误）
OnError(TestOnError)
TestOnError(Thrown, Mode) {
    global resultFile
    msg := Thrown is Error ? Thrown.Message " @" Thrown.Line : String(Thrown)
    try FileAppend "ERROR: " msg "`n", resultFile
    try FileAppend "ERROR: " msg "`n", "*"
    _Cleanup()
    ExitApp 2
}

global gv1 := 0

_Cleanup() {
    global gv1
    try SetTimer(ProbeResultBar, 0)
    try SetTimer(ProbeStitchBar, 0)
    try gv1.Destroy()
    gv1 := 0
}

; 本进程的 AutoHotkey GUI 窗口数量（确认提示条/缩略条没有残留）
GuiCount() {
    return WinGetList("ahk_class AutoHotkeyGUI ahk_pid " ProcessExist()).Length
}

; 本进程里带 WS_EX_LAYERED（0x80000）的 AutoHotkeyGUI 窗口数量。
; 用于「没有创建编辑窗」的等价断言：编辑窗与缩略进度条都是分层窗口，流程结束后应为 0
LayeredGuiCount() {
    n := 0
    for h in WinGetList("ahk_class AutoHotkeyGUI ahk_pid " ProcessExist()) {
        ex := 0
        try ex := WinGetExStyle("ahk_id " h)
        if (ex & 0x80000)
            n++
    }
    return n
}

; 结果值可读化：正常是字符串，出错时可能是位图指针或 0 —— 打出类型就够定位了
Describe(v) {
    t := Type(v)
    return (t = "String") ? "`"" v "`"" : t
}

; 观测值（不是断言）：把实测布局写进结果文件，便于与 design 基线（406/478 宽、格距 72）对齐
Info(text) {
    global resultFile
    try FileAppend "INFO " text "`n", resultFile
    try FileAppend "INFO " text "`n", "*"
}

; 取控件在窗口客户区里的矩形；失败返回 0 宽（调用方按 0 处理，不抛错）
CtrlRect(cls, hwnd) {
    x := 0, y := 0, w := 0, h := 0
    try ControlGetPos(&x, &y, &w, &h, cls, "ahk_id " hwnd)
    return {x: x, y: y, w: w, h: h}
}

; 提示条客户区宽度（-Caption 窗口客户区即整窗）
BarWidth(hwnd) {
    w := 0, h := 0
    try WinGetClientPos(&x, &y, &w, &h, "ahk_id " hwnd)
    return w
}

; ------------------------------------------------------------------
; 结果态探针：主线程阻塞在 RunScrollCapture 里，只有它 Sleep 期间定时器（pseudo-thread）
; 才能跑 —— 这里就靠这一点把「看结果态控件 → 点按钮」塞进去。
;
; 为什么要等 done 隐藏 + copy/save 可见才点：拼接阶段「取消」按钮同样可见，
;   早点就会变成「拼接中途取消」，测不到结果态。
; 为什么用 ControlClick 而不是模拟鼠标：不移动用户光标，也不需要窗口在前台。
; 控件按**文字**定位（不按 ClassNN 序号）：界面以后加/减按钮时序号会变，文字不会。
; 兜底：万一 ControlClick 在某些环境里对脚本自身的 GUI 不生效，下一拍窗口仍在结果态，
;   就直接给按钮发 BM_CLICK（0xF5）—— 由按钮自己产生 BN_CLICKED，与鼠标点击等效。
;   只兜一次（ProbeRetried），避免长驻结果态时反复点击。
; 已实测（20261210 专项探针，5/5 送达）：离屏（x-32000）+ 定时器 pseudo-thread 下
;   ControlClick 都能把 Click 送进脚本自己的 Gui 按钮，所以正常路径不需要兜底；
;   兜底只作为环境异常时的保险留着，且必须写成「省略 Control 参数」的形式——见下面的注释。
; ------------------------------------------------------------------
global ProbeTarget := ""      ; 本轮要点哪个按钮（"" = 不点，只跑纯取消路径）
global ProbeVis := 0          ; 本轮探到的结果态控件状态（{done, copy, save, cancel, status, …x/w, barW}）
global ProbeClicked := false  ; 已经点过（不再点第二次）
global ProbeRetried := false  ; 已经用过 BM_CLICK 兜底
global ProbeClickPath := ""   ; 本轮真正把流程点结束的驱动方式（ControlClick / ControlClick→BM_CLICK）
global ProbeStitch := 0       ; 拼接阶段（完成可见）的控件布局，只记第一帧
global ProbeStitchUsed := false

; ------------------------------------------------------------------
; 拼接态探针：提示条在拼接阶段就已存在（「完成」可见、「复制」「保存」隐藏）。
; 抓第一帧「完成可见」的布局记下来 —— 本次修的正是这里：
;   旧版控件建序把「取消」摆到「完成」右侧 138px，两个按钮之间空出一大格；
;   现建序为 done → copy → cancel → save，「取消」紧跟「完成」（间距 6px，格距 72px）。
; 不新开定时器、不点任何控件，纯读取。
; ------------------------------------------------------------------
ProbeStitchBar() {
    global ProbeStitch, ProbeStitchUsed, SCROLL_TIP_WIN_TITLE
    if ProbeStitchUsed
        return
    hwnd := WinExist(SCROLL_TIP_WIN_TITLE " ahk_pid " ProcessExist())
    if !hwnd
        return
    st := {done: 0, copy: 0, save: 0, cancel: 0, doneX: 0, doneW: 0, cancelX: 0, cancelW: 0
        , barW: 0, status: ""}
    for cls in WinGetControls("ahk_id " hwnd) {
        text := ""
        try text := ControlGetText(cls, "ahk_id " hwnd)
        if (text = "")
            continue
        v := 0
        try v := ControlGetVisible(cls, "ahk_id " hwnd)
        r := CtrlRect(cls, hwnd)
        if (text = "完成") {
            st.done := v, st.doneX := r.x, st.doneW := r.w
        } else if (text = "复制")
            st.copy := v
        else if (text = "保存")
            st.save := v
        else if (text = "取消") {
            st.cancel := v, st.cancelX := r.x, st.cancelW := r.w
        } else if InStr(text, "拼接")
            st.status := text
    }
    ; 「完成」不可见 = 已切结果态（或还没建好），都不是拼接态布局，继续等
    if (st.done != 1)
        return
    st.barW := BarWidth(hwnd)
    ProbeStitch := st
    ProbeStitchUsed := true
}

ProbeResultBar() {
    global ProbeTarget, ProbeVis, ProbeClicked, ProbeRetried, ProbeClickPath, SCROLL_TIP_WIN_TITLE
    if ((ProbeClicked && ProbeRetried) || ProbeTarget = "")
        return
    ; 提示条窗口标题由 ScrollUI.ahk 的 ScrollBarCreate / ScrollBarToResult 设定（SCROLL_TIP_WIN_TITLE），
    ; 本进程可能同时有多个 AutoHotkeyGUI 窗口，用标题 + pid 才能唯一定位
    hwnd := WinExist(SCROLL_TIP_WIN_TITLE " ahk_pid " ProcessExist())
    if !hwnd
        return
    vis := {done: -1, copy: -1, save: -1, cancel: -1, status: "", barW: 0
        , copyX: 0, copyW: 0, saveX: 0, saveW: 0, cancelX: 0, cancelW: 0}
    vis.barW := BarWidth(hwnd)
    target := ""
    for cls in WinGetControls("ahk_id " hwnd) {
        text := ""
        try text := ControlGetText(cls, "ahk_id " hwnd)
        if (text = "")
            continue
        v := 0
        try v := ControlGetVisible(cls, "ahk_id " hwnd)
        r := CtrlRect(cls, hwnd)
        if (text = "完成")
            vis.done := v
        else if (text = "复制")
            vis.copy := v, vis.copyX := r.x, vis.copyW := r.w
        else if (text = "保存")
            vis.save := v, vis.saveX := r.x, vis.saveW := r.w
        else if (text = "取消")
            vis.cancel := v, vis.cancelX := r.x, vis.cancelW := r.w
        else if InStr(text, "已拼接")
            vis.status := text          ; 结果态状态文字（「已拼接 W × H」）
        if (text = ProbeTarget)
            target := cls
    }
    ; 结果态的判据：完成隐藏 + 复制/保存可见；否则还在拼接阶段，继续等
    if (vis.done != 0 || vis.copy != 1 || vis.save != 1 || target = "")
        return
    if !ProbeClicked {
        ProbeVis := vis                 ; 记下点击前的真实可视状态，供主线程断言
        try ControlClick(target, "ahk_id " hwnd)
        ProbeClickPath := "ControlClick"
        ProbeClicked := true
        return
    }
    ; 上一拍 ControlClick 没让流程结束 → 兜底 BM_CLICK
    ProbeRetried := true
    ProbeClickPath := "ControlClick→BM_CLICK"
    ctrl := 0
    try ctrl := ControlGetHwnd(target, "ahk_id " hwnd)
    if ctrl
        ; 注意：第 4 参（Control）必须**省略**，不能传空串。
        ;   AHK v2 的 PostMessage(Msg, wParam, lParam, Control, WinTitle, ...) 里 Control 传 ""
        ;   会被当成「按空文字查找控件」→ 抛 "Target control not found."，异常还被 try 吞掉，
        ;   于是这段兜底就成了「永远走不到、一旦走到就炸」的死代码（20261210 实测复现 4 次）。
        ;   省略该参数则是「不发往某个控件，直接把消息投给 WinTitle 指向的窗口」，
        ;   而这里 WinTitle 就是按钮自身的 hwnd，所以 BM_CLICK 正好落在按钮上（A3/A8 实测生效）。
        try PostMessage(0x00F5, 0, 0, , "ahk_id " ctrl)
}

; ------------------------------------------------------------------
; 测试对象：屏幕上一块 300×200 的静态图（内容不变 = 用户没有滚动）
; ------------------------------------------------------------------
pBmp := Gdip_CreateBitmap(300, 200)
g := Gdip_GraphicsFromImage(pBmp)
br := Gdip_BrushCreateSolid(0xFF2255AA)
Gdip_FillRectangle(g, br, 0, 0, 300, 200)
Gdip_DeleteBrush(br)
Gdip_DeleteGraphics(g)
Gdip_SaveBitmapToFile(pBmp, tmpPng)
Gdip_DisposeImage(pBmp)

MonitorGetWorkArea(1, &wl, &wt, &wr, &wb)
gv1 := Gui("+AlwaysOnTop -Caption +Border")
gv1.AddPicture("x0 y0 w300 h200", tmpPng)
gv1.Show("x" (wl + 40) " y" (wt + 40) " w300 h200")
Sleep 300

global SCROLL_IDLE_MS := 1000   ; 缩短静止收尾阈值，避免用例干等 3 秒

try A_Clipboard := ""          ; 先清成纯文本：后面「复制后剪贴板有图」的断言才有意义
before := GuiCount()

; ------------------------------------------------------------------
; 1) 静态区域自动收尾 → 结果态 → 点「取消」，返回 "cancel"
; ------------------------------------------------------------------
region := RegionSetting()
region.SetRegionRect(wl + 41, wt + 41, 300, 200)
ProbeVis := 0
ProbeTarget := "取消", ProbeClicked := false, ProbeRetried := false, ProbeClickPath := ""
SetTimer(ProbeStitchBar, 100)   ; 拼接态布局只抓一帧（完成可见那一拍）
SetTimer(ProbeResultBar, 100)
t0 := A_TickCount
r1 := RunScrollCapture(region)
elapsed := A_TickCount - t0
SetTimer(ProbeResultBar, 0)
SetTimer(ProbeStitchBar, 0)

Check(!(r1 is Object) && r1 = "cancel", "结果态点「取消」应返回 cancel（实际 " Describe(r1) "）")
Check(elapsed >= SCROLL_IDLE_MS, "静态区域应等静止阈值后才收尾（实际 " elapsed " ms）")
Check(IsObject(ProbeVis) && ProbeVis.done = 0, "结果态「完成」按钮应隐藏")
Check(IsObject(ProbeVis) && ProbeVis.copy = 1, "结果态「复制」按钮应可见")
Check(IsObject(ProbeVis) && ProbeVis.save = 1, "结果态「保存」按钮应可见")
Check(IsObject(ProbeVis) && ProbeVis.cancel = 1, "结果态「取消」按钮仍可见（右移一格，排在最右）")
Check(IsObject(ProbeVis) && InStr(ProbeVis.status, "300 × 200") > 0
    , "结果态状态文字带拼好的尺寸（实际 " (IsObject(ProbeVis) ? "「" ProbeVis.status "」" : "未探到") "）")
Check(EditorHwnd = 0, "没有创建标注编辑窗（EditorHwnd 仍为 0）")
Check(LayeredGuiCount() = 0, "结束后无分层窗口残留（编辑窗/缩略条都不在）")
Check(ScreenshotEscCancel = 0, "结束后 Esc 回调已复位")
Check(GuiCount() = before, "结束后提示条/缩略条窗口不残留")

; ------------------------------------------------------------------
; 1b) 提示条布局：修的是「完成 / 取消」之间 138px 的空洞，以及切结果态时按钮的让位
;     只用相对关系断言（不写死 254/326），字体会把绝对坐标带偏；绝对坐标打在 INFO 里对基线
; ------------------------------------------------------------------
if IsObject(ProbeStitch)
    Info(Format("拼接态: barW={1} 完成 x={2} w={3} | 取消 x={4} w={5} | 复制可见={6} 保存可见={7}"
        , ProbeStitch.barW, ProbeStitch.doneX, ProbeStitch.doneW
        , ProbeStitch.cancelX, ProbeStitch.cancelW, ProbeStitch.copy, ProbeStitch.save))
else
    Info("拼接态: 未探到（拼接阶段没抓到「完成」可见的那一帧）")
if IsObject(ProbeVis)
    Info(Format("结果态: barW={1} 复制 x={2} w={3} | 保存 x={4} w={5} | 取消 x={6} w={7}"
        , ProbeVis.barW, ProbeVis.copyX, ProbeVis.copyW, ProbeVis.saveX, ProbeVis.saveW
        , ProbeVis.cancelX, ProbeVis.cancelW))
else
    Info("结果态: 未探到")
Info("取消按钮驱动方式: " (ProbeClickPath = "" ? "未点到" : ProbeClickPath))

Check(IsObject(ProbeStitch), "拼接阶段应探到提示条（「完成」可见）")
Check(IsObject(ProbeStitch) && ProbeStitch.cancel = 1, "拼接态「取消」可见（拼接中途也能取消）")
Check(IsObject(ProbeStitch) && ProbeStitch.copy = 0 && ProbeStitch.save = 0
    , "拼接态「复制」「保存」应隐藏（还没出结果，不能提前点）")
stitchGap := IsObject(ProbeStitch) ? ProbeStitch.cancelX - (ProbeStitch.doneX + ProbeStitch.doneW) : -9999
Check(stitchGap >= 0 && stitchGap <= 20
    , "拼接态「取消」紧贴「完成」，中间无空洞（间距 " stitchGap "px，修复前 138px）")
Check(IsObject(ProbeStitch) && ProbeStitch.cancelX + ProbeStitch.cancelW <= ProbeStitch.barW
    , "拼接态「取消」右边缘不超出提示条（"
        . (IsObject(ProbeStitch) ? ProbeStitch.cancelX + ProbeStitch.cancelW " ≤ " ProbeStitch.barW : "未探到") "）")

resGapCopySave := IsObject(ProbeVis) ? ProbeVis.saveX - (ProbeVis.copyX + ProbeVis.copyW) : -9999
resGapSaveCancel := IsObject(ProbeVis) ? ProbeVis.cancelX - (ProbeVis.saveX + ProbeVis.saveW) : -9999
Check(resGapCopySave >= 0 && resGapCopySave <= 20
    , "结果态「复制」与「保存」不重叠且相邻（间距 " resGapCopySave "px）")
Check(resGapSaveCancel >= 0 && resGapSaveCancel <= 20
    , "结果态「保存」与「取消」不重叠且相邻（间距 " resGapSaveCancel "px）")
Check(IsObject(ProbeVis) && ProbeVis.copyX < ProbeVis.saveX && ProbeVis.saveX < ProbeVis.cancelX
    , "结果态按钮顺序为 复制 | 保存 | 取消（x="
        . (IsObject(ProbeVis) ? ProbeVis.copyX " / " ProbeVis.saveX " / " ProbeVis.cancelX : "未探到") "）")
Check(IsObject(ProbeVis) && ProbeVis.cancelX + ProbeVis.cancelW <= ProbeVis.barW
    , "结果态「取消」右边缘不出提示条（没被裁掉/推出窗口）（"
        . (IsObject(ProbeVis) ? ProbeVis.cancelX + ProbeVis.cancelW " ≤ " ProbeVis.barW : "未探到") "）")
Check(IsObject(ProbeStitch) && IsObject(ProbeVis) && ProbeVis.saveX = ProbeStitch.cancelX
    , "结果态「保存」正好占用拼接态「取消」那一格（x="
        . (IsObject(ProbeVis) && IsObject(ProbeStitch) ? ProbeVis.saveX " vs " ProbeStitch.cancelX : "未探到") "）")

; ------------------------------------------------------------------
; 2) 再跑一遍，点「复制」→ 返回 "copy"，剪贴板里真的有图
; ------------------------------------------------------------------
region2 := RegionSetting()
region2.SetRegionRect(wl + 41, wt + 41, 300, 200)
ProbeVis := 0
ProbeTarget := "复制", ProbeClicked := false, ProbeRetried := false, ProbeClickPath := ""
SetTimer(ProbeResultBar, 100)
r2 := RunScrollCapture(region2)
SetTimer(ProbeResultBar, 0)
Info("复制按钮驱动方式: " (ProbeClickPath = "" ? "未点到" : ProbeClickPath))

Check(!(r2 is Object) && r2 = "copy", "结果态点「复制」应返回 copy（实际 " Describe(r2) "）")
; Gdip_SetBitmapToClipboard 写的是 CF_DIB（格式 8），见 src\Lib\Gdip_All_v2.ahk
Check(DllCall("IsClipboardFormatAvailable", "UInt", 8) != 0, "复制后剪贴板里有图像（CF_DIB）")
Check(IsObject(ProbeVis) && ProbeVis.done = 0 && ProbeVis.copy = 1, "复制路径同样先切到结果态")
Check(EditorHwnd = 0, "复制路径没有创建标注编辑窗（EditorHwnd 仍为 0）")
Check(LayeredGuiCount() = 0, "复制路径结束后无分层窗口残留")
Check(ScreenshotEscCancel = 0, "复制后 Esc 回调已复位")
Check(GuiCount() = before, "复制后提示条/缩略条窗口不残留")

; ------------------------------------------------------------------
; 3) Esc 取消路径：拼接阶段触发后立即返回 "cancel"（不进结果态）
; ------------------------------------------------------------------
region3 := RegionSetting()
region3.SetRegionRect(wl + 41, wt + 41, 300, 200)
ProbeVis := 0
ProbeTarget := "", ProbeClicked := false, ProbeRetried := false   ; 本轮不点按钮，只等 Esc
SetTimer(CancelSoon, -600)
r3 := RunScrollCapture(region3)
SetTimer(CancelSoon, 0)

CancelSoon() {
    global ScreenshotEscCancel
    if ScreenshotEscCancel
        ScreenshotEscCancel.Call()
}

Check(!(r3 is Object) && r3 = "cancel", "Esc 取消路径应返回 cancel（实际 " Describe(r3) "）")
Check(!IsObject(ProbeVis), "Esc 在拼接阶段就结束本轮（未启动结果态探针，未记录控件状态）")
Check(EditorHwnd = 0, "Esc 取消路径没有创建标注编辑窗（EditorHwnd 仍为 0）")
Check(ScreenshotEscCancel = 0, "取消后 Esc 回调已复位")
Check(GuiCount() = before, "取消后提示条/缩略条窗口不残留")

_Cleanup()
try FileDelete(tmpPng)

if failCount {
    try FileAppend "RESULT: FAIL (" failCount ")`n", resultFile
    ExitApp 1
}
try FileAppend "RESULT: PASS`n", resultFile
ExitApp 0

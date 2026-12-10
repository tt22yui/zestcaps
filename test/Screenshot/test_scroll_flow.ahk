; ==================================================================
; GUI 回归：滚动截图主流程（手动滚动模式，单形态提示条）
;
; 验证（收尾后的返回契约是**字符串**，见 ScrollCapture.ahk 顶部）：
;   1) 自动收尾**不等于结束**：静态区域（画面始终不变）等静止阈值后状态文字变成
;      「已拼接 300 × 200」，三个按钮仍然可点 —— 点「取消」→ 返回 "cancel"；
;   2) **拼接中点「复制」**（不点任何前置按钮）→ 返回 "copy"，且剪贴板里真的有图
;      （CF_DIB，格式 8）。这一段的核心是「少点一次」：断言的硬证据有三条 ——
;      点击那一刻的状态文字仍是「（滚动页面继续拼接）」（ProbeVis 直接观测，不靠推断）、
;      整轮只指向过「复制」一个按钮、流程在静止阈值之前就结束；
;   3) Esc 取消路径仍然成立：ScreenshotEscCancel 触发后返回 "cancel"（探针照开、只扫描不点击，
;      顺带证明拼接中三个按钮都已可见）；
;   4) 提示条**没有**「完成」按钮：探针每拍都扫描全部控件（与是否点过按钮无关），
;      出现「完成」就置 ProbeDoneSeen，三段都断言它恒假；
;   5) 单形态布局（ControlGetPos 读真实控件矩形，替代肉眼看截图）：
;      「复制 | 保存 | 取消」相邻不重叠、顺序正确、「取消」排最右且不出提示条；
;   6) 三条路径都**没有创建标注编辑窗**，结束后 Esc 回调复位、提示条/缩略条不残留。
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
; 只覆盖「主循环 + 收尾 + 等输出方式」；拼接正确性由纯逻辑单测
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
    try SetTimer(ProbeBar, 0)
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

; 观测值（不是断言）：把实测布局写进结果文件，便于与基线（barW≈474、格距 72）对齐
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
; 提示条探针：主线程阻塞在 RunScrollCapture 里，只有它 Sleep 期间定时器（pseudo-thread）
; 才能跑 —— 就靠这一点把「读控件状态 → 点按钮」塞进去。
;
; 什么时候点：三个按钮都可见，且状态文字里出现了 ProbeReady 指定的那段文字。
;   1) 用「已拼接」→ 等自动收尾后再点（验证收尾不结束流程）；
;   2) 用「×」→ 第一帧拼上就点（验证拼接中途一次点击即出结果）。
; 为什么用 ControlClick 而不是模拟鼠标：不移动用户光标，也不需要窗口在前台。
; 控件按**文字**定位（不按 ClassNN 序号）：界面以后加/减按钮时序号会变，文字不会。
; 兜底：万一 ControlClick 在某些环境里对脚本自身的 GUI 不生效，下一拍流程还没结束，
;   就直接给按钮发 BM_CLICK（0xF5）—— 由按钮自己产生 BN_CLICKED，与鼠标点击等效。
;   只兜一次（ProbeRetried），避免反复点击。
; ------------------------------------------------------------------
global ProbeTarget := ""      ; 本轮要点哪个按钮（"" = 不点，只扫描记录）
global ProbeReady := ""       ; 状态文字里必须出现这段才点（"" = 按钮一出现就点）
global ProbeVis := 0          ; **第一次点击之前**那一拍的真实控件状态（ProbeClicked 后不再覆盖）
global ProbeHitLabels := ""   ; 本轮指向过的按钮文字（形如 "[复制]"），断言「只指向过一个按钮」
global ProbeClicks := 0       ; 本轮发出的点击消息数（含 BM_CLICK 兜底，正常 1、最多 2）
global ProbeClicked := false  ; 已经点过（不再发第一次点击）
global ProbeRetried := false  ; 已经用过 BM_CLICK 兜底
global ProbeClickPath := ""   ; 真正把流程点结束的驱动方式
global ProbeDoneSeen := false ; 是否见过「完成」按钮（单形态下应当始终为 false）

ProbeBar() {
    global ProbeTarget, ProbeReady, ProbeVis, ProbeHitLabels, ProbeClicks
    global ProbeClicked, ProbeRetried, ProbeClickPath, ProbeDoneSeen, SCROLL_TIP_WIN_TITLE
    ; 提示条窗口标题由 ScrollUI.ahk 的 ScrollBarSetTitle 设定（SCROLL_TIP_WIN_TITLE），
    ; 本进程可能同时有多个 AutoHotkeyGUI 窗口，用标题 + pid 才能唯一定位
    hwnd := WinExist(SCROLL_TIP_WIN_TITLE " ahk_pid " ProcessExist())
    if !hwnd
        return

    ; ----- 扫描：每拍都做，**不受「是否已经点过」影响** -----
    ; 为什么必须和点击拆开：早先的版本在「点过 + 用过兜底」之后整体 return，此后不再看控件，
    ;   于是「没看到完成按钮」就退化成「没再看」，只是靠时序巧合（点完 5ms 内状态文字变成
    ;   「正在生成…」、兜底要求的 "×" 不再匹配）才没变成假阳性。扫描无条件做，语义才成立。
    vis := {copy: -1, save: -1, cancel: -1, done: -1, status: ""
        , copyX: 0, copyW: 0, saveX: 0, saveW: 0, cancelX: 0, cancelW: 0
        , barW: 0, ctrls: 0}
    vis.barW := BarWidth(hwnd)
    target := ""
    for cls in WinGetControls("ahk_id " hwnd) {
        text := ""
        try text := ControlGetText(cls, "ahk_id " hwnd)
        if (text = "")
            continue
        vis.ctrls++
        v := 0
        try v := ControlGetVisible(cls, "ahk_id " hwnd)
        r := CtrlRect(cls, hwnd)
        if (text = "复制")
            vis.copy := v, vis.copyX := r.x, vis.copyW := r.w
        else if (text = "保存")
            vis.save := v, vis.saveX := r.x, vis.saveW := r.w
        else if (text = "取消")
            vis.cancel := v, vis.cancelX := r.x, vis.cancelW := r.w
        else if (text = "完成")
            vis.done := v, ProbeDoneSeen := true   ; 单形态下不该存在，记下来给断言用
        else
            vis.status := text                     ; 剩下的那个 Text 控件就是状态文字
        if (text = ProbeTarget)
            target := cls
    }
    ; 只在第一次点击之前写：它才是「点击那一刻」的快照；点过之后再覆盖就不是「点击前」了
    if !ProbeClicked
        ProbeVis := vis

    ; ----- 点击：本轮不点按钮（Esc 路径）就到此为止，扫描结果留着给主线程断言 -----
    if (ProbeTarget = "" || ProbeClicked && ProbeRetried)
        return
    ; 三个按钮都得可见，否则提示条还没建完，继续等
    if (vis.copy != 1 || vis.save != 1 || vis.cancel != 1 || target = "")
        return
    if (ProbeReady != "" && !InStr(vis.status, ProbeReady))
        return
    if !ProbeClicked {
        ProbeClickPath := "ControlClick"
        ProbeClicked := true
        if (ProbeHitLabels = "")
            ProbeHitLabels := "[" ProbeTarget "]"
        ProbeClicks++
        try ControlClick(target, "ahk_id " hwnd)
        return
    }
    ; 上一拍 ControlClick 没让流程结束 → 兜底 BM_CLICK（点的还是同一个按钮）
    ProbeRetried := true
    ProbeClickPath .= "→BM_CLICK"
    ProbeClicks++
    ctrl := 0
    try ctrl := ControlGetHwnd(target, "ahk_id " hwnd)
    if ctrl
        ; 注意：第 4 参（Control）必须**省略**，不能传空串。
        ;   AHK v2 的 PostMessage(Msg, wParam, lParam, Control, WinTitle, ...) 里 Control 传 ""
        ;   会被当成「按空文字查找控件」→ 抛 "Target control not found."，异常还被 try 吞掉，
        ;   于是这段兜底就成了「永远走不到、一旦走到就炸」的死代码。
        ;   省略该参数则是「不发往某个控件，直接把消息投给 WinTitle 指向的窗口」，
        ;   而这里 WinTitle 就是按钮自身的 hwnd，所以 BM_CLICK 正好落在按钮上。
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

global SCROLL_IDLE_MS := 1000   ; 缩短静止收尾阈值，避免用例干等 3 秒（第 2 段会临时拉长）

try A_Clipboard := ""          ; 先清成纯文本：后面「复制后剪贴板有图」的断言才有意义
before := GuiCount()

; ------------------------------------------------------------------
; 1) 自动收尾 → 状态变「已拼接」、按钮还在 → 点「取消」，返回 "cancel"
; ------------------------------------------------------------------
region := RegionSetting()
region.SetRegionRect(wl + 41, wt + 41, 300, 200)
ProbeVis := 0, ProbeHitLabels := "", ProbeClicks := 0
ProbeTarget := "取消", ProbeReady := "已拼接"
ProbeClicked := false, ProbeRetried := false, ProbeClickPath := ""
SetTimer(ProbeBar, 60)
t0 := A_TickCount
r1 := RunScrollCapture(region)
elapsed := A_TickCount - t0
SetTimer(ProbeBar, 0)

Check(!(r1 is Object) && r1 = "cancel", "点「取消」应返回 cancel（实际 " Describe(r1) "）")
Check(elapsed >= SCROLL_IDLE_MS, "静态区域应等静止阈值后才自动收尾（实际 " elapsed " ms）")
Check(IsObject(ProbeVis) && ProbeVis.copy = 1, "自动收尾后「复制」仍可见（没被收条）")
Check(IsObject(ProbeVis) && ProbeVis.save = 1, "自动收尾后「保存」仍可见")
Check(IsObject(ProbeVis) && ProbeVis.cancel = 1, "自动收尾后「取消」仍可见")
Check(IsObject(ProbeVis) && InStr(ProbeVis.status, "已拼接 300 × 200") > 0
    , "自动收尾后状态文字为「已拼接 W × H」（实际 "
        . (IsObject(ProbeVis) ? "「" ProbeVis.status "」" : "未探到") "）")
Check(!ProbeDoneSeen, "提示条全程没有「完成」按钮（单形态：复制/保存/取消）")
Check(ProbeHitLabels = "[取消]", "本段只指向过「取消」一个按钮（实际 " ProbeHitLabels "）")
Check(ProbeClicks <= 2, "点击消息数不超过 2（ControlClick + 至多一次 BM_CLICK 兜底），实际 " ProbeClicks)
Check(EditorHwnd = 0, "没有创建标注编辑窗（EditorHwnd 仍为 0）")
Check(LayeredGuiCount() = 0, "结束后无分层窗口残留（编辑窗/缩略条都不在）")
Check(ScreenshotEscCancel = 0, "结束后 Esc 回调已复位")
Check(GuiCount() = before, "结束后提示条/缩略条窗口不残留")

; ------------------------------------------------------------------
; 1b) 单形态布局：三个按钮相邻不重叠、顺序「复制 | 保存 | 取消」、「取消」最右且不出窗
;     只用相对关系断言（不写死 254/326），字体会把绝对坐标带偏；绝对坐标打在 INFO 里对基线
; ------------------------------------------------------------------
if IsObject(ProbeVis) {
    Info(Format("单形态: barW={1} | 复制 x={2} w={3} | 保存 x={4} w={5} | 取消 x={6} w={7} | 控件数={8}"
        , ProbeVis.barW, ProbeVis.copyX, ProbeVis.copyW, ProbeVis.saveX, ProbeVis.saveW
        , ProbeVis.cancelX, ProbeVis.cancelW, ProbeVis.ctrls))
} else
    Info("单形态: 未探到提示条")

Check(IsObject(ProbeVis), "应探到提示条（三个按钮都在的任意一拍）")
gapCS := IsObject(ProbeVis) ? ProbeVis.saveX - (ProbeVis.copyX + ProbeVis.copyW) : -9999
gapSC := IsObject(ProbeVis) ? ProbeVis.cancelX - (ProbeVis.saveX + ProbeVis.saveW) : -9999
Check(gapCS >= 0 && gapCS <= 20, "「复制」与「保存」不重叠且相邻（间距 " gapCS "px）")
Check(gapSC >= 0 && gapSC <= 20, "「保存」与「取消」不重叠且相邻（间距 " gapSC "px）")
Check(IsObject(ProbeVis) && ProbeVis.copyX < ProbeVis.saveX && ProbeVis.saveX < ProbeVis.cancelX
    , "按钮顺序为 复制 | 保存 | 取消（x="
        . (IsObject(ProbeVis) ? ProbeVis.copyX " / " ProbeVis.saveX " / " ProbeVis.cancelX : "未探到") "）")
Check(IsObject(ProbeVis) && ProbeVis.cancelX + ProbeVis.cancelW <= ProbeVis.barW
    , "「取消」右边缘不出提示条（没被裁掉/推出窗口）（"
        . (IsObject(ProbeVis) ? ProbeVis.cancelX + ProbeVis.cancelW " ≤ " ProbeVis.barW : "未探到") "）")

; ------------------------------------------------------------------
; 2) 拼接中途直接点「复制」→ 返回 "copy"、剪贴板里真的有图、整轮只指向过一个按钮
;    两条互补的证据：
;      a) 静止阈值临时拉长到 5 秒 →「流程在 4 秒内结束」只能归因于那次点击；
;      b) ProbeVis（点击那一刻的状态快照）里仍是「（滚动页面继续拼接）」→ 点击确实发生在拼接中。
;    b 是直接观测，不依赖「SCROLL_IDLE_MS 真的生效」这个前提
; ------------------------------------------------------------------
SCROLL_IDLE_MS := 5000
region2 := RegionSetting()
region2.SetRegionRect(wl + 41, wt + 41, 300, 200)
ProbeVis := 0, ProbeHitLabels := "", ProbeClicks := 0
ProbeTarget := "复制", ProbeReady := "×"   ; 第一帧的状态文字「300 × 200　（滚动页面继续拼接）」
ProbeClicked := false, ProbeRetried := false, ProbeClickPath := ""
SetTimer(ProbeBar, 60)
t1 := A_TickCount
r2 := RunScrollCapture(region2)
elapsed2 := A_TickCount - t1
SetTimer(ProbeBar, 0)
Info("拼接中点「复制」: 耗时 " elapsed2 " ms（静止阈值 " SCROLL_IDLE_MS " ms）"
    . "，点击时状态「" (IsObject(ProbeVis) ? ProbeVis.status : "未探到") "」"
    . "，驱动=" (ProbeClickPath = "" ? "未点到" : ProbeClickPath))

Check(!(r2 is Object) && r2 = "copy", "拼接中点「复制」应返回 copy（实际 " Describe(r2) "）")
; Gdip_SetBitmapToClipboard 写的是 CF_DIB（格式 8），见 src\Lib\Gdip_All_v2.ahk
Check(DllCall("IsClipboardFormatAvailable", "UInt", 8) != 0, "复制后剪贴板里有图像（CF_DIB）")
Check(elapsed2 < 4000, "点击后立刻结束，没有等自动收尾（实际 " elapsed2 " ms < 4000）")
; 直接观测「点击发生在拼接中」：ProbeVis 是第一次点击之前那一拍的真实状态文字。
;   这比上面那条 4000ms 的推断更硬 —— 不依赖「SCROLL_IDLE_MS 真的生效」这个前提
Check(IsObject(ProbeVis) && InStr(ProbeVis.status, "继续拼接") > 0
    , "点击时仍在拼接阶段（实际「" (IsObject(ProbeVis) ? ProbeVis.status : "未探到") "」）")
Check(ProbeHitLabels = "[复制]"
    , "整轮只指向过「复制」一个按钮（实际 " ProbeHitLabels "；这就是「少点一次」）")
Check(ProbeClicks <= 2, "点击消息数不超过 2（ControlClick + 至多一次 BM_CLICK 兜底），实际 " ProbeClicks)
Check(IsObject(ProbeVis) && ProbeVis.copy = 1 && ProbeVis.save = 1 && ProbeVis.cancel = 1
    , "点击那一刻三个按钮都可见（拼接中即可操作，不需要先完成）")
Check(!ProbeDoneSeen, "整轮没有出现「完成」按钮（ProbeDoneSeen=" ProbeDoneSeen "）")
Check(EditorHwnd = 0, "复制路径没有创建标注编辑窗（EditorHwnd 仍为 0）")
Check(LayeredGuiCount() = 0, "复制路径结束后无分层窗口残留")
Check(ScreenshotEscCancel = 0, "复制后 Esc 回调已复位")
Check(GuiCount() = before, "复制后提示条/缩略条窗口不残留")

; ------------------------------------------------------------------
; 3) Esc 取消路径：拼接阶段触发后立即返回 "cancel"
;    探针照开、ProbeTarget 留空（只扫描不点击）：这样能拿到真实的拼接中控件快照，
;    而不是靠一条恒真的「没点过按钮」断言凑数
; ------------------------------------------------------------------
region3 := RegionSetting()
region3.SetRegionRect(wl + 41, wt + 41, 300, 200)
ProbeVis := 0, ProbeHitLabels := "", ProbeClicks := 0
ProbeTarget := "", ProbeReady := ""    ; 本轮不点按钮，只等 Esc
ProbeClicked := false, ProbeRetried := false, ProbeClickPath := ""
SetTimer(ProbeBar, 60)
SetTimer(CancelSoon, -600)
r3 := RunScrollCapture(region3)
SetTimer(CancelSoon, 0)
SetTimer(ProbeBar, 0)

CancelSoon() {
    global ScreenshotEscCancel
    if ScreenshotEscCancel
        ScreenshotEscCancel.Call()
}

Check(!(r3 is Object) && r3 = "cancel", "Esc 取消路径应返回 cancel（实际 " Describe(r3) "）")
Check(IsObject(ProbeVis) && ProbeVis.copy = 1 && ProbeVis.save = 1 && ProbeVis.cancel = 1
    , "Esc 路径拼接中三个按钮也都可见（不需要先完成）")
Check(ProbeHitLabels = "", "Esc 路径一次都没点按钮（实际 " ProbeHitLabels "）")
Check(!ProbeDoneSeen, "Esc 路径同样没有出现「完成」按钮（ProbeDoneSeen=" ProbeDoneSeen "）")
Check(EditorHwnd = 0, "Esc 取消路径没有创建标注编辑窗（EditorHwnd 仍为 0）")
Check(LayeredGuiCount() = 0, "Esc 取消路径结束后无分层窗口残留")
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

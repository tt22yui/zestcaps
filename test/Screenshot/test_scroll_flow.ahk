; ==================================================================
; GUI 回归：滚动截图主流程（手动滚动模式）
;
; 验证：
;   1) 静态区域（画面始终不变）：不投递任何输入，画面静止到阈值后自动收尾，
;      返回单帧原尺寸位图；
;   2) 取消路径：ScreenshotEscCancel 触发后立即收尾并返回 0，不留下长图；
;   3) 结束后 Esc 回调复位、提示条/缩略条窗口不残留。
;
; 只覆盖「主循环 + 收尾 + 清理」；拼接正确性由纯逻辑单测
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
    try gv1.Destroy()
    gv1 := 0
}

; 本进程的 AutoHotkey GUI 窗口数量（确认提示条/缩略条没有残留）
GuiCount() {
    return WinGetList("ahk_class AutoHotkeyGUI ahk_pid " ProcessExist()).Length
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

; ------------------------------------------------------------------
; 1) 静态区域：静止到阈值自动收尾，返回单帧
; ------------------------------------------------------------------
region := RegionSetting()
region.SetRegionRect(wl + 41, wt + 41, 300, 200)
before := GuiCount()
t0 := A_TickCount
bmp := RunScrollCapture(region)
elapsed := A_TickCount - t0

Check(bmp != 0, "静态区域返回位图")
Check(bmp && Gdip_GetImageWidth(bmp) = 300 && Gdip_GetImageHeight(bmp) = 200, "静态区域应停在单帧原尺寸")
Check(elapsed >= SCROLL_IDLE_MS, "静态区域应等静止阈值后才收尾（实际 " elapsed " ms）")
Check(ScreenshotEscCancel = 0, "结束后 Esc 回调已复位")
Check(GuiCount() = before, "结束后提示条/缩略条窗口不残留")
if bmp
    Gdip_DisposeImage(bmp)

; ------------------------------------------------------------------
; 2) 取消路径：Esc 回调触发后立即返回 0
; ------------------------------------------------------------------
region2 := RegionSetting()
region2.SetRegionRect(wl + 41, wt + 41, 300, 200)
SetTimer(CancelSoon, -600)
bmp2 := RunScrollCapture(region2)
SetTimer(CancelSoon, 0)

CancelSoon() {
    global ScreenshotEscCancel
    if ScreenshotEscCancel
        ScreenshotEscCancel.Call()
}

Check(bmp2 = 0, "取消路径应返回 0")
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

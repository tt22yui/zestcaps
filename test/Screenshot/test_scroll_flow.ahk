; 验证滚动截图主流程 RunScrollCapture（自动滚轮 + 真实抓屏 + 稳定检测 + Esc 收尾 + 资源清理）：
;   1) 静态区域（内容不变）：投递滚轮后画面无变化，应自动结束并返回单帧原尺寸；
;   2) 可滚动 Edit：自动滚轮应拼出高于选区的长图，Esc 可提前结束；
;   3) 两次流程结束后 Esc 回调复位、提示条销毁，无残留。
; 带看门狗（10 秒强制清理并退出）；结果写 %TEMP%\_tmp_scroll_flow.txt（用完即删）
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

SetTimer(Watchdog, -10000)
Watchdog() {
    global ScreenshotEscCancel
    if ScreenshotEscCancel
        try ScreenshotEscCancel.Call()
    _Cleanup()
    try FileAppend "TIMEOUT 看门狗触发`n", resultFile
    try FileAppend "TIMEOUT 看门狗触发`n", "*"   ; 同步回显到 stdout，聚合器/CI 才能看到超时原因
    ExitApp 1
}

failCount := 0
Check(cond, label) {
    global failCount
    if cond
        FileAppend "PASS " label "`n", resultFile
    else {
        FileAppend "FAIL " label "`n", resultFile
        failCount++
    }
}

_Cleanup() {
    global gv1, gv2
    try gv1.Destroy()
    try gv2.Destroy()
}

; ------------------------------------------------------------------
; 1) 静态区域：自动投递滚轮后无变化，应自动停在单帧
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

region := RegionSetting()
region.SetRegionRect(wl + 41, wt + 41, 300, 200)

bmp := RunScrollCapture(region)
Check(bmp != 0, "静态区域 RunScrollCapture 返回位图")
Check(bmp && Gdip_GetImageWidth(bmp) = 300 && Gdip_GetImageHeight(bmp) = 200, "静态区域自动停在单帧原尺寸")
Check(ScreenshotEscCancel = 0, "静态区域结束后 Esc 回调已复位")
if bmp
    Gdip_DisposeImage(bmp)

try gv1.Destroy()
gv1 := 0

; ------------------------------------------------------------------
; 2) 可滚动内容：自动滚轮应拼出高于选区的长图，定时触发 Esc 提前结束
; ------------------------------------------------------------------
text := ""
loop 200
    text .= "line " A_Index " - abcdefghijklmnopqrstuvwxyz`n"

gv2 := Gui("+AlwaysOnTop -Caption +Border")
gv2.SetFont("s10", "Consolas")
gv2.Add("Edit", "x0 y0 w300 h200 +Multi +VScroll +ReadOnly -Wrap", text)
gv2.Show("x" (wl + 40) " y" (wt + 40) " w300 h200")
Sleep 300

region2 := RegionSetting()
region2.SetRegionRect(wl + 41, wt + 41, 300, 200)

stopTimerFired := false
SetTimer(StopTimer2, 1200)
bmp2 := RunScrollCapture(region2)
SetTimer(StopTimer2, 0)

StopTimer2() {
    global ScreenshotEscCancel, stopTimerFired
    if ScreenshotEscCancel {
        SetTimer StopTimer2, 0
        stopTimerFired := true
        ScreenshotEscCancel.Call()
    }
}

Check(bmp2 != 0, "可滚动区域 RunScrollCapture 返回位图")
Check(bmp2 && Gdip_GetImageWidth(bmp2) = 300, "长图宽度与选区一致")
Check(bmp2 && Gdip_GetImageHeight(bmp2) > 200, "自动滚动后长图高度应大于选区")
Check(stopTimerFired, "Esc 在自动滚动期间可提前结束")
Check(ScreenshotEscCancel = 0, "可滚动区域结束后 Esc 回调已复位")

if bmp2
    Gdip_DisposeImage(bmp2)

_Cleanup()
try FileDelete(tmpPng)

FileAppend "DONE failCount=" failCount "`n", resultFile
try FileAppend FileRead(resultFile), "*"
try FileDelete(resultFile)
ExitApp failCount ? 1 : 0

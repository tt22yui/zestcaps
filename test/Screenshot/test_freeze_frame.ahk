; ==================================================================
; GUI 回归：截图「冻结画面」机制
;
; 验证：
;   1) FreezeFrameBegin 抓整屏快照并创建覆盖虚拟桌面的分层窗口；
;   2) 快照之后再改动屏幕内容，CaptureRegion 仍从快照裁剪（所见即所得）；
;   3) 冻结层初始位于选区蒙版之下；Hide/Show 后仍压回蒙版之下并保持置顶；
;   4) FreezeFrameEnd 后窗口销毁、CaptureRegion 自动回落实时抓屏。
;
; 驱动方式：用已知颜色的标记窗口验证像素来源（冻结前后对比），不做鼠标模拟。
; 带看门狗（12 秒强制清理并退出）；结果写 %TEMP%\_tmp_freeze_frame.txt（用完即删）。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 独立加载 Screenshot 模块链时跨模块全局静态误报，按项目约定屏蔽

resultFile := A_Temp "\_tmp_freeze_frame.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Screenshot\Screenshot.ahk"

OnError(TestOnError)
TestOnError(Thrown, Mode) {
    global resultFile
    msg := Thrown is Error ? Thrown.Message " @" Thrown.Line : String(Thrown)
    try FileAppend "ERROR: " msg "`n", resultFile
    try FileAppend "ERROR: " msg "`n", "*"
    try FreezeFrameEnd()
    ExitApp 2
    return 1
}

SetTimer(Watchdog, -12000)
Watchdog() {
    global resultFile, maskOv, marker
    try FreezeFrameEnd()
    try MaskOverlayDestroy(maskOv)
    try marker.Destroy()
    try FileAppend "TIMEOUT 看门狗触发`n", resultFile
    try FileAppend "TIMEOUT 看门狗触发`n", "*"
    ExitApp 1
}

failCount := 0
Check(cond, label) {
    global failCount, resultFile
    if cond
        FileAppend "PASS " label "`n", resultFile
    else {
        FileAppend "FAIL " label "`n", resultFile
        failCount++
    }
}

; 与正式入口一致：每显示器 DPI 感知（快照/窗口坐标均为物理像素）
prevCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -3, "Ptr")

; 标记窗口：颜色取一个桌面几乎不会出现的值
markerX := 120, markerY := 120, markerW := 160, markerH := 120
markerColor := 0x12AB34
marker := Gui("-Caption +AlwaysOnTop -DPIScale +E0x08000000")
marker.BackColor := "12AB34"
marker.Show("NA x" markerX " y" markerY " w" markerW " h" markerH)
Sleep 400

Check(FreezeFrameBegin(), "FreezeFrameBegin 返回成功")
Check(IsObject(ScreenshotFreeze), "冻结会话已登记")
Check(ScreenshotFreeze.pBmp && ScreenshotFreeze.pBmp != -1, "快照位图有效")
Check(DllCall("IsWindowVisible", "Ptr", ScreenshotFreeze.hwnd), "冻结层可见")
fzExStyle := DllCall("GetWindowLongPtr", "Ptr", ScreenshotFreeze.hwnd, "Int", -20, "Ptr")
Check((fzExStyle & 0x80000) != 0, "冻结层为分层窗口（WS_EX_LAYERED）")
Check((fzExStyle & 0x08000000) != 0, "冻结层不抢焦点（WS_EX_NOACTIVATE）")
Check((fzExStyle & 0x80) != 0, "冻结层不进 Alt+Tab（WS_EX_TOOLWINDOW）")

GetAllMonitorsBounds(&vx, &vy, &vw, &vh)
fzRect := Buffer(16)
DllCall("GetWindowRect", "Ptr", ScreenshotFreeze.hwnd, "Ptr", fzRect.Ptr)
fzL := NumGet(fzRect, 0, "Int"), fzT := NumGet(fzRect, 4, "Int")
fzR := NumGet(fzRect, 8, "Int"), fzB := NumGet(fzRect, 12, "Int")
Check(fzL = vx && fzT = vy && fzR = vx + vw && fzB = vy + vh, "冻结层覆盖整个虚拟桌面")

; 快照后销毁标记：若裁剪结果仍是指定色，说明确实取的是快照而非实时画面
marker.Destroy()
Sleep 150
region := RegionSetting()
region.SetRegionRect(markerX, markerY, markerW, markerH)
frozenBmp := CaptureRegion(region)
Check(frozenBmp != 0, "冻结模式 CaptureRegion 返回位图")
Check(frozenBmp && (Gdip_GetPixel(frozenBmp, 10, 10) & 0xFFFFFF) = markerColor
    , "裁剪内容来自快照（标记已销毁仍在图中）")
if frozenBmp
    Gdip_DisposeImage(frozenBmp)

; 屏幕合成结果：冻结层确实把快照画到了屏幕上（CAPTUREBLT 会包含分层窗口）
compositedBmp := CaptureRegionLive(region)
Check(compositedBmp && (Gdip_GetPixel(compositedBmp, 10, 10) & 0xFFFFFF) = markerColor
    , "冻结层已把快照渲染到屏幕")
if compositedBmp
    Gdip_DisposeImage(compositedBmp)

; ---- 层叠关系：冻结层必须在蒙版之下，Hide/Show 后仍能压回 ----
maskOv := MaskOverlayCreate()
MaskOverlayHole(maskOv, markerX, markerY, markerW, markerH)
Sleep 100
Check(ZOrderIndex(maskOv.hwnd) > 0 && ZOrderIndex(ScreenshotFreeze.hwnd) > 0, "蒙版与冻结层均在窗口栈中")
Check(ZOrderIndex(maskOv.hwnd) < ZOrderIndex(ScreenshotFreeze.hwnd), "初始：蒙版位于冻结层之上")

FreezeFrameHide()
Check(!DllCall("IsWindowVisible", "Ptr", ScreenshotFreeze.hwnd), "FreezeFrameHide 后冻结层不可见")
FreezeFrameShow(maskOv.hwnd)
Check(DllCall("IsWindowVisible", "Ptr", ScreenshotFreeze.hwnd), "FreezeFrameShow 后冻结层恢复可见")
Check(ZOrderIndex(maskOv.hwnd) < ZOrderIndex(ScreenshotFreeze.hwnd), "重新显示后仍压在蒙版之下")
Check(IsTopmost(ScreenshotFreeze.hwnd), "冻结层保持置顶")

MaskOverlayDestroy(maskOv)
maskOv := 0
fzHwnd := ScreenshotFreeze.hwnd
FreezeFrameEnd()
Check(!IsObject(ScreenshotFreeze), "FreezeFrameEnd 后冻结会话已清空")
Check(!WinExist("ahk_id " fzHwnd), "FreezeFrameEnd 后窗口不再存在")

; ---- 结束后回落实时抓屏 ----
liveBmp := CaptureRegion(region)
Check(liveBmp != 0, "结束冻结后 CaptureRegion 仍可抓图")
Check(liveBmp && (Gdip_GetPixel(liveBmp, 10, 10) & 0xFFFFFF) != markerColor
    , "结束冻结后抓到的是实时画面（不再含已销毁的标记）")
if liveBmp
    Gdip_DisposeImage(liveBmp)

; ---- 开关关闭：不创建冻结层，直接走实时抓屏 ----
SCREENSHOT_FREEZE := false
Check(!FreezeFrameBegin(), "关闭开关时 FreezeFrameBegin 不生效")
Check(!IsObject(ScreenshotFreeze), "关闭开关时不创建冻结会话")

DllCall("SetThreadDpiAwarenessContext", "Ptr", prevCtx, "Ptr")
FileAppend "DONE failCount=" failCount "`n", resultFile
try FileAppend FileRead(resultFile), "*"
try FileDelete(resultFile)
ExitApp failCount ? 1 : 0

; ------------------------------------------------------------------
; 窗口栈位置（EnumWindows 按 z-order 从上到下枚举，索引越小越靠上）；找不到返回 0
; ------------------------------------------------------------------
ZOrderIndex(target) {
    global fzZList
    fzZList := []
    static enumCb := CallbackCreate(_CollectZOrder)
    DllCall("EnumWindows", "Ptr", enumCb, "Ptr", 0)
    for i, h in fzZList {
        if (h = target)
            return i
    }
    return 0
}

_CollectZOrder(h, l) {
    global fzZList
    fzZList.Push(h)
    return true
}

; 是否置顶（GWL_EXSTYLE 的 WS_EX_TOPMOST 0x8）
IsTopmost(hwnd) {
    style := DllCall("GetWindowLongPtr", "Ptr", hwnd, "Int", -20, "Ptr")
    return (style & 0x8) ? true : false
}

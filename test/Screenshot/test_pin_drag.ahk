; ==================================================================
; GUI 回归：钉屏拖动跟手（WM_MOUSEMOVE 当帧落位，不依赖 10ms 定时器）
;
; 回归背景：旧实现 PinMouseMove 只记录拖动目标，靠 PinDragTick（10ms 定时器，实际粒度约
; 15.6ms）统一应用 → 光标到窗口有 1~2 帧延迟，手感发黏。现在拖动分支当帧直接落位。
; 覆盖：
;   1) 构造拖动状态并触发 PinMouseMove 后，**不等待任何定时器/Sleep**，主窗与 4 条边框
;      位置都已更新到目标（旧实现此处位置不变）；
;   2) 鼠标相对位移变化后再次 PinMouseMove，窗口继续跟随且按位移增量移动；
;   3) PinFinishDrag 收尾：drag.active 置假、位置停在最后一帧、不抛错；
;   4) 目标未变化时不重复移动（lastX/lastY 已同步）。
;
; 注意：测试会在屏幕上短暂显示钉屏窗口（约 1 秒）；带看门狗（10 秒强制清理并退出，超时按失败计）；
;       结果写入 %TEMP%\_tmp_pin_drag.txt（用完即删）。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 独立加载 Pin.ahk 时跨模块全局（EditorHwnd/ScreenshotEscCancel 等）静态误报，按项目约定屏蔽

resultFile := A_Temp "\_tmp_pin_drag.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
#Include "..\..\src\Lib\Gdip_All_v2.ahk"
#Include "..\..\src\Screenshot\Common\Overlay.ahk"
#Include "..\..\src\Screenshot\Pin.ahk"

Gdip_Startup()

; 看门狗：10 秒强制关闭全部钉屏并退出（防止窗口残留/卡死打扰用户）
SetTimer(Watchdog, -10000)
Watchdog() {
    PinCloseAll()
    try FileAppend "TIMEOUT 看门狗触发`n", A_Temp "\_tmp_pin_drag.txt"
    try FileAppend "TIMEOUT 看门狗触发`n", "*"
    ExitApp 1
}

failCount := 0
Check(cond, label) {
    global failCount
    if cond
        FileAppend "PASS " label "`n", A_Temp "\_tmp_pin_drag.txt"
    else {
        FileAppend "FAIL " label "`n", A_Temp "\_tmp_pin_drag.txt"
        failCount++
    }
}

; 从边框缓存位置推导钉屏主窗几何（分层窗口不做 WinGetPos，理由见 test_pin_resize.ahk 注释）
MainGeom(s, &x, &y, &w, &h) {
    global EDIT_BORDER_WIDTH
    s.borders[1].GetPos(&bx, &by, &bw)
    s.borders[3].GetPos(&lx, &ly, &lw, &lh)
    x := bx + EDIT_BORDER_WIDTH
    y := by + EDIT_BORDER_WIDTH
    w := bw - 2 * EDIT_BORDER_WIDTH
    h := lh
}

pBmp := Gdip_CreateBitmap(240, 160)
G := Gdip_GraphicsFromImage(pBmp)
pBrush := Gdip_BrushCreateSolid("0xFF3366CC")
Gdip_FillRectangle(G, pBrush, 0, 0, 240, 160)
Gdip_DeleteBrush(pBrush)
Gdip_DeleteGraphics(G)

MonitorGetWorkArea(1, &wl, &wt, &wr, &wb)
hwnd := PinCreateAsync(pBmp, (wl + wr) // 2, (wt + wb) // 2, "center")
s := PinSessions.Get(hwnd, 0)
Check(IsObject(s), "PinCreateAsync 注册会话")
Sleep 200

if IsObject(s) {
    MainGeom(s, &wx0, &wy0, &ww0, &wh0)
    MouseGetPos &cx, &cy

    ; 模拟「左键按下后开始拖动」：按下点比当前光标偏左上，于是目标 = 当前光标 - 按下点
    ; 预期主窗落位 (wx0 + 60, wy0 + 40)
    s.drag := { mx: cx - 60, my: cy - 40, wx: wx0, wy: wy0, tx: wx0, ty: wy0, lastX: wx0, lastY: wy0, active: true }
    PinMouseMove(0, 0, 0x200, hwnd)

    ; 关键断言：不 Sleep、不等定时器，当帧就应已落位
    MainGeom(s, &wx1, &wy1, &ww1, &wh1)
    Check(wx1 = wx0 + 60 && wy1 = wy0 + 40, "PinMouseMove 当帧落位 (实际 " (wx1 - wx0) "," (wy1 - wy0) " 期望 60,40)")
    Check(s.drag.lastX = wx1 && s.drag.lastY = wy1, "lastX/lastY 同步为已应用坐标")
    Check(ww1 = ww0 && wh1 = wh0, "拖动不改变窗口尺寸")
    s.borders[2].GetPos(&bx2, &by2)
    Check(bx2 = wx1 - EDIT_BORDER_WIDTH && by2 = wy1 + wh1, "下边框与主窗同帧跟随")

    ; 模拟光标继续右移 25px：按下点基准不变，目标增量 = 25
    s.drag.mx := cx - 60 - 25
    PinMouseMove(0, 0, 0x200, hwnd)
    MainGeom(s, &wx2, &wy2, &ww2, &wh2)
    Check(wx2 = wx1 + 25 && wy2 = wy1, "连续移动按增量跟随 (实际 +" (wx2 - wx1) ", +" (wy2 - wy1) ")")

    ; 收尾：PinFinishDrag 后状态复位、位置不变
    PinFinishDrag(hwnd, s)
    Check(!s.drag.active, "PinFinishDrag 后 drag.active 为假")
    MainGeom(s, &wx3, &wy3, &ww3, &wh3)
    Check(wx3 = wx2 && wy3 = wy2, "收尾不改变最后一帧位置")

    ; 计时参考：单次落位耗时（仅记录，不设阈值断言，避免慢机器误报）
    s.drag := { mx: cx - 10, my: cy - 10, wx: wx3, wy: wy3, tx: wx3, ty: wy3, lastX: wx3, lastY: wy3, active: true }
    t0 := A_TickCount
    loop 20 {
        s.drag.mx -= 1
        PinMouseMove(0, 0, 0x200, hwnd)
    }
    elapsed := A_TickCount - t0
    FileAppend "INFO 20 次落位总耗时 " elapsed "ms`n", A_Temp "\_tmp_pin_drag.txt"
    PinFinishDrag(hwnd, s)
}

; 关闭清理
PinCloseAll()
Check(PinSessions.Count = 0, "测试结束会话清空")

FileAppend "DONE failCount=" failCount "`n", resultFile
try FileAppend FileRead(resultFile), "*"
try FileDelete(resultFile)
ExitApp failCount ? 1 : 0

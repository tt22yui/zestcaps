; ==================================================================
; GUI 回归：钉屏 Esc 逐个关闭（从最顶层开始）
;
; 需求：多张钉屏时按一次 Esc 只退出一个，退出的是「最顶层」那一张（按系统 Z 序，不是创建顺序）。
; 覆盖：
;   1) 三张钉屏，最上面是最后创建的那张；PinEscClose 只关它，其余两张存活，会话数 3 → 2；
;   2) 把最早创建的 A 激活到最前（Z 序抬顶）后，下一次 Esc 必须关 A 而不是 B；
;   3) 最后一张被关后会话清空、Esc 热键需求归零；
;   4) 没有钉屏时再调 PinEscClose 不抛错；
;   5) PinCloseAll 仍能一次性关掉剩余全部（测试/收尾清理口径）。
;
; 注意：测试会在屏幕上短暂显示钉屏窗口（约 1~2 秒）；带看门狗（15 秒强制清理并退出，超时按失败计）；
;       结果写入 %TEMP%\_tmp_pin_esc_one.txt（用完即删）。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 独立加载 Pin.ahk 时跨模块全局（EditorHwnd/ScreenshotEscCancel 等）静态误报，按项目约定屏蔽

resultFile := A_Temp "\_tmp_pin_esc_one.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
#Include "..\..\src\Lib\Gdip_All_v2.ahk"
#Include "..\..\src\Screenshot\Common\Overlay.ahk"
#Include "..\..\src\Screenshot\Pin.ahk"

Gdip_Startup()

; 看门狗：15 秒强制关闭全部钉屏并退出（防止窗口残留/卡死打扰用户）
SetTimer(Watchdog, -15000)
Watchdog() {
    PinCloseAll()
    try FileAppend "TIMEOUT 看门狗触发`n", A_Temp "\_tmp_pin_esc_one.txt"
    try FileAppend "TIMEOUT 看门狗触发`n", "*"   ; 同步回显到 stdout，聚合器/CI 才能看到超时原因
    ExitApp 1   ; 超时按失败计（非零退出，聚合器/CI 可见）
}

failCount := 0
Check(cond, label) {
    global failCount
    if cond
        FileAppend "PASS " label "`n", A_Temp "\_tmp_pin_esc_one.txt"
    else {
        FileAppend "FAIL " label "`n", A_Temp "\_tmp_pin_esc_one.txt"
        failCount++
    }
}

; 构造一张纯色测试位图（每张钉屏独占一份，关闭时由会话释放）
MakeBmp(color) {
    b := Gdip_CreateBitmap(240, 160)
    g := Gdip_GraphicsFromImage(b)
    br := Gdip_BrushCreateSolid(color)
    Gdip_FillRectangle(g, br, 0, 0, 240, 160)
    Gdip_DeleteBrush(br)
    Gdip_DeleteGraphics(g)
    return b
}

; 等窗口销毁（WinClose 异步：WM_CLOSE 处理后会话才注销），最多 timeoutMs
WaitGone(hwnd, timeoutMs := 1500) {
    t0 := A_TickCount
    while (A_TickCount - t0 < timeoutMs) {
        if !WinExist("ahk_id " hwnd) && !PinSessions.Has(hwnd)
            return true
        Sleep 20
    }
    return false
}

MonitorGetWorkArea(1, &wl, &wt, &wr, &wb)
cy := (wt + wb) // 2

; ---- 三张钉屏：A 最早、C 最晚（新窗进入置顶带最上层）----
hA := PinCreateAsync(MakeBmp("0xFF3366CC"), wl + 300, cy, "center")
hB := PinCreateAsync(MakeBmp("0xFF33AA66"), wl + 600, cy, "center")
hC := PinCreateAsync(MakeBmp("0xFFCC6633"), wl + 900, cy, "center")
Sleep 300
Check(PinSessions.Count = 3, "三张钉屏均已注册 (实际 " PinSessions.Count ")")
Check(PinTopSessionHwnd() = hC, "最上层是最后创建的 C")

; ---- 第 1 次 Esc：只关最顶层的 C，A/B 存活 ----
PinEscClose()
Check(WaitGone(hC), "第 1 次 Esc 关闭最顶层 C")
Check(WinExist("ahk_id " hA) && WinExist("ahk_id " hB), "A/B 仍存活")
Check(PinSessions.Count = 2, "会话数 3 → 2 (实际 " PinSessions.Count ")")

; ---- 把最早创建的 A 抬到最前，再跑一次 Esc：必须关 A（按 Z 序，不按创建顺序）----
; 用 SetWindowPos(HWND_TOPMOST) 直接把 A 放到置顶带最上层（等价于用户点一下它把它调到最上面）；
; 不用 WinActivate：沙箱/前台锁会偶发拒绝激活，测试会随机失败。
DllCall("SetWindowPos", "Ptr", hA, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0003)  ; SWP_NOSIZE|SWP_NOMOVE
Sleep 150
Check(PinTopSessionHwnd() = hA, "抬顶后最上层变为 A")
PinEscClose()
Check(WaitGone(hA), "第 2 次 Esc 关闭当前最顶层 A")
Check(WinExist("ahk_id " hB), "B 仍存活")
Check(PinSessions.Count = 1, "会话数 2 → 1 (实际 " PinSessions.Count ")")

; ---- 第 3 次 Esc：关掉最后一张 B，会话清空、Esc 热键释放 ----
PinEscClose()
Check(WaitGone(hB), "第 3 次 Esc 关闭最后一张 B")
Check(PinSessions.Count = 0, "会话清空")
Check(!EscNeeded(), "Esc 热键需求归零")

; ---- 空会话下再按 Esc：不抛错、无副作用 ----
try {
    PinEscClose()
    PinEscClose()
    Check(true, "无钉屏时 PinEscClose 不抛错")
} catch as err {
    Check(false, "无钉屏时 PinEscClose 抛错: " err.Message)
}

; ---- PinCloseAll：一次性关掉剩余的 ----
hD := PinCreateAsync(MakeBmp("0xFFAA3366"), wl + 300, cy, "center")
hE := PinCreateAsync(MakeBmp("0xFF6666AA"), wl + 600, cy, "center")
Sleep 300
PinCloseAll()
Check(WaitGone(hD) && WaitGone(hE), "PinCloseAll 关闭全部剩余钉屏")
Check(PinSessions.Count = 0, "PinCloseAll 后会话清空")

FileAppend "DONE failCount=" failCount "`n", resultFile
; 回显结果到 stdout（重定向/CI 可见）并清理一次性结果文件
try FileAppend FileRead(resultFile), "*"
try FileDelete(resultFile)
ExitApp failCount ? 1 : 0

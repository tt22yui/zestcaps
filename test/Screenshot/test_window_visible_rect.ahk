; ==================================================================
; 集成测试：窗口「可见边界」检测（GetWindowVisibleRect / RegionSetting 窗口跟踪）
; 回归点：Win10/11 上 GetWindowRect/WinGetPos 会带上不可见的调整边框与投影（约 7~8px），
;         直接用它做窗口高亮/截图会让选区比可见窗口外扩（用户反馈「边缘会多」）；
;         现改用 DWM 扩展帧边界（与 ShareX 一致），本用例钉死「选区 == 可见边界且
;         严格小于窗口矩形（DWM 启用时）」。
; 带看门狗（5 秒强制清理并退出）；结果写 %TEMP%\_tmp_window_rect.txt（用完即删）
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 独立加载 Screenshot 模块链时跨模块全局静态误报，按项目约定屏蔽

resultFile := A_Temp "\_tmp_window_rect.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Screenshot\Screenshot.ahk"

SetTimer(Watchdog, -5000)
Watchdog() {
    global gv
    try gv.Destroy()
    try FileAppend "TIMEOUT 看门狗触发`n", resultFile
    try FileAppend "TIMEOUT 看门狗触发`n", "*"   ; 同步回显到 stdout，聚合器/CI 才能看到超时原因
    ExitApp 1
}

failCount := 0
Check(cond, label) {
    global failCount
    if cond {
        try FileAppend "PASS " label "`n", resultFile
    } else {
        try FileAppend "FAIL " label "`n", resultFile
        failCount++
    }
}

; 一张普通可缩放窗口（默认带 WS_CAPTION | WS_THICKFRAME，DWM 下有不可见调整边框）
gv := Gui("+AlwaysOnTop", "zestcaps-window-rect-test")
gv.AddText("w320 h200", "probe")
gv.Show("x300 y200 w340 h240")
Sleep 400   ; 等窗口绘制/DWM 帧就绪

hwnd := gv.Hwnd
r := Buffer(16)
DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", r.Ptr)
gl := NumGet(r, 0, "Int"), gt := NumGet(r, 4, "Int")
gr := NumGet(r, 8, "Int"), gb := NumGet(r, 12, "Int")

dwm := 0
try DllCall("dwmapi\DwmIsCompositionEnabled", "Int*", &dwm)

ok := GetWindowVisibleRect(hwnd, &vl, &vt, &vr, &vb)
Check(ok, "GetWindowVisibleRect 对有效窗口返回成功")
Check(vr > vl && vb > vt, "可见边界宽高为正")

; 可见边界必须被窗口矩形包含（DWM 只可能内缩，不会外扩）
Check(vl >= gl && vt >= gt && vr <= gr && vb <= gb, "可见边界被窗口矩形包含")

; 关键回归：DWM 启用时可见边界应严格小于窗口矩形（不可见边框/投影已被排除）
if dwm {
    Check((gr - gl) > (vr - vl) || (gb - gt) > (vb - vt), "DWM 启用时可见边界严格小于窗口矩形")
} else {
    Check(true, "DWM 未启用，跳过严格内缩断言")
}

; 选区内核：跟踪窗口时应取可见边界，而非 WinGetPos 的窗口矩形
region := RegionSetting()
region.SetWinID(hwnd)
region.GetRegionRect(&rl, &rt, &rw, &rh)
Check(rl = vl && rt = vt && rl + rw = vr && rt + rh = vb, "RegionSetting 窗口跟踪 == 可见边界")

try gv.Destroy()

try FileAppend "DONE failCount=" failCount "`n", resultFile
try FileAppend FileRead(resultFile), "*"
try FileDelete(resultFile)
ExitApp failCount ? 1 : 0

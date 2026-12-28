; ==================================================================
; GUI 回归：钉屏右上角图钉圆徽的 per-pixel alpha（圆外必须真透明）
;
; 背景（用户实际反馈「右上角方形钉子太丑 / 白底」）：
;   PinBadgeUpdateLayer 原走 LayeredWindowFromBitmap → Gdip_CreateHBITMAPFromBitmap，
;   后者用 background 参数（默认 0xffffffff 白）把 alpha=0 区域填成不透明白并丢弃 alpha
;   → 透明圆徽变成一块白底方块（与缩略进度条「白底」同款坑，见 test_scrollstrip_alpha）。
;   修法：改用 LayeredWindowFromBitmapAlpha（PARGB 中转 + 自建 32bpp DIB section）。
;
; 本用例验证修完后窗口真的透明：
;   1) 铺一块纯色背景窗；
;   2) 在背景上创建并显示图钉圆徽（不播放入场动画，直接全不透明帧）；
;   3) 抓屏读圆徽窗口左上角内侧像素 → 必须等于背景色（透明，不能是白）；
;   4) 再读圆徽内部蓝色区域 → 必须是强调蓝（证明徽章确实画出来了，不是没显示）；
;   5) 关闭后徽章窗口销毁、无残留。
; 走 Windows Sandbox（建可见窗口 + 抓屏），不在用户桌面跑。看门狗 15 秒；
; 结果写 %TEMP%\_tmp_pin_badge_alpha.txt
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 独立加载 Screenshot 模块链时跨模块全局静态误报，按项目约定屏蔽

resultFile := A_Temp "\_tmp_pin_badge_alpha.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false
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

Info(text) {
    global resultFile
    try FileAppend "INFO " text "`n", resultFile
    try FileAppend "INFO " text "`n", "*"
}

global bg := 0, badgeOwner := 0, badgeHwnd := 0

SetTimer Watchdog, -15000
Watchdog() {
    global resultFile
    _Cleanup()
    try FileAppend "TIMEOUT 看门狗触发`n", resultFile
    ExitApp 1
}

OnError(TestOnError)
TestOnError(Thrown, Mode) {
    global resultFile
    msg := Thrown is Error ? Thrown.Message " @" Thrown.Line : String(Thrown)
    try FileAppend "ERROR: " msg "`n", resultFile
    _Cleanup()
    ExitApp 2
}

_Cleanup() {
    global bg, badgeOwner
    if IsObject(badgeOwner)
        try PinBadgeDestroy(badgeOwner)
    badgeOwner := 0
    if IsObject(bg)
        try bg.Destroy()
    bg := 0
}

CoordMode "Pixel", "Screen"

; 背景色挑一个不容易和桌面/白色撞的绿
BG_RGB := 0x00C000

bg := Gui("-Caption +AlwaysOnTop")
bg.BackColor := Format("{:06X}", BG_RGB)
bg.Show("x0 y0 w900 h700 NA")
waited := 0
while (waited < 15 && PixelGetColor(20, 20, "RGB") != BG_RGB) {
    Sleep 100
    waited++
}
if (waited > 0)
    Info("背景窗等待 " (waited * 100) "ms 才绘出")

; 在背景窗上挂图钉圆徽（不播放入场动画，直接画不透明帧）
badgeOwner := { hwnd: bg.Hwnd, badge: 0, winW: 100, winH: 80 }
badge := PinBadgeCreate(bg.Hwnd)
badgeOwner.badge := badge
badgeHwnd := badge.hwnd
PinBadgeUpdateLayer(badge, 1.0, 255)
PinBadgePlace(badgeOwner, 400, 240, 100, 80)   ; 右上角 = (500,240)
Sleep 150

Check(DllCall("IsWindowVisible", "Ptr", badgeHwnd) = 1, "图钉徽章窗口已显示")
bx := badge.x, by := badge.y, sz := badge.size

; 圆外（窗口左上角内侧 1px）：必须透出背景绿，不能是白色方块
cCorner := PixelGetColor(bx + 1, by + 1, "RGB")
Check(cCorner = BG_RGB, Format("圆徽四角透明（期望背景色 {:06X}，实际 {:06X}）", BG_RGB, cCorner))

; 圆徽内部蓝色区域（圆心左侧 8px，避开白色图钉字形）
cx := bx + sz // 2, cy := by + sz // 2
cBlue := PixelGetColor(cx - 8, cy, "RGB")
r := (cBlue >> 16) & 0xFF, g := (cBlue >> 8) & 0xFF, b := cBlue & 0xFF
Check(b > 200 && r < 180 && g < 190, Format("圆徽内部仍为强调蓝（实际 {:06X}）", cBlue))

; 圆徽中心是白色图钉字形
cCenter := PixelGetColor(cx, cy, "RGB")
Check(((cCenter >> 16) & 0xFF) > 220 && ((cCenter >> 8) & 0xFF) > 220 && (cCenter & 0xFF) > 220
    , Format("圆徽中心为白色图钉（实际 {:06X}）", cCenter))

; 关闭清理：徽章窗口销毁
PinBadgeDestroy(badgeOwner)
badgeOwner := 0
Sleep 100
Check(!WinExist("ahk_id " badgeHwnd), "销毁后徽章窗口已关闭")

_Cleanup()
resLine := failCount ? "RESULT: FAIL(" failCount ")`n" : "RESULT: PASS`n"
FileAppend resLine, resultFile
try FileAppend resLine, "*"
ExitApp failCount ? 1 : 0

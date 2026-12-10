; ==================================================================
; GUI 回归：缩略进度条的 per-pixel alpha（空白处必须真透明）
;
; 背景（用户实际反馈「背景是白色」）：
;   ScrollStripDraw 一直用 Gdip_GraphicsClear(g, 0x00000000) 把底清成真透明，这一步没错；
;   但呈现那一步走 LayeredWindowFromBitmap → Gdip_CreateHBITMAPFromBitmap，
;   而后者会用 background 参数（默认 0xffffffff）把 alpha=0 的区域**填成不透明白**，
;   alpha 被整体丢弃。缩略条按整图等比缩放后四周全是这种空白 → 整条看起来是一块白底。
;   实测（20261210 探针）：源位图 (7,7)=0x00000000，转出来读回 0xFFFFFFFF；
;   把 background 换成 0xFF00FF00 / 0x00000000，读回就变成 0xFF00FF00 / 0xFF000000。
;   修法见 ScrollUI.ahk 的 ScrollStripPresent（PARGB 中转 + 自建 32bpp DIB section）。
;
; 本用例验证「修完以后窗口真的透明」，而不是只验证函数返回 true：
;   1) 在缩略条将要呆的位置铺一块纯色背景窗；
;   2) 造一个「远矮于条」的缩略图（只占条最底部十几像素），上方一大片是空白；
;   3) 抓屏读空白区像素 —— 必须等于旁边的背景色（透明），不能是白；
;   4) 再读缩略图区像素 —— 必须是缩略图本身的红（证明「透明」不是因为压根没画，
;      也不是整层 alpha=0 全透）；
;   5) 顺带断言 ScrollStripPresent 的返回值，以及条内确实没有出现白色。
;
; 走 Windows Sandbox（建可见窗口 + 抓屏），不在用户桌面跑。看门狗 20 秒；
; 结果写 %TEMP%\_tmp_strip_alpha.txt
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 独立加载 Screenshot 模块链时跨模块全局静态误报，按项目约定屏蔽

resultFile := A_Temp "\_tmp_strip_alpha.txt"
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

Info(text) {
    global resultFile
    try FileAppend "INFO " text "`n", resultFile
    try FileAppend "INFO " text "`n", "*"
}

global bg := 0, strip := 0

SetTimer Watchdog, -20000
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
    global bg, strip
    try ScrollStripDestroy(strip)
    strip := 0
    try bg.Destroy()
    bg := 0
}

CoordMode "Pixel", "Screen"

; 背景色挑一个不容易和桌面/白色撞的绿
BG_RGB := 0x00C000

bg := Gui("-Caption +AlwaysOnTop")
bg.BackColor := Format("{:06X}", BG_RGB)
bg.Show("x0 y0 w900 h700 NA")
; 等背景窗真正绘出来：沙箱里投递后桌面偶尔还没画完（实测见过整屏白），
;   盲等固定时长会误判成「修复失败」。这里最多等 1.5s，读不到背景色就继续往下跑（断言会如实报 FAIL）
waited := 0
while (waited < 15 && PixelGetColor(20, 20, "RGB") != BG_RGB) {
    Sleep 100
    waited++
}
if (waited > 0)
    Info("背景窗等待 " (waited * 100) "ms 才绘出")
; 选区 300×200：缩略条会被摆到 x = rect.r + 8 = 408, y = 100, w = 90, h = 200
rect := {l: 100, t: 100, r: 400, b: 300}
strip := ScrollStripCreate(rect)
if !strip {
    Check(false, "ScrollStripCreate 应返回对象（摆不下会返回 0，本用例前提不成立）")
    _Cleanup()
    ExitApp 1
}
Check(IsObject(strip) && strip.h > 0, "缩略条已创建且高度有效")
Sleep 120

; 造假画布：300 宽 × 40 行（远矮于 200 高的条 → 底部对齐后上方大片空白）
cw := 300, crows := 40
buf := Buffer(cw * crows * 4, 0)
i := 0
while (i < cw * crows) {
    ; 内存里是 BGRA 顺序，所以 ARGB 的 0xFFFF0000（不透明红）落盘后是 00 00 FF FF = 红
    ; （写成 0xFF0000FF 会得到蓝：B=FF G=00 R=00 A=FF。第一版就踩了这个，读回 0x0000FF）
    NumPut("UInt", 0xFFFF0000, buf, i * 4)
    i++
}
cv := {w: cw, rows: crows, pos: 0, h: 200, lost: false, buf: buf}

ScrollStripDraw(strip, cv)
Sleep 450   ; 等 UpdateLayeredWindow 真正呈现到屏幕

sx := 0, sy := 0, sw := 0, sh := 0
try WinGetPos(&sx, &sy, &sw, &sh, "ahk_id " strip.hwnd)
Info(Format("缩略条: x={} y={} w={} h={}", sx, sy, sw, sh))
if (sw < 1 || sh < 1) {
    Check(false, "应能取到缩略条窗口位置")
    _Cleanup()
    ExitApp 1
}

; ----- 1) 空白区：条的上部（缩略图只占底部 10 余像素）-----
blankY := sy + 40
cBlank := PixelGetColor(sx + sw // 2, blankY, "RGB")
; 参照：条左侧 20px 处、同一高度的背景色（没被任何窗口盖住）
cRef := PixelGetColor(sx - 20, blankY, "RGB")
Info(Format("空白区像素=0x{:06X}  同高度背景参照=0x{:06X}  期望背景=0x{:06X}", cBlank, cRef, BG_RGB))

Check(cRef = BG_RGB, Format("参照点应读到背景色（实际 0x{:06X}），否则说明背景窗没铺好", cRef))
Check(cBlank != 0xFFFFFF, "空白区不应是纯白（修复前 Gdip_CreateHBITMAPFromBitmap 默认 background 就是白）")
Check(cBlank = cRef, Format("空白区应与背景同色（实际 0x{:06X} vs 0x{:06X}）—— 即真透明", cBlank, cRef))

; ----- 2) 缩略图区：条的最底部，应看到缩略图本身的红 -----
thumbY := sy + sh - 3
cThumb := PixelGetColor(sx + sw // 2, thumbY, "RGB")
r := (cThumb >> 16) & 0xFF, g := (cThumb >> 8) & 0xFF, b := cThumb & 0xFF
Info(Format("缩略图区像素=0x{:06X}（R={} G={} B={}）", cThumb, r, g, b))
Check(r > 180 && g < 80 && b < 80, "缩略图区应是不透明红（证明图层确实画上去了，不是整层全透）")

; ----- 3) 条内也不该出现白色条带（扫一列采样，防「只有某几行透明」）-----
whiteRows := 0
yy := sy + 2
while (yy < sy + sh - 2) {
    if (PixelGetColor(sx + sw // 2, yy, "RGB") = 0xFFFFFF)
        whiteRows++
    yy += 10
}
Info("列采样命中白色的次数: " whiteRows)
Check(whiteRows = 0, "整条上下扫一遍不应出现白色像素（实际命中 " whiteRows " 次）")

; ----- 4) 呈现函数自身的返回值 -----
pTest := Gdip_CreateBitmap(sw, sh)
gTest := Gdip_GraphicsFromImage(pTest)
Gdip_GraphicsClear(gTest, 0x00000000)
Gdip_DeleteGraphics(gTest)
Check(ScrollStripPresent(strip.hwnd, pTest) = true, "ScrollStripPresent 全透明位图应返回 true")
Gdip_DisposeImage(pTest)
Sleep 300
cAllClear := PixelGetColor(sx + sw // 2, sy + 40, "RGB")
Info(Format("整幅全透明后空白区像素=0x{:06X}", cAllClear))
Check(cAllClear = cRef, "换成整幅全透明位图后，条内应完全看不到（读到背景色）")

_Cleanup()

if failCount {
    try FileAppend "RESULT: FAIL (" failCount ")`n", resultFile
    ExitApp 1
}
try FileAppend "RESULT: PASS`n", resultFile
ExitApp 0

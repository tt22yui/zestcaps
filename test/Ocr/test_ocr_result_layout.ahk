; ==================================================================
; OCR 结果窗 / 提示窗布局回归 —— 「复制并关闭」不得被裁切
;
; 背景（本次修的 bug）：这两个窗口都带 -DPIScale，交给 Gui 的 x/y/w/h 是**物理像素**
;   （AHK 不再缩放），但 AHK 对**字体**始终按 A_ScreenDPI/96 放大，-DPIScale 管不到字号。
;   按钮曾写死 w84 h28 → 125% 屏上 s10 的「复制并关闭」5 个汉字实测 85px 宽，超出 84px
;   边框被切掉；100% DPI 下勉强够（5 字 ≈ 68px + 左右各 8px = 84），所以只在缩放屏暴露。
;   修法：几何按**锚点所在显示器**的缩放比换算（OcrDpiScaleAt / OcrDpiPx），字号不动。
;
; 测法（不复制一份布局代码，跑真实窗口）：
;   先 SetTimer(测量, -700)，再直接调 OcrShowResult / OcrMessage —— 它们内部 WinWaitClose
;   会阻塞，而 AHK 的等待函数在等待期间照常派发定时器线程，于是「测量 → 关窗」让被测
;   函数返回。测量里按**窗口标题**找真实 hwnd，用 GetWindowRect 读控件尺寸，
;   用 WM_GETFONT + GetTextExtentPoint32 实测该控件字体下文字的像素宽（范式同
;   test\Clipboard\test_clip_list_gui.ahk 的 TextWidthPx）—— 静态控件放不下只是静默裁掉，
;   读控件属性永远看不出来，必须真量一次。
;
; 断言口径都按「锚点实际缩放比 s」表述，不写死 1.25：
;   · 控件尺寸 = Round(设计尺寸 × s)  ← 回归点：写死 84 时 s≠1 必挂
;   · 「文字装得下」（用户报的症状本身）：文字宽 ≤ 按钮宽
;   · 留白：按钮宽 - 文字宽 ≥ Round(2×8×s) - 4（左右各 8 设计像素；-4 容 GDI 的
;     advance width 与最终渲染差 ±1~2px —— 实测该值恰好等于设计留白 20px，只留 ±1 会假红）
;   · hint 分支：顶部警示 Text 与 Edit 等宽，窗口不被撑宽
;   · 「复制并关闭」真的把 Edit 里的文本写进剪贴板（点按钮走真实消息链路）
;   · OcrMessage 的 anchor := 0 默认分支（新签名）不抛错、几何按系统 DPI 换算
; ⚠️ 100% DPI 的机器上这个缺陷本来就不显现（写死的 84 恰好等于 Round(84×1)），此时
;    尺寸断言退化为「与设计值相同」；文字宽度断言仍挡得住「文案加长 / 按钮变窄」。
;    结果文件首行 INFO 会写明本次 DPI 与 s，判读时先看它。
;
; 带看门狗（25 秒：关掉所有被测窗口 + 非零退出 + 回显 TIMEOUT）
; 结果写入 %TEMP%\_tmp_ocr_result_layout.txt（沙箱里另回传一份到 C:\out）
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 跨模块全局静态误报，按项目约定屏蔽（同 test\Ocr\test_ocr.ahk）：
;   Ocr.ahk 里的 ToolbarTipShow/Hide 属于 Screenshot 工具栏，本用例只测窗口布局故不加载它

resultFile := A_Temp "\_tmp_ocr_result_layout.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

; 按 Main.ahk 的真实顺序引入依赖（Screenshot.ahk 里就是 Config → DebugLog → Gdip → Ocr 链）
#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false             ; 屏蔽日志写入，避免污染正式日志
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Lib\Gdip_All_v2.ahk"
#Include "..\..\src\Ocr\Ocr.ahk"

; 运行期异常兜底：#ErrorStdOut 只覆盖加载期，运行期未捕获异常会弹模态框把脚本卡死
; （表现为只有看门狗超时、看不到真实原因）。统一落盘 + 回传 + 非零退出。
LayoutOnError(thrown, mode) {
    global resultFile
    errText := thrown is Error
        ? thrown.Message " | what=" thrown.What " | line=" thrown.Line
        : String(thrown)
    try FileAppend "ERROR[" mode "] " errText "`n", resultFile
    try FileAppend "ERROR[" mode "] " errText "`n", "*"      ; 同步回显 stdout，聚合器才看得到原因
    try FileCopy resultFile, "C:\out\_tmp_ocr_result_layout.txt", 1
    ExitApp 1
}
OnError(LayoutOnError)

; 看门狗：25 秒强制关掉被测窗口并退出（防止窗口残留 / 卡死打扰用户）；超时按失败计
SetTimer Watchdog, -25000
Watchdog() {
    global resultFile
    try CloseOcrWindows()
    try FileAppend "TIMEOUT 看门狗触发（25s，卡在某个窗口没关掉）`n", resultFile
    try FileAppend "TIMEOUT 看门狗触发（25s，卡在某个窗口没关掉）`n", "*"
    try FileCopy resultFile, "C:\out\_tmp_ocr_result_layout.txt", 1
    ExitApp 1
}

; 关掉两个被测窗口（先好好关，关不掉就强杀；不存在时 WinClose 会抛，故都包 try）
CloseOcrWindows() {
    for title in ["识别结果", "文字识别"] {
        try WinClose title
        Sleep 80
        try WinKill title
    }
}

failCount := 0
checkNo := 0
; 每条结果带序号：聚合器只回显 FAIL/ERROR 行，序号便于定位是第几条断言出的问题
Check(cond, label) {
    global failCount, resultFile, checkNo
    checkNo++
    line := (cond ? "PASS #" : "FAIL #") checkNo " " label "`n"
    if !cond
        failCount++
    FileAppend line, resultFile
    try FileAppend line, "*"
}

; 非断言的诊断信息（DPI / 缩放比 / 窗口实际尺寸），不算通过对错
Info(label) {
    global resultFile
    line := "INFO " label "`n"
    FileAppend line, resultFile
    try FileAppend line, "*"
}

; ---- 测量小工具 ----

; 控件矩形（物理像素）。用 GetWindowRect 而非 ControlGetPos：
; 与真实像素同口径，不受 GetPos 某些选项影响（范式同 test_clip_list_gui.ahk 的 CtrlRect）
CtrlRect(hwnd) {
    r := Buffer(16)
    DllCall("GetWindowRect", "ptr", hwnd, "ptr", r)
    return { x: NumGet(r, 0, "int"), y: NumGet(r, 4, "int")
        , w: NumGet(r, 8, "int") - NumGet(r, 0, "int")
        , h: NumGet(r, 12, "int") - NumGet(r, 4, "int") }
}

; 一段文字按某控件自己的字体渲染出来有多宽（物理像素）
; 静态控件 / 按钮放不下就是静默裁掉，代码与日志里都没有痕迹，必须真量一次
TextWidthPx(text, ctrlHwnd) {
    hdc := DllCall("GetDC", "ptr", ctrlHwnd, "ptr")
    hFont := SendMessage(0x0031, 0, 0, ctrlHwnd)          ; WM_GETFONT
    old := hFont ? DllCall("SelectObject", "ptr", hdc, "ptr", hFont, "ptr") : 0
    sz := Buffer(8, 0)
    DllCall("GetTextExtentPoint32", "ptr", hdc, "str", text, "int", StrLen(text), "ptr", sz)
    if old
        DllCall("SelectObject", "ptr", hdc, "ptr", old)
    DllCall("ReleaseDC", "ptr", ctrlHwnd, "ptr", hdc)
    return NumGet(sz, 0, "int")
}

; 用真实鼠标消息点控件，走 Gui 的 Click 事件链路（合成点击绕过命中测试，
; 但这里要验的正是「Click 回调 → 写剪贴板 / 关窗」这条事件链本身，故够用）
ClickCtrl(h) {
    if !h
        return
    lp := 6 | (6 << 16)
    DllCall("SendMessage", "ptr", h, "uint", 0x0201, "uptr", 0x0001, "ptr", lp)   ; WM_LBUTTONDOWN
    DllCall("SendMessage", "ptr", h, "uint", 0x0202, "uptr", 0x0000, "ptr", lp)   ; WM_LBUTTONUP
    Sleep 150
}

; 等窗口出现（最多 timeoutMs）：定时器线程在 OcrShowResult 阻塞期间触发，
; 窗口 Show 完才建好控件，给几拍余量比「睡死 700ms 就摸」稳
WaitWindow(title, timeoutMs) {
    loop Max(1, timeoutMs // 50) {
        h := 0
        try h := WinExist(title)
        if h
            return h
        Sleep 50
    }
    return 0
}

; 窗口里所有控件对象（AHK v2 的 Gui 对象没有 GetControls()，只能按 hwnd 还原）
GuiControls(hwnd) {
    arr := []
    for h in WinGetControlsHwnd("ahk_id " hwnd) {
        c := ""
        try c := GuiCtrlFromHwnd(h)
        if IsObject(c)
            arr.Push(c)
    }
    return arr
}

; ---- 结果窗测量（结果写进全局 RES，供主流程断言）----
; doClickCopy = true 时测完就点「复制并关闭」，让 OcrShowResult 的 WinWaitClose 返回
MeasureResultWindow(doClickCopy) {
    global RES
    st := { found: false, editW: 0, editH: 0, btnW: 0, btnH: 0, btnTextW: 0
        , closeW: 0, hintW: 0, winW: 0, winH: 0, btnCopyHwnd: 0 }
    hwnd := WaitWindow("识别结果", 3000)
    if hwnd {
        wr := CtrlRect(hwnd)
        st.winW := wr.w
        st.winH := wr.h
        for c in GuiControls(hwnd) {
            typ := ""
            txt := ""
            try typ := c.Type
            try txt := c.Text
            cr := CtrlRect(c.Hwnd)
            if (typ = "Edit" && !st.editW) {
                st.editW := cr.w
                st.editH := cr.h
            } else if (typ = "Button" && txt = "复制并关闭") {
                st.btnW := cr.w
                st.btnH := cr.h
                st.btnCopyHwnd := c.Hwnd
                st.btnTextW := TextWidthPx(txt, c.Hwnd)
            } else if (typ = "Button" && txt = "关闭") {
                st.closeW := cr.w
            } else if (typ = "Text" && !st.hintW && InStr(txt, "语言包")) {
                st.hintW := cr.w           ; hint 警示行（唯一带「语言包」的 Text）
            }
        }
        st.found := (st.btnCopyHwnd != 0 && st.editW != 0)
    }
    RES := st
    if (doClickCopy && st.btnCopyHwnd)
        ClickCtrl(st.btnCopyHwnd)
}

MeasureResultNoHint() {
    MeasureResultWindow(true)
}

MeasureResultHint() {
    MeasureResultWindow(false)
    try WinClose "识别结果"
}

; ---- 提示窗测量（结果写进全局 MSG）----
MeasureMessageWindow(doClick) {
    global MSG
    st := { found: false, textW: 0, btnW: 0, btnH: 0, btnTextW: 0, btnHwnd: 0 }
    hwnd := WaitWindow("文字识别", 3000)
    if hwnd {
        for c in GuiControls(hwnd) {
            typ := ""
            txt := ""
            try typ := c.Type
            try txt := c.Text
            cr := CtrlRect(c.Hwnd)
            if (typ = "Button" && txt = "知道了") {
                st.btnW := cr.w
                st.btnH := cr.h
                st.btnHwnd := c.Hwnd
                st.btnTextW := TextWidthPx(txt, c.Hwnd)
            } else if (typ = "Text" && !st.textW) {
                st.textW := cr.w
            }
        }
        st.found := (st.btnHwnd != 0)
    }
    MSG := st
    if (doClick && st.btnHwnd)
        ClickCtrl(st.btnHwnd)
}

MeasureMessageAnchor() {
    MeasureMessageWindow(true)
}

MeasureMessageDefault() {
    MeasureMessageWindow(true)
}

; 兜底关窗：万一「点按钮」没生效，主线程会一直卡在 WinWaitClose 里。
; 到点补一刀（正常路径下窗口早已关掉，且主流程返回后会立刻注销本定时器）
ForceCloseResult() {
    try WinClose "识别结果"
}

ForceCloseMessage() {
    try WinClose "文字识别"
}

; ==================================================================
; 主流程
; ==================================================================

; ---------------- 1) 纯函数：设计尺寸 → 物理像素（不依赖本机 DPI）----------------
; 这是修复的地基：100% 必须逐像素等于原值（改动前就是这些数），缩放时线性放大。
Check(OcrDpiPx(84, 1.0) = 84, "OcrDpiPx(84, 1.0) = 84（100% 不改动原几何）")
Check(OcrDpiPx(460, 1.0) = 460, "OcrDpiPx(460, 1.0) = 460（Edit 宽 100% 不改动）")
Check(OcrDpiPx(84, 1.25) = 105, "OcrDpiPx(84, 1.25) = 105（125% 按钮宽）")
Check(OcrDpiPx(84, 2.0) = 168, "OcrDpiPx(84, 2.0) = 168（200% 按钮宽）")
Check(OcrDpiPx(28, 1.5) = 42, "OcrDpiPx(28, 1.5) = 42（150% 按钮高）")
Check(OcrDpiPx(200, 1.5) = 300, "OcrDpiPx(200, 1.5) = 300（150% Edit 高）")
Check(OcrDpiPx(320, 2.0) = 640, "OcrDpiPx(320, 2.0) = 640（200% 提示文本宽）")
Check(OcrDpiPx(80, 1.25) = 100, "OcrDpiPx(80, 1.25) = 100（125%「知道了」按钮宽）")
; 圆整口径：四舍五入而非截断（84×1.25=105 恰好整数，拿非整数档位验一下）
Check(OcrDpiPx(10, 1.25) = 13 && OcrDpiPx(8, 1.25) = 10, "OcrDpiPx 按四舍五入圆整（10×1.25=12.5→13）")

; ---------------- 2) 结果窗（无 hint）：几何与「复制并关闭」文字宽度 ----------------
anchor := { l: 200, t: 200, r: 600, b: 400 }
scale := OcrDpiScaleAt(anchor)
Info("A_ScreenDPI=" A_ScreenDPI " 锚点缩放比 s=" scale "（s=1 表示本机 100% DPI，缺陷本身不显现）")
Check(scale >= 1, "锚点缩放比应 ≥ 1（实际 " scale "）")
Check(OcrDpiScaleAt(anchor) = scale, "同一锚点两次取缩放比结果一致（" scale "）")
; 锚点在主屏：缩放比应与系统 DPI 一致（异缩放副屏不参与本用例；仅作诊断，不作硬断言）
Info("参照：A_ScreenDPI/96 = " A_ScreenDPI / 96)

RES := { found: false, editW: 0, editH: 0, btnW: 0, btnH: 0, btnTextW: 0
    , closeW: 0, hintW: 0, winW: 0, winH: 0, btnCopyHwnd: 0 }
MSG := { found: false, textW: 0, btnW: 0, btnH: 0, btnTextW: 0, btnHwnd: 0 }

clipBak := ""
clipSaved := false
try {
    clipBak := A_Clipboard
    clipSaved := true
}

SetTimer MeasureResultNoHint, -700
SetTimer ForceCloseResult, -2500
OcrShowResult("测试文本`n第二行中文", anchor, "system", "")
SetTimer ForceCloseResult, 0                   ; 被测函数已返回，撤掉兜底，别误关后面的窗
Sleep 120

Check(RES.found, "结果窗已创建并测到「复制并关闭」按钮与 Edit（标题 识别结果 · 系统）")
Info("结果窗实测：窗口 " RES.winW "x" RES.winH "，Edit " RES.editW "x" RES.editH
    "，复制按钮 " RES.btnW "x" RES.btnH "，按钮文字宽 " RES.btnTextW "，关闭按钮宽 " RES.closeW)

; 尺寸必须按锚点缩放比换算（回归点：写死 84 时 s≠1 必挂）
Check(RES.btnW = OcrDpiPx(84, scale),
    "「复制并关闭」按钮宽 = Round(84×s)（期望 " OcrDpiPx(84, scale) "，实际 " RES.btnW "）")
Check(RES.btnH = OcrDpiPx(28, scale),
    "「复制并关闭」按钮高 = Round(28×s)（期望 " OcrDpiPx(28, scale) "，实际 " RES.btnH "）")
Check(RES.editW = OcrDpiPx(460, scale),
    "Edit 宽 = Round(460×s)（期望 " OcrDpiPx(460, scale) "，实际 " RES.editW "）")
Check(RES.editH = OcrDpiPx(200, scale),
    "Edit 高 = Round(200×s)（期望 " OcrDpiPx(200, scale) "，实际 " RES.editH "）")
Check(RES.closeW = OcrDpiPx(84, scale),
    "「关闭」按钮宽与复制按钮一致（期望 " OcrDpiPx(84, scale) "，实际 " RES.closeW "）")

; 主断言（用户报的症状本身，最硬）：文字必须装得下；留白单独一条、阈值放宽容 GDI 取整误差
Check(RES.btnTextW > 0, "按钮文字宽度测量有效（" RES.btnTextW "px）")
Check(RES.btnTextW <= RES.btnW,
    "「复制并关闭」不被裁切：文字宽 " RES.btnTextW " ≤ 按钮宽 " RES.btnW "（改动前正是 85 > 84）")
; 留白口径：设计上左右各 8px，缩放后 = Round(2×8×s)；-4 是容差，不是放宽回归面 ——
; GetTextExtentPoint32 给的是 advance width，与 DrawText 实际渲染常差 ±1~2px，
; 而本机实测该差值恰好等于设计值 20px，只留 ±1 会变成偶发假红（工程师 Alex 复核过同一组数）。
padNeed := Round(16 * scale) - 4
Check(RES.btnW - RES.btnTextW >= padNeed,
    "留白够用：按钮宽 " RES.btnW " - 文字宽 " RES.btnTextW " = " (RES.btnW - RES.btnTextW)
    " ≥ " padNeed "（设计留白 Round(16×s)=" Round(16 * scale) "）")

; 有牙性自检（诊断，不判对错）：把改动前的写死 w84 拿来跟实测文字宽比一下 ——
; s=1.25 时 84 < 85，说明上面那条断言在本机 DPI 下确实咬得住这个 bug；s=1 时则装得下
; （100% DPI 本就不显现），这也是为什么尺寸断言必须按 s 表述而不能写死。
Info("有牙性自检：改动前写死的按钮宽 84 vs 实测文字宽 " RES.btnTextW " → "
    (84 < RES.btnTextW ? "会被裁切（本机 DPI 下断言有牙）" : "仍装得下（本机 s=1，缺陷不显现）"))

; 记下无 hint 时的窗口尺寸：hint 分支要拿它做「窗口没被撑宽 / 撑高一行」的对照基准
plainWinW := RES.winW
plainWinH := RES.winH

; 复制功能未回归：点「复制并关闭」应把 Edit 里的文本写进剪贴板并关窗
Check(WinExist("识别结果") = 0, "点「复制并关闭」后结果窗应已关闭")
clipText := ""
try clipText := A_Clipboard
Check(StrReplace(clipText, "`r`n", "`n") = "测试文本`n第二行中文",
    "「复制并关闭」把 Edit 文本写进剪贴板（实际 [" StrReplace(clipText, "`r`n", "<CRLF>") "]）")

; ---------------- 3) 结果窗（hint 分支）：警示行与 Edit 等宽，窗口不被撑宽 ----------------
RES := { found: false, editW: 0, editH: 0, btnW: 0, btnH: 0, btnTextW: 0
    , closeW: 0, hintW: 0, winW: 0, winH: 0, btnCopyHwnd: 0 }
hintText := "当前系统无中文识别语言包，中文可能整段丢失。可安装内置模块（约 30MB）或安装 Windows 中文语言包"
SetTimer MeasureResultHint, -700
SetTimer ForceCloseResult, -2500
OcrShowResult("测试文本", anchor, "system", hintText)
SetTimer ForceCloseResult, 0
Sleep 120

Check(RES.found, "hint 分支：结果窗已创建并测到控件")
Info("hint 分支实测：窗口 " RES.winW "x" RES.winH "，警示 Text 宽 " RES.hintW
    "，Edit " RES.editW "x" RES.editH "，复制按钮 " RES.btnW "x" RES.btnH)
Check(RES.hintW = OcrDpiPx(460, scale) && RES.hintW = RES.editW,
    "hint 警示 Text 与 Edit 等宽（警示 " RES.hintW " / Edit " RES.editW "，期望 "
    OcrDpiPx(460, scale) "）")
; 「窗口不被撑宽」用**同一窗口自己无 hint 时的宽度**做基准（实测两者都是 619@125%）：
; 比写一个算出来的上限更准 —— 历史 bug 是这段警示塞在按钮行右侧、把窗口撑到 ~700px 宽，
; 那种写法在这里会直接多出上百像素。上限那条只留作兜底（+16 容非客户区边框的取整）。
Check(RES.winW = plainWinW,
    "hint 分支窗口宽度与无 hint 时一致（" RES.winW " vs " plainWinW "，警示行没有撑宽窗口）")
Check(RES.winW <= plainWinW + 16,
    "hint 分支窗口宽度未超出无 hint 基准 +16px（" RES.winW " ≤ " (plainWinW + 16) "）")
Check(RES.winH > plainWinH,
    "hint 分支窗口比无 hint 时高（" RES.winH " > " plainWinH "：警示行确实占了顶部一行）")
Check(RES.btnW = OcrDpiPx(84, scale) && RES.btnH = OcrDpiPx(28, scale),
    "hint 分支下按钮尺寸不变（" RES.btnW "x" RES.btnH "）")
Check(RES.btnTextW <= RES.btnW,
    "hint 分支下「复制并关闭」仍不被裁切（文字宽 " RES.btnTextW " ≤ 按钮宽 " RES.btnW "）")

; ---------------- 4) 提示窗 OcrMessage：anchor 版 & 默认 anchor := 0 版 ----------------
; 「没有识别到文字」是真实分支（OcrRun 里 res.text = "" 时走这里），200% 下 3 个汉字也会溢出
MSG := { found: false, textW: 0, btnW: 0, btnH: 0, btnTextW: 0, btnHwnd: 0 }
SetTimer MeasureMessageAnchor, -700
SetTimer ForceCloseMessage, -2500
OcrMessage("没有识别到文字。`n`n可能是：画面里没有可识别的文字、字号太小，`n或识别引擎缺少中文模型 / 语言包。", anchor)
SetTimer ForceCloseMessage, 0
Sleep 120

Check(MSG.found, "提示窗（无文字分支）已创建并测到「知道了」按钮")
Info("提示窗实测：文本宽 " MSG.textW "，知道了按钮 " MSG.btnW "x" MSG.btnH "，文字宽 " MSG.btnTextW)
Check(MSG.btnW = OcrDpiPx(80, scale),
    "「知道了」按钮宽 = Round(80×s)（期望 " OcrDpiPx(80, scale) "，实际 " MSG.btnW "）")
Check(MSG.btnH = OcrDpiPx(28, scale),
    "「知道了」按钮高 = Round(28×s)（期望 " OcrDpiPx(28, scale) "，实际 " MSG.btnH "）")
Check(MSG.textW = OcrDpiPx(320, scale),
    "提示文本宽 = Round(320×s)（期望 " OcrDpiPx(320, scale) "，实际 " MSG.textW "）")
Check(MSG.btnTextW <= MSG.btnW,
    "「知道了」不被裁切：文字宽 " MSG.btnTextW " ≤ 按钮宽 " MSG.btnW)
Check(MSG.btnW - MSG.btnTextW >= padNeed,
    "「知道了」留白够用：" (MSG.btnW - MSG.btnTextW) " ≥ " padNeed)
Check(WinExist("文字识别") = 0, "点「知道了」后提示窗应已关闭（Click 事件链路通）")

; 新签名 OcrMessage(msg, anchor := 0)：不传 anchor 时回退系统 DPI，不能抛错、几何照旧换算
sysScale := A_ScreenDPI / 96
MSG := { found: false, textW: 0, btnW: 0, btnH: 0, btnTextW: 0, btnHwnd: 0 }
SetTimer MeasureMessageDefault, -700
SetTimer ForceCloseMessage, -2500
OcrMessage("默认 anchor 分支（不传第二个参数）")
SetTimer ForceCloseMessage, 0
Sleep 120

Check(MSG.found, "OcrMessage 省略 anchor 参数（:= 0 默认值）仍能正常建窗")
Check(MSG.btnW = OcrDpiPx(80, sysScale),
    "默认 anchor 分支按系统 DPI 换算：按钮宽期望 " OcrDpiPx(80, sysScale) "，实际 " MSG.btnW)
Check(WinExist("文字识别") = 0, "默认 anchor 分支点「知道了」后窗口应已关闭")

; ---------------- 收尾 ----------------
Check(WinExist("识别结果") = 0 && WinExist("文字识别") = 0, "收尾：不应残留任何被测窗口")
if clipSaved
    try A_Clipboard := clipBak

FileAppend "DONE failCount=" failCount "`n", resultFile
try FileCopy resultFile, "C:\out\_tmp_ocr_result_layout.txt", 1
ExitApp(failCount ? 1 : 0)

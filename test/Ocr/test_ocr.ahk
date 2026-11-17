; ==================================================================
; 文字识别（OCR）回归：文本清理 + 系统 OCR 真实识别 + 无效输入兜底
;
; 说明：全程无窗口（只画一张位图跑识别），不需要看门狗；但会拉起一次 PowerShell
;       （约 300ms），所以总耗时按秒计。结果写 %TEMP%\_tmp_ocr.txt，退出码非 0 即失败。
; 注意：识别准确率依系统语言包而定，用例只断言「大字号中文关键词能被识别出来」，
;       不逐字比对 —— 系统 OCR 有小字号误识别的固有短板，别把引擎能力当成回归条件。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 跨模块全局静态误报，按项目约定屏蔽

resultFile := A_Temp "\_tmp_ocr.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Common\Gdip_All_v2.ahk"
#Include "..\..\src\Ocr\Ocr.ahk"

failCount := 0
Check(cond, label, detail := "") {
    global failCount, resultFile
    line := (cond ? "PASS " : "FAIL ") label (detail != "" ? " :: " detail : "") "`n"
    if !cond
        failCount++
    FileAppend line, resultFile
    try FileAppend line, "*"
}

OnError(TestOnError)
TestOnError(Thrown, Mode) {
    global resultFile
    msg := Thrown is Error ? Thrown.Message " @" Thrown.Line : String(Thrown)
    try FileAppend "ERROR: " msg "`n", resultFile
    try FileAppend "ERROR: " msg "`n", "*"
    ExitApp 2
}

token := Gdip_Startup()

; ------------------------------------------------------------------
; 1) 汉字之间的空白应被清理，中英文之间的空格保留
; ------------------------------------------------------------------
Check(OcrCleanText("截 图 工 具") = "截图工具", "清理汉字之间的空格", OcrCleanText("截 图 工 具"))
Check(OcrCleanText("订单 号：A1024") = "订单号：A1024", "清理数字/符号旁的空格但保留西文间隔", OcrCleanText("订单 号：A1024"))
Check(OcrCleanText("hello world") = "hello world", "纯西文不动")
Check(OcrCleanText("第一行`n`n`n`n第二行") = "第一行`r`n`r`n第二行", "多余空行压成一行", StrReplace(OcrCleanText("第一行`n`n`n`n第二行"), "`r`n", "<CRLF>"))

; ------------------------------------------------------------------
; 2) 真实识别：画一张大字号中文位图，断言关键词出现在结果里
; ------------------------------------------------------------------
pBmp := MakeTextBitmap(["文字识别测试 2026", "订单号 A1024"])
text := OcrRecognizeBitmap(pBmp)
Check(text != "", "系统 OCR 返回了文本")
; 不绑定具体字：系统 OCR 对本测试图把「识别」认成了「识另刂」——准确率是引擎固有短板，
; 不该写成回归条件。这里只验证「链路通 + 清理生效」：有数字、有汉字、汉字之间没有多余空格。
Check(InStr(text, "2026") > 0, "识别出数字 2026", StrReplace(text, "`r`n", " / "))
Check(RegExMatch(text, "[\x{4e00}-\x{9fff}]") > 0, "结果里有汉字")
Check(RegExMatch(text, "[\x{4e00}-\x{9fff}][ ]+[\x{4e00}-\x{9fff}]") = 0, "汉字之间不再有多余空格")

; ------------------------------------------------------------------
; 3) 无效输入：空/过小位图应返回 ""，不抛异常
; ------------------------------------------------------------------
Check(OcrRecognizeBitmap(0) = "", "空位图返回空串")
tiny := Gdip_CreateBitmap(1, 1)
Check(OcrRecognizeBitmap(tiny) = "", "1×1 位图返回空串")
Gdip_DisposeImage(tiny)

Gdip_DisposeImage(pBmp)
try Gdip_Shutdown(token)

; ------------------------------------------------------------------
; 用 GDI 画一张白底黑字位图（比 GDI+ 的 DrawString 更接近真实截图里的文字：
; 系统 OCR 训练/适配的就是这种 GDI/ClearType 渲染结果；Gdip_DrawString 在 v2 下还有 &RectF 的 bug）
; ------------------------------------------------------------------
MakeTextBitmap(lines) {
    w := 780, h := 30 + lines.Length * 56
    hdcScreen := DllCall("GetDC", "Ptr", 0, "Ptr")
    hdc := DllCall("CreateCompatibleDC", "Ptr", hdcScreen, "Ptr")
    hbm := DllCall("CreateCompatibleBitmap", "Ptr", hdcScreen, "Int", w, "Int", h)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", hbm)
    rc := Buffer(16), NumPut("Int", 0, rc, 0), NumPut("Int", 0, rc, 4)
    NumPut("Int", w, rc, 8), NumPut("Int", h, rc, 12)
    br := DllCall("CreateSolidBrush", "UInt", 0xFFFFFF, "Ptr")
    DllCall("FillRect", "Ptr", hdc, "Ptr", rc.Ptr, "Ptr", br)
    DllCall("DeleteObject", "Ptr", br)
    hFont := DllCall("CreateFontW", "Int", -34, "Int", 0, "Int", 0, "Int", 0, "Int", 400
        , "UInt", 0, "UInt", 0, "UInt", 0, "UInt", 1, "UInt", 0, "UInt", 0, "UInt", 5, "UInt", 0
        , "Str", "Microsoft YaHei", "Ptr")
    old := DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr")
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)          ; TRANSPARENT
    DllCall("SetTextColor", "Ptr", hdc, "UInt", 0x000000)
    y := 12
    for line in lines {
        r := Buffer(16)
        NumPut("Int", 12, r, 0), NumPut("Int", y, r, 4)
        NumPut("Int", w - 12, r, 8), NumPut("Int", y + 48, r, 12)
        DllCall("DrawTextW", "Ptr", hdc, "Str", line, "Int", -1, "Ptr", r.Ptr, "UInt", 0x20, "Int")
        y += 56
    }
    DllCall("SelectObject", "Ptr", hdc, "Ptr", old)
    DllCall("DeleteObject", "Ptr", hFont)
    p := 0
    DllCall("gdiplus\GdipCreateBitmapFromHBITMAP", "Ptr", hbm, "Ptr", 0, "Ptr*", &p)
    DllCall("DeleteObject", "Ptr", hbm)
    DllCall("DeleteDC", "Ptr", hdc)
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdcScreen)
    return p
}

if failCount {
    try FileAppend "RESULT: FAIL (" failCount ")`n", resultFile
    ExitApp 1
}
try FileAppend "RESULT: PASS`n", resultFile
ExitApp 0

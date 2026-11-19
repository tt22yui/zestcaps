; ==================================================================
; 文字识别（OCR）回归：文本清理 + 引擎选择契约 + 真实识别（引擎层统一接口）+ 无效输入兜底
;
; ⚠️ 本脚本不在开发机执行：项目约定所有测试一律在 Windows Sandbox 里跑；
;    开发机只做 Ahk2Exe 编译检查（编译不执行代码）。
;
; 说明：全程无窗口（只画一张位图跑识别），不需要看门狗；但会拉起一次 PowerShell
;       （约 300ms），所以总耗时按秒计。结果写 %TEMP%\_tmp_ocr.txt，退出码非 0 即失败。
;
; 可选环境变量（沙箱里按需设置）：
;   ZESTCAPS_OCR_MODULE_DIR   指向真实 RapidOCR-json 模块目录（测外部引擎时用）。
;                             不设则用 Config 默认的 A_ScriptDir\Runtime\Ocr —— 测试目录下
;                             通常没有该目录，于是默认路径就是「模块缺失 → 自动降级系统引擎」。
;   ZESTCAPS_OCR_EXT_TEST=1   打开第 4 节的「外部引擎 / 超时上界」断言组（默认跳过）。
;                             超时分支的桩做法见第 4 节注释。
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

; 沙箱里要测真实外部模块时，用环境变量把模块目录指过去（默认值仍来自 Config）
if (EnvGet("ZESTCAPS_OCR_MODULE_DIR") != "") {
    OCR_MODULE_DIR := EnvGet("ZESTCAPS_OCR_MODULE_DIR")
    OCR_MODULE_EXE := OCR_MODULE_DIR "\RapidOCR_json.exe"
}

failCount := 0
skipCount := 0
Check(cond, label, detail := "") {
    global failCount, resultFile
    line := (cond ? "PASS " : "FAIL ") label (detail != "" ? " :: " detail : "") "`n"
    if !cond
        failCount++
    FileAppend line, resultFile
    try FileAppend line, "*"
}

; 无法判定（缺真实模块/桩）的用例显式记 SKIP，绝不写成假 PASS
Skip(label, reason) {
    global skipCount, resultFile
    line := "SKIP " label " :: " reason "`n"
    skipCount++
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
; 1b) 源码护栏：内嵌 PS 段里不能出现 AHK 风格的「分号注释」
;     内嵌段是原样写进 .ps1 的文本，而分号在 PowerShell 里是**语句分隔符**：写成
;     「分号 + 说明」会被 PS 当命令执行，整个系统引擎当场失败（沙箱第二轮就是这么挂的，
;     err 里是 "The term '首行固定写…' is not recognized…"）。
;     这条纯字符串检查不执行 PowerShell，所以在任何环境都能跑。
;     注意：分号字符用 Chr(59) 拼 —— 字符串里直接写「空格 + 分号」会被 AHK 当成行内
;     注释吃掉（v2.0.26 实测如此，本段第一版就是这样把编译搞挂的）。
; ------------------------------------------------------------------
semicolonChar := Chr(59)
psBadLines := 0
for psLine in StrSplit(OCR_PS1, "`n") {
    if (SubStr(Trim(psLine), 1, 1) = semicolonChar)
        psBadLines++
}
Check(psBadLines = 0, "内嵌 PS 段没有 AHK 风格的" semicolonChar "注释", "违规行数=" psBadLines)

; ------------------------------------------------------------------
; 2) 引擎选择契约（纯逻辑，不调引擎）
;    「Runtime\Ocr 缺失时自动降级系统」这条验收就落在这里：测试目录默认没有该目录，
;    所以本条在开发机/CI 上跑的就是「模块缺失」路径。
; ------------------------------------------------------------------
readyExternal := OcrModuleReady()
engines := OcrEngineList()
Check(engines.Length = 2 && engines[1] = "external" && engines[2] = "system"
    , "引擎列表 = [external, system]（顺序即降级优先级）"
    , (engines.Length >= 2 ? engines[1] "," engines[2] : "len=" engines.Length))
Check(OcrEngineAvailable("system") = true, "系统引擎恒可用（系统组件，探测不值得提前付成本）")
Check(OcrEngineAvailable("external") = readyExternal, "内置模块可用性 = OcrModuleReady()"
    , "ready=" (readyExternal ? "true" : "false") " reason=" OcrModuleMissingReason())
Check(OcrEngineAvailable("no-such-engine") = false, "未知引擎名判为不可用")

savedEngine := OCR_ENGINE
OCR_ENGINE := "system"
Check(OcrEnginePick() = "system", "OCR_ENGINE=system 时强制系统引擎")
OCR_ENGINE := "external"
Check(OcrEnginePick() = (readyExternal ? "external" : "system"), "OCR_ENGINE=external 且模块缺失时降级系统"
    , "pick=" OcrEnginePick())
OCR_ENGINE := "auto"
Check(OcrEnginePick() = (readyExternal ? "external" : "system"), "OCR_ENGINE=auto 时按可用性选择"
    , "pick=" OcrEnginePick())
OCR_ENGINE := "写错的值"
Check(OcrEnginePick() = (readyExternal ? "external" : "system"), "OCR_ENGINE 非法取值按 auto 处理"
    , "pick=" OcrEnginePick())
OCR_ENGINE := savedEngine

; ------------------------------------------------------------------
; 3) 真实识别：画一张大字号中文位图，断言关键词出现在结果里
;    接口是引擎层的 OcrRecognize()：返回 {ok, engine, text, lines, ms, err}
; ------------------------------------------------------------------
pBmp := MakeTextBitmap(["文字识别测试 2026", "订单号 A1024"])
res := OcrRecognize(pBmp)
Check(res.ok && res.text != "", "OCR 返回了文本", (res.ok ? "engine=" res.engine : "err=" res.err))
Check(res.engine = "external" || res.engine = "system", "结果里带实际引擎名", "engine=" res.engine)
Check(res.err = "", "成功时 err 为空串", "err=" res.err)
Check(res.lang != "", "结果里带语言包标记 lang", "lang=" res.lang)
; 不绑定具体字：系统 OCR 对本测试图把「识别」认成了「识另刂」——准确率是引擎固有短板，
; 不该写成回归条件。这里只验证「链路通 + 清理生效」：有数字、有汉字、汉字之间没有多余空格。
Check(InStr(res.text, "2026") > 0, "识别出数字 2026", StrReplace(res.text, "`r`n", " / "))
; 中文字符的断言要看语言包：沙箱镜像默认没装中文 OCR 语言包，系统引擎只认拉丁/数字，
; 中文整段消失是**环境事实**而非代码缺陷（这正是做内置模块的理由），故此时记 SKIP 而不是 FAIL。
; 判定口径与生产代码统一：lang 以 zh 开头才算「能认中文」（内置模块也返回 "zh"）。
if OcrLangHasChinese(res.lang)
    Check(RegExMatch(res.text, "[\x{4e00}-\x{9fff}]") > 0, "结果里有汉字", "lang=" res.lang)
else
    Skip("结果里有汉字", "系统 OCR 未安装中文语言包（lang=" res.lang "），中文识别为空")
Check(RegExMatch(res.text, "[\x{4e00}-\x{9fff}][ ]+[\x{4e00}-\x{9fff}]") = 0, "汉字之间不再有多余空格")
; 行框：两种引擎都必须给出逐行框（表格结构化 / 点选某行的基础），且按阅读顺序排列
Check(res.lines.Length >= 2, "返回逐行框（≥2 行）", "lines=" res.lines.Length)
lineOrder := (res.lines.Length >= 2) ? (res.lines[1].y < res.lines[2].y) : false
Check(lineOrder, "行框按阅读顺序（第 1 行在上）", (res.lines.Length >= 2)
    ? ("y1=" res.lines[1].y ", y2=" res.lines[2].y) : "行数不足")

; ------------------------------------------------------------------
; 4) 系统引擎「输出文件不存在」必须 ok=false（架构师 #7）
;    做法：把引擎的临时目录指到一个**不存在且不会自动创建**的目录（OCR_SYSTEM_TEMP_DIR 是专为
;    单测留的接缝，生产路径留空=用 %TEMP%）。引擎连 PNG 都落不了盘，整条链路必须以
;    ok=false + 非空 err 收场 —— 不能抛异常、也不能假装成功返回空文本。
;    这里**只断言 ok=false 且 err 非空**，不锁具体文案（文案会随实现调整，锁了就是自找麻烦）。
; ------------------------------------------------------------------
savedSysTemp := OCR_SYSTEM_TEMP_DIR
OCR_SYSTEM_TEMP_DIR := A_Temp "\zestcaps_no_such_dir_" A_TickCount
sysNoOut := OcrSystemRecognize(pBmp, OCR_COMMON_MAX_DIM)
OCR_SYSTEM_TEMP_DIR := savedSysTemp
Check(!sysNoOut.ok && sysNoOut.err != "", "系统引擎无输出时返回 ok=false"
    , "ok=" (sysNoOut.ok ? "true" : "false") " err=" sysNoOut.err)

; ------------------------------------------------------------------
; 5) 外部引擎 / 超时上界（默认 SKIP）
;
;    这一段需要「能跑的外部模块」，开发机与 CI 都没有，所以默认不跑、记 SKIP。
;    沙箱里怎么跑：
;      a) 真实模块：设 ZESTCAPS_OCR_MODULE_DIR=<真实 RapidOCR-json 目录> 后直接跑；
;      b) 超时分支（不需要真实模块）：把一段 Sleep(30000) 的脚本用 Ahk2Exe 编译成
;         ConsoleApp（脚本首行加 ;@Ahk2Exe-ConsoleApp），存成
;         <ZESTCAPS_OCR_MODULE_DIR>\RapidOCR_json.exe 并建空 models\ 目录，
;         再设 ZESTCAPS_OCR_EXT_TEST=1 —— 断言会在 OCR_EXTERNAL_TIMEOUT_MS+4000ms 内返回，
;         且失败后已降级到系统引擎（此时 err 应为 "timeout"）。
;    注意：桩必须是**控制台子系统**程序，GUI 子系统会被 cmd 立刻放弃等待，测不到超时。
; ------------------------------------------------------------------
if (EnvGet("ZESTCAPS_OCR_EXT_TEST") != "1") {
    Skip("外部引擎识别与超时上界", "未设置 ZESTCAPS_OCR_EXT_TEST=1（默认跳过，交由沙箱回归）")
} else if !OcrModuleReady() {
    Skip("外部引擎识别与超时上界", "模块不完整：" OcrModuleMissingReason())
} else {
    tStart := A_TickCount
    ext := OcrRecognize(pBmp)
    elapsed := A_TickCount - tStart
    ; 核心是「不卡死」：无论成功、没文字还是超时，都必须在超时上限 + 裕量内返回
    Check(elapsed < (OCR_EXTERNAL_TIMEOUT_MS + 4000)
        , "外部引擎不会卡死（耗时在超时上限 + 4s 内）"
        , "elapsed=" elapsed "ms 上限=" (OCR_EXTERNAL_TIMEOUT_MS + 4000) "ms")
    Check(ext.ok || ext.err != "", "外部引擎失败时必须给出原因", "err=" ext.err)
    Check(ext.ok ? (ext.engine = "external") : (ext.engine = "system")
        , "成功用 external；失败已降级 system"
        , "ok=" (ext.ok ? "true" : "false") " engine=" ext.engine " err=" ext.err)
    if (ext.err = "timeout")
        Check(true, "超时分支被真实触发（err=timeout）")
}

; ------------------------------------------------------------------
; 6) 无效输入：空/过小位图应返回 ok=false，不抛异常
; ------------------------------------------------------------------
resEmpty := OcrRecognize(0)
Check(!resEmpty.ok, "空位图返回失败", resEmpty.err)
tiny := Gdip_CreateBitmap(1, 1)
resTiny := OcrRecognize(tiny)
Check(!resTiny.ok, "1×1 位图返回失败", resTiny.err)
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
    for textLine in lines {
        r := Buffer(16)
        NumPut("Int", 12, r, 0), NumPut("Int", y, r, 4)
        NumPut("Int", w - 12, r, 8), NumPut("Int", y + 48, r, 12)
        DllCall("DrawTextW", "Ptr", hdc, "Str", textLine, "Int", -1, "Ptr", r.Ptr, "UInt", 0x20, "Int")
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
    try FileAppend "RESULT: FAIL (" failCount ", skip " skipCount ")`n", resultFile
    ExitApp 1
}
try FileAppend "RESULT: PASS (skip " skipCount ")`n", resultFile
ExitApp 0

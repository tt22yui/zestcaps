; ==================================================================
; 文字识别（OCR）：调用系统自带的 Windows.Media.Ocr
;
; 为什么用系统 OCR 而不是自带 PaddleOCR/Tesseract：
;   - 零体积：不往仓库里塞 12~60MB 的模型与运行时，也不引入 native 模块；
;   - 系统已有中文识别（zh-Hans-CN 随语言包安装），离线、免费、无授权问题；
;   - 代价是准确率一般（实测 11pt 中文偶有错字、汉字间会插空格），因此结果窗必须可编辑，
;     错字让用户就地改 —— 这也是结果窗默认是 Edit 而不是只读 Text 的原因。
;   识别链路：AHK 存 PNG → PowerShell 走 WinRT → 写 UTF-8 文本 → AHK 读回。
;   PS 脚本内嵌在下面，运行时写到临时目录：本程序是单文件绿色工具，不该为它多带一个外部文件。
;
; 实测（Win10 21H2，780×220 测试图）：从进程启动到出结果约 255ms。
; 注意：PowerShell 5.1 按 ANSI 读 .ps1，写文件必须带 BOM，否则中文/引号会被解析坏。
; ==================================================================

; 内嵌的 PowerShell 辅助脚本（UTF-8 BOM 写入临时目录后执行；不含反引号，避免 AHK 转义）
global OCR_PS1 := '
(
param([string]$In, [string]$Out)
$ErrorActionPreference = 'Stop'
try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
    $null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType = WindowsRuntime]
    $null = [Windows.Storage.StorageFile, Windows.Foundation, ContentType = WindowsRuntime]
    $asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
            $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
            $_.GetParameters()[0].ParameterType.Name -like 'IAsyncOperation*'
        })[0]
    function Await($op, $type) {
        $t = $asTask.MakeGenericMethod($type).Invoke($null, @($op))
        $t.Wait(-1) | Out-Null
        $t.Result
    }
    $file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($In)) ([Windows.Storage.StorageFile])
    $stream = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
    $decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
    $bmp = Await ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
    $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
    if ($null -eq $engine) { throw 'no OCR recognizer language installed' }
    $res = Await ($engine.RecognizeAsync($bmp)) ([Windows.Media.Ocr.OcrResult])
    $sb = New-Object System.Text.StringBuilder
    foreach ($line in $res.Lines) { [void]$sb.AppendLine($line.Text) }
    [System.IO.File]::WriteAllText($Out, $sb.ToString(), [System.Text.Encoding]::UTF8)
    'OK'
}
catch {
    [System.IO.File]::WriteAllText($Out, 'ERR ' + $_.Exception.Message, [System.Text.Encoding]::UTF8)
    'ERR'
}
)'

; 系统 OCR 单边上限（Windows.Media.Ocr.OcrEngine.MaxImageDimension），超出直接判失败
global OCR_MAX_DIM := 10000

; ------------------------------------------------------------------
; 识别一张位图，返回文本；失败返回 ""（原因写 DebugLog）
; pBmp 由调用方持有，本函数只读不改
; ------------------------------------------------------------------
OcrRecognizeBitmap(pBmp) {
    global OCR_PS1, OCR_MAX_DIM
    if !pBmp
        return ""
    w := Gdip_GetImageWidth(pBmp), h := Gdip_GetImageHeight(pBmp)
    if (w < 2 || h < 2)
        return ""
    if (w > OCR_MAX_DIM || h > OCR_MAX_DIM) {
        DebugLog("OCR: 图像过大（" w "×" h "），超过系统 OCR 上限 " OCR_MAX_DIM)
        return ""
    }
    png := A_Temp "\zestcaps_ocr_in.png"
    txt := A_Temp "\zestcaps_ocr_out.txt"
    ps1 := A_Temp "\zestcaps_ocr.ps1"
    try FileDelete(txt)
    if (Gdip_SaveBitmapToFile(pBmp, png) != 0) {
        DebugLog("OCR: 保存临时 PNG 失败")
        return ""
    }
    if !OcrWriteScript(ps1) {
        DebugLog("OCR: 写辅助脚本失败")
        return ""
    }
    ; -WindowStyle Hidden：不要闪黑框；RunWait 的 "Hide" 再兜一层
    cmd := Format('powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden'
        . ' -File "{}" -In "{}" -Out "{}"', ps1, png, txt)
    try RunWait(cmd, , "Hide")
    text := ""
    if FileExist(txt)
        try text := FileRead(txt, "UTF-8")
    try FileDelete(png)
    try FileDelete(txt)
    if (SubStr(text, 1, 4) = "ERR ") {
        DebugLog("OCR 失败: " SubStr(text, 5))
        return ""
    }
    return OcrCleanText(text)
}

; ------------------------------------------------------------------
; 写辅助脚本（每次覆盖，避免残留旧版本）；FileOpen 的 "UTF-8" 会带 BOM，PS 5.1 才认中文
; ------------------------------------------------------------------
OcrWriteScript(path) {
    global OCR_PS1
    try FileDelete(path)
    try {
        f := FileOpen(path, "w", "UTF-8")
        if !f
            return false
        f.Write(OCR_PS1)
        f.Close()
        return true
    } catch {
        return false
    }
}

; ------------------------------------------------------------------
; 清理识别文本：系统 OCR 会把汉字逐字用空格隔开（「截 图 工 具」），这里把汉字之间的空白去掉；
; 中英文之间的空格保留（那是正常的排版分隔）。行尾统一 CRLF，末尾多余空行去掉。
; ------------------------------------------------------------------
OcrCleanText(text) {
    text := StrReplace(text, "`r`n", "`n")
    ; 两个汉字之间的空白直接删掉。注意只吃「行内空白」([^\S\r\n])：
    ; 用 \s 会把换行也吃掉，整段中文会被连成一行
    text := RegExReplace(text, "(?<=[\x{4e00}-\x{9fff}\x{3000}])[^\S\r\n\x{3000}]*[\x{3000}]+[^\S\r\n]*(?=[\x{4e00}-\x{9fff}\x{3000}])", "")
    text := RegExReplace(text, "(?<=[\x{4e00}-\x{9fff}])[ \t]+(?=[\x{4e00}-\x{9fff}])", "")
    text := RegExReplace(text, "\n{3,}", "`n`n")
    text := RegExReplace(text, "\s+$", "")
    return StrReplace(text, "`n", "`r`n")
}

; ------------------------------------------------------------------
; 识别并在结果窗里展示（阻塞到窗口关闭）
; pBmp：待识别位图；anchor：{l,t,r,b} 用来摆窗口
; ------------------------------------------------------------------
OcrRun(pBmp, anchor) {
    global ScreenshotEscCancel
    if !pBmp
        return
    ; 识别是同步的（约 300~500ms），期间界面不响应属正常；先给用户一个「在处理」的反馈
    ToolbarTipShow("正在识别文字…", (anchor.l + anchor.r) // 2, anchor.b + 4, false)
    text := OcrRecognizeBitmap(pBmp)
    ToolbarTipHide()
    if (text = "") {
        OcrMessage("没有识别到文字。`n`n可能是：画面里没有可识别的文字、字号太小，`n或系统未安装中文识别语言包。", anchor)
        return
    }
    ; 结果窗打开期间，Esc 归它自己（关闭窗口），不要顺带取消整个截图会话
    savedEsc := ScreenshotEscCancel
    ScreenshotEscCancel := 0
    try OcrShowResult(text, anchor)
    finally ScreenshotEscCancel := savedEsc
}

; ------------------------------------------------------------------
; 结果窗：可编辑文本框（OCR 必然有错字，能改才实用）+ 复制 / 关闭
; ------------------------------------------------------------------
OcrShowResult(text, anchor) {
    g := Gui("+AlwaysOnTop +Resize -DPIScale", "识别结果")
    g.SetFont("s10", "Microsoft YaHei")
    g.MarginX := 10
    g.MarginY := 8
    g.BackColor := "F7F7F8"
    ed := g.Add("Edit", "w460 h200 +Multi VScroll WantReturn", text)
    btnCopy := g.Add("Button", "x10 y+10 w84 h28 Default", "复制并关闭")
    g.Add("Button", "x+8 w84 h28", "关闭").OnEvent("Click", (*) => g.Destroy())
    g.Add("Text", "x+12 yp+7 c707070", "可先改错字，再复制")
    btnCopy.OnEvent("Click", (*) => (A_Clipboard := ed.Text, g.Destroy()))
    g.OnEvent("Escape", (*) => g.Destroy())
    g.OnEvent("Close", (*) => g.Destroy())
    ; 放在锚点下方；放不下翻到上方；再钳制到工作区
    g.Show("Hide AutoSize")
    g.GetPos(, , &gw, &gh)
    idx := MonitorIndexAt((anchor.l + anchor.r) // 2, (anchor.t + anchor.b) // 2)
    MonitorGetWorkArea(idx, &ml, &mt, &mr, &mb)
    x := Min(Max(anchor.l, ml), mr - gw)
    y := anchor.b + 8
    if (y + gh > mb)
        y := anchor.t - 8 - gh
    y := Max(y, mt)
    g.Show("x" x " y" y)
    ; 打开即全选？不：用户多半要先看，全选会让误触覆盖；改为聚焦编辑框
    try ed.Focus()
    WinWaitClose("ahk_id " g.Hwnd)
}

; ------------------------------------------------------------------
; 提示窗（识别失败等），点确定或 Esc 关闭
; ------------------------------------------------------------------
OcrMessage(msg, anchor) {
    g := Gui("+AlwaysOnTop -DPIScale", "文字识别")
    g.SetFont("s10", "Microsoft YaHei")
    g.MarginX := 14
    g.MarginY := 12
    g.Add("Text", "w320", msg)
    btn := g.Add("Button", "x120 y+14 w80 h28 Default", "知道了")
    btn.OnEvent("Click", (*) => g.Destroy())
    g.OnEvent("Escape", (*) => g.Destroy())
    g.Show("AutoSize")
    WinWaitClose("ahk_id " g.Hwnd)
}

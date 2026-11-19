; ==================================================================
; OCR 引擎实现 —— 系统自带 Windows.Media.Ocr（零体积、离线、免费，准确率一般）
;
; 链路：AHK 存 PNG → PowerShell 走 WinRT 识别 → 写 TSV → AHK 解析成 lines[]。
; PS 脚本内嵌在下面、运行时写到临时目录：本程序是单文件绿色工具，不该为它多带一个外部文件。
;
; 为什么输出 TSV 而不是纯文本：结果窗虽然只显示文本，但「行框」是后续功能（表格结构化、
;   点选复制某行、与原图叠加高亮）的必要数据；一次识别顺手带出来，比以后再跑一遍便宜。
;   TSV 每行 5 列：left \t top \t w \t h \t 文本（文本可能含 tab，故只按前 4 个 tab 切分）。
;
; 实测（Win10 21H2，780×220 测试图）：从进程启动到出结果约 255ms。
; 注意：PowerShell 5.1 按 ANSI 读 .ps1，写脚本必须带 BOM，否则中文/引号会被解析坏。
; 注意：AHK v2 的 here-string **会**处理反引号转义（实测 "`t" 会变成真 TAB），
;       所以下面这段 PS 代码里一律不出现反引号 —— 制表符改用 [char]9 变量拼。
; ==================================================================

; ⚠️ 内嵌脚本的注释一律用 `#`，绝不要用 `;`
;    下面这段是**原样**写进 .ps1 的文本（AHK here-string 不做语法转换）。`;` 在 PowerShell 里
;    是**语句分隔符**而不是注释：写成「; 说明……」会被 PS 当成命令去执行，整个系统引擎当场返回
;    失败（曾因此让 6 条 OCR 断言连带挂掉，err 里能直接看到 "The term '首行固定写…' is not
;    recognized as the name of a cmdlet"）。同理，AHK 的 `:=`、`if x {`、`^` 续行都不能混进来。
;
; 内嵌的 PowerShell 辅助脚本（UTF-8 BOM 写入临时目录后执行）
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
    $tab = [char]9
    # 首行固定写引擎语言包标记：中文语言包没装时识别结果里中文会整段消失，
    # 上层据此给出「装中文语言包 / 装内置模块」的提示。没有文字时这一行也要写，
    # 保持「输出文件存在 = 引擎跑到底」这一判定语义。
    # 取不到语言标签（异常运行时）就写空串，绝不让这一行把整次识别搞失败
    $langTag = ''
    if ($null -ne $engine.RecognizerLanguage) { $langTag = $engine.RecognizerLanguage.LanguageTag }
    [void]$sb.AppendLine('#lang=' + $langTag)
    foreach ($line in $res.Lines) {
        $l = 1e9; $t = 1e9; $r = -1; $b = -1
        foreach ($w in $line.Words) {
            $rc = $w.BoundingRect
            $l = [Math]::Min($l, $rc.X); $t = [Math]::Min($t, $rc.Y)
            $r = [Math]::Max($r, $rc.X + $rc.Width); $b = [Math]::Max($b, $rc.Y + $rc.Height)
        }
        if ($r -lt 0) { $l = 0; $t = 0; $r = 0; $b = 0 }
        [void]$sb.AppendLine("$l$tab$t$tab$($r-$l)$tab$($b-$t)$tab" + $line.Text)
    }
    [System.IO.File]::WriteAllText($Out, $sb.ToString(), [System.Text.Encoding]::UTF8)
    'OK'
}
catch {
    [System.IO.File]::WriteAllText($Out, 'ERR ' + $_.Exception.Message, [System.Text.Encoding]::UTF8)
    'ERR'
}
)'

; 系统引擎的临时文件目录（留空 = 用 A_Temp）。
; 只给单测用的接缝：把这里指到一个不存在 / 不可写的目录，就能验证
; 「PNG 落不了盘 / 输出文件不存在 → ok=false 且 err 非空」这条失败路径，
; 而不必去动注册表或拆 PS。生产路径永远留空。
global OCR_SYSTEM_TEMP_DIR := ""

; ------------------------------------------------------------------
; 系统 OCR 识别
; pBmp：调用方持有的 Gdip 位图（本函数只读不改，也不负责释放）
; maxDim：单边像素上限（系统 OCR 的 MaxImageDimension 就是 10000，超了必然失败）
; 返回：统一结果结构（见 OcrEngine.ahk 顶部注释）
; ------------------------------------------------------------------
OcrSystemRecognize(pBmp, maxDim) {
    global OCR_PS1, OCR_SYSTEM_TEMP_DIR
    static seq := 0
    seq += 1

    if !pBmp
        return OcrFailResult("system", "位图为空")
    w := Gdip_GetImageWidth(pBmp)
    h := Gdip_GetImageHeight(pBmp)
    if (w < 2 || h < 2)
        return OcrFailResult("system", "位图过小（" w "×" h "）")
    if (w > maxDim || h > maxDim) {
        DebugLog("OCR: 图像过大（" w "×" h "），超过系统 OCR 单边上限 " maxDim)
        return OcrFailResult("system", "图像过大（" w "×" h "）")
    }

    ; 临时文件名带进程 id + tick + 序号：同一次会话里连点识别也不会互相覆盖
    baseDir := (OCR_SYSTEM_TEMP_DIR != "") ? OCR_SYSTEM_TEMP_DIR : A_Temp
    stem := baseDir "\zestcaps_ocrsys_" DllCall("GetCurrentProcessId") "_" A_TickCount "_" seq
    pngPath := stem ".png"
    txtPath := stem ".txt"
    ps1Path := stem ".ps1"

    try FileDelete(txtPath)
    if (Gdip_SaveBitmapToFile(pBmp, pngPath) != 0) {
        DebugLog("OCR: 保存临时 PNG 失败")
        return OcrFailResult("system", "保存临时 PNG 失败")
    }
    if !OcrSystemWriteScript(ps1Path) {
        OcrSystemCleanup([pngPath, ps1Path, txtPath])
        DebugLog("OCR: 写辅助脚本失败")
        return OcrFailResult("system", "写辅助脚本失败")
    }

    ; -WindowStyle Hidden：不要闪黑框；RunWait 的 "Hide" 再兜一层
    cmd := Format('powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden'
        . ' -File "{}" -In "{}" -Out "{}"', ps1Path, pngPath, txtPath)
    try RunWait(cmd, , "Hide")

    ; 文件是否存在 = PS 有没有跑到底（异常时 catch 会写 "ERR ..."，同样算跑到底）；
    ; 存在但内容为空 = 图里没有文字，这是成功、只是结果为空，不能当失败
    hasOut := FileExist(txtPath) ? true : false
    raw := ""
    if hasOut
        try raw := FileRead(txtPath, "UTF-8")
    OcrSystemCleanup([pngPath, ps1Path, txtPath])

    if !hasOut {
        DebugLog("OCR: 系统引擎无输出（PowerShell 未跑起来或临时文件写入失败）")
        return OcrFailResult("system", "系统引擎无输出")
    }
    if (SubStr(raw, 1, 4) = "ERR ") {
        DebugLog("OCR 失败: " SubStr(raw, 5))
        return OcrFailResult("system", SubStr(raw, 5))
    }

    parsed := OcrSystemParseTsv(raw)
    return OcrResultFromLines("system", OcrSortLines(parsed.lines), parsed.lang)
}

; ------------------------------------------------------------------
; 写辅助脚本（每次覆盖，避免残留旧版本）；FileOpen 的 "UTF-8" 会带 BOM，PS 5.1 才认中文
; ------------------------------------------------------------------
OcrSystemWriteScript(path) {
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
; 删除临时文件（逐个 try：某个被占用也不能影响其余清理）
; ------------------------------------------------------------------
OcrSystemCleanup(paths) {
    for p in paths {
        if FileExist(p)
            try FileDelete(p)
    }
}

; ------------------------------------------------------------------
; 解析 PS 输出的 TSV -> {lang, lines[]}
; 首行是引擎语言包标记 "#lang=zh-Hans-CN"（PS 恒定写），先剥出来：它决定上层要不要提示
;   「未装中文语言包」；没有这一行（旧版脚本残留/异常输出）时把该行当普通行继续解析，不吞数据。
; 其余每行 5 列：left \t top \t w \t h \t 文本；只按**前 4 个 tab** 切分，
;   第 5 段整段（可能含 tab）作为文本，再过 OcrCleanText 去掉汉字间被引擎插入的空格。
; 坏行（列数不足或数字列非法）直接跳过，不让一行脏数据毁掉整次识别。
; ------------------------------------------------------------------
OcrSystemParseTsv(raw) {
    lang := ""
    lines := []
    isFirst := true
    for field in StrSplit(raw, "`n", "`r") {
        if isFirst {
            isFirst := false
            if (SubStr(field, 1, 6) = "#lang=") {
                lang := SubStr(field, 7)
                continue
            }
        }
        if (field = "")
            continue
        cols := StrSplit(field, "`t", , 5)
        if (cols.Length < 5)
            continue
        if !OcrNumberText(cols[1]) || !OcrNumberText(cols[2]) || !OcrNumberText(cols[3]) || !OcrNumberText(cols[4])
            continue
        lines.Push({
            text: OcrCleanText(RTrim(cols[5], "`t")),
            x: OcrToInt(cols[1]),
            y: OcrToInt(cols[2]),
            w: OcrToInt(cols[3]),
            h: OcrToInt(cols[4]),
            score: 1.0   ; 系统 OCR 不给置信度：固定 1.0 表示「该行有识别结果」
        })
    }
    return {lang: lang, lines: lines}
}

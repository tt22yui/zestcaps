; ==================================================================
; OCR 引擎实现 —— 外部模块 RapidOCR-json（可选组件，放 Runtime\Ocr\）
;
; 为什么用命令行版而不是进程内 DLL/COM：模块是可选组件、可随时替换，进程内加载会引入
;   ABI/位数/并发风险；一个进程一次识别，崩了也只崩它自己，主程序不受影响。
;
; 调用形式（模块自带的命令行协议）：
;   RapidOCR_json.exe --image_path="x.png" --ensureAscii=1 --maxSideLen=0 --boxScoreThresh=0.4 > out.json
;
; 三个关键取舍（改动前请先读完）：
;   1) **不用 RunWait**：RunWait 无法超时。模型首次加载或图片异常时进程可能长时间不退出，
;      而 OCR 是在截图线程上同步调的，一卡就是整个截图界面假死。故进程启动统一走 OcrSpawn()，
;      拿到真 PID 后自己轮询，超 OCR_EXTERNAL_TIMEOUT_MS 直接 taskkill /T（连子进程），
;      返回 err="timeout"。
;      为什么是 CreateProcessW 而不是 Run(..., &pid)：一是它能承载将来的 stdin/stdout 管道
;      （T04b 常驻管道就靠这条），二是能指定 CREATE_NO_WINDOW 连一瞬的控制台黑框都不出现。
;      （实测 v2.0.26：Run() 的**返回值**恒为空串，但第四参 &pid 是可用的 —— 这里不用它，
;        不是因为拿不到 pid，而是因为上面的管道需求。别再按「Run 拿不到 pid」下结论。）
;   2) **AHK 拿不到子进程 stdout**，所以必须借 cmd 的 `>` 重定向把 JSON 落盘再读回。
;      重定向的目标路径、命令行里的路径都要尽量是 ASCII（见 OcrAsciiTempDir / OcrAsciiPath）。
;   3) **必须带 --ensureAscii=1**：输出里的中文转成 \uXXXX 纯 ASCII，
;      否则 JSON 的编码会跟着 cmd 控制台代码页走（中文系统是 936），读回来全是乱码。
; ==================================================================

; base64 图片参数的字符上限：cmd.exe 单条命令行上限 8191 字符，
; 再留出可执行文件路径与其它参数的余量；超了就明确报错，别让 cmd 截断后得到莫名其妙的失败。
; ⚠️ 这条兜底只覆盖 4KB 以下的图片（6000 字符 base64 ≈ 4.4KB 原始字节）——
;    真实截图动辄几百 KB，**必须靠 ASCII 临时目录**（见 OcrAsciiTempDir），base64 只是最后一道防线。
global OCR_EXTERNAL_MAX_B64 := 6000

; 内置模块自带 PP-OCR 中英混排字典，不依赖系统语言包 → 结果里的 lang 固定为 "zh"。
; 用 "zh"（而不是 "paddle" 之类的模型名）是为了和系统引擎统一判定口径：
;   上层只认 `SubStr(lang, 1, 2) = "zh"` 这一个规则，不必再按引擎分支。
global OCR_EXTERNAL_LANG := "zh"

; ------------------------------------------------------------------
; 外部模块识别
; pBmp：调用方持有的 Gdip 位图（只读）；maxDim：单边像素上限（与系统引擎同一条规则）
; 返回：统一结果结构（见 OcrEngine.ahk 顶部注释）
; ------------------------------------------------------------------
OcrExternalRecognize(pBmp, maxDim) {
    global OCR_MODULE_EXE, OCR_MODULE_DIR, OCR_EXTERNAL_TIMEOUT_MS
    global OCR_EXTERNAL_MAX_SIDE_LEN, OCR_EXTERNAL_BOX_SCORE, OCR_EXTERNAL_MAX_B64, OCR_EXTERNAL_LANG
    static seq := 0
    seq += 1

    if !OcrModuleReady()
        return OcrFailResult("external", "模块不完整：" OcrModuleMissingReason())
    if !pBmp
        return OcrFailResult("external", "位图为空")
    w := Gdip_GetImageWidth(pBmp)
    h := Gdip_GetImageHeight(pBmp)
    if (w < 2 || h < 2)
        return OcrFailResult("external", "位图过小（" w "×" h "）")
    if (w > maxDim || h > maxDim) {
        DebugLog("OCR: 图像过大（" w "×" h "），超过内置模块单边上限 " maxDim)
        return OcrFailResult("external", "图像过大（" w "×" h "）")
    }

    ; 临时文件名带进程 id + tick + 序号：连点识别也不会互相覆盖
    dir := OcrAsciiTempDir()
    stem := dir "\zestcaps_ocrx_" DllCall("GetCurrentProcessId") "_" A_TickCount "_" seq
    pngPath := stem ".png"
    outPath := stem ".json"
    tmpFiles := [pngPath, outPath]

    if (Gdip_SaveBitmapToFile(pBmp, pngPath) != 0) {
        DebugLog("OCR: 内置模块临时 PNG 保存失败")
        return OcrFailResult("external", "保存临时 PNG 失败")
    }

    ; ---- 图片参数：纯 ASCII 路径直接用；否则先试 8.3 短路径，再退 base64 ----
    ; base64 只够传小图（见 OCR_EXTERNAL_MAX_B64 的注释）；真实截图能走通全靠 OcrAsciiTempDir
    ; 把临时目录挑成纯 ASCII —— 这也是为什么临时目录的候选顺序里把模块自带的 tmp 排第一。
    imgArgs := ""
    asciiPng := OcrAsciiPath(pngPath)
    if (asciiPng != "") {
        imgArgs := '--image_path="' asciiPng '"'
    } else {
        b64 := OcrFileBase64(pngPath)
        if (b64 = "") {
            OcrExternalCleanup(tmpFiles)
            DebugLog("OCR: 图片路径含非 ASCII，且短路径与 base64 均不可用：" pngPath)
            return OcrFailResult("external", "图片路径含非 ASCII，且短路径/base64 均不可用")
        }
        if (StrLen(b64) > OCR_EXTERNAL_MAX_B64) {
            OcrExternalCleanup(tmpFiles)
            DebugLog("OCR: 图片路径含非 ASCII，base64 参数过长（实际 " StrLen(b64) " 字符 > " OCR_EXTERNAL_MAX_B64 "）")
            return OcrFailResult("external", "图片路径含非 ASCII 且 base64 参数过长（实际 "
                . StrLen(b64) " 字符 > " OCR_EXTERNAL_MAX_B64 "）")
        }
        imgArgs := "--image_base64=" b64
    }

    ; ---- 可执行文件路径：同一条 ASCII 规则（cmd 解析命令行时按 ANSI 处理路径）----
    exePath := OcrAsciiPath(OCR_MODULE_EXE)
    if (exePath = "") {
        DebugLog("OCR: 模块路径含非 ASCII 且无 8.3 短路径，cmd 可能起不来：" OCR_MODULE_EXE)
        exePath := OCR_MODULE_EXE
    }

    args := imgArgs ' --ensureAscii=1 --maxSideLen=' OCR_EXTERNAL_MAX_SIDE_LEN
        . ' --boxScoreThresh=' OCR_EXTERNAL_BOX_SCORE

    ; 外层 "" ... "" 是 cmd 处理「带引号的可执行文件路径 + 重定向」的标准写法
    cmd := Format('{1} /c ""{2}" {3} > "{4}""', A_ComSpec, exePath, args, outPath)

    pid := OcrSpawn(cmd, OCR_MODULE_DIR)
    if !pid {
        OcrExternalCleanup(tmpFiles)
        DebugLog("OCR: 内置模块启动失败（CreateProcessW 返回 0，错误码 " A_LastError "）")
        return OcrFailResult("external", "模块启动失败")
    }

    ; ---- 轮询等待（不能用 RunWait：见文件头第 1 条）----
    deadline := A_TickCount + OCR_EXTERNAL_TIMEOUT_MS
    while ProcessExist(pid) {
        if (A_TickCount >= deadline) {
            OcrExternalKill(pid)
            OcrExternalCleanup(tmpFiles)
            DebugLog("OCR: 内置模块超时（>" OCR_EXTERNAL_TIMEOUT_MS "ms），已终止 pid=" pid)
            return OcrFailResult("external", "timeout")
        }
        Sleep(25)
    }

    raw := ""
    if FileExist(outPath)
        try raw := FileRead(outPath, "UTF-8")
    OcrExternalCleanup(tmpFiles)

    if (raw = "") {
        DebugLog("OCR: 内置模块无输出（启动失败、路径被 cmd 破坏或参数被拒绝）")
        return OcrFailResult("external", "模块无输出")
    }

    parsed := OcrParseRapidJson(raw)

    ; code=101：跑通了但没识别到文字 —— 这是成功，只是结果为空（调用方据此提示「没有文字」）
    if (parsed.code = 101)
        return OcrResultFromLines("external", [], OCR_EXTERNAL_LANG)

    if (parsed.code != 100) {
        DebugLog("OCR: 内置模块返回 code=" parsed.code "：" SubStr(raw, 1, 300))
        return OcrFailResult("external", "模块返回 code=" parsed.code)
    }

    lines := parsed.lines
    if (lines.Length = 0) {
        ; data 明确是空数组 = 没文字；否则就是解析失败，必须显式报错，绝不静默返回空结果
        if parsed.emptyData
            return OcrResultFromLines("external", [], OCR_EXTERNAL_LANG)
        DebugLog("OCR: 内置模块 JSON 解析失败，原文前 300 字：" SubStr(raw, 1, 300))
        return OcrFailResult("external", "JSON 解析失败")
    }

    ; 逐行清理文本（汉字之间被插入的空格），与系统引擎保持同一份文本规则
    for line in lines
        line.text := OcrCleanText(line.text)

    return OcrResultFromLines("external", OcrSortLines(lines), OCR_EXTERNAL_LANG)
}

; ------------------------------------------------------------------
; 启动子进程并拿回 PID
;
; 为什么不用 Run(..., &pid)：pid 是拿得到的（v2.0.26 的 Run() 返回值恒为空串，
;   但第四参 &pid 可用），不选它的理由是**管道** —— 将来要把模块做成常驻进程
;   （T04b：一次加载模型、多张图复用，用 stdin/stdout 收发），那需要自己填
;   STARTUPINFO 的 stdin/stdout/stderr 与继承句柄，Run() 这一层给不了。
;   现在已经走 CreateProcessW，加管道只是多填几个字段，不用再改调用点。
; 顺便用 CREATE_NO_WINDOW 起进程：连一瞬间的控制台黑框都不会有。
; 返回：PID；失败返回 0
; ------------------------------------------------------------------
OcrSpawn(cmdLine, workDir) {
    si := Buffer(104, 0)                      ; STARTUPINFO 结构，cb = 104
    NumPut("UInt", 104, si, 0)
    pi := Buffer(24, 0)                       ; PROCESS_INFORMATION
    ; CreateProcessW 会就地改写命令行缓冲，必须传可写的 UTF-16 缓冲区
    cmdBuf := Buffer(StrPut(cmdLine, "UTF-16") * 2, 0)
    StrPut(cmdLine, cmdBuf, "UTF-16")
    dirBuf := 0
    if (workDir != "") {
        dirBuf := Buffer(StrPut(workDir, "UTF-16") * 2, 0)
        StrPut(workDir, dirBuf, "UTF-16")
    }
    flags := 0x08000000                       ; CREATE_NO_WINDOW
    ok := DllCall("CreateProcessW", "Ptr", 0, "Ptr", cmdBuf, "Ptr", 0, "Ptr", 0, "Int", 0
        , "Int", flags, "Ptr", 0, "Ptr", dirBuf, "Ptr", si, "Ptr", pi, "Int")
    if !ok
        return 0
    pid := NumGet(pi, 16, "UInt")             ; dwProcessId
    DllCall("CloseHandle", "Ptr", NumGet(pi, 0, "Ptr"))    ; hProcess
    DllCall("CloseHandle", "Ptr", NumGet(pi, 8, "Ptr"))    ; hThread
    return pid
}

; ------------------------------------------------------------------
; 强杀模块进程（/T 连子进程：只杀 cmd 会留下 RapidOCR_json.exe 占住模型与 CPU）
; ------------------------------------------------------------------
OcrExternalKill(pid) {
    if !pid
        return
    try RunWait(A_ComSpec ' /c taskkill /PID ' pid ' /T /F', , "Hide")
}

; ------------------------------------------------------------------
; 删除临时文件（逐个 try：某个被占用也不能影响其余清理）
; ------------------------------------------------------------------
OcrExternalCleanup(paths) {
    for p in paths {
        if FileExist(p)
            try FileDelete(p)
    }
}

; ==================================================================
; RapidOCR-json 输出解析（专用，约 60 行；不引第三方 JSON 库）
;
; 输出形状固定（--ensureAscii=1 后中文是 \uXXXX）：
;   {"code":100,"data":[{"box":[[x1,y1],[x2,y2],[x3,y3],[x4,y4]],"score":0.98,"text":"..."}]}
; 解析策略：先抓 code；再以 "box" 为锚点把原文切成若干块，每块里各取 box / score / text。
; 不用通用 JSON 解析器：多一个依赖对单文件绿色工具是实打实的成本，而这个形状足够稳定。
; ==================================================================

OcrParseRapidJson(raw) {
    code := -1
    if RegExMatch(raw, '"code"\s*:\s*(-?\d+)', &mc)
        code := Integer(mc[1])

    emptyData := RegExMatch(raw, '"data"\s*:\s*\[\s*\]') ? true : false

    lines := []
    parts := StrSplit(raw, '"box"')
    if (parts.Length > 1) {
        loop parts.Length - 1 {
            block := parts[A_Index + 1]
            rect := OcrParseBoxRect(block)
            if !IsObject(rect)
                continue
            score := 1.0
            if RegExMatch(block, '"score"\s*:\s*(-?[\d.]+)', &ms)
                score := Float(ms[1])
            lines.Push({
                text: OcrParseJsonText(block),
                x: rect.x,
                y: rect.y,
                w: rect.w,
                h: rect.h,
                score: score
            })
        }
    }
    return {code: code, lines: lines, emptyData: emptyData}
}

; ------------------------------------------------------------------
; 从一块里取 box 的 8 个坐标 -> 归一化外接矩形
; block 形如： ": [[12, 34], [56, 34], [56, 60], [12, 60]], "score": 0.98, ..."
; 取第一个 "[" 到第一个 "]]" 之间的内容，按逗号切开即为 8 个数（坐标可能是浮点）
; 失败返回 0（调用方跳过这一块）
; ------------------------------------------------------------------
OcrParseBoxRect(block) {
    p1 := InStr(block, "[")
    if !p1
        return 0
    tail := SubStr(block, p1)
    p2 := InStr(tail, "]]")
    if !p2
        return 0

    nums := []
    Loop Parse SubStr(tail, 2, p2 - 2), ",", " []`t`r`n" {
        if (A_LoopField = "")
            continue
        if !OcrNumberText(A_LoopField)
            return 0
        nums.Push(Float(A_LoopField))
    }
    if (nums.Length < 8)
        return 0

    minX := Min(nums[1], nums[3], nums[5], nums[7])
    minY := Min(nums[2], nums[4], nums[6], nums[8])
    maxX := Max(nums[1], nums[3], nums[5], nums[7])
    maxY := Max(nums[2], nums[4], nums[6], nums[8])
    return {x: Round(minX), y: Round(minY), w: Round(maxX - minX), h: Round(maxY - minY)}
}

; ------------------------------------------------------------------
; 从一块里取 "text":"..." 并反转义
; ------------------------------------------------------------------
OcrParseJsonText(block) {
    if !RegExMatch(block, '"text"\s*:\s*"((?:[^"\\]|\\.)*)"', &m)
        return ""
    return OcrJsonUnescape(m[1])
}

; ------------------------------------------------------------------
; JSON 字符串反转义：\uXXXX（含代理对）、\n \r \t \b \f \" \\ \/
; ------------------------------------------------------------------
OcrJsonUnescape(s) {
    out := ""
    i := 1
    n := StrLen(s)
    while (i <= n) {
        ch := SubStr(s, i, 1)
        if (ch != "\") {
            out .= ch
            i += 1
            continue
        }
        if (i = n) {              ; 末尾孤立反斜杠：原样留下，不吞字符
            out .= ch
            i += 1
            continue
        }
        esc := SubStr(s, i + 1, 1)
        if (esc = "u") {
            code := OcrJsonHex4(SubStr(s, i + 2, 4))
            i += 6
            ; 代理对：高代理后面紧跟 \uDC00-\uDFFF 时合并成补充平面字符（emoji 等）
            if (code >= 0xD800 && code <= 0xDBFF && SubStr(s, i, 2) = "\u") {
                lo := OcrJsonHex4(SubStr(s, i + 2, 4))
                if (lo >= 0xDC00 && lo <= 0xDFFF) {
                    code := 0x10000 + (code - 0xD800) * 0x400 + (lo - 0xDC00)
                    i += 6
                }
            }
            out .= Chr(code)
            continue
        }
        if (esc = "n")
            out .= "`n"
        else if (esc = "r")
            out .= "`r"
        else if (esc = "t")
            out .= "`t"
        else if (esc = "b")
            out .= Chr(8)
        else if (esc = "f")
            out .= Chr(12)
        else
            out .= esc            ; \" \\ \/ 等：取被转义的那个字符本身
        i += 2
    }
    return out
}

; 4 位十六进制 -> 数值；非法十六进制回 U+FFFD（替换字符），绝不让整行文本凭空消失
OcrJsonHex4(hex) {
    val := 0
    loop 4 {
        d := OcrHexDigit(SubStr(hex, A_Index, 1))
        if (d < 0)
            return 0xFFFD
        val := val * 16 + d
    }
    return val
}

OcrHexDigit(ch) {
    if (ch = "")
        return -1
    code := Ord(ch)
    if (code >= 0x30 && code <= 0x39)     ; 0-9
        return code - 0x30
    if (code >= 0x41 && code <= 0x46)     ; A-F
        return code - 0x41 + 10
    if (code >= 0x61 && code <= 0x66)     ; a-f
        return code - 0x61 + 10
    return -1
}

; ==================================================================
; 路径 / 编码工具
; ==================================================================

; ------------------------------------------------------------------
; 挑一个「纯 ASCII 且真的能写」的临时目录
;
; 为什么要 ASCII：cmd 的 `>` 重定向按控制台代码页解释文件名，中文临时目录会写不出文件
;   或写成乱码名（中文用户名机器的 %TEMP% 就是这种坑）。
; 为什么用试写而不是 DirExist：目录存在 ≠ 能写。%WinDir%\Temp 在受管机器上对普通用户
;   常常没有写权限，DirExist 一路为真，真正落盘时才失败 —— 那时报错已经很难定位了。
; 候选顺序：① 模块自带的 tmp（跟模块同盘同权限，最稳，且通常就在英文安装路径下；
;              不存在就先 DirCreate 出来）
;          ② %TEMP%（纯 ASCII 时最好，磁盘配额与清理都归系统管）
;          ③ %WinDir%\Temp（兜底：中文用户名时 ② 不可用）
;          ④ 都没有就退回 %TEMP%，交给上层走「无输出」快速失败，绝不在这里抛异常
; 选中结果用 static 缓存：试写盘只做一次，不必每张图都探一遍。
; ------------------------------------------------------------------
OcrAsciiTempDir() {
    global OCR_MODULE_DIR
    ; 结果缓存：挑目录要试写盘，一次会话里没必要每张图都探一遍。
    ; 模块是「解压后重启脚本生效」（见 Config 注释），所以缓存到进程退出是安全的。
    static cached := ""
    if (cached != "")
        return cached

    candidates := [OCR_MODULE_DIR "\tmp", A_Temp, A_WinDir "\Temp", A_Temp]
    for dir in candidates {
        if (dir = "")
            continue
        if RegExMatch(dir, "[^\x00-\x7F]")      ; 含非 ASCII：cmd 侧一定会出问题，换下一个
            continue
        if !DirExist(dir)
            try DirCreate(dir)                  ; 模块目录下的 tmp 通常还不存在，先建出来
        if !DirExist(dir)
            continue
        ; 试写：能创建出文件才算这个目录可用
        probe := dir "\zestcaps_write_" DllCall("GetCurrentProcessId") ".tmp"
        writable := false
        try {
            if FileExist(probe)
                FileDelete(probe)
            FileAppend("", probe)
            if FileExist(probe) {
                writable := true
                FileDelete(probe)
            }
        }
        if writable {
            cached := dir
            return cached
        }
    }
    cached := A_Temp    ; 兜底：最坏走到「无输出」快速失败，不会卡住调用方
    return cached
}

; ------------------------------------------------------------------
; 把路径转成纯 ASCII 写法：本身是 ASCII 就原样返回，否则试 8.3 短路径；
; 都不行返回 ""（调用方改走 base64 或直接放弃）
; 注意：NTFS 关掉 8.3 生成时 GetShortPathNameW 会「成功」返回原长路径，
;       所以不能只看调用是否失败，必须校验结果里还有没有非 ASCII 字符。
; ------------------------------------------------------------------
OcrAsciiPath(path) {
    if (path = "")
        return ""
    if !RegExMatch(path, "[^\x00-\x7F]")
        return path
    short := OcrShortPath(path)
    if (short != "" && !RegExMatch(short, "[^\x00-\x7F]"))
        return short
    return ""
}

; ------------------------------------------------------------------
; GetShortPathNameW：先问所需长度，再取内容
; ------------------------------------------------------------------
OcrShortPath(path) {
    if (path = "")
        return ""
    len := DllCall("GetShortPathNameW", "Str", path, "Ptr", 0, "UInt", 0, "UInt")
    if (len = 0)
        return ""
    buf := Buffer(len * 2, 0)
    if !DllCall("GetShortPathNameW", "Str", path, "Ptr", buf, "UInt", len, "UInt")
        return ""
    return StrGet(buf, len, "UTF-16")
}

; ------------------------------------------------------------------
; 文件内容 -> base64（CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF，绝不能带换行：
; 换行会把命令行参数从中间截断）
; 注意：读原始字节只能用 FileRead(path, "RAW")（返回 Buffer）；
;       FileOpen(path, "r", "RAW") 在 v2.0.26 里是非法参数会直接抛异常。
; ------------------------------------------------------------------
OcrFileBase64(path) {
    try {
        buf := FileRead(path, "RAW")
        if !IsObject(buf)
            return ""
        size := buf.Size
        if (size <= 0)
            return ""

        flags := 0x1 | 0x40000000        ; CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF
        chars := 0
        if !DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf, "UInt", size, "UInt", flags, "Ptr", 0, "UInt*", &chars)
            return ""
        outBuf := Buffer(chars * 2, 0)
        if !DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf, "UInt", size, "UInt", flags, "Ptr", outBuf, "UInt*", &chars)
            return ""
        return StrGet(outBuf, chars, "UTF-16")
    } catch {
        return ""
    }
}

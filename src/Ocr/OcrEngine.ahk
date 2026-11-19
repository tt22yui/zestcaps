; ==================================================================
; OCR 引擎调度 —— 统一结果结构 + 引擎选择 + 失败降级
;
; 结果结构（两种引擎都必须填满，缺字段会让调用方拿到不一致的数据）：
;   {
;     ok:     true / false          识别是否成功（注意：成功但没识别到文字 = ok:true 且 text:""）
;     engine: "external" / "system" 实际出结果的引擎（降级后是降级后的名字）
;     text:   "第一行`r`n第二行"      整段文本（已过 OcrCleanText）
;     lines:  [{text, x, y, w, h, score}] 逐行框，像素坐标相对输入位图左上角，按阅读顺序
;     ms:     123                   本次识别总耗时（毫秒，含降级重试）
;     err:    ""                    失败原因（ok:true 时必为空串）
;     lang:   "zh-Hans-CN"          识别所用的语言包 / 模型标识（两引擎必填）：
;                                     system   -> 系统 OCR 的语言标签原值（zh-Hans-CN / en-US …），
;                                                 空串 = 拿不到（旧版脚本残留等异常情形）；
;                                     external -> 固定 "zh"（模块自带 PP-OCR 中英混排字典）
;                                   统一判定口径：`SubStr(lang, 1, 2) = "zh"` 视为「能认中文」，
;                                   上层据此提示「系统无中文语言包，中文可能整段丢失」。
;   }
;
; 为什么要有这一层：把「用哪个引擎」从调用方彻底剥离。工具栏只认识 OcrRecognize()，
;   以后换引擎、加引擎都不必碰 src\Screenshot 下任何文件。
; ==================================================================

; ------------------------------------------------------------------
; 可用引擎列表（顺序 = 降级优先级：external 优先，失败退 system）
; ------------------------------------------------------------------
OcrEngineList() {
    return ["external", "system"]
}

; ------------------------------------------------------------------
; 某个引擎当前是否可用
; external：看 Runtime\Ocr\ 下模块是否完整（OcrModule.ahk）
; system  ：只要 PowerShell 在就算可用 —— 它是系统组件，探测一次要拉起进程（≈300ms），
;           不值得为了「是否可用」提前付这个成本；真不可用时识别会返回 ok:false + 原因。
; ------------------------------------------------------------------
OcrEngineAvailable(name) {
    if (name = "external")
        return OcrModuleReady()
    if (name = "system")
        return true
    return false
}

; ------------------------------------------------------------------
; 按配置 + 可用性选引擎
; OCR_ENGINE：auto（默认）| external | system；未知取值按 auto 处理（手改 ini 写错不该让功能失效）
; ------------------------------------------------------------------
OcrEnginePick() {
    global OCR_ENGINE
    cfg := Trim(StrLower(OCR_ENGINE))
    if (cfg = "system")
        return "system"
    if OcrModuleReady()
        return "external"
    if (cfg = "external")
        DebugLog("OCR: 配置要求 external，但 Runtime\Ocr 下模块不完整（" OcrModuleMissingReason() "），改用系统 OCR")
    return "system"
}

; ------------------------------------------------------------------
; 识别一张位图 —— 对外唯一入口
; pBmp：Gdip 位图（调用方持有并释放，本函数只读）
; opts：0 或 {maxDim: 10000}（单边像素上限；缺省用 OCR_COMMON_MAX_DIM）
; 返回：统一结果结构；任何失败都以 ok:false 返回，绝不抛异常给截图流程
; ------------------------------------------------------------------
OcrRecognize(pBmp, opts := 0) {
    global OCR_COMMON_MAX_DIM
    start := A_TickCount

    maxDim := OCR_COMMON_MAX_DIM
    if IsObject(opts) {
        if (opts.HasOwnProp("maxDim") && Type(opts.maxDim) = "Integer" && opts.maxDim > 0)
            maxDim := opts.maxDim
    }

    ; 位图合法性在这里统一判：两种引擎的前提条件完全一样，没必要各判一遍
    w := 0, h := 0
    if pBmp {
        w := Gdip_GetImageWidth(pBmp)
        h := Gdip_GetImageHeight(pBmp)
    }
    if !pBmp || (w < 2 || h < 2) {
        return {ok: false, engine: "", text: "", lines: [], ms: A_TickCount - start
            , err: "位图为空或过小（" w "×" h "）", lang: ""}
    }
    if (w > maxDim || h > maxDim) {
        DebugLog("OCR: 图像过大（" w "×" h "），超过单边上限 " maxDim)
        return {ok: false, engine: "", text: "", lines: [], ms: A_TickCount - start
            , err: "图像过大（" w "×" h "）", lang: ""}
    }

    engine := OcrEnginePick()
    res := OcrEngineRun(engine, pBmp, maxDim)

    ; 失败降级：只重试一次，且只降级到另一个「当前可用」的引擎
    if !res.ok {
        alt := (engine = "external") ? "system" : "external"
        if OcrEngineAvailable(alt) {
            DebugLog("OCR: " engine " 失败，降级 " alt "：" res.err)
            res := OcrEngineRun(alt, pBmp, maxDim)
        } else {
            DebugLog("OCR: " engine " 失败（" res.err "），且 " alt " 不可用，放弃")
        }
    }

    res.ms := A_TickCount - start
    return res
}

; ------------------------------------------------------------------
; 调具体引擎实现（异常一律收敛成 ok:false）
; ------------------------------------------------------------------
OcrEngineRun(engine, pBmp, maxDim) {
    try {
        if (engine = "external")
            return OcrExternalRecognize(pBmp, maxDim)
        if (engine = "system")
            return OcrSystemRecognize(pBmp, maxDim)
    } catch as e {
        DebugLog("OCR: " engine " 引擎异常 - " e.Message)
        return OcrFailResult(engine, "引擎异常：" e.Message)
    }
    return OcrFailResult(engine, "未知引擎：" engine)
}

; ------------------------------------------------------------------
; 构造失败结果（lang 通常为空：失败时无所谓语言包）
; ------------------------------------------------------------------
OcrFailResult(engine, err, lang := "") {
    return {ok: false, engine: engine, text: "", lines: [], ms: 0, err: err, lang: lang}
}

; ------------------------------------------------------------------
; 构造成功结果：text 由 lines 按顺序拼（行文本已由各引擎清理过）
; lang 原样透传（见文件头结构注释），两引擎都必须给
; ------------------------------------------------------------------
OcrResultFromLines(engine, lines, lang := "") {
    text := ""
    for line in lines {
        if (text != "")
            text .= "`r`n"
        text .= line.text
    }
    return {ok: true, engine: engine, text: text, lines: lines, ms: 0, err: "", lang: lang}
}

; ------------------------------------------------------------------
; 数字文本判定（只认十进制整数或小数，坐标列专用）
; 不用内置 IsNumber：它接受 0x1A / 1e3 这类写法，坐标列不需要也不该容忍
; ------------------------------------------------------------------
OcrNumberText(s) {
    return RegExMatch(s, "^\s*-?\d+(\.\d+)?\s*$") ? true : false
}

; 数字文本 -> 整数（四舍五入；非法值回 0，调用方已用 OcrNumberText 过滤）
OcrToInt(s) {
    try {
        if OcrNumberText(s)
            return Round(Float(Trim(s)))
    }
    return 0
}

; ------------------------------------------------------------------
; 按阅读顺序排序行：先比行中心 y，再比 x
; 行中心差在 1px 以内视为同一行（框高抖动会让视觉上同一行的两段 y 略有差异），
; 同行内改按 x 左→右。用插入排序：行数通常 < 100，且不依赖 v2.1 才有的 Array.Sort。
; ------------------------------------------------------------------
OcrSortLines(lines) {
    if (lines.Length < 2)
        return lines
    loop lines.Length - 1 {
        i := A_Index + 1
        cur := lines[i]
        j := i - 1
        while (j >= 1 && OcrLineAfter(lines[j], cur)) {
            lines[j + 1] := lines[j]
            j--
        }
        lines[j + 1] := cur
    }
    return lines
}

; a 是否应排在 b 之后
OcrLineAfter(a, b) {
    ca := a.y + a.h / 2
    cb := b.y + b.h / 2
    if (Abs(ca - cb) > 1)
        return ca > cb
    return a.x > b.x
}

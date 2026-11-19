; ==================================================================
; 外部 OCR 模块（RapidOCR-json）就绪判定
;
; 本程序是单文件绿色工具：模块不进仓库、不打进 exe，用户按需把它解压到 Runtime\Ocr\。
; 缺失/不完整时调用方自动降级系统 OCR（见 OcrEngine.ahk 的 OcrEnginePick）。
;
; 就绪条件（两条都必须满足）：
;   1) Runtime\Ocr\RapidOCR_json.exe 存在
;   2) Runtime\Ocr\models\ 目录存在 —— exe 在但模型不在时，进程能起来却一直报错/空转，
;      与其让它超时 8 秒，不如在「可用性」这一层就判死，直接走系统 OCR。
; ==================================================================

; ------------------------------------------------------------------
; 模块是否就绪（true/false）
; ------------------------------------------------------------------
OcrModuleReady() {
    global OCR_MODULE_EXE, OCR_MODULE_DIR
    if !FileExist(OCR_MODULE_EXE)
        return false
    if !DirExist(OCR_MODULE_DIR "\models")
        return false
    return true
}

; ------------------------------------------------------------------
; 模块缺失原因（就绪时返回空串）
; 只给**文件级短句**，不带整段路径：设置页状态栏一行就能放下，日志里也能直接拼。
; 只描述事实，不做任何补救动作（下载器是后续阶段的事）
; ------------------------------------------------------------------
OcrModuleMissingReason() {
    global OCR_MODULE_EXE, OCR_MODULE_DIR
    if !FileExist(OCR_MODULE_EXE)
        return "缺少 RapidOCR_json.exe"
    if !DirExist(OCR_MODULE_DIR "\models")
        return "缺少 models 目录"
    return ""
}

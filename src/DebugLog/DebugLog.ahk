; ==================================================================
; 调试日志实现 —— 用于排查按键卡死等问题
; 配置项（DEBUG_LOG_ENABLED / FILE / MAX_SIZE_KB）在 config.ahk 中
; ==================================================================

; 确保日志目录存在：FileAppend 不会自动创建目录（文档要求目标目录已存在），
; 首次运行前先建好，避免新环境日志静默写入失败
SplitPath DEBUG_LOG_FILE, , &logDir
if logDir != "" && !DirExist(logDir)
    DirCreate(logDir)

DebugLog(msg) {
    DebugLogWrite(msg, false)
}

; 诊断日志：只给「排查输入异常」这类辅助记录用（修饰键看门狗 / 注入探针 / 粘贴埋点）。
; 开关是设置页「诊断」页的「诊断日志」（config.ini [Diagnostics] Enabled，默认开）——
; 关掉后这些记录一律不写；启动、剪贴板、截图等普通日志仍走 DebugLog，不受影响。
; 为什么单独一层：这类日志是「事后取证」用的，用户不想让日志变吵时只会关它，不该连普通日志一起关。
DiagLog(msg) {
    global DiagnosticLogEnabled
    if !DiagnosticLogEnabled
        return
    DebugLogWrite(msg, false)
}

; 无视 DEBUG_LOG_ENABLED 强制写一行 —— 只给「全局未捕获异常」这类必须留痕的路径用，
; 别当后门滥用：正式版用户可能把调试日志关掉，但异常本身必须能追溯，否则出问题时
; 程序彻底静默，连排障入口都没有（参考 ALTRun 的 ErrorHandler）
DebugLogAlways(msg) {
    DebugLogWrite(msg, true)
}

DebugLogWrite(msg, force) {
    global DEBUG_LOG_ENABLED, DEBUG_LOG_FILE, DEBUG_LOG_MAX_SIZE_KB
    static writeCount := 0
    if !force && !DEBUG_LOG_ENABLED
        return
    try {
        ; 毫秒级时间戳（A_MSec 取当前毫秒并补零三位），用于定位启动/退出时序瓶颈
        timestamp := FormatTime(, "yyyy-MM-dd HH:mm:ss") "." SubStr("000" A_MSec, -3)
        line := "[" timestamp "] " msg "`n"
        FileAppend(line, DEBUG_LOG_FILE, "UTF-8")

        ; 每 100 次写入才检查一次大小，降低系统调用频率
        if (++writeCount < 100)
            return
        writeCount := 0

        ; 超限轮转：把当前文件改名 .old，保留最近一段，而不是整体清空
        if (FileGetSize(DEBUG_LOG_FILE) > DEBUG_LOG_MAX_SIZE_KB * 1024)
            FileMove(DEBUG_LOG_FILE, DEBUG_LOG_FILE ".old", 1)
    }
}
; ==================================================================

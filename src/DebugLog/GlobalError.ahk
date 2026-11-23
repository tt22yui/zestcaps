; ==================================================================
; 全局错误处理 —— 未捕获异常 / 运行时错误写日志，不弹模态框
; 依赖：Config（DEBUG_LOG_*）、DebugLog（同目录）
; 用法：脚本加载阶段 #Include 本文件即注册；测试可在 include 之前设
;       GLOBAL_ERROR_AUTOINSTALL := false 跳过注册（否则断言异常会被吞掉）
;
; 四个要点（第 2、3 条参考 ALTRun 的 ErrorHandler）：
;   1. 一律 return 1 —— 抑制 AHK 的原始英文模态框。常驻托盘程序一旦弹框，热键线程就
;      卡在模态里，表现为「按了没反应」，比异常本身更难查。
;      ⚠️ 实测 AHK v2.0.26：定时器里抛错与顶层抛错，Mode 都是字符串 "Exit"（不存在
;      "ExitApp"），所以**不按 Mode 分支**——照抄「ExitApp 时返回 0」在本版本是死代码。
;   2. 同一位置（文件:行）只在前 5 次写全量堆栈：一个每秒失败的定时器否则几小时就能把
;      800KB 的日志刷满，且每次写盘都发生在异常路径上，会放大卡顿。之后只计数，每小时
;      写一行汇总，退出时补写剩余计数。
;   3. 走 DebugLogAlways —— 即使用户关掉调试日志（DEBUG_LOG_ENABLED=false），也必须
;      留一条痕迹，否则正式版遇到未捕获异常时是完全静默的。
;   4. 60 秒最多一次 TrayTip —— 让用户知道是内部错误，而不是「点了没反应」。
; ==================================================================
GLOBAL_ERROR_FULL_TIMES      := 5         ; 同一位置写全量堆栈的次数，之后只计数
GLOBAL_ERROR_COUNTS_EVERY_MS := 3600000   ; 计数汇总的间隔（1 小时）
GLOBAL_ERROR_NOTICE_GAP_MS   := 60000     ; 两次提示的最小间隔
GLOBAL_ERROR_NOTIFY          := true      ; 测试里可置 false，避免弹气泡

GlobalErrorPlaces      := Map()   ; "文件:行" -> {Times: 累计, Unwritten: 未写入的计数}
GlobalErrorLastNotice  := 0       ; 上次提示的 A_TickCount
GlobalErrorCountsArmed := false   ; 汇总定时器是否已挂（避免每次错误都重置周期）

; 测试或其他入口若需要「只加载函数、不接管错误」，在 include 之前先设 false
if !IsSet(GLOBAL_ERROR_AUTOINSTALL)
    GLOBAL_ERROR_AUTOINSTALL := true
if GLOBAL_ERROR_AUTOINSTALL {
    OnError(GlobalErrorHandler)
    OnExit(GlobalErrorFlush)      ; 退出前把「只计数未写」的条目落地（OnExit 支持多个回调）
}

; 返回 1 = 已处理（不弹框，当前线程结束，脚本继续跑）
; 本函数体必须绝对健壮：内部再抛会二次触发 OnError，递归下去整个进程会挂死
GlobalErrorHandler(Thrown, Mode) {
    global GlobalErrorPlaces, GlobalErrorCountsArmed
    global GLOBAL_ERROR_FULL_TIMES, GLOBAL_ERROR_COUNTS_EVERY_MS
    try {
        place := GlobalErrorPlace(Thrown)
        if !GlobalErrorPlaces.Has(place)
            GlobalErrorPlaces[place] := {Times: 0, Unwritten: 0}
        seen := GlobalErrorPlaces[place]
        seen.Times := seen.Times + 1

        if (seen.Times <= GLOBAL_ERROR_FULL_TIMES) {
            DebugLogAlways("全局异常[" Mode "] " GlobalErrorDescribe(Thrown))
            if (seen.Times = GLOBAL_ERROR_FULL_TIMES)
                DebugLogAlways("（同一位置 " place " 的后续异常只计数，每小时汇总一次）")
        } else {
            seen.Unwritten := seen.Unwritten + 1
            ; 只在未挂表时挂一次：若每次错误都 SetTimer，周期会被不断重置，
            ; 错误持续时汇总永远不会触发
            if !GlobalErrorCountsArmed {
                GlobalErrorCountsArmed := true
                try SetTimer(GlobalErrorWriteCounts, GLOBAL_ERROR_COUNTS_EVERY_MS)
            }
        }
        GlobalErrorNotify(Thrown)
    } catch {
        ; 这里绝不能再抛：只做一次尽力记录，失败也认了
        try DebugLogAlways("全局异常处理自身出错（原异常已丢弃）")
    }
    return 1
}

; 退出时补写剩余计数；OnExit 会传 (ExitReason, ExitCode)，参数可忽略
GlobalErrorFlush(reason := "", code := 0) {
    try GlobalErrorWriteCounts()
}

; 把「已计数但未写」的条目按位置各写一行，然后清零（定时器与退出共用，故必须幂等）
GlobalErrorWriteCounts(*) {
    global GlobalErrorPlaces, GlobalErrorCountsArmed
    GlobalErrorCountsArmed := false
    try SetTimer(GlobalErrorWriteCounts, 0)
    for place, seen in GlobalErrorPlaces {
        if !seen.Unwritten
            continue
        pending := seen.Unwritten
        seen.Unwritten := 0
        label := (place = "" ? "（非 Error 抛出值）" : " " place)
        try DebugLogAlways("全局异常汇总" label "：另有 " pending " 次（本次运行累计 " seen.Times " 次）")
    }
}

; 错误位置，用作「同一个错误」的判定键；非 Error 的抛出值统一记成空串
GlobalErrorPlace(Thrown) {
    if !(Thrown is Error)
        return ""
    fileName := "", line := 0
    try {
        SplitPath(Thrown.File, &fileName)
        line := Thrown.Line
    }
    return (fileName = "") ? "" : fileName ":" line
}

; 一条日志的完整内容：类型 / 消息 / Extra / 位置 / 调用栈
GlobalErrorDescribe(Thrown) {
    if !(Thrown is Error) {
        try return "抛出值: " String(Thrown)
        return "抛出值（无法转成文本，类型 " Type(Thrown) "）"
    }
    text := Type(Thrown) ": " Thrown.Message
    extra := ""
    try extra := Thrown.Extra
    if (extra != "")
        text .= "（" extra "）"
    location := ""
    try {
        SplitPath(Thrown.File, &fileName)
        if (fileName != "")
            location := fileName ":" Thrown.Line
    }
    if (location != "")
        text .= "`n位置: " location
    stack := ""
    try {
        st := Thrown.Stack
        if st is Array
            for frame in st
                stack .= "  " frame.What " (" frame.File ":" frame.Line ")`n"
        else if st is String
            stack := st
    }
    stack := RTrim(stack, " `t`r`n")
    if (stack != "")
        text .= "`n调用栈:`n" stack
    return text
}

; 限流的用户提示：气泡被系统忽略也不影响日志已记录
GlobalErrorNotify(Thrown) {
    global GlobalErrorLastNotice, GLOBAL_ERROR_NOTICE_GAP_MS, GLOBAL_ERROR_NOTIFY
    global DEBUG_LOG_FILE
    if !GLOBAL_ERROR_NOTIFY
        return
    if (GlobalErrorLastNotice && A_TickCount - GlobalErrorLastNotice < GLOBAL_ERROR_NOTICE_GAP_MS)
        return
    GlobalErrorLastNotice := A_TickCount
    summary := "未知错误"
    try summary := (Thrown is Error) ? Thrown.Message : String(Thrown)
    if (summary = "")
        summary := "未知错误"
    if (StrLen(summary) > 40)
        summary := SubStr(summary, 1, 40) "…"
    try TrayTip("发生内部错误：" summary "`n详情已写入 " DEBUG_LOG_FILE, "ZestCaps", "Icon!")
}

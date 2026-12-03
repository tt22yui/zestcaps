; ==================================================================
; 定时清空回收站 —— 每天固定时刻清空回收站中「删除时间超过 N 天」的项
; 清空策略「保留近期 N 天」：只物理删除 $R 数据项与对应 $I 元文件，
;   近 N 天内删除的文件（在回收站内可找回）保留不动。
; 状态/参数存 config.ini：
;   [Features]   RecycleBinEnabled  1=开 0=关
;   [RecycleBin] KeepDays 保留天数；Time 每日执行时刻(HH:mm)
;                LastRun   上次执行时刻（内部状态，yyyyMMddHHmmss；供启动补跑判断）
;                LastCount 上次删除项数、LastBytes 上次释放字节（内部状态，供设置页回显）
;                RunStart  上次派发清理进程的时刻（内部状态，防止重复派发腰斩正在跑的清理）
; 实现依赖 Config.ahk（RecycleBinEnabled/RBKeepDays/RBTime/CONFIG_FILE）
;  与 DebugLog.ahk（DebugLog）
; ==================================================================

; 引用 Config.ahk 中定义的全局（顶层声明，避免单文件加载时报 UseUnsetGlobal；
; Main 按顺序加载时由 Config 生效值覆盖，此处不赋值所以不会破坏配置）
global RecycleBinEnabled, RBKeepDays, RBTime

; 补清的「在跑」守卫窗口：派发清理进程后这段时间内不再补派一次。
; 依据是 RunStart（不枚举进程，避免依赖进程名/权限）；正常一轮清理几十秒到几分钟，
; 窗口取 15 分钟足够覆盖，进程真死了下一次启动/每日定时仍会重试。
RB_INFLIGHT_GUARD_SECS := 900

; 删除阶段的批量参数。实测（本机 4000 个小文件）：逐项 Shell 删除 11.9ms/项 → 47.7s；
; 一次批（4000 路径）2.0ms/项 → 7.9s；分批 200/次 几乎一样快，但失败影响可控
RB_DELETE_BATCH := 200        ; 每次 SHFileOperationW 携带的项数
RB_BATCH_SLEEP_MS := 30       ; 批间让出磁盘：不加这句，连续删除会把磁盘队列打满、前台发卡
RB_MAX_RUN_MS := 180000       ; 单轮删除时间上限（3 分钟）：到点收手，剩余项下次继续
RB_SIZE_SAMPLE_MAX := 1000    ; 超期项超过这个数就不再逐项读 $I 头统计释放空间（每项约 2ms）

; ----- 启动初始化：先按「是否漏跑」补清一次，再挂下一次每日定时 -----
; 平时脚本不轮询，仅在接近执行时刻前被唤醒一次，负载趋近于零
InitRecycleBinTimer() {
    global RecycleBinEnabled
    if !RecycleBinEnabled
        return
    ; 启动补清不在这里做：只派发一个独立进程（2s 后，避开启动高峰），主进程立刻继续。
    ; 为什么必须进程隔离：Shell 枚举回收站是 COM 逐项 RPC，实测 ~0.7ms/项（十万项一分多钟），
    ;   放在主进程里无论同步调用还是延迟定时器，都会卡住托盘/热键/截屏。
    SetTimer(RecycleBinDispatchCatchUp, -2000)
    ScheduleNextRecycle()
}

; ------------------------------------------------------------------
; 运行期启停（设置页即时生效用）
;   开启：只排下一次每日定时，**不做启动补清**——用户刚把开关打开，不应立刻删文件；
;         漏跑补清仍归启动流程（InitRecycleBinTimer）管。
;   关闭：两个定时器都停（补清的一次性定时器也要停，否则 2 秒后还会跑一轮）。
; ------------------------------------------------------------------
RecycleBinSetEnabled(on) {
    global RecycleBinEnabled, RBTime
    RecycleBinEnabled := on
    SetTimer(RecycleBinFire, 0)
    SetTimer(RecycleBinDispatchCatchUp, 0)
    if on {
        ScheduleNextRecycle()
        DebugLog("回收站: 已启用，下次执行 " RBTime)
    } else
        DebugLog("回收站: 已停用")
}

; 执行时刻/保留天数变化后重排下一次定时（关闭状态下只停表，不排程）
RecycleBinReschedule() {
    global RecycleBinEnabled
    SetTimer(RecycleBinFire, 0)
    if RecycleBinEnabled
        ScheduleNextRecycle()
}

; ----- 启动补跑 -----
; 背景：每日定时只在脚本运行期间生效；关机 / 休眠 / 未启动会整段漏过执行时刻，
;   而一次性定时器不会自动补跑（漏过就等第二天），导致清理长期不执行。
; 判定：读 config.ini 的 LastRun（上次执行时刻）与本机当前时刻比较——
;   - 无记录 / 格式非法（首次运行，或升级前版本没有该字段）= 视为漏跑；
;   - 有记录：若「最近一次应执行时刻」晚于 LastRun，说明至少漏过一次，立即补清；
;   - 补跑只需一次：清理按「保留近 N 天」年龄判定，一次即可覆盖任意多天漏跑。
; 这里只做「毫秒级判断 + 派发」，真正的枚举与删除在 worker 进程里（见 RecycleCleanWorkerEntry）
RecycleBinDispatchCatchUp() {
    global CONFIG_FILE, RBTime, RB_INFLIGHT_GUARD_SECS
    try {
        lastRun := IniReadText(CONFIG_FILE, "RecycleBin", "LastRun", "")
        if !RecycleBinShouldCatchUp(lastRun, RBTime, A_Now)
            return
        ; 上一轮清理可能还在跑（LastRun 只写成功，进程被杀/卡住都不会留痕）：
        ;   此时再派发会按单实例顶掉正在跑的 worker，等于从头再来。用 RunStart 挡一下。
        runStart := IniReadText(CONFIG_FILE, "RecycleBin", "RunStart", "")
        if RecycleBinRunInFlight(lastRun, runStart, A_Now, RB_INFLIGHT_GUARD_SECS) {
            DebugLog("回收站: 上次派发（" runStart "）仍在执行窗口内，跳过本次补清")
            return
        }
        RecycleBinSpawnWorker("启动补清，上次 " (lastRun = "" ? "无记录" : lastRun))
    } catch as err {
        DebugLog("回收站: 启动补清派发失败 - " err.Message)
    }
}

; 计算「最近一次应执行时刻」：不晚于 now 的最近一个每日 HH:mm 触发点（纯函数，便于单测）
; now：yyyyMMddHHmmss；time：HH:mm（已由 Config 规范化）；返回 yyyyMMddHHmmss
RecycleBinLastDue(time, now) {
    due := SubStr(now, 1, 8) StrReplace(time, ":") "00"   ; 今天的执行时刻
    if (due > now)
        due := DateAdd(due, -1, "Days")                    ; 今天还没到点 → 取昨天的
    return due
}

; 启动时是否需要补跑（纯函数，便于单测）
; lastRun：上次执行时刻（14 位数字；无记录为空串）
; 返回 true = 已漏过至少一次执行时刻，应补跑
; 说明：无记录 / 格式非法一律视为漏跑（首次运行也补清一次，用户确认的取舍）
RecycleBinShouldCatchUp(lastRun, time, now) {
    if !RegExMatch(lastRun, "^\d{14}$")
        return true
    return lastRun < RecycleBinLastDue(time, now)
}

; 是否「上一次派发仍在执行窗口内」（纯函数，便于单测）
; lastRun：上次成功执行时刻；runStart：上次派发时刻；now：当前时刻；guardSecs：守卫窗口
; 返回 true = 刚派发过、还没写回 LastRun → 视为 worker 仍在跑，本次不要补派
; 说明：runStart <= lastRun 说明这是成功执行之前的旧记录（worker 早结束），一律不算在跑；
;   runStart 晚于 now（用户改过系统时间）按「在跑」处理——宁可晚一次补清，也不要腰斩正在跑的清理
RecycleBinRunInFlight(lastRun, runStart, now, guardSecs) {
    if !RegExMatch(runStart, "^\d{14}$")
        return false
    if (RegExMatch(lastRun, "^\d{14}$") && runStart <= lastRun)
        return false
    return DateDiff(now, runStart, "Seconds") < guardSecs
}

; 记「已派发清理进程」（config.ini [RecycleBin] RunStart）：只为补清时判断 worker 是否还在跑
; 写失败（程序目录只读）只记日志：守卫失效最多多派发一次，不写回 LastRun 才是真问题
MarkRecycleSpawned() {
    global CONFIG_FILE
    try IniWrite A_Now, CONFIG_FILE, "RecycleBin", "RunStart"
    catch as err
        DebugLog("回收站: 记录派发时刻失败 - " err.Message)
}

; 记录本次执行结果（config.ini [RecycleBin] LastRun/LastCount/LastBytes）
; items：删除项数；bytes：释放字节数（未知传 0）。写失败只记日志
MarkRecycleRan(items := 0, bytes := 0) {
    global CONFIG_FILE
    try {
        IniWrite A_Now, CONFIG_FILE, "RecycleBin", "LastRun"
        IniWrite items, CONFIG_FILE, "RecycleBin", "LastCount"
        IniWrite bytes, CONFIG_FILE, "RecycleBin", "LastBytes"
    } catch as err
        DebugLog("回收站: 记录执行时刻失败 - " err.Message)
}

; 计算距下次「每日执行时刻」的毫秒数并注册一次性定时器
ScheduleNextRecycle() {
    global RBTime
    ; 构造今天的执行时刻（YYYYMMDDHHMMSS），若已过则推到明天
    target := FormatTime(, "yyyyMMdd") StrReplace(RBTime, ":") "00"
    if target <= A_Now
        target := DateAdd(target, 1, "Days")
    secs := DateDiff(target, A_Now, "Seconds")     ; 距执行还有多少秒
    SetTimer(RecycleBinFire, Max(secs * 1000, 1000))
}

; 每日定时回调：先取消本次一次性定时，再派发清理进程，最后排下一轮
; （不在主进程里清理：见 InitRecycleBinTimer 的说明）
RecycleBinFire() {
    global RecycleBinEnabled
    SetTimer(RecycleBinFire, 0)                    ; 取消一次性定时（防止周期重复触发）
    if RecycleBinEnabled {
        RecycleBinSpawnWorker("每日定时")
        ScheduleNextRecycle()                      ; 重新排程下一天
    }
}

; ==================================================================
; 清理进程派发
;   - 发布版（编译 exe）：把自身复制到 %LOCALAPPDATA%\ZestCaps\bin\zc-clean.exe 再以 --recycle-clean 拉起。
;     必须用副本：`#SingleInstance Force` 按 exe 路径判定重复启动，直接拉起同一个 exe
;     会被当成「第二个实例」，结果是**把正在运行的主程序杀掉**再跑清理。
;     副本路径不同 → 与主程序互不影响；多个 worker 之间仍受单实例约束（新副本顶掉卡死的旧副本）。
;     不放 %TEMP%：杀软 / AppLocker / SmartScreen 对「临时目录里的可执行文件」最敏感，
;     一旦被拦就只剩一条「派发失败」日志、清理静默停摆。
;   - 源码模式：没有可独立拉起的二进制（同样会被单实例干掉），退化为进程内执行。
;     开发期启动慢一点可接受，发布版不受影响。
; manual：设置页「立即清理」触发（跳过程序内的开关判定，其余参数仍按 config.ini）
; ==================================================================
RecycleBinSpawnWorker(reason, manual := false) {
    try {
        if !A_IsCompiled {
            RecycleBinRunInProcess(reason)
            return
        }
        dataDir := A_ScriptDir
        ; 用 EnvGet 而不是 A_LocalAppData：该内置变量并非所有 v2 版本都有
        ;   （实测 v2.0.26 读它直接抛「global variable has not been assigned」）
        baseDir := EnvGet("LOCALAPPDATA")
        if (baseDir = "")
            baseDir := A_AppData       ; 极端情况（环境变量缺失）退回 Roaming，仍是用户可写目录
        tmpDir := baseDir "\ZestCaps\bin"
        if !DirExist(tmpDir)
            DirCreate(tmpDir)
        tmpExe := tmpDir "\zc-clean.exe"
        ; 运行中的 exe 无法被覆盖（Windows 加载 exe 镜像只允许读/删共享，不允许写），
        ;   但**允许改名**：旧副本还活着时先把它挪开，再写新副本。
        ;   以前直接 FileCopy(..., 1)：只要有一个 worker 卡死（COM 逐项 RPC 挂起不抛异常，
        ;   OnError 兜不住），此后每次派发都在这里失败 → 只写一条「派发失败」日志 →
        ;   清理永久停摆、LastRun 永不更新 → 下次启动仍判「漏跑」→ 再失败，静默死循环。
        if FileExist(tmpExe)
            try FileMove(tmpExe, tmpExe ".old_" A_TickCount, 1)
        FileCopy(A_ScriptFullPath, tmpExe, 1)
        RecycleWorkerCleanStale(tmpDir)
        RecycleWorkerCleanLegacy()
        ; 数据目录显式传给 worker：副本的 A_ScriptDir 是程序目录之外，不能拿它找 config.ini / Log
        MarkRecycleSpawned()
        Run '"' tmpExe '" --recycle-clean "' dataDir '"' (manual ? " manual" : ""), dataDir, "Hide"
        DebugLog("回收站: 已派发清理进程（" reason "）")
    } catch as err {
        DebugLog("回收站: 清理进程派发失败 - " err.Message)
    }
}

; 清掉历史遗留的 worker 副本（被改名挪开的那些）。
;   正在运行的删不掉（文件还被映射着），失败忽略即可 —— 下次派发再试。
RecycleWorkerCleanStale(tmpDir) {
    pattern := tmpDir "\zc-clean.exe.old_*"
    try {
        Loop Files, pattern
            try FileDelete A_LoopFileFullPath
    }
}

; 清掉旧版本留在 %TEMP%\ZestCaps 的 worker 副本（0.6.x 之前的路径）。
;   正在运行的删不掉，失败忽略即可
RecycleWorkerCleanLegacy() {
    try {
        Loop Files, A_Temp "\ZestCaps\zc-clean.exe*", "F"
            try FileDelete A_LoopFileFullPath
    }
}

; 源码模式的退化路径：进程内清理（会让当前实例停顿，仅开发期）
RecycleBinRunInProcess(reason) {
    global RBKeepDays
    t0 := A_TickCount
    freed := 0
    nDeleted := RecycleBinCleanup(RBKeepDays, "", &freed)
    MarkRecycleRan(nDeleted, freed)
    DebugLog("回收站: 进程内清理（" reason "），删除 " nDeleted " 项，释放 "
        RecycleBinFormatBytes(freed) "，用时 " (A_TickCount - t0) "ms")
}

; ==================================================================
; 清理进程入口（Main.ahk 顶部按 --recycle-clean 分流后调用，跑完即退）
;   注意：worker 里 Config.ahk 的顶层代码没有执行，所有参数自己从 config.ini 读，
;   不能依赖 RBKeepDays / CONFIG_FILE 这些全局。
; ==================================================================
RecycleCleanWorkerEntry(dataDir, manual := false) {
    ini := dataDir "\config.ini"
    ; 整个过程要删大量文件、持续读写磁盘：降到低于正常优先级，保证前台程序（含资源管理器）
    ;   在清理期间仍然跟手。只影响 worker 自己，主进程不动
    try ProcessSetPriority("BelowNormal")
    try {
        ; 手动清理跳过「开关」判定（用户当场点的就是这一下）；其余参数一律以 config.ini 为准
        if !manual && (IniRead(ini, "Features", "RecycleBinEnabled", "0") != "1") {
            RecycleWorkerLog(dataDir, "已禁用，直接退出")
            return
        }
        keepDays := 0
        try keepDays := Integer(IniRead(ini, "RecycleBin", "KeepDays", "0"))
        if (keepDays <= 0) {
            RecycleWorkerLog(dataDir, "保留天数非正数，不清理")
            return
        }
        ; ⚠️ 不要用 SHQueryRecycleBinW 预查「回收站是否为空」：它内部也是**全量枚举**，
        ;   实测 10.9 万项要 163 秒（约 1.5ms/项），比真正要干的活还贵，且省不掉任何工作。
        ;   空回收站由下面 Items() 返回零项自然覆盖（也就不会调用 SHFileOperation）。
        t0 := A_TickCount
        freed := 0
        nDeleted := RecycleBinCleanup(keepDays, dataDir, &freed)
        ; 空回收站（删 0 项）同样要写回 LastRun：否则每次启动 / 每天到点都会再派发一次
        ; （复制 exe + 起进程），而这次执行明明已经「成功且无事可做」
        RecycleWorkerMarkRan(ini, nDeleted, freed)
        RecycleWorkerLog(dataDir, "保留近 " keepDays " 天，删除 " nDeleted " 项，释放 "
            RecycleBinFormatBytes(freed) "，用时 " (A_TickCount - t0) "ms")
    } catch as err {
        RecycleWorkerLog(dataDir, "异常 - " err.Message)
    }
}

; worker 自己的结果写回（不能用 MarkRecycleRan：它依赖 CONFIG_FILE 全局，worker 里没有赋值）
RecycleWorkerMarkRan(ini, items, bytes) {
    try {
        IniWrite A_Now, ini, "RecycleBin", "LastRun"
        IniWrite items, ini, "RecycleBin", "LastCount"
        IniWrite bytes, ini, "RecycleBin", "LastBytes"
    }
}

; worker 自己的日志：不能复用 DebugLog（它依赖 Config 的全局），但写同一个文件便于排查
RecycleWorkerLog(dataDir, msg) {
    ; 局部名不能叫 logDir：DebugLog.ahk 顶层 SplitPath 已产生全局 logDir，
    ; 同名会被 #Warn LocalSameAsGlobal 判告警，挡住 CI 的「零告警」全链路门禁
    outDir := dataDir "\Log"
    if !DirExist(outDir)
        try DirCreate(outDir)
    line := "[" FormatTime(, "yyyy-MM-dd HH:mm:ss") "." SubStr("000" A_MSec, -3) "] 回收站[worker]: " msg "`n"
    try FileAppend(line, outDir "\capslock_debug.log", "UTF-8")
}

; 回收站模块统一的日志出口：worker 进程里 Config.ahk 的顶层赋值从未执行过
;   （Main.ahk 的 --recycle-clean 分支在 #Include 之前就 ExitApp），此时 DebugLog 内
;   `if !DEBUG_LOG_ENABLED` 读的是未赋值全局 → 直接抛 UseUnsetGlobal。在 catch 里再抛一次，
;   原始错误被吞、清理中断、LastRun 不写回 —— 与 f4917f0 要修的是同一类死法。
; 故：带 dataDir（worker 路径）一律走 RecycleWorkerLog；空串（进程内模式）才用 DebugLog。
RecycleLog(dataDir, msg) {
    if (dataDir != "")
        RecycleWorkerLog(dataDir, msg)
    else
        DebugLog(msg)
}

; worker 的兜底错误处理：worker 是没有界面的后台进程，未捕获错误若走默认处理会弹模态框，
; 把清理整个卡住（跑不完 → LastRun 不写回 → 下次启动继续补清）。这里只写日志然后退出，
; 让主进程下一轮再派发。
RecycleWorkerFatal(err, mode) {
    dataDir := A_Args.Length >= 2 ? A_Args[2] : "."
    try RecycleWorkerLog(dataDir, "未捕获错误: " err.Message " @ " err.File ":" err.Line)
    ExitApp 1
    return true
}

; 读 $I 元文件头里的「原始大小」（24 字节头 offset 8 的 LONGLONG）；读不到返回 0
; 只对「已判定要删」的项调用（几十个的量），不参与全量扫描；目录项通常记 0，
; 宁可少报也不多报。用于日志与设置页的「释放空间」
; ⚠️ 不要改用 SHQueryRecycleBinW 前后各查一次来算差值：它内部是全量枚举，
;    实测 10.9 万项单次 163 秒，会把一轮清理从 1 分多钟拖到 8 分钟以上
RecycleBinItemSize(iPath) {
    buf := Buffer(24, 0)
    try {
        f := FileOpen(iPath, "r")
        got := f.RawRead(buf, 24)
        f.Close()
        if (got < 24)
            return 0
        size := NumGet(buf, 8, "Int64")
        return (size > 0) ? size : 0
    } catch {
        return 0
    }
}

; 回收站项的物理 $R 路径 → 对应 $I 元文件路径（纯函数，便于单测）
; 返回 "" = 不是回收站的 $R 项。安全策略：只认基名的前两位 $R，其余原样保留
; ⚠️ 不能写 StrReplace(base, "$R", "$I")：那是**全量替换**，原文件名里含 $R
;    （如 $Rfoo$Rbar.txt）会被一起改掉，算出的 $I 路径不存在 → 该项永远读不到删除
;    时间 → 永远清不掉（不误删，但漏清）
RecycleBinMetaPath(rPath) {
    splitP := StrSplit(rPath, "\")
    if (splitP.Length < 2)
        return ""
    base := splitP[splitP.Length]
    if (SubStr(base, 1, 2) != "$R")
        return ""
    return SubStr(rPath, 1, StrLen(rPath) - StrLen(base)) "$I" SubStr(base, 3)
}

; 物理路径是否落在某盘的回收站目录内（纯函数，便于单测）
; 目的：本模块是唯一会永久删除用户文件的代码，删除前除了「基名以 $R 开头」再确认
;   父目录确实是 \$Recycle.Bin\，防止被畸形/伪造项把删除动作引到普通目录
RecycleBinIsBinPath(path) {
    return RegExMatch(path, "i)\\\$Recycle\.Bin\\") ? true : false
}

; 设置页「下次执行」文案（纯函数，便于单测）：今天 / 明天 + HH:mm
RecycleBinNextRunText(time, now) {
    today := SubStr(now, 1, 8) StrReplace(time, ":") "00"
    return (today > now ? "今天 " : "明天 ") time
}

; 14 位时间戳 → "yyyy-MM-dd HH:mm"（非法输入原样返回，便于排查）
RecycleBinTimeText(ts) {
    if !RegExMatch(ts, "^\d{14}$")
        return ts
    return SubStr(ts, 1, 4) "-" SubStr(ts, 5, 2) "-" SubStr(ts, 7, 2)
        . " " SubStr(ts, 9, 2) ":" SubStr(ts, 11, 2)
}

; 字节数 → 人类可读（纯函数，便于单测）；保留一位小数，<1KB 直接给字节
RecycleBinFormatBytes(bytes) {
    if (bytes >= 1073741824)
        return Format("{:.1f} GB", bytes / 1073741824)
    if (bytes >= 1048576)
        return Format("{:.1f} MB", bytes / 1048576)
    if (bytes >= 1024)
        return Format("{:.0f} KB", bytes / 1024)
    return bytes " B"
}

; 设置页「上次清理」文案：读 config.ini 的 LastRun/LastCount/LastBytes
; 无记录（首次运行 / 升级前版本没有这三个键）时给引导文案，不假装清理过
RecycleBinLastResultText() {
    global CONFIG_FILE
    lastRun := IniReadText(CONFIG_FILE, "RecycleBin", "LastRun", "")
    if !RegExMatch(lastRun, "^\d{14}$")
        return "上次清理：尚无记录"
    items := IniReadInt(CONFIG_FILE, "RecycleBin", "LastCount", 0)
    bytes := IniReadInt(CONFIG_FILE, "RecycleBin", "LastBytes", 0)
    text := "上次清理：" RecycleBinTimeText(lastRun) "，删除 " items " 项"
    if (bytes > 0)
        text .= "，释放 " RecycleBinFormatBytes(bytes)
    return text
}

; 设置页「立即清理」：派发一次后台清理（跳过程序内开关判定）。
; 返回空串 = 已派发；否则返回要展示给用户的提示（不弹 MsgBox，由调用方写到状态行）
RecycleBinRunNow() {
    global RBKeepDays
    if (RBKeepDays <= 0)
        return "保留天数需至少为 1 天，无法清理"
    if !A_IsCompiled
        return "源码模式不支持后台清理（会卡住界面），请在编译版使用"
    RecycleBinSpawnWorker("设置页立即清理", true)
    return ""
}

; ----- 判断某个回收站项是否应被清理（纯函数，便于单测）-----
; 入参：delTime 删除时间（$I 元文件时间，"yyyyMMddHHmmss"；缺失为 ""）
;       keepDays 保留天数；now 当前时刻（同格式，通常传 A_Now）
; 返回 true = 删除时间早于保留阈值，应清理
; 安全策略（本模块会永久删除用户文件，拿不准时一律保留）：
;   - keepDays <= 0 → 不清理（防御：避免被当成"全清"）
;   - delTime 缺失或非 14 位数字格式 → 不清理（异常时间戳绝不触发删除）
;   - 严格早于阈值才清理；正好等于阈值（边界当天）保留
RecycleBinShouldDelete(delTime, keepDays, now) {
    if (keepDays <= 0)
        return false
    if !RegExMatch(delTime, "^\d{14}$")
        return false
    return delTime < DateAdd(now, -keepDays, "Days")
}

; ----- 清空回收站中超过保留天数的项，返回本次删除项数 -----
; 实现：Shell.Application 枚举回收站（官方/文档路径，不碰 $RECYCLE.BIN 内部布局）→
;      取每项物理 $R 路径构造 $I 元文件路径 → 以 $I 元文件修改时间作为删除时间
;      （RecycleBinShouldDelete 判定）→ 超期项**攒成批**，每批一次 SHFileOperationW 删掉
; ⚠ 为什么必须攒批：逐项调 Shell 删除每项约 11.9ms（每次都要重建 Shell 上下文、按项发
;   变更通知），4000 项要 47.7s；同一批一次调用只要 7.9s，约 6 倍。十万项从 21 分钟降到 3 分钟级。
; ⚠ 本函数只应在 worker 进程里调用：COM 逐项取属性 ~0.7ms/项，十万项要一分多钟，
;   主进程调用会卡住 UI（见 RecycleBinSpawnWorker 的说明）。
; keepDays：保留天数；<=0 直接返回 0
; bytesDeleted：ByRef 回传本次删除项合计的原始大小（0 = 未知/未统计/目录项），供日志与设置页回显
RecycleBinCleanup(keepDays, dataDir := "", &bytesDeleted := 0) {
    global RB_DELETE_BATCH, RB_BATCH_SLEEP_MS, RB_MAX_RUN_MS, RB_SIZE_SAMPLE_MAX
    bytesDeleted := 0
    if (keepDays <= 0)
        return 0
    nDeleted := 0        ; 提到 try 外：中途出错时已删的数量不能回退成 0（否则日志会说「删了 0 项」）
    nSkipped := 0        ; 路径不在回收站目录内而被拒绝的项数（正常应为 0，非 0 说明有异常项）
    nEligible := 0       ; 判定为超期的项数（决定要不要统计体积）
    bytesInBatch := 0    ; 当前批的原始大小合计
    sizeComplete := true ; 候选项超过采样上限后不再逐项读 $I 头，体积改报"未统计"
    truncated := false   ; 是否因单轮时间上限提前收手
    batchR := [], batchI := []
    nBatch := 0, bBatch := 0   ; 每批的删除项数 / 原始大小（ByRef 回传，先给初值避免未赋值告警）
    tStart := A_TickCount
    try {
        shell := ComObject("Shell.Application")
        recycle := shell.Namespace(10)       ; 10 = 回收站（sftphFOLDERID_RecycleBin）
        for item in recycle.Items() {
            ; 单项的 COM 属性读取同样可能抛（项正被占用 / 第三方工具造的畸形项）：
            ;   不兜住的话一个坏项就中断整轮 for，后面的项要等下一轮才处理
            rPath := ""
            try rPath := item.Path
            if (rPath = "")
                continue
            ; 删除前确认整条路径确实在回收站目录内：本模块永久删除用户文件，多一道白名单不吃亏
            if !RecycleBinIsBinPath(rPath) {
                nSkipped++
                continue
            }
            iPath := RecycleBinMetaPath(rPath)   ; 对应 $I 元文件（只换基名前两位的 $R）
            if (iPath = "")
                continue
            ; 单个项的 $I 读取失败不应中断整轮清理（缺失/被占用时按"保留"跳过）
            delTime := ""
            try delTime := FileGetTime(iPath, "M")   ; 删除时间存于 $I 元文件修改时间（本地）
            if !RecycleBinShouldDelete(delTime, keepDays, A_Now)
                continue
            ; 大小只在「确定要删」时读（$I 头 24 字节）；但要防「一次删十万项」时
            ; 每个文件一次 OpenRead（实测约 2ms/项，会反超删除本身），超过采样上限就不再统计
            nEligible++
            if (nEligible <= RB_SIZE_SAMPLE_MAX)
                bytesInBatch += RecycleBinItemSize(iPath)
            else
                sizeComplete := false
            batchR.Push(rPath)
            batchI.Push(iPath)
            if (batchR.Length >= RB_DELETE_BATCH) {
                RecycleBinDeleteBatch(batchR, batchI, bytesInBatch, dataDir, &nBatch, &bBatch)
                nDeleted += nBatch
                bytesDeleted += bBatch
                batchR := [], batchI := [], bytesInBatch := 0
                ; 单轮时间上限：把「保留 1 天 + 十万项」这种一次干二十分钟的活摊到多轮，
                ;   单轮最长约 RB_MAX_RUN_MS，用完就收手，剩余项下一次启动 / 明天继续
                if (A_TickCount - tStart > RB_MAX_RUN_MS) {
                    truncated := true
                    break
                }
                ; 批间让出磁盘：不加这句，连续删除会把磁盘队列打满，前台程序明显发卡
                Sleep RB_BATCH_SLEEP_MS
            }
        }
        ; 收尾：不足一批的余量
        if (batchR.Length > 0) {
            RecycleBinDeleteBatch(batchR, batchI, bytesInBatch, dataDir, &nBatch, &bBatch)
            nDeleted += nBatch
            bytesDeleted += bBatch
        }
    } catch as err {
        RecycleLog(dataDir, "回收站: 清理出错 - " err.Message)
    }
    if (nSkipped > 0)
        RecycleLog(dataDir, "回收站: 跳过 " nSkipped " 个不在回收站目录内的项")
    if (truncated)
        RecycleLog(dataDir, "回收站: 已达单轮时间上限（" RB_MAX_RUN_MS "ms），剩余项留待下次")
    if !sizeComplete {
        bytesDeleted := 0      ; 只统计了一部分，宁可报"未统计"也不要报个错数
        RecycleLog(dataDir, "回收站: 超期项超过 " RB_SIZE_SAMPLE_MAX " 个，本次未统计释放空间")
    }
    return nDeleted                                     ; 统一由调用方（每日定时 / 启动补跑）记日志
}

; 把当前批（$R/$I 交替）用**一次** SHFileOperationW 删掉
; 返回（ByRef）：deleted 删除项数、bytes 对应原始大小合计（整批失败时退回逐项，bytes 记 0）
; 整批失败（个别路径被占用 / 权限不足）时退化为逐项重试 —— 批量的收益不能拿"删不掉"来换
RecycleBinDeleteBatch(batchR, batchI, batchSize, dataDir, &deleted, &bytes) {
    deleted := 0, bytes := 0
    if (batchR.Length = 0)
        return
    paths := []
    for i, r in batchR {
        paths.Push(r)
        if FileExist(batchI[i])      ; $I 可能被别的工具先删掉，缺了会让整批报错
            paths.Push(batchI[i])
    }
    if ShRecycleDelete(paths, dataDir) {
        deleted := batchR.Length
        bytes := batchSize
        return
    }
    RecycleLog(dataDir, "回收站: 批量删除失败，逐项重试 " batchR.Length " 项")
    for i, r in batchR {
        if SafeRecycleDelete(r, batchI[i], dataDir)
            deleted++
    }
}

; 物理删除回收站中的 $R 数据项及其 $I 元文件
; 经 SHFileOperationW（Shell 标准通道）静默永久删除，比直接 FileDelete 更符合系统惯例，
; 且文件夹项由 Shell 递归处理，无需区分文件/文件夹
SafeRecycleDelete(RPath, IPath, dataDir := "") {
    paths := []
    if FileExist(RPath)
        paths.Push(RPath)
    if FileExist(IPath)
        paths.Push(IPath)
    if paths.Length = 0
        return false
    return ShRecycleDelete(paths, dataDir)
}

; 调用 SHFileOperationW 静默永久删除给定物理路径列表
; pFrom 为双 null 结尾的多路径列表（FO_DELETE | SILENT | NOCONFIRMATION | NOERRORUI）
; ⚠️ 必须显式「不」设置 FOF_ALLOWUNDO(0x0040)：SHFileOperation 默认永久删除，
;    一旦带上 FOF_ALLOWUNDO 会把文件送入回收站——而本模块删除的正是 $RECYCLE.BIN 内的
;    $R/$I，等于把回收站再回收一遍（时间戳刷新/操作失败），永远释放不出空间。
;    易混常量：FOF_ALLOWUNDO=0x0040（送入回收站），FOF_NOERRORUI=0x0400（不弹错误框），二者不是一回事。
ShRecycleDelete(paths, dataDir := "") {
    try {
        p := ""
        for path in paths
            p .= path Chr(0)
        pFrom := Buffer((StrLen(p) + 1) * 2)   ; 内容 + 结尾 null → 双 null 结束
        StrPut(p, pFrom, "UTF-16")
        ; 按架构填充 SHFILEOPSTRUCTW：wFunc/pFrom/fFlags 偏移在 x86 与 x64 下不同
        fop := Buffer(64, 0)
        if A_PtrSize = 8 {                     ; x64：hwnd(8) wFunc(8) pFrom(16) pTo(24) fFlags(32)
            NumPut("UInt", 0x0003, fop, 8)     ; wFunc = FO_DELETE
            NumPut("Ptr", pFrom.Ptr, fop, 16)
            NumPut("UInt", 0x0004 | 0x0010 | 0x0400, fop, 32)   ; SILENT|NOCONFIRMATION|NOERRORUI（不含 ALLOWUNDO）
        } else {                               ; x86：hwnd(4) wFunc(4) pFrom(8) pTo(12) fFlags(16)
            NumPut("UInt", 0x0003, fop, 4)
            NumPut("Ptr", pFrom.Ptr, fop, 8)
            NumPut("UInt", 0x0004 | 0x0010 | 0x0400, fop, 16)   ; SILENT|NOCONFIRMATION|NOERRORUI（不含 ALLOWUNDO）
        }
        return DllCall("shell32\SHFileOperationW", "Ptr", fop, "UInt") = 0
    } catch as err {
        RecycleLog(dataDir, "回收站: SHFileOperationW 调用失败 - " err.Message)
        return false
    }
}

; 启动时按配置初始化定时（加载期失败只记日志，不中断整个脚本启动）
try InitRecycleBinTimer()
catch as rbErr
    DebugLog("回收站: 初始化定时器失败 - " rbErr.Message)

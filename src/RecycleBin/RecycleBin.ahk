; ==================================================================
; 定时清空回收站 —— 每天固定时刻清空回收站中「删除时间超过 N 天」的项
; 清空策略「保留近期 N 天」：只物理删除 $R 数据项与对应 $I 元文件，
;   近 N 天内删除的文件（在回收站内可找回）保留不动。
; 状态/参数存 config.ini：
;   [Features]   RecycleBinEnabled  1=开 0=关
;   [RecycleBin] KeepDays 保留天数；Time 每日执行时刻(HH:mm)
;                LastRun 上次执行时刻（内部状态，yyyyMMddHHmmss；供启动补跑判断）
; 实现依赖 Config.ahk（RecycleBinEnabled/RBKeepDays/RBTime/CONFIG_FILE）
;  与 DebugLog.ahk（DebugLog）
; ==================================================================

; 引用 Config.ahk 中定义的全局（顶层声明，避免单文件加载时报 UseUnsetGlobal；
; Main 按顺序加载时由 Config 生效值覆盖，此处不赋值所以不会破坏配置）
global RecycleBinEnabled, RBKeepDays, RBTime

; ----- 启动初始化：先按「是否漏跑」补清一次，再挂下一次每日定时 -----
; 平时脚本不轮询，仅在接近执行时刻前被唤醒一次，负载趋近于零
InitRecycleBinTimer() {
    global RecycleBinEnabled
    if !RecycleBinEnabled
        return
    ; 启动补清不在这里做：只派发一个独立进程（2s 后，避开启动高峰），主进程立刻继续。
    ; 为什么必须进程隔离：Shell 枚举回收站是 COM 逐项 RPC，实测 ~70ms/项，
    ; 上万项就是几十秒；放在主进程里无论同步调用还是延迟定时器，都会卡住托盘/热键/截屏。
    SetTimer(RecycleBinDispatchCatchUp, -2000)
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
    global CONFIG_FILE, RBTime
    try {
        lastRun := IniReadText(CONFIG_FILE, "RecycleBin", "LastRun", "")
        if !RecycleBinShouldCatchUp(lastRun, RBTime, A_Now)
            return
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

; 记录本次执行时刻（写 config.ini [RecycleBin] LastRun）；写失败（如程序目录只读）只记日志
MarkRecycleRan() {
    global CONFIG_FILE
    try IniWrite A_Now, CONFIG_FILE, "RecycleBin", "LastRun"
    catch as err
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
;   - 发布版（编译 exe）：把自身复制到 %TEMP%\ZestCaps\zc-clean.exe 再以 --recycle-clean 拉起。
;     必须用副本：`#SingleInstance Force` 按 exe 路径判定重复启动，直接拉起同一个 exe
;     会被当成「第二个实例」，结果是**把正在运行的主程序杀掉**再跑清理。
;     副本路径不同 → 与主程序互不影响；多个 worker 之间仍受单实例约束（新副本顶掉卡死的旧副本）。
;   - 源码模式：没有可独立拉起的二进制（同样会被单实例干掉），退化为进程内执行。
;     开发期启动慢一点可接受，发布版不受影响。
; ==================================================================
RecycleBinSpawnWorker(reason) {
    try {
        if !A_IsCompiled {
            RecycleBinRunInProcess(reason)
            return
        }
        dataDir := A_ScriptDir
        tmpDir := A_Temp "\ZestCaps"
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
        ; 数据目录显式传给 worker：副本的 A_ScriptDir 是 %TEMP%，不能拿它找 config.ini / Log
        Run '"' tmpExe '" --recycle-clean "' dataDir '"', dataDir, "Hide"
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

; 源码模式的退化路径：进程内清理（会让当前实例停顿，仅开发期）
RecycleBinRunInProcess(reason) {
    global RBKeepDays
    t0 := A_TickCount
    nDeleted := RecycleBinCleanup(RBKeepDays)
    MarkRecycleRan()
    DebugLog("回收站: 进程内清理（" reason "），删除 " nDeleted " 项，用时 " (A_TickCount - t0) "ms")
}

; ==================================================================
; 清理进程入口（Main.ahk 顶部按 --recycle-clean 分流后调用，跑完即退）
;   注意：worker 里 Config.ahk 的顶层代码没有执行，所有参数自己从 config.ini 读，
;   不能依赖 RBKeepDays / CONFIG_FILE 这些全局。
; ==================================================================
RecycleCleanWorkerEntry(dataDir) {
    ini := dataDir "\config.ini"
    try {
        if (IniRead(ini, "Features", "RecycleBinEnabled", "0") != "1") {
            RecycleWorkerLog(dataDir, "已禁用，直接退出")
            return
        }
        keepDays := 0
        try keepDays := Integer(IniRead(ini, "RecycleBin", "KeepDays", "0"))
        if (keepDays <= 0) {
            RecycleWorkerLog(dataDir, "保留天数非正数，不清理")
            return
        }
        ; 空回收站直接退出：对齐 BleachBit 的做法（对空回收站再清会 catastrophic failure），
        ; 顺带省掉一次全量枚举。查询失败返回 -1 → 照常清理，不因查询失败而漏清
        total := RecycleBinTotalItems()
        if (total = 0) {
            RecycleWorkerLog(dataDir, "回收站为空，跳过")
            return
        }
        t0 := A_TickCount
        nDeleted := RecycleBinCleanup(keepDays, dataDir)
        try IniWrite(A_Now, ini, "RecycleBin", "LastRun")
        RecycleWorkerLog(dataDir, "保留近 " keepDays " 天，"
            (total < 0 ? "项数未知" : "共 " total " 项") "，删除 " nDeleted " 项，用时 " (A_TickCount - t0) "ms")
    } catch as err {
        RecycleWorkerLog(dataDir, "异常 - " err.Message)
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

; 回收站总项数（SHQueryRecycleBinW，全驱动器）；失败返回 -1
; SHQUERYRBINFO { DWORD cbSize; <pad>; LONGLONG i64Size; LONGLONG i64NumItems }
RecycleBinTotalItems() {
    info := Buffer(24, 0)
    NumPut("UInt", 24, info, 0)
    hr := DllCall("shell32\SHQueryRecycleBinW", "Ptr", 0, "Ptr", info, "Int")
    if (hr != 0)
        return -1
    return NumGet(info, 16, "Int64")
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
;      （RecycleBinShouldDelete 判定）→ 超期则物理删除 $R 与 $I
; ⚠ 本函数只应在 worker 进程里调用：COM 逐项取属性 ~70ms/项，上万项要几十秒，
;   主进程调用会卡住 UI（见 RecycleBinSpawnWorker 的说明）。
; keepDays：保留天数；<=0 直接返回 0
RecycleBinCleanup(keepDays, dataDir := "") {
    if (keepDays <= 0)
        return 0
    nDeleted := 0        ; 提到 try 外：中途出错时已删的数量不能回退成 0（否则日志会说「删了 0 项」）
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
            splitP := StrSplit(rPath, "\")
            if splitP.Length < 2
                continue
            base := splitP[splitP.Length]
            if !RegExMatch(base, "^\$R")     ; 跳过非 $R 隐藏项（理论不会出现）
                continue
            dir := SubStr(rPath, 1, StrLen(rPath) - StrLen(base))
            iPath := dir StrReplace(base, "$R", "$I")   ; 对应 $I 元文件
            ; 单个项的 $I 读取失败不应中断整轮清理（缺失/被占用时按"保留"跳过）
            delTime := ""
            try delTime := FileGetTime(iPath, "M")   ; 删除时间存于 $I 元文件修改时间（本地）
            if !RecycleBinShouldDelete(delTime, keepDays, A_Now)
                continue
            if SafeRecycleDelete(rPath, iPath, dataDir)
                nDeleted++
        }
    } catch as err {
        RecycleLog(dataDir, "回收站: 清理出错 - " err.Message)
    }
    return nDeleted                                     ; 统一由调用方（每日定时 / 启动补跑）记日志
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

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
    TryRecycleCatchUp()                            ; 启动补跑：错过执行时刻则立即补清（见下方说明）
    ScheduleNextRecycle()
}

; ----- 启动补跑 -----
; 背景：每日定时只在脚本运行期间生效；关机 / 休眠 / 未启动会整段漏过执行时刻，
;   而一次性定时器不会自动补跑（漏过就等第二天），导致清理长期不执行。
; 判定：读 config.ini 的 LastRun（上次执行时刻）与本机当前时刻比较——
;   - 无记录 / 格式非法（首次运行，或升级前版本没有该字段）= 视为漏跑，立即补清；
;   - 有记录：若「最近一次应执行时刻」晚于 LastRun，说明至少漏过一次，立即补清；
;   - 补跑只需一次：清理按「保留近 N 天」年龄判定，一次即可覆盖任意多天漏跑。
; 收尾：无论删了几项（含 0）都写回 LastRun，避免每次启动重复补跑。
TryRecycleCatchUp() {
    global CONFIG_FILE, RBTime
    lastRun := IniReadText(CONFIG_FILE, "RecycleBin", "LastRun", "")
    if !RecycleBinShouldCatchUp(lastRun, RBTime, A_Now)
        return
    nDeleted := RecycleBinCleanup()
    MarkRecycleRan()
    DebugLog("回收站: 启动补跑（错过 " RBTime " 的执行时刻），本次清理删除 " nDeleted " 项")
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

; 每日定时回调：先取消本次一次性定时，再清理并记录执行时刻，最后排下一轮
RecycleBinFire() {
    global RecycleBinEnabled, RBKeepDays
    SetTimer(RecycleBinFire, 0)                    ; 取消一次性定时（防止周期重复触发）
    if RecycleBinEnabled {
        nDeleted := RecycleBinCleanup()
        MarkRecycleRan()
        DebugLog("回收站: 保留近 " RBKeepDays " 天，本次清理删除 " nDeleted " 项")
    }
    if RecycleBinEnabled
        ScheduleNextRecycle()                      ; 重新排程下一天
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
; 实现：Shell.Application 枚举回收站 → 取每项物理 $R 路径构造 $I 元文件路径 →
;     以 $I 元文件修改时间作为删除时间（RecycleBinShouldDelete 判定）→ 超期则物理删除 $R 与 $I
RecycleBinCleanup() {
    global RBKeepDays
    if RBKeepDays <= 0
        return 0
    try {
        shell := ComObject("Shell.Application")
        recycle := shell.Namespace(10)       ; 10 = 回收站（sftphFOLDERID_RecycleBin）
        nDeleted := 0
        for item in recycle.Items() {
            rPath := item.Path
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
            if !RecycleBinShouldDelete(delTime, RBKeepDays, A_Now)
                continue
            if SafeRecycleDelete(rPath, iPath)
                nDeleted++
        }
        return nDeleted                                 ; 统一由调用方（每日定时 / 启动补跑）记日志
    } catch as err {
        DebugLog("回收站: 清理出错 - " err.Message)
        return 0
    }
}

; 物理删除回收站中的 $R 数据项及其 $I 元文件
; 经 SHFileOperationW（Shell 标准通道）静默永久删除，比直接 FileDelete 更符合系统惯例，
; 且文件夹项由 Shell 递归处理，无需区分文件/文件夹
SafeRecycleDelete(RPath, IPath) {
    paths := []
    if FileExist(RPath)
        paths.Push(RPath)
    if FileExist(IPath)
        paths.Push(IPath)
    if paths.Length = 0
        return false
    return ShRecycleDelete(paths)
}

; 调用 SHFileOperationW 静默永久删除给定物理路径列表
; pFrom 为双 null 结尾的多路径列表（FO_DELETE | SILENT | NOCONFIRMATION | NOERRORUI）
; ⚠️ 必须显式「不」设置 FOF_ALLOWUNDO(0x0040)：SHFileOperation 默认永久删除，
;    一旦带上 FOF_ALLOWUNDO 会把文件送入回收站——而本模块删除的正是 $RECYCLE.BIN 内的
;    $R/$I，等于把回收站再回收一遍（时间戳刷新/操作失败），永远释放不出空间。
;    易混常量：FOF_ALLOWUNDO=0x0040（送入回收站），FOF_NOERRORUI=0x0400（不弹错误框），二者不是一回事。
ShRecycleDelete(paths) {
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
        DebugLog("回收站: SHFileOperationW 调用失败 - " err.Message)
        return false
    }
}

; 启动时按配置初始化定时（加载期失败只记日志，不中断整个脚本启动）
try InitRecycleBinTimer()
catch as rbErr
    DebugLog("回收站: 初始化定时器失败 - " rbErr.Message)

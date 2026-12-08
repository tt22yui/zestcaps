; ==================================================================
; 管理员权限（整体提权）
;
; 为什么需要：Windows 的 UIPI 规定「普通权限进程装不了、也收不到发往管理员窗口的按键」。
;   本程序只跑普通权限时，在以管理员身份运行的程序（WorkBuddy、任务管理器、部分安装器）
;   里按 CapsLock 根本到不了 Boot.ahk 的 *$CapsLock::，系统按原生行为切换大写锁定 ——
;   表现就是「CapsLock 切中英失效」（2026-12-08 实测：WorkBuddy-app.exe 完整性 0x3000，
;   本程序 0x2000，按键全被 UIPI 挡住，日志里一条 CapsLock 都没有）。
;   唯一解是让本程序也跑在管理员权限下，于是这里给两个入口（设置 → 通用 → 管理员权限）：
;     ① 「以管理员身份重启」：立即走 ShellExecute 的 runas 重启自身，弹一次 UAC；
;     ② 「开机以管理员启动」：建一个「最高权限 + 登录时触发」的计划任务，之后每次登录都不弹 UAC。
;        本项与启动文件夹里的快捷方式**二选一**（Apply.ahk 里互斥），两者同开会起两个实例。
;
; ⚠️ 提权后的副作用由各自模块处理：
;   · 启动器 Run 出来的子进程会继承管理员权限 → Launcher.ahk 在提权态改用 explorer 中转；
;   · 托盘标题追加「(管理员)」，避免用户分不清当前实例的权限。
; ==================================================================

ADMIN_TASK_NAME := "ZestCaps Admin"    ; 计划任务名（任务计划程序里的显示名）

; ------------------------------------------------------------------
; 当前进程是否以管理员身份运行
; ------------------------------------------------------------------
IsElevated() {
    return A_IsAdmin
}

; ------------------------------------------------------------------
; 本实例的启动命令（编译版 = exe 本身；脚本版 = AHK + 脚本路径），已带引号
; ------------------------------------------------------------------
ElevationSelfCommand() {
    if A_IsCompiled
        return '"' A_ScriptFullPath '"'
    return '"' A_AhkPath '" "' A_ScriptFullPath '"'
}

; ------------------------------------------------------------------
; 以管理员身份重启自身
;   成功：不返回（Run 之后立刻 ExitApp，交给新实例接管；#SingleInstance Force 会让旧实例让位）
;   失败：返回可展示文案（用户点了 UAC「否」也走这里）
; ------------------------------------------------------------------
ElevationRestart() {
    if A_IsAdmin
        return "当前已经是管理员权限，无需重启"
    try
        Run("*RunAs " ElevationSelfCommand())
    catch as err {
        DebugLog("提权: 取消或失败 - " err.Message)
        return "未提权重启：" err.Message
    }
    DebugLog("提权: 以管理员身份重启（旧实例退出）")
    ExitApp
}

; ------------------------------------------------------------------
; 开机提权计划任务：是否存在 / 创建 / 删除
;   创建与删除都要管理员权限；三种情况分别给能看懂的话术，由设置页底栏显示
; ------------------------------------------------------------------
; ---- 以下三个是纯函数：只拼命令行，不执行。抽出来是为了能单测这层引号转义 ----

AdminTaskQueryArgs() {
    global ADMIN_TASK_NAME
    return 'schtasks /Query /TN "' ADMIN_TASK_NAME '"'
}

; /RL HIGHEST = 最高权限；/SC ONLOGON = 登录时触发；
; /TR 的值本身还要带引号（路径含空格），所以是 "\"C:\...\zestcaps.exe\"" 这种双层引号
AdminTaskCreateArgs() {
    global ADMIN_TASK_NAME
    return 'schtasks /Create /F /RL HIGHEST /SC ONLOGON /TN "' ADMIN_TASK_NAME
        . '" /TR "\' ElevationSelfCommand() '\""'
}

AdminTaskDeleteArgs() {
    global ADMIN_TASK_NAME
    return 'schtasks /Delete /F /TN "' ADMIN_TASK_NAME '"'
}

AdminStartupTaskExists() {
    try
        return (RunWait(AdminTaskQueryArgs(), , "Hide") = 0)
    catch
        return false
}

AdminStartupTaskCreate() {
    global ADMIN_TASK_NAME
    if !A_IsAdmin
        return "需要管理员权限：请先点「以管理员身份重启」再勾选"
    try
        code := RunWait(AdminTaskCreateArgs(), , "Hide")
    catch as err {
        DebugLog("开机提权: 创建任务失败 - " err.Message)
        return "创建开机提权任务失败：" err.Message
    }
    if (code != 0) {
        DebugLog("开机提权: 创建任务失败，schtasks 返回 " code)
        return "创建开机提权任务失败（schtasks 返回 " code "）"
    }
    DebugLog("开机提权: 已创建计划任务 " ADMIN_TASK_NAME)
    return ""
}

AdminStartupTaskDelete() {
    global ADMIN_TASK_NAME
    if !A_IsAdmin
        return "需要管理员权限：请先点「以管理员身份重启」再取消勾选"
    try
        code := RunWait(AdminTaskDeleteArgs(), , "Hide")
    catch as err {
        DebugLog("开机提权: 删除任务失败 - " err.Message)
        return "删除开机提权任务失败：" err.Message
    }
    if (code != 0) {
        DebugLog("开机提权: 删除任务失败，schtasks 返回 " code)
        return "删除开机提权任务失败（schtasks 返回 " code "）"
    }
    DebugLog("开机提权: 已删除计划任务 " ADMIN_TASK_NAME)
    return ""
}

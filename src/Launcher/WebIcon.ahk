; ==================================================================
; 启动器 —— 搜索引擎的官方图标（后台缓存官网 favicon）
;   为什么单独一个模块：WebSearch.ahk 是**纯函数**（不碰窗口、不碰网络、不碰磁盘），
;   把下载逻辑塞进去等于破坏它的可单测性；而「缓存 + 轮询 + 刷新界面」这一层又必须
;   碰窗口，所以另起一个文件，只在需要时被 Launcher.ahk 拉进来。
; 流程（照抄 Index.ahk 的 UWP 清单刷新那套成熟模式）：
;   ① LauncherItemsFromEngines 里调 LauncherWebIconEnsure()：
;      缺图标 → 拉起 powershell.exe -File scripts\fetch-engine-icons.ps1（Run "Hide"，不等）
;   ② SetTimer 每 LAUNCHER_WEBICON_POLL_MS 看一次 <dir>\.done（脚本无论成败都会写）
;   ③ 完成 → 停表、删标记、LauncherIconCacheRelease() → 窗口在就 LauncherRefresh()
;   ④ 超时 → 停表、记日志、本次放弃（本会话不再重试，避免反复拉进程）
; 为什么必须 LauncherIconCacheRelease()：LauncherIconBitmap 会把「取图失败」的 0
;   **也缓存进 LauncherIconBitmaps**（键是 `路径|px`）。引擎图标是后下载的，若首次绘制
;   （图标还没到）把 0 缓存住了，图标到了也永远画不出去 —— 表现为「一直显示首字母色块」。
;   整批释放后下一帧重新提取即可；其它项的负缓存一并清掉，代价只是几毫秒的重取。
; 依赖：DebugLog.ahk、WebSearch.ahk（引擎表）、Launcher.ahk 的图标缓存 / LauncherRefresh
; ==================================================================

; ----- 缓存目录与轮询参数（硬编码，与 Index.ahk 的 UWP 口径一致）-----
LAUNCHER_WEBICON_DIR        := A_ScriptDir "\Data\launcher_icons"   ; 缓存目录（一个引擎一个 .ico）
LAUNCHER_WEBICON_SCRIPT     := A_ScriptDir "\scripts\fetch-engine-icons.ps1"
LAUNCHER_WEBICON_POLL_MS    := 200    ; 轮询完成标记的间隔
LAUNCHER_WEBICON_TIMEOUT_MS := 20000  ; 超时（毫秒）：超时放弃，下次打开再试

; 刷新状态（初始化必须早于任何顶层调用，见 lessons-learned「全局状态的初始化顺序」）
LauncherWebIconAutoRefresh := true   ; 总开关：GUI 测试置 false，避免测试期拉 PowerShell / 联网
LauncherWebIconRefreshing  := false  ; 是否有一轮下载在跑（保证同时只有一轮）
LauncherWebIconAttempted   := false  ; 本会话是否已经尝试过（失败也不反复重试）
LauncherWebIconStartedAt   := 0      ; 本轮开始时刻（A_TickCount）

; 引擎 id → 缓存文件路径（`<dir>\<id>.ico`）。文件可能还不存在，这里只算路径。
LauncherWebIconFile(id) {
    global LAUNCHER_WEBICON_DIR
    if (id = "")
        return ""
    return LAUNCHER_WEBICON_DIR "\" id ".ico"
}

; 完成标记路径：脚本写完（成功或失败）都会落地它，AHK 只认这个标记，
; 从而杜绝「读到只写了一半的 favicon」。
LauncherWebIconDoneFile() {
    global LAUNCHER_WEBICON_DIR
    return LAUNCHER_WEBICON_DIR "\.done"
}

; 还缺哪些引擎的图标（返回 id 数组；顺序即引擎表顺序）
; 纯判断：只 FileExist，不联网、不建目录。
LauncherWebIconMissing() {
    missing := []
    for e in LauncherWebEngines()
        if !FileExist(LauncherWebIconFile(e["id"]))
            missing.Push(e["id"])
    return missing
}

; 引擎表里该 id 的下载地址（找不到返回 ""）
LauncherWebIconUrl(id) {
    e := LauncherWebEngineById(id)
    if !IsObject(e)
        return ""
    return e.Get("icon", "")
}

; 拼 -Targets 参数：`id|url` 用逗号分隔（一个字符串，避免 PowerShell 把多值拆成数组）
LauncherWebIconTargets(ids) {
    out := ""
    for id in ids {
        url := LauncherWebIconUrl(id)
        if (url = "")
            continue
        out .= (out = "" ? "" : ",") id "|" url
    }
    return out
}

; 需要时拉起一轮后台下载。返回是否真的启动了。
; 「便宜」是硬要求：LauncherItemsFromEngines 每次刷新都会调它 ——
;   已尝试过（哪怕刚刚失败）→ 立刻 false；不缺图标 → 立刻 false（一次 FileExist 遍历）。
LauncherWebIconEnsure() {
    global LauncherWebIconAutoRefresh, LauncherWebIconRefreshing, LauncherWebIconAttempted
    global LauncherWebIconStartedAt, LAUNCHER_WEBICON_DIR, LAUNCHER_WEBICON_SCRIPT
    global LAUNCHER_WEBICON_POLL_MS
    if !LauncherWebIconAutoRefresh || LauncherWebIconRefreshing || LauncherWebIconAttempted
        return false
    missing := LauncherWebIconMissing()
    if !missing.Length
        return false
    ; 先占位：本会话只尝试一次，失败（无网 / 脚本缺失 / 起进程失败）也不反复拉
    LauncherWebIconAttempted := true
    if !FileExist(LAUNCHER_WEBICON_SCRIPT) {
        DebugLog("启动器: 缺少引擎图标脚本 " LAUNCHER_WEBICON_SCRIPT "，跳过下载")
        return false
    }
    targets := LauncherWebIconTargets(missing)
    if (targets = "") {
        DebugLog("启动器: 引擎表没有 icon 字段，跳过图标下载")
        return false
    }
    try {
        if !DirExist(LAUNCHER_WEBICON_DIR)
            DirCreate(LAUNCHER_WEBICON_DIR)
    } catch as err {
        DebugLog("启动器: 建图标缓存目录失败 - " err.Message)
        return false
    }
    ; 清掉上一轮残留的完成标记，否则会立刻被误判成「本轮已完成」
    done := LauncherWebIconDoneFile()
    if FileExist(done)
        try FileDelete(done)
    command := Format('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{1}"'
        . ' -OutDir "{2}" -Targets "{3}"', LAUNCHER_WEBICON_SCRIPT, LAUNCHER_WEBICON_DIR, targets)
    try {
        Run command, , "Hide"
    } catch as err {
        DebugLog("启动器: 启动引擎图标下载失败 - " err.Message)
        return false
    }
    LauncherWebIconRefreshing := true
    LauncherWebIconStartedAt := A_TickCount
    SetTimer(LauncherWebIconPoll, LAUNCHER_WEBICON_POLL_MS)
    DebugLog("启动器: 后台下载引擎图标（" targets "）")
    return true
}

; 轮询：完成 → 收尾并刷新界面；超时 → 放弃（下次启动再试）
LauncherWebIconPoll() {
    global LauncherWebIconRefreshing, LauncherWebIconStartedAt, LAUNCHER_WEBICON_TIMEOUT_MS
    if !LauncherWebIconRefreshing {
        SetTimer(LauncherWebIconPoll, 0)
        return
    }
    if FileExist(LauncherWebIconDoneFile()) {
        LauncherWebIconFinish()
        return
    }
    if (A_TickCount - LauncherWebIconStartedAt > LAUNCHER_WEBICON_TIMEOUT_MS) {
        SetTimer(LauncherWebIconPoll, 0)
        LauncherWebIconRefreshing := false
        LauncherWebIconCleanupDone()
        DebugLog("启动器: 引擎图标下载超时（" LAUNCHER_WEBICON_TIMEOUT_MS " ms），本次放弃")
    }
}

; 收尾：停表 → 删标记 → 释放图标位图缓存（含负缓存）→ 窗口在就重画
LauncherWebIconFinish() {
    global LauncherWebIconRefreshing, LauncherGui
    SetTimer(LauncherWebIconPoll, 0)
    LauncherWebIconRefreshing := false
    LauncherWebIconCleanupDone()
    missing := LauncherWebIconMissing()
    DebugLog("启动器: 引擎图标下载完成，仍缺 " missing.Length " 个")
    ; 负缓存必须清掉：首次绘制时图标还没到，LauncherIconBitmaps 里存的是 0，
    ; 不清就永远画不出新到的图标（见文件头注释②）。
    LauncherIconCacheRelease()
    ; 窗口可能已经关了（下载是异步的）：那就不画，下次打开自然读新缓存
    if IsObject(LauncherGui) && LauncherGui
        LauncherRefresh()
}

; 删掉完成标记（脚本自己不会清理，留着会让下一轮立刻「已完成」）
LauncherWebIconCleanupDone() {
    done := LauncherWebIconDoneFile()
    if FileExist(done)
        try FileDelete(done)
}

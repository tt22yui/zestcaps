; ==================================================================
; Updater —— GitHub Releases 自动更新（仅编译 exe 生效）
; 原理：异步请求 GitHub Releases API 获取最新版本号与下载地址，
;       用 VerCompare 与本地 APP_VERSION 比较；发现新版本后登记为"待下载"，
;       由设置窗口「更新」页的「下载并更新 vX.Y.Z」按钮下载新 exe 并校验 SHA256，
;       再用 cmd 延迟替换同名 exe 并启动新实例。
; 入口：设置窗口「更新」页签（见 Settings\Window.ahk）；
;       启动时自动检查（编译版恒定执行，见 InitStartupUpdateCheck）——
;       发现新版本只让托盘图标亮红点 + 托盘悬停提示带版本号，**不弹窗**
; 关键点：
;   - 仅 A_IsCompiled 时生效；源码运行直接跳过
;   - 网络请求用 MSXML2.ServerXMLHTTP 异步发起，定时器轮询 ReadyState
;   - 运行中的 exe 无法自我覆盖，必须退出后由 cmd 延时替换并重启
;   - 全程写 DebugLog（更新不生效时的排查依据），下载阶段的状态/失败原因经 onStatus 回报界面
;   - 是否有可用更新由 PendingUpdate 单一表示；状态一变就通知托盘红点（UpdaterBadgeHook，
;     由 TrayMenu 在初始化时挂入，见下方 UpdaterNotifyBadge）
; ==================================================================

; 检查更新请求状态（全局，供定时器/回调跨调用访问）
UpdaterReqDone  := false     ; 请求是否已完成（防止重复处理）
UpdaterOnReady  := ""        ; 完成后的回调函数（存储后调用）
UpdaterReq      := ""        ; 当前请求对象
UpdaterPollTimer := 0        ; 轮询定时器句柄
UpdaterTimeoutTimer := 0     ; 超时看门狗定时器句柄
UpdaterDlOnStatus := 0       ; 下载阶段界面状态回调（供超时看门狗也能回报，见 DownloadAndReplace）
UpdaterDlOnDone := 0         ; 下载结束回调 onDone(ok)；成功路径会 ExitApp 重启，通常仅失败触发
UpdaterDlReq      := ""      ; 下载阶段当前异步请求对象（MSXML2.ServerXMLHTTP）
UpdaterDlFile     := ""      ; 当前请求完成后要写入的本地文件
UpdaterDlPollTimer := 0      ; 下载轮询定时器句柄
UpdaterDlActive   := false   ; 是否正在下载（防重入；看门狗据此判活）
UpdaterDlTmpDir   := ""      ; 本次下载的临时目录（失败/超时清理用）
UpdaterDlNewExe   := ""      ; 新 exe 下载目标路径
UpdaterDlNewSha   := ""      ; sha256 文件下载目标路径
UpdaterDlShaUrl   := ""      ; sha256 下载地址（exe 下载完成后接着下）
; 已发现、待下载的更新（Map：version / exeUrl / shaUrl）；为空表示当前没有可下载的新版本
; 用途：启动检查发现新版本后即写入，设置窗口据此就地提供「下载并更新 vX.Y.Z」按钮，
;       托盘红点也只看这一个状态（见 UpdaterNotifyBadge）
PendingUpdate := ""
; 待下载状态变化时的回调（Func 或 0）。由 TrayMenu 在初始化时挂上托盘红点实现，
; Updater 本身不 #Include 托盘模块，避免「更新模块依赖 UI 模块」的反向耦合；
; 单测只 include Updater.ahk 时它是 0，调用侧自然空转。
UpdaterBadgeHook := 0

; ------------------------------------------------------------------
; 挂载待下载状态变化的回调（TrayMenu 初始化时调用一次）
; ------------------------------------------------------------------
RegisterUpdaterBadgeHook(fn) {
    global UpdaterBadgeHook
    UpdaterBadgeHook := fn
}

; 通知「有没有可用更新」变了；回调抛错只记日志，绝不影响更新流程本身
UpdaterNotifyBadge(available) {
    global UpdaterBadgeHook
    if !IsObject(UpdaterBadgeHook)
        return
    try UpdaterBadgeHook(available)
    catch as err
        DebugLog("更新: 托盘红点回调失败 - " err.Message)
}

; ------------------------------------------------------------------
; 记录待下载的更新信息（version / exeUrl / shaUrl）
; ------------------------------------------------------------------
SetPendingUpdate(version, exeUrl, shaUrl) {
    global PendingUpdate
    PendingUpdate := Map("version", version, "exeUrl", exeUrl, "shaUrl", shaUrl)
    UpdaterNotifyBadge(true)
}

; 清除待下载状态（无更新可下载时调用）
ClearPendingUpdate() {
    global PendingUpdate
    had := PendingUpdate is Map
    PendingUpdate := ""
    if had
        UpdaterNotifyBadge(false)
}

; 是否有待下载的更新
HasPendingUpdate() {
    global PendingUpdate
    return PendingUpdate is Map
}

; 取待下载更新的字段（version / exeUrl / shaUrl）；无待下载更新或字段缺失时返回 ""
; 注：Map[key] 对**缺失键会抛 "Item has no value."**（探针实测，并非返回空串），故必须用 Get 兜底
PendingUpdateField(key) {
    global PendingUpdate
    return (PendingUpdate is Map) ? PendingUpdate.Get(key, "") : ""
}

; 读取检查结果 Map 的字段；exeUrl / shaUrl 仅在发布附带 exe 资源时才存在，
; 直接写 result["exeUrl"] 取缺失键会抛 "Item has no value."，再被全局错误处理器静默吞掉
; （表现为"有新版本却毫无反应"）——故统一走本函数兜底
UpdateResultField(result, key) {
    return result.Has(key) ? result[key] : ""
}

; 更新按钮该显示的文字（纯函数，便于单测）
; 注：不含 A_IsCompiled 判断——源码模式由界面层决定是否按此显示
UpdateButtonLabel() {
    return HasPendingUpdate() ? "下载并更新 v" PendingUpdateField("version") : "检查更新"
}

; ------------------------------------------------------------------
; 异步检查是否有新版本（核心入口）
; onResult(result)：请求完成后回调，result 为 Map：
;   latestVersion / needUpdate / latestTag / exeUrl / shaUrl
;   失败时含 error 字段。请求一律不阻塞；调用方不弹错误，仅记录。
; ------------------------------------------------------------------
CheckForUpdateAsync(onResult) {
    global APP_GITHUB_API_URL, APP_VERSION
    if !A_IsCompiled {
        ; 源码模式不支持自动替换，直接返回"与当前版本一致"
        onResult(NewUpdateResult("", APP_VERSION, false))
        return
    }
    UpdaterStartRequest(APP_GITHUB_API_URL, onResult)
}

; 清理历史更新临时目录（%TEMP%\zestcaps_upd_<tick>\）
;   更新被中断 / 替换失败 / 用户提前退出都会留下这个目录（含新包与 sha，3~6MB），
;   以前只有成功路径会删，卸载也带不走。删不掉的（正被占用）忽略。
UpdaterCleanStaleTmp() {
    pattern := A_Temp "\zestcaps_upd_*"
    try {
        Loop Files, pattern, "D"
            try DirDelete A_LoopFilePath, true
    }
}

; ------------------------------------------------------------------
; 启动时自动检查更新（仅编译版；无开关，恒定执行）
; 由 Main.ahk 在脚本加载完成后调用 InitStartupUpdateCheck()：
;   - 延迟 1.5 秒触发，避开启动流程（检查本身异步，不阻塞、不卡启动）
;   - 静默检查：失败/已最新都不打扰用户；发现新版本只点亮托盘红点 + 悬停提示，
;     **不弹窗**（0.6.0 起的产品决定：通知区红点不打断当前工作）
;   - 下载入口统一在「设置 → 更新」页；红点点开后走托盘菜单顶部那一项
; ------------------------------------------------------------------
InitStartupUpdateCheck() {
    ; 先清残留再判断要不要检查：源码模式下也清（残留来自编译版会话）
    UpdaterCleanStaleTmp()
    if !A_IsCompiled {
        return                                  ; 源码运行不支持自动替换（与手动检查一致）
    }
    SetTimer(StartupUpdateCheck, -1500)
}

StartupUpdateCheck() {
    global APP_VERSION
    DebugLog("更新: 启动自动检查开始（当前 v" APP_VERSION "）")
    CheckForUpdateAsync(StartupUpdateCheckDone)
}

; 启动检查结果：失败静默（不打扰启动），有新版只登记待下载并点亮托盘红点
StartupUpdateCheckDone(result) {
    global APP_VERSION
    if result["error"] != "" {
        DebugLog("更新: 启动检查失败（静默忽略）- " result["error"])
        return
    }
    if !result["needUpdate"] {
        DebugLog("更新: 已是最新版本 v" APP_VERSION)
        ; 已是最新：清掉可能残留的红点（例如同一会话里手动检查又发现没了新版本）
        ClearPendingUpdate()
        return
    }
    newVer := result["latestVersion"]
    exeUrl := UpdateResultField(result, "exeUrl")
    if exeUrl = "" {
        DebugLog("更新: 发现 v" newVer "，但该发布未附带 exe 下载地址")
        return
    }
    shaUrl := UpdateResultField(result, "shaUrl")
    ; 登记待下载：这一步本身就会点亮托盘红点（见 SetPendingUpdate → UpdaterNotifyBadge）
    SetPendingUpdate(newVer, exeUrl, shaUrl)
    DebugLog("更新: 发现新版本 v" newVer "，托盘红点已点亮（不弹窗）")
}

; 构造统一的结果 Map
NewUpdateResult(latestVersion, currentVersion, needUpdate) {
    m := Map()
    m["latestVersion"] := latestVersion
    m["currentVersion"] := currentVersion
    m["needUpdate"] := needUpdate
    m["error"] := ""
    return m
}

; ------------------------------------------------------------------
; 发起一次 ServerXMLHTTP 异步请求，用定时器轮询 ReadyState
; （比直接绑定 onreadystatechange 事件更可控，规避 AHK v2 的 COM 事件陷阱）
; ------------------------------------------------------------------
UpdaterStartRequest(url, onResult) {
    global UpdaterReqDone, UpdaterOnReady, UpdaterReq
    global UpdaterPollTimer, UpdaterTimeoutTimer, APP_VERSION
    UpdaterReqDone := false
    UpdaterOnReady := onResult
    UpdaterReq := ""
    SetTimer(UpdaterTimeout, 0)   ; 取消上一次可能残留的看门狗，避免误杀本次请求
    DebugLog("更新: 发起检查请求 " url)
    try {
        req := ComObject("MSXML2.ServerXMLHTTP")
        req.Open("GET", url, true)     ; true = 异步
        ; 显式带 User-Agent：GitHub REST API 对缺少 UA 的请求会直接 403
        req.setRequestHeader("User-Agent", "ZestCaps/" APP_VERSION)
        req.Send()
        UpdaterReq := req
        ; 轮询（100ms）+ 整体超时看门狗（15s）
        UpdaterPollTimer := SetTimer(UpdaterPoll, 100)
        UpdaterTimeoutTimer := SetTimer(UpdaterTimeout, -15000)
    } catch as err {
        UpdaterReqDone := true
        UpdaterOnReady := ""
        r := NewUpdateResult("", "", false)
        r["error"] := "发起请求失败：" err.Message
        DebugLog("更新: 发起请求失败 - " err.Message)
        onResult(r)
    }
}

; 轮询请求就绪状态（每 100ms 触发）
UpdaterPoll() {
    global UpdaterReqDone, UpdaterReq, UpdaterPollTimer
    if UpdaterReqDone
        return
    if !UpdaterReq
        return
    if UpdaterReq.ReadyState >= 4 {
        SetTimer(UpdaterPoll, 0)
        UpdaterPollTimer := 0
        UpdaterFinishRequest(UpdaterReq)
        UpdaterReq := ""
    }
}

; 请求超时看门狗
UpdaterTimeout() {
    global UpdaterReqDone, UpdaterOnReady, UpdaterPollTimer, UpdaterReq
    if UpdaterReqDone
        return
    SetTimer UpdaterTimeout, 0   ; 自身为一次性定时器，显式取消防止残留
    SetTimer UpdaterPoll, 0
    UpdaterPollTimer := 0
    UpdaterReq := ""             ; 释放请求对象，停止后续回调
    DebugLog("更新: 检查请求超时（15s）")
    ; ⚠️ 先落「本轮已结束」再回调：回调方（设置页）可能在回调里立刻发起下一次检查
    ;   （UpdaterStartRequest 会把 UpdaterReqDone 复位成 false 并登记新的 onResult）。
    ;   若把这两句写在回调之后，就会把新一轮的状态再抹成「已结束、无回调」——
    ;   表现为第二次点「检查更新」后按钮永远停在「检查中…」（回调再也不会来）。
    onResult := UpdaterOnReady
    UpdaterReqDone := true
    UpdaterOnReady := ""
    handleUpdaterTimeoutCallback(onResult)
}

; 超时后回调调用（单独封装，避免在定时器回调里直接调用闭包/函数时的作用域歧义）
handleUpdaterTimeoutCallback(onResult) {
    if !IsSet(onResult) || !onResult
        return
    r := NewUpdateResult("", "", false)
    r["error"] := "请求超时"
    onResult(r)
}

; ------------------------------------------------------------------
; 处理请求完成：解析响应并按版本比较设置 needUpdate，最后调用回调
; ------------------------------------------------------------------
UpdaterFinishRequest(req) {
    global UpdaterReqDone, UpdaterOnReady, APP_VERSION
    if UpdaterReqDone
        return
    UpdaterReqDone := true
    ; 请求已完成：取消超时看门狗。若成功路径不取消，这个一次性 15s 定时器会残留，
    ; 当用户在 15s 内再次发起检查时会误判新请求超时（旧定时器触发时 UpdaterReqDone 已复位为 false）
    SetTimer(UpdaterTimeout, 0)
    onResult := UpdaterOnReady
    UpdaterOnReady := ""   ; 先取出并清空，异常时也要保证回调被调用（见下方 catch）
    result := NewUpdateResult("", APP_VERSION, false)
    try {
        if (req.Status != 200) {
            result["error"] := "HTTP " req.Status
            DebugLog("更新: 检查失败 HTTP " req.Status)
        } else {
            ParseGithubRelease(req.ResponseText, &result)
            latest := result["latestVersion"]
            if latest != "" {
                ; VerCompare 返回正数表示远程较新（需要更新）
                result["needUpdate"] := VerCompare(latest, APP_VERSION) > 0
                DebugLog("更新: 最新 v" latest " / 当前 v" APP_VERSION " → needUpdate=" (result["needUpdate"] ? 1 : 0))
            } else {
                result["error"] := "无法解析最新版本"
                DebugLog("更新: 响应中未解析出 tag_name")
            }
        }
    } catch as err {
        ; 读取/解析响应异常（COM 属性、正则等）：回报失败而非静默卡死
        result["error"] := "解析响应失败：" err.Message
        DebugLog("更新: 解析响应异常 - " err.Message)
    }
    if IsObject(onResult)
        onResult(result)
}

; ------------------------------------------------------------------
; 解析 GitHub Releases API JSON：提取 tag_name(去 v 前缀) 与首个 .exe 下载地址
; 结果写入 result(Map)：latestTag / latestVersion / exeUrl / shaUrl
; ------------------------------------------------------------------
ParseGithubRelease(json, &result) {
    if RegExMatch(json, '"tag_name"\s*:\s*"([^"]+)"', &m) {
        result["latestTag"] := m[1]
        ; 只去掉可能存在的 v 前缀，不能无条件截首字符：tag "0.4.0" 会被截成 ".4.0" 导致版本比较错乱
        ; （CI 目前只发 v* 标签，属隐患防御；口径与 .github\workflows\build.yml 的 `-replace '^v',''` 一致）
        result["latestVersion"] := RegExReplace(m[1], "(?i)^v", "")
    }
    pos := 1
    while RegExMatch(json, '"browser_download_url"\s*:\s*"([^"]+)"', &mu, pos) {
        url := mu[1]
        if InStr(url, ".exe") && !InStr(url, ".sha256") {
            result["exeUrl"] := url
            result["shaUrl"] := url ".sha256"
            break
        }
        pos := mu.Pos(1) + mu.Len(1)
    }
}

; ==================================================================
; 子模块（自本文件拆出，纯搬运、零逻辑变更）：下载 + SHA256 校验
; ==================================================================
#Include "Download.ahk"

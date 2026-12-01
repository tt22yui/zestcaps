; ==================================================================
; Updater 子模块：下载新 exe(+sha256) → SHA256 校验 → cmd 延迟替换并重启
; （含下载看门狗与 SHA256 计算；由 Updater.ahk #Include，纯搬运、零逻辑变更）
; ==================================================================

; ------------------------------------------------------------------
; 下载新 exe(+sha256) → SHA256 校验 → cmd 延迟替换并重启（全程异步，不阻塞脚本线程）
; onStatus：可选，界面状态回调（形如 msg => ...），用于把进度/失败原因回写界面；
;           不给则只有 TrayTip
; onDone：可选，结束回调 onDone(ok)；成功路径会 ExitApp 重启，通常只有失败才会触发
; 说明：改用异步 ServerXMLHTTP + 定时器轮询（与「检查更新」同一套路），
;       使 30s 看门狗定时器能在下载/网络卡住时真正触发——原实现用内置 Download()
;       同步阻塞，卡住时整个脚本线程停住，看门狗根本无从触发（形同虚设）。
; ------------------------------------------------------------------
DownloadAndReplace(exeUrl, shaUrl, onStatus := 0, onDone := 0) {
    global APP_VERSION, UpdaterDlOnStatus, UpdaterDlOnDone, UpdaterDlActive
    global UpdaterDlTmpDir, UpdaterDlNewExe, UpdaterDlNewSha, UpdaterDlShaUrl
    if UpdaterDlActive {
        ; 防重入：已有下载进行中。必须回调 onDone(false)，否则调用方（设置页）会永久停在「下载中…」
        if IsObject(onDone)
            onDone.Call(false)
        return
    }
    DebugLog("更新: 开始下载更新包 " exeUrl)
    tmpDir := A_Temp "\zestcaps_upd_" A_TickCount
    try DirCreate(tmpDir)
    UpdaterDlTmpDir := tmpDir
    UpdaterDlNewExe := tmpDir "\zestcaps_new_v" APP_VERSION ".exe"
    UpdaterDlNewSha := tmpDir "\zestcaps_new_v" APP_VERSION ".exe.sha256"
    UpdaterDlShaUrl := shaUrl
    UpdaterDlOnStatus := onStatus
    UpdaterDlOnDone := onDone
    UpdaterDlActive := true
    ; 看门狗：下载 + 校验全程 30s（异步下载期间脚本线程空闲，定时器可正常触发）
    SetTimer(UpdaterDlTimeout, -30000)
    UpdaterReportStatus(onStatus, "正在下载更新…", 1)
    _UpdaterDlStart(exeUrl, UpdaterDlNewExe)
}

; 发起单个文件的异步下载；完成后由 UpdaterDlPoll 写入文件并衔接下一步（exe → sha → 校验替换）
_UpdaterDlStart(url, targetFile) {
    global APP_VERSION, UpdaterDlReq, UpdaterDlFile, UpdaterDlPollTimer
    UpdaterDlFile := targetFile
    try {
        req := ComObject("MSXML2.ServerXMLHTTP")
        req.Open("GET", url, true)     ; true = 异步
        ; GitHub 对缺少 User-Agent 的请求会 403；显式带上（与检查请求一致）
        req.setRequestHeader("User-Agent", "ZestCaps/" APP_VERSION)
        ; 显式超时（解析/连接/发送/接收，毫秒）：从源头约束单次请求，与看门狗双保险
        req.setTimeouts(10000, 10000, 10000, 20000)
        req.Send()
        UpdaterDlReq := req
        UpdaterDlPollTimer := SetTimer(UpdaterDlPoll, 100)
    } catch as err {
        _UpdaterDlFail("更新失败：发起下载失败（" err.Message "）")
    }
}

; 轮询下载请求就绪状态（每 100ms）：就绪后把响应体写入文件，再继续下一个文件
UpdaterDlPoll() {
    global UpdaterDlReq, UpdaterDlFile, UpdaterDlPollTimer
    global UpdaterDlNewExe, UpdaterDlNewSha, UpdaterDlShaUrl
    if !UpdaterDlReq
        return
    if UpdaterDlReq.ReadyState < 4
        return
    req := UpdaterDlReq
    SetTimer(UpdaterDlPoll, 0)
    UpdaterDlPollTimer := 0
    UpdaterDlReq := ""
    status := 0
    try status := req.Status
    catch
        status := 0
    if (status != 200) {
        if (UpdaterDlFile = UpdaterDlNewExe) {
            _UpdaterDlFail("更新失败：下载新版本文件失败（HTTP " status "）")
        } else {
            ; 校验文件拿不到就中止，**不**降级为「无校验安装」：shaUrl 是按 exeUrl 拼出来的
            ;   （见 ParseGithubRelease），发布端漏传 / 改名 / 上传窗口期都会命中 404；
            ;   而这是「会自我替换的可执行文件」唯一的完整性保护，放行等于让一个完全未校验的
            ;   二进制覆盖并执行自身（现实威胁主要是传错包：debug 版 / 错架构）。
            _UpdaterDlFail("更新失败：未能取得 sha256 校验文件（HTTP " status "），已中止。"
                "为保证安装包完整，请稍后重试或手动下载。")
        }
        return
    }
    try {
        ; 二进制写盘：ADODB.Stream 直接接收 XMLHTTP 的 ResponseBody（SafeArray）
        s := ComObject("ADODB.Stream")
        s.Type := 1                      ; adTypeBinary
        s.Open()
        s.Write(req.ResponseBody)
        s.SaveToFile(UpdaterDlFile, 2)   ; adSaveCreateOverWrite
        s.Close()
    } catch as err {
        _UpdaterDlFail("更新失败：写入下载文件失败（" err.Message "）")
        return
    }
    ; 依次下载：exe 完成 → 下载 sha256；sha256 完成 → 校验 + 替换
    if (UpdaterDlFile = UpdaterDlNewExe)
        _UpdaterDlStart(UpdaterDlShaUrl, UpdaterDlNewSha)
    else
        _UpdaterDlFinalize()
}

; 两个文件下载完成：校验 SHA256 → 备份并替换自身 exe → 拉起新实例
; 失败一律走 _UpdaterDlFail（回报界面 + 清临时目录 + 恢复托盘图标），不再静默
_UpdaterDlFinalize() {
    global UpdaterDlNewExe, UpdaterDlNewSha, UpdaterDlOnStatus, UpdaterDlOnDone, UpdaterDlActive, UpdaterDlTmpDir
    SetTimer(UpdaterDlTimeout, 0)   ; 下载完成，取消看门狗
    ; 整个校验/替换流程包 try：ReadFirstHash/SHA256Hex/FileMove 等都可能抛，
    ; 一旦逃逸会被全局 OnError 静默吞掉，导致 UpdaterDlActive 永久占用、临时目录残留、onDone 丢失
    try {
        ; SHA256 校验：拿不到校验值（文件缺失/为空）视为异常，fail-closed 中止而非放行无校验安装
        remoteHash := ReadFirstHash(UpdaterDlNewSha)
        if remoteHash = "" {
            _UpdaterDlFail("更新失败：未取得校验值（sha256 文件为空或缺失），已中止（可稍后重试）")
            return
        }
        localHash := SHA256Hex(UpdaterDlNewExe)
        if (StrLower(remoteHash) != StrLower(localHash)) {
            DebugLog("更新: SHA256 校验失败（远端 " remoteHash " / 本地 " localHash "）")
            _UpdaterDlFail("更新失败：下载文件与发布校验值不一致，已中止（可稍后重试）")
            return
        }
        DebugLog("更新: 下载完成且 SHA256 校验通过")
        if !_UpdaterDlInstall(remoteHash)
            return      ; 内部已走 _UpdaterDlFail（含回滚与托盘图标恢复）
    } catch as err {
        ; 校验/替换过程异常：统一走失败收尾，避免回调丢失、临时目录残留、UpdaterDlActive 永久占用
        _UpdaterDlFail("更新失败：校验/替换过程出错（" err.Message "）")
        return
    }
    UpdaterDlActive := false
    UpdaterDlOnStatus := 0
    UpdaterDlOnDone := 0
    ExitApp 0
}

; ------------------------------------------------------------------
; 把校验通过的新包落到自身路径并拉起新实例；成功返回 true（由调用方 ExitApp）
; 为什么不用 cmd 延迟替换：那条链把成败藏在 errorlevel 里、输出又被 Hide 丢弃，
;   失败时用户看到的是「提示替换 → 重启 → 版本没变」，日志里没有一行说 move 失败。
; 三个关键点：
;   1) 目标路径用 A_ScriptFullPath（编译版下就是 exe 自身），**不用** A_AhkPath ——
;      后者在编译版的语义随 AHK 版本/打包形态变化，取到空串时 move 与 start 会双双失败，
;      而外层此时已经 ExitApp → 用户看到程序凭空消失，连错误都没有。
;   2) 跨盘时先把新包复制到 exe 同目录并复验哈希，保证最后一步是「同卷改名」而不是
;      「跨盘复制 + 删源」——后者中断就留下被截断的 exe，而旧版已经没了。
;   3) 先备份旧版再落新包（运行中的 exe 允许改名、不允许写覆盖）；落位或启动失败立刻改回来。
; ------------------------------------------------------------------
_UpdaterDlInstall(remoteHash) {
    global UpdaterDlNewExe, UpdaterDlOnStatus
    self := A_ScriptFullPath
    if !FileExist(self) {
        _UpdaterDlFail("更新失败：无法定位自身程序文件，已中止")
        return false
    }
    staged := UpdaterDlNewExe
    ; 盘符不同 → 跨盘：cmd 的 move 会退化为「复制 + 删源」，中途中断就留下半个文件
    if (StrLower(SubStr(self, 1, 2)) != StrLower(SubStr(UpdaterDlNewExe, 1, 2))) {
        staged := self ".new"
        try FileCopy(UpdaterDlNewExe, staged, 1)
        catch as err {
            _UpdaterDlFail("更新失败：跨盘复制安装包失败（" err.Message "），已中止")
            return false
        }
        ; 复制后必须复验：跨盘复制中断会得到半个文件
        if (StrLower(SHA256Hex(staged)) != StrLower(remoteHash)) {
            try FileDelete staged
            _UpdaterDlFail("更新失败：跨盘复制后校验不一致，已中止")
            return false
        }
    }
    backup := self ".old"
    UpdaterReportStatus(UpdaterDlOnStatus, "下载完成，即将替换并重启…", 1)
    ; 备份当前版本：运行中的 exe 可以被改名（加载镜像只禁止写），这一步同时腾出目标路径
    try FileMove(self, backup, 1)
    catch as err {
        try FileDelete staged
        _UpdaterDlFail("更新失败：无法备份当前程序（" err.Message "），可能需要以管理员身份运行")
        return false
    }
    try FileMove(staged, self, 1)
    catch as err {
        ; 落位失败：立刻把备份改回来，避免「旧版被挪走、新版没进来」的不可用状态
        try FileMove(backup, self, 1)
        _UpdaterDlFail("更新失败：替换程序文件失败（" err.Message "），已回滚到当前版本")
        return false
    }
    ; 隐藏托盘图标再拉起新实例（避免退场残留）；新实例没起来就地恢复
    A_IconHidden := true
    try Run('"' self '"')
    catch as err {
        A_IconHidden := false
        try FileMove(self, staged, 1)
        try FileMove(backup, self, 1)
        _UpdaterDlFail("更新失败：启动新版本失败（" err.Message "），已回滚到当前版本")
        return false
    }
    _UpdaterDlCleanupTmp()
    DebugLog("更新: 已备份旧版到 " backup " 并启动新版本")
    return true
}

; 下载/校验失败或超时：停定时器、清临时目录、回报界面与结束回调
; 不再 ExitApp——失败可被用户感知并稍后重试（原实现只能退出应用）
_UpdaterDlFail(msg) {
    global UpdaterDlOnStatus, UpdaterDlOnDone, UpdaterDlActive
    global UpdaterDlReq, UpdaterDlPollTimer, UpdaterDlTmpDir
    SetTimer(UpdaterDlTimeout, 0)
    SetTimer(UpdaterDlPoll, 0)
    UpdaterDlPollTimer := 0
    UpdaterDlReq := ""
    UpdaterDlActive := false
    ; 托盘图标可能在上面的替换流程里被隐藏过（A_IconHidden := true）：失败必须先恢复，
    ; 否则程序还在跑、热键还生效，托盘里却没有图标 —— 用户打不开设置也退不掉
    A_IconHidden := false
    DebugLog("更新: " msg)
    _UpdaterDlCleanupTmp()
    cb := UpdaterDlOnDone
    UpdaterReportStatus(UpdaterDlOnStatus, msg, 3)
    UpdaterDlOnStatus := 0
    UpdaterDlOnDone := 0
    if IsObject(cb)
        cb.Call(false)
}

; 清理本次下载的临时目录（幂等）
_UpdaterDlCleanupTmp() {
    global UpdaterDlTmpDir
    if (UpdaterDlTmpDir != "") {
        try DirDelete(UpdaterDlTmpDir, true)
        UpdaterDlTmpDir := ""
    }
}

; 回报更新阶段状态：优先回写界面（onStatus 回调），同时保留 TrayTip 便于托盘场景
; icon：1=信息 / 3=警告 / 2=错误，映射到 TrayTip 认得的选项串。
;   ⚠️ 别把数字直接当选项传（`TrayTip msg, "ZestCaps", 3`）：v2 的第三参是**选项字符串**，
;      "3" 不是合法选项，气泡图标不显示；且 TrayTip 一旦抛错，会把调用方后面那句
;      onDone(false) 一起跳过（设置页永久停在「下载中…」），所以整段必须包 try。
UpdaterReportStatus(onStatus, msg, icon := 1) {
    if IsObject(onStatus)
        try onStatus.Call(msg)
    opt := (icon = 3) ? "Icon!" : (icon = 2 ? "IconX" : "Iconi")
    try TrayTip msg, "ZestCaps", opt
}

; 下载/校验看门狗（30s）
; 现在下载是异步的：定时器可在下载/网络卡住时真正触发，中止下载并让用户重试（不再只能 ExitApp）
UpdaterDlTimeout() {
    global UpdaterDlActive, UpdaterDlReq, UpdaterDlPollTimer
    if !UpdaterDlActive
        return
    SetTimer(UpdaterDlPoll, 0)
    UpdaterDlPollTimer := 0
    UpdaterDlReq := ""   ; 释放请求对象，停止后续回调
    _UpdaterDlFail("更新超时已中止：网络较慢或下载被拦截，请稍后重试。")
}

; ------------------------------------------------------------------
; 读取发布附带的 sha256 文件首行哈希（格式 "hash  filename"）
; 空文件 / 空行返回 ""（原实现直接取 StrSplit 结果第 1 项，空文件会抛 Invalid index，
; 被下载失败分支吞成「下载失败」提示，误导排查）；
; 首个字段按任意空白切分，兼容多空格与 TAB 分隔（原实现按单个空格切分会把文件名并进哈希）
; ------------------------------------------------------------------
ReadFirstHash(shaFile) {
    if !FileExist(shaFile)
        return ""
    raw := FileRead(shaFile, "UTF-8-RAW")
    if (Trim(raw, " `t`r`n") = "")
        return ""
    firstLine := Trim(StrSplit(StrReplace(raw, "`r`n", "`n"), "`n")[1], " `t`r`n")
    if RegExMatch(firstLine, "^\s*(\S+)", &m)
        return m[1]
    return ""
}

; ------------------------------------------------------------------
; 计算文件 SHA256 十六进制串（Cryptography API）
; ------------------------------------------------------------------
SHA256Hex(file) {
    static CALG_SHA256 := 0x800C, HP_HASHVAL := 2
    data := FileRead(file, "RAW")
    hProv := 0, hHash := 0
    try {
        if !DllCall("advapi32\CryptAcquireContext", "Ptr*", &hProv, "Ptr", 0, "Ptr", 0, "UInt", 0x18, "UInt", 0xF0000000)
            return ""
        if !DllCall("advapi32\CryptCreateHash", "Ptr", hProv, "UInt", CALG_SHA256, "UInt", 0, "UInt", 0, "Ptr*", &hHash)
            return ""
        if !DllCall("advapi32\CryptHashData", "Ptr", hHash, "Ptr", data, "UInt", data.Size, "UInt", 0)
            return ""
        cb := 0
        DllCall("advapi32\CryptGetHashParam", "Ptr", hHash, "UInt", HP_HASHVAL, "Ptr", 0, "UInt*", &cb, "UInt", 0)
        buf := Buffer(cb)
        DllCall("advapi32\CryptGetHashParam", "Ptr", hHash, "UInt", HP_HASHVAL, "Ptr", buf, "UInt*", &cb, "UInt", 0)
        hex := ""
        loop cb
            hex .= Format("{:02x}", NumGet(buf, A_Index - 1, "UChar"))
        return hex
    } finally {
        ; 仅释放「已成功创建」的句柄：CryptAcquireContext 失败时 hProv=0、CryptCreateHash
        ; 失败时 hHash=0，对 0 句柄调用 Destroy/Release 属无效操作（须判空后再调）
        if hHash
            DllCall("advapi32\CryptDestroyHash", "Ptr", hHash)
        if hProv
            DllCall("advapi32\CryptReleaseContext", "Ptr", hProv, "UInt", 0)
    }
}
; ==================================================================

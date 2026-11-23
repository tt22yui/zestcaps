; ==================================================================
; 启动器 —— 索引构建
; 来源（三类）：
;   1) 用户 / 公共开始菜单里的 *.lnk（递归；按显示名去重，当前用户目录优先）
;   2) config.ini [LauncherApps] 手写项：名称=目标（exe 路径 / 整条命令行 / 网址）
;   3) AppsFolder 里的应用（UWP / 应用商店应用）—— 读缓存 Data\launcher_uwp.txt
; 设计取舍：
;   - 不解析 .lnk：Run 走 ShellExecute，直接把 .lnk 路径丢给它即可，省掉 COM 解析
;     （只有「取图标」才需要解析出 TargetPath，见 Launcher.ahk 的 LauncherIconIndex）
;   - UWP 清单由 PowerShell 的 Get-StartApps 生成，约 0.6s，绝不能挂在打开路径上：
;     读缓存 + 缓存缺失/过期时后台刷新（只刷一次，成功才替换缓存）
; 缓存文件格式（UTF-8）：
;   首行  #yyyyMMddHHmmss   —— 生成时刻，用于判定是否超过 7 天
;   其余  名称<TAB>AppID     —— 一行一个
; 依赖：CONFIG_FILE（Config.ahk）、Match.ahk（LauncherInitials）、Pinyin.ahk（拼音字段）、DebugLog.ahk
; ==================================================================

; ----- UWP 缓存与刷新参数（硬编码）-----
LAUNCHER_UWP_CACHE        := A_ScriptDir "\Data\launcher_uwp.txt"   ; 缓存文件
LAUNCHER_UWP_SCRIPT       := A_ScriptDir "\scripts\list-start-apps.ps1"  ; 清单生成脚本
LAUNCHER_UWP_MAX_AGE_DAYS := 7      ; 缓存有效期（天）
LAUNCHER_UWP_POLL_MS      := 200    ; 刷新轮询间隔（毫秒）
LAUNCHER_UWP_TIMEOUT_MS   := 20000  ; 刷新超时（毫秒）：超时放弃，下次启动再试
LAUNCHER_UWP_TIMEOUT_DAYS := 9999   ; 时间戳缺失/非法时按「过期」处理

; 刷新状态（初始化必须早于任何顶层调用，见 lessons-learned「全局状态的初始化顺序」）
LauncherUwpAutoRefresh  := true   ; 总开关：GUI 测试置 false，避免测试期拉 PowerShell / 改缓存
LauncherUwpRefreshing   := false  ; 是否有一轮刷新在跑（保证同时只有一轮）
LauncherUwpAttempted    := false  ; 本会话是否已经尝试过（失败也不反复重试）
LauncherUwpStartedAt    := 0      ; 本轮开始时刻（A_TickCount）
LauncherUwpTmpFile      := ""     ; 本轮输出文件（PowerShell 写这里，完成后改名）
LauncherUwpDoneCallback := 0      ; 刷新成功后的回调（Launcher.ahk 在模块加载时挂上，0 = 无）

; ------------------------------------------------------------------
; 纯函数：解析 / 新鲜度
; ------------------------------------------------------------------

; 解析缓存文本 → 数组 [{name, appid}]（保持文件顺序；同名只留第一条）
; 首行若以 # 开头则视为时间戳行，跳过；缺制表符 / 空名 / 空 AppID 一律跳过
LauncherUwpParse(text) {
    out := []
    seen := Map()
    ; 剥掉可能存在的 UTF-8 BOM（否则首行不再以 # 开头，时间戳行会被当成坏行）
    if (text != "" && Ord(SubStr(text, 1, 1)) = 0xFEFF)
        text := SubStr(text, 2)
    first := true
    for line in StrSplit(text, "`n", "`r") {
        trimmed := Trim(line, " `t")
        if (trimmed = "") {
            first := false
            continue
        }
        if (first && SubStr(trimmed, 1, 1) = "#") {
            first := false
            continue
        }
        first := false
        tab := InStr(trimmed, A_Tab)
        if !tab
            continue
        name := Trim(SubStr(trimmed, 1, tab - 1))
        appid := Trim(SubStr(trimmed, tab + 1))
        if (name = "" || appid = "")
            continue
        key := StrLower(name)
        if seen.Has(key)
            continue
        seen[key] := true
        out.Push({name: name, appid: appid})
    }
    return out
}

; 取缓存文本首行的时间戳（"#yyyyMMddHHmmss"）；不是这个形状就返回空串
; ⚠️ 先剥掉可能存在的 UTF-8 BOM（U+FEFF）：留着它首行就不再以 # 开头，
;    缓存会被永久判成「过期」，每次启动都白刷一遍。
LauncherUwpStampOf(text) {
    for line in StrSplit(text, "`n", "`r") {
        trimmed := Trim(line, " `t")
        if (trimmed != "" && Ord(SubStr(trimmed, 1, 1)) = 0xFEFF)
            trimmed := Trim(LTrim(trimmed, Chr(0xFEFF)), " `t")
        if (trimmed = "")
            continue
        if (SubStr(trimmed, 1, 1) = "#") {
            candidate := Trim(SubStr(trimmed, 2))
            if RegExMatch(candidate, "^\d{14}$")
                return candidate
        }
        return ""     ; 首行不是时间戳行 → 视为格式不合法
    }
    return ""
}

; 缓存是否够新（纯函数）：时间戳非法/缺失一律判过期
LauncherUwpFresh(stamp, nowStamp, maxDays) {
    if (stamp = "" || !RegExMatch(stamp, "^\d{14}$"))
        return false
    try {
        days := DateDiff(nowStamp, stamp, "Days")
    } catch {
        return false
    }
    if (days < 0)          ; 时间戳在未来（改过系统时间）：当作新鲜，避免反复刷新
        return true
    return days <= maxDays
}

; ------------------------------------------------------------------
; 读写缓存
; ------------------------------------------------------------------

; 读缓存文件 → {stamp, items}；文件缺失/读失败返回空清单（调用方据此触发刷新）
LauncherUwpCacheRead() {
    global LAUNCHER_UWP_CACHE
    text := ""
    try {
        if FileExist(LAUNCHER_UWP_CACHE)
            text := FileRead(LAUNCHER_UWP_CACHE, "UTF-8")
    } catch as err {
        DebugLog("启动器: 读 UWP 缓存失败 - " err.Message)
        return {stamp: "", items: []}
    }
    return {stamp: LauncherUwpStampOf(text), items: LauncherUwpParse(text)}
}

; 缓存缺失或过期？
LauncherUwpCacheStale() {
    global LAUNCHER_UWP_MAX_AGE_DAYS
    cache := LauncherUwpCacheRead()
    return !LauncherUwpFresh(cache.stamp, A_Now, LAUNCHER_UWP_MAX_AGE_DAYS)
}

; 把刷新结果写成缓存（首行补时间戳），失败只记日志
LauncherUwpCacheWrite(items) {
    global LAUNCHER_UWP_CACHE
    try {
        SplitPath(LAUNCHER_UWP_CACHE, , &dir)
        if (dir != "" && !DirExist(dir))
            DirCreate(dir)
        content := "#" A_Now "`n"
        for item in items
            content .= item.name "`t" item.appid "`n"
        ; 先写临时文件再改名：半截写坏时旧缓存仍然可用
        tmp := LAUNCHER_UWP_CACHE ".new"
        if FileExist(tmp)
            FileDelete(tmp)
        FileAppend content, tmp, "UTF-8-RAW"   ; 无 BOM：首行必须是可解析的 #时间戳
        if FileExist(LAUNCHER_UWP_CACHE)
            FileDelete(LAUNCHER_UWP_CACHE)
        FileMove tmp, LAUNCHER_UWP_CACHE
        return true
    } catch as err {
        DebugLog("启动器: 写 UWP 缓存失败 - " err.Message)
        return false
    }
}

; ------------------------------------------------------------------
; 后台刷新（缺失或过期时；本会话只尝试一次）
; ------------------------------------------------------------------

; 需要时启动一轮后台刷新。返回是否真的启动了。
; ⚠️ 用 Run + "Hide" 而不是 RunWait：打开启动器不能等 PowerShell 那 0.6s；
;    完成后靠 SetTimer 轮询完成标记（脚本自己写 "<文件>.done"），避免读到半截文件。
LauncherUwpRefreshEnsure() {
    global LauncherUwpAutoRefresh, LauncherUwpRefreshing, LauncherUwpAttempted, LauncherUwpStartedAt
    global LauncherUwpTmpFile, LAUNCHER_UWP_CACHE, LAUNCHER_UWP_SCRIPT
    if !LauncherUwpAutoRefresh || LauncherUwpRefreshing || LauncherUwpAttempted
        return false
    if !LauncherUwpCacheStale()
        return false
    if !FileExist(LAUNCHER_UWP_SCRIPT) {
        LauncherUwpAttempted := true
        DebugLog("启动器: 缺少 UWP 清单脚本 " LAUNCHER_UWP_SCRIPT "，跳过刷新")
        return false
    }
    tmp := LAUNCHER_UWP_CACHE ".tmp"
    ; 清掉上一轮残留（包括完成标记），否则会立刻被误判为「已完成」
    if FileExist(tmp)
        try FileDelete(tmp)
    if FileExist(tmp ".done")
        try FileDelete(tmp ".done")
    command := Format('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{1}" -OutFile "{2}"'
        , LAUNCHER_UWP_SCRIPT, tmp)
    try {
        Run command, , "Hide"
    } catch as err {
        LauncherUwpAttempted := true
        DebugLog("启动器: 启动 UWP 清单刷新失败 - " err.Message)
        return false
    }
    LauncherUwpRefreshing := true
    LauncherUwpAttempted := true
    LauncherUwpStartedAt := A_TickCount
    LauncherUwpTmpFile := tmp
    SetTimer(LauncherUwpRefreshPoll, LAUNCHER_UWP_POLL_MS)
    return true
}

; 轮询刷新是否完成：完成 → 替换缓存 + 通知界面重建；超时 → 放弃（下次启动再试）
LauncherUwpRefreshPoll() {
    global LauncherUwpRefreshing, LauncherUwpStartedAt, LauncherUwpTmpFile
    global LAUNCHER_UWP_TIMEOUT_MS, LAUNCHER_UWP_POLL_MS
    if !LauncherUwpRefreshing {
        SetTimer(LauncherUwpRefreshPoll, 0)
        return
    }
    done := LauncherUwpTmpFile ".done"
    if FileExist(done) {
        LauncherUwpFinishRefresh()
        return
    }
    if (A_TickCount - LauncherUwpStartedAt > LAUNCHER_UWP_TIMEOUT_MS) {
        SetTimer(LauncherUwpRefreshPoll, 0)
        LauncherUwpRefreshing := false
        LauncherUwpCleanupTmp()
        DebugLog("启动器: UWP 清单刷新超时（" LAUNCHER_UWP_TIMEOUT_MS " ms），本次放弃")
    }
    return
}

; 收尾：读回结果 → 写缓存 → 清理临时文件 → 回调界面重建索引
LauncherUwpFinishRefresh() {
    global LauncherUwpRefreshing, LauncherUwpTmpFile, LauncherUwpDoneCallback
    SetTimer(LauncherUwpRefreshPoll, 0)
    LauncherUwpRefreshing := false
    items := []
    try {
        if FileExist(LauncherUwpTmpFile)
            items := LauncherUwpParse(FileRead(LauncherUwpTmpFile, "UTF-8"))
    } catch as err {
        DebugLog("启动器: 读 UWP 清单结果失败 - " err.Message)
    }
    LauncherUwpCleanupTmp()
    if !items.Length {
        DebugLog("启动器: UWP 清单刷新结果为空，保留原缓存")
        return
    }
    if !LauncherUwpCacheWrite(items) {
        return
    }
    DebugLog("启动器: UWP 清单已刷新 " items.Length " 项")
    ; 回调用局部变量转一手：属性里存函数对象再当方法调会把对象塞成第一个实参（见 lessons-learned）
    callback := LauncherUwpDoneCallback
    if IsObject(callback)
        callback()
}

; 清理本轮临时文件（结果文件 + 完成标记）
LauncherUwpCleanupTmp() {
    global LauncherUwpTmpFile
    if (LauncherUwpTmpFile = "")
        return
    if FileExist(LauncherUwpTmpFile)
        try FileDelete(LauncherUwpTmpFile)
    if FileExist(LauncherUwpTmpFile ".done")
        try FileDelete(LauncherUwpTmpFile ".done")
    LauncherUwpTmpFile := ""
}

; ------------------------------------------------------------------
; 索引项构建
; ------------------------------------------------------------------

; 显示名：去空白、去掉「 - 快捷方式 / - Shortcut」后缀（中文系统手动建快捷方式会带）
LauncherLinkName(base) {
    return RegExReplace(Trim(base), "(?i)\s*-\s*(快捷方式|shortcut)$", "")
}

; 给索引项挂上拼音字段（三条建项路径的唯一入口，别在各处自己算）。
; 纯英文名不计算：pyFull / pyInitials 一律留空，Match.ahk 见到空串就不进拼音档位，
; 从而保证「纯英文条目行为与加拼音之前完全一致」。
; 是否算拼音只看显示名里有没有汉字（LauncherHasCjk），与 kind 无关。
LauncherApplyPinyin(item) {
    item.pyFull := ""
    item.pyInitials := ""
    if !LauncherHasCjk(item.name)
        return item
    full := ""
    initials := ""
    LauncherPinyinFields(item.name, &full, &initials)
    item.pyFull := full
    item.pyInitials := initials
    return item
}

; 明显不是「应用」的快捷方式：卸载器 / 说明文件 / 官网链接
LauncherIsNoise(name) {
    return RegExMatch(name, "(?i)^(uninstall|卸载|readme|read me|help|帮助|website|官网)")
}

; 扫描单个根目录下所有 .lnk 并追加到 out
; seen 按小写显示名去重：同一程序在用户 / 公共开始菜单各有一份时只留先扫到的那个
LauncherScanShortcuts(root, &out, seen) {
    if !DirExist(root)
        return
    Loop Files, root "\*.lnk", "R" {
        SplitPath(A_LoopFileFullPath, , , , &base)
        name := LauncherLinkName(base)
        if name = "" || LauncherIsNoise(name)
            continue
        key := StrLower(name)
        if seen.Has(key)
            continue
        seen[key] := true
        item := {name: name, path: A_LoopFileFullPath, kind: "app"}
        item.key := key
        item.initials := LauncherInitials(name)
        LauncherApplyPinyin(item)
        out.Push(item)
    }
}

; 读 config.ini [LauncherApps] 段的手写项（一行一个「名称=目标」）
; 段不存在时返回空串，不抛错；单项格式不完整只跳过该行，不影响其它项
; ⚠️ 整段读取只能省略 Key（IniRead(file, section)）：显式传空 Key 会抛
;    「The requested key, section or file was not found.」，异常被 try 吞掉后
;    表现为「手写项永远不生效」——原型阶段就该有的功能其实一直是坏的，此处一并修掉。
LauncherLoadManual(&out, seen) {
    section := ""
    try section := IniRead(CONFIG_FILE, "LauncherApps")
    if section = ""
        return
    Loop Parse, section, "`n", "`r" {
        line := Trim(A_LoopField)
        if line = "" || SubStr(line, 1, 1) = ";" || SubStr(line, 1, 1) = "#"
            continue
        eq := InStr(line, "=")
        if !eq
            continue
        name := Trim(SubStr(line, 1, eq - 1))
        target := Trim(SubStr(line, eq + 1))
        if name = "" || target = ""
            continue
        key := StrLower(name)
        if seen.Has(key)
            continue
        seen[key] := true
        item := {name: name, path: target, kind: "manual"}
        item.key := key
        item.initials := LauncherInitials(name)
        LauncherApplyPinyin(item)
        out.Push(item)
    }
}

; 合并 UWP 清单（kind="uwp"，path 存 AppID，启动走 shell:AppsFolder）
; 去重口径与 .lnk 一致：按小写名，先扫到的 .lnk / 手写项优先（它们通常更好用：
; 可以自定义参数、可以带工作目录），UWP 只补「开始菜单里没有快捷方式」的那部分
LauncherMergeUwp(&out, seen) {
    cache := LauncherUwpCacheRead()
    for entry in cache.items {
        key := StrLower(entry.name)
        if seen.Has(key)
            continue
        seen[key] := true
        item := {name: entry.name, path: entry.appid, kind: "uwp"}
        item.key := key
        item.initials := LauncherInitials(entry.name)
        LauncherApplyPinyin(item)
        out.Push(item)
    }
}

; 建索引：当前用户开始菜单 → 公共开始菜单 → 手写项 → UWP
LauncherBuildIndex() {
    items := []
    seen := Map()
    LauncherScanShortcuts(A_StartMenu, &items, seen)
    LauncherScanShortcuts(A_StartMenuCommon, &items, seen)
    LauncherLoadManual(&items, seen)
    LauncherMergeUwp(&items, seen)
    return items
}

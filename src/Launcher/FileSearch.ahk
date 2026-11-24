; ==================================================================
; 启动器 —— 文件搜索：有 Everything 用 Everything，没有就用内置索引（桌面 + 开始菜单）
;
; Everything IPC 协议来自 voidtools 官方 SDK 的 ipc\everything_ipc.h（MIT/公开头文件），
; 全部结构按头文件布局手写，**没有**参考或搬运任何 GPL 项目（ALTRun）的代码。
; 本机实测（Everything 1.4.1.1032 / target=x64）：
;   - FindWindowW("EVERYTHING_TASKBAR_NOTIFICATION") 能找到窗口；
;   - WM_USER(EVERYTHING_IPC_GET_*) 正常返回版本号；
;   - 但 WM_COPYDATA + EVERYTHING_IPC_COPYDATA_QUERY2W(18) 返回 FALSE（GetLastError=0），
;     旧 QUERYW(2) 同样返回 FALSE —— 这台机器上 IPC 查询不可用，原因未明。
; 引擎选择（二选一，不合并）：
;   - Everything 正在运行且可用 → 文件模式只给它的结果（全盘）；
;   - 没有 Everything → 只用内置索引：桌面文件 + 开始菜单应用（见 FileIndex.ahk / Index.ahk）；
;   - 唯一例外：Everything 在、但 IPC 查询失败/超时 → 60s 冷却内自动落到内置索引，
;     并立刻触发一次界面重刷，别让用户对着空列表等。
; 其余细节：
;   - 探测结果缓存 60s；查询异步执行（发送后 20ms 轮询收没收到回复），**绝不在按键处理里 Sleep**；
;   - 排序：分高 → 文件夹优先 → 路径短 → 路径字典序（稳定可复现）；
;   - 命中缩小：上一次查询 ≥3 字符且是新查询的前缀 → 只在上次命中集里打分。
; ==================================================================

; ----- Everything 消息与协议常量（数值来自 everything_ipc.h）-----
EVERYTHING_IPC_WNDCLASS                := "EVERYTHING_TASKBAR_NOTIFICATION"
EVERYTHING_WM_IPC                      := 0x400   ; WM_USER
EVERYTHING_IPC_GET_MAJOR_VERSION       := 0
EVERYTHING_IPC_GET_MINOR_VERSION        := 1
EVERYTHING_IPC_GET_REVISION             := 2
EVERYTHING_IPC_GET_BUILD_NUMBER         := 3
EVERYTHING_IPC_GET_TARGET_MACHINE       := 5
EVERYTHING_IPC_COPYDATA_QUERY2W         := 18     ; WM_COPYDATA 的 dwData
EVERYTHING_IPC_QUERY2_HEADER_SIZE       := 28     ; 7 个 DWORD
EVERYTHING_IPC_LIST2_HEADER_SIZE        := 20     ; 5 个 DWORD
EVERYTHING_IPC_ITEM2_SIZE               := 8      ; flags + data_offset
EVERYTHING_IPC_FOLDER                   := 0x1    ; 条目是文件夹
EVERYTHING_IPC_SORT_NAME_ASCENDING      := 1      ; 最快的排序（文档明确：按名升序永不吃性能惩罚）
EVERYTHING_IPC_SORT_DATE_MODIFIED_DESCENDING := 14
EVERYTHING_IPC_QUERY2_REQUEST_NAME      := 0x1
EVERYTHING_IPC_QUERY2_REQUEST_PATH      := 0x2
EVERYTHING_IPC_QUERY2_REQUEST_FULL_PATH_AND_NAME := 0x4
WM_COPYDATA                             := 0x4A
EVERYTHING_PROBE_TTL_MS                 := 60000  ; 探测结果缓存时长
EVERYTHING_QUERY_TIMEOUT_MS             := 1200   ; 单次查询最多等多久（异步轮询）
EVERYTHING_QUERY_POLL_MS                := 20     ; 轮询周期
EVERYTHING_COOLDOWN_MS                  := 60000  ; 失败后的冷却时长
EVERYTHING_REPLY_MESSAGE                := 0x7100 ; 我们在 reply_copydata_message 里用的值

; COPYDATASTRUCT 字段偏移（x64: 8+4(+4 pad)+8；x86: 4+4+4）
EVERYTHING_CDS_CB_OFFSET := A_PtrSize
EVERYTHING_CDS_LP_OFFSET := (A_PtrSize = 8) ? 16 : 8
EVERYTHING_CDS_SIZE      := (A_PtrSize = 8) ? 24 : 12

; ----- 合并参数 -----
LAUNCHER_FILE_EVERYTHING_BONUS := 5     ; Everything 命中加分（同档位内加权，不跨档）
LAUNCHER_FILE_NARROW_MIN       := 3     ; 命中缩小的最短上次查询长度
LAUNCHER_FILE_NARROW_MAX       := 400   ; 命中集最多记多少条（防内存失控）

; ----- 状态（初始化必须早于任何顶层调用）-----
LauncherFileMaxResults        := FileSearchMaxResults      ; 文件模式结果条数上限（Config.ahk 的 FILE_SEARCH_MAX_RESULTS_DEFAULT）
LauncherEverythingEnabled     := FileSearchUseEverything   ; 是否尝试 Everything（Config.ahk 的 FileSearchUseEverything）
LauncherEverythingProbed      := false
LauncherEverythingAvailable   := false
LauncherEverythingVersion     := ""
LauncherEverythingHwnd        := 0
LauncherEverythingProbedAt    := 0
LauncherEverythingCooldownUntil := 0
LauncherEverythingPending     := false   ; 是否有一轮查询等回复
LauncherEverythingPendingText := ""
LauncherEverythingPendingLimit := 0
LauncherEverythingSentAt      := 0
LauncherEverythingItems       := []      ; 已完成查询的结果
LauncherEverythingItemsText   := ""      ; 上面这批结果对应的查询文本（小写）
LauncherEverythingDoneCallback := 0      ; 结果就绪后的回调（Launcher.ahk 挂 LauncherOnEverythingDone）

LauncherFileSearchLastQuery   := ""      ; 上一次文件查询（小写，用于命中缩小）
LauncherFileSearchLastPaths   := Map()   ; 上一次命中集（小写完整路径 → true）

; ------------------------------------------------------------------
; 纯函数：查询解析 / 去重键 / 合并排序
; ------------------------------------------------------------------

; 解析输入框文本 → {isFile, query}
;   以 ' 开头 → 文件模式，查询 = 去掉首个 ' 后的内容；
;   flagFileMode（空输入时按空格进入）→ 整段文本都是文件查询；
;   其余 → 普通应用搜索。
LauncherFileParseQuery(text, flagFileMode, enabled := true) {
    if !enabled
        return {isFile: false, query: ""}
    if (SubStr(text, 1, 1) = "'")
        return {isFile: true, query: Trim(SubStr(text, 2))}
    if flagFileMode
        return {isFile: true, query: Trim(text)}
    return {isFile: false, query: ""}
}

; 索引项的去重键（小写完整路径）；历史项可能没带 pathKey，兜底现算
LauncherFilePathKey(item) {
    return item.HasProp("pathKey") ? item.pathKey : StrLower(item.path)
}

; 合并两路结果并排序取前 limit 名。
;   internal  —— 内置索引结果（带 key / initials）
;   everything —— Everything 结果（带 name / isDir）
;   restrictMap 非 0 时只保留其中的路径（命中缩小）
LauncherFileMerge(query, internal, everything, limit, restrictMap := 0) {
    global LAUNCHER_FILE_EVERYTHING_BONUS
    q := StrLower(Trim(query))
    if (q = "" || limit < 1)
        return []
    byPath := Map()
    if IsObject(internal) {
        for item in internal {
            key := LauncherFilePathKey(item)
            if IsObject(restrictMap) && !restrictMap.Has(key)
                continue
            score := LauncherFileScoreName(q, item.key, item.initials)
            if score <= 0
                continue
            if !byPath.Has(key)
                byPath[key] := {score: score, item: item}
        }
    }
    if IsObject(everything) {
        for item in everything {
            key := LauncherFilePathKey(item)
            if IsObject(restrictMap) && !restrictMap.Has(key)
                continue
            nameKey := item.HasProp("key") ? item.key : StrLower(item.name)
            initials := item.HasProp("initials") ? item.initials : LauncherInitials(item.name)
            score := LauncherFileScoreName(q, nameKey, initials)
            if score <= 0
                continue
            entry := {score: score + LAUNCHER_FILE_EVERYTHING_BONUS, item: item}
            existing := byPath.Get(key, 0)
            ; 两路都命中同一条路径时保留分高的那份（即带 +5 的 Everything 结果）
            if !IsObject(existing) || entry.score > existing.score
                byPath[key] := entry
        }
    }
    ; 条目数最多两路各 limit 条，插入排序足够；不引入全量排序
    sorted := []
    for key, entry in byPath {
        pos := 1
        while (pos <= sorted.Length && LauncherFileEntryBetter(sorted[pos], entry))
            pos += 1
        sorted.InsertAt(pos, entry)
    }
    out := []
    for entry in sorted {
        if (out.Length >= limit)
            break
        out.Push(entry.item)
    }
    return out
}

; ------------------------------------------------------------------
; Everything 探测 / 查询 / 解析
; ------------------------------------------------------------------

; 探测 Everything 是否在运行（窗口存在 + 主版本号 > 0）；结果缓存 60s
LauncherEverythingProbe(force := false) {
    global LauncherEverythingProbed, LauncherEverythingAvailable, LauncherEverythingVersion
    global LauncherEverythingHwnd, LauncherEverythingProbedAt, EVERYTHING_PROBE_TTL_MS
    global EVERYTHING_IPC_WNDCLASS, EVERYTHING_WM_IPC
    global EVERYTHING_IPC_GET_MAJOR_VERSION, EVERYTHING_IPC_GET_MINOR_VERSION
    global EVERYTHING_IPC_GET_REVISION
    now := A_TickCount
    if (!force && LauncherEverythingProbed && (now - LauncherEverythingProbedAt) < EVERYTHING_PROBE_TTL_MS)
        return LauncherEverythingAvailable
    LauncherEverythingProbed := true
    LauncherEverythingProbedAt := now
    LauncherEverythingAvailable := false
    LauncherEverythingHwnd := 0
    LauncherEverythingVersion := ""
    try {
        hwnd := DllCall("FindWindowW", "wstr", EVERYTHING_IPC_WNDCLASS, "ptr", 0, "ptr")
        if !hwnd
            return false
        major := DllCall("SendMessageW", "ptr", hwnd, "uint", EVERYTHING_WM_IPC
            , "ptr", EVERYTHING_IPC_GET_MAJOR_VERSION, "ptr", 0, "ptr")
        if (major <= 0)
            return false
        minor := DllCall("SendMessageW", "ptr", hwnd, "uint", EVERYTHING_WM_IPC
            , "ptr", EVERYTHING_IPC_GET_MINOR_VERSION, "ptr", 0, "ptr")
        revision := DllCall("SendMessageW", "ptr", hwnd, "uint", EVERYTHING_WM_IPC
            , "ptr", EVERYTHING_IPC_GET_REVISION, "ptr", 0, "ptr")
        LauncherEverythingHwnd := hwnd
        LauncherEverythingAvailable := true
        LauncherEverythingVersion := major "." minor "." revision
        DebugLog("启动器: Everything 已探测到 v" LauncherEverythingVersion)
    } catch as err {
        DebugLog("启动器: Everything 探测失败 - " err.Message)
    }
    return LauncherEverythingAvailable
}

; 解析 Everything 的 LIST2 回复（list2 头 20 字节 + numitems × 8 字节 ITEM2 + 数据区）。
; 数据区：DWORD 字符数（不含结尾 null）+ UTF-16 文本（含 null）。
; 防御：numitems 超过缓冲区能容纳的条数就按能放下的算；data_offset 越界只跳过该条，
;       字符数超过缓冲区剩余长度就按剩余长度截断 —— 任何畸形回复都不许把启动器搞崩。
LauncherEverythingParseList2(listPtr, listSize) {
    global EVERYTHING_IPC_LIST2_HEADER_SIZE, EVERYTHING_IPC_ITEM2_SIZE, EVERYTHING_IPC_FOLDER
    result := {totitems: 0, numitems: 0, items: [], ok: false}
    if (!listPtr || listSize < EVERYTHING_IPC_LIST2_HEADER_SIZE)
        return result
    totitems := NumGet(listPtr, 0, "UInt")
    numitems := NumGet(listPtr, 4, "UInt")
    result.totitems := totitems
    result.numitems := numitems
    result.ok := true
    maxBySize := (listSize - EVERYTHING_IPC_LIST2_HEADER_SIZE) // EVERYTHING_IPC_ITEM2_SIZE
    count := Min(numitems, Max(maxBySize, 0))
    if (count < 1)
        return result
    Loop count {
        base := EVERYTHING_IPC_LIST2_HEADER_SIZE + (A_Index - 1) * EVERYTHING_IPC_ITEM2_SIZE
        flags := NumGet(listPtr, base, "UInt")
        dataOffset := NumGet(listPtr, base + 4, "UInt")
        if (dataOffset + 4 > listSize) {
            result.ok := false
            continue
        }
        charLen := NumGet(listPtr, dataOffset, "UInt")
        avail := (listSize - dataOffset - 4) // 2
        if (charLen > avail) {
            charLen := avail
            result.ok := false
        }
        text := ""
        if (charLen > 0)
            text := StrGet(listPtr + dataOffset + 4, charLen, "UTF-16")
        text := RTrim(text, Chr(0))
        if (text = "")
            continue
        SplitPath(text, &fileName)
        if (fileName = "")
            continue
        item := {name: fileName, path: text, isDir: (flags & EVERYTHING_IPC_FOLDER) ? true : false, kind: "file"}
        item.key := StrLower(fileName)
        item.pathKey := StrLower(text)
        item.initials := LauncherInitials(fileName)
        result.items.Push(item)
    }
    return result
}

; 已完成的 Everything 结果（只认同一条查询文本，避免把旧结果混进新查询）
LauncherEverythingCachedFor(text) {
    global LauncherEverythingItems, LauncherEverythingItemsText
    if (LauncherEverythingItemsText = "")
        return []
    if (StrLower(Trim(text)) != LauncherEverythingItemsText)
        return []
    return LauncherEverythingItems
}

; 发起一次异步查询（真正拿到结果靠 WM_COPYDATA → LauncherEverythingOnCopyData）。
; 返回是否真的发出了查询。
LauncherFileEverythingQueryStart(text, limit) {
    global LauncherEverythingEnabled, LauncherEverythingCooldownUntil, LauncherEverythingPending
    global LauncherEverythingPendingText, LauncherEverythingPendingLimit, LauncherEverythingSentAt
    global EVERYTHING_QUERY_POLL_MS, EVERYTHING_COOLDOWN_MS, EVERYTHING_REPLY_MESSAGE
    global EVERYTHING_IPC_QUERY2_HEADER_SIZE, EVERYTHING_IPC_QUERY2_REQUEST_FULL_PATH_AND_NAME
    global EVERYTHING_IPC_SORT_NAME_ASCENDING, EVERYTHING_IPC_COPYDATA_QUERY2W, WM_COPYDATA
    global EVERYTHING_CDS_SIZE, EVERYTHING_CDS_CB_OFFSET, EVERYTHING_CDS_LP_OFFSET
    global LauncherEverythingHwnd
    if !LauncherEverythingEnabled
        return false
    q := Trim(text)
    if (q = "" || limit < 1)
        return false
    if LauncherEverythingCachedFor(q).Length
        return false                      ; 同一条查询已有结果，不必重发
    now := A_TickCount
    if (now < LauncherEverythingCooldownUntil)
        return false                      ; 冷却期内不再尝试（避免每次按键都白等 1.2s）
    if LauncherEverythingPending
        return false                      ; 串行：上一轮还没回复就等它
    if !LauncherEverythingProbe()
        return false
    hwnd := LauncherEverythingHwnd
    ; QUERY2：7 个 DWORD 头 + UTF-16 查询串（含结尾 null）
    querySize := EVERYTHING_IPC_QUERY2_HEADER_SIZE + (StrLen(q) + 1) * 2
    query := Buffer(querySize, 0)
    NumPut("uint", A_ScriptHwnd, query, 0)                       ; reply_hwnd（只取低 32 位）
    NumPut("uint", EVERYTHING_REPLY_MESSAGE, query, 4)           ; reply_copydata_message
    NumPut("uint", 0, query, 8)                                  ; search_flags
    NumPut("uint", 0, query, 12)                                 ; offset
    NumPut("uint", limit, query, 16)                             ; max_results
    NumPut("uint", EVERYTHING_IPC_QUERY2_REQUEST_FULL_PATH_AND_NAME, query, 20)  ; request_flags
    NumPut("uint", EVERYTHING_IPC_SORT_NAME_ASCENDING, query, 24) ; sort_type
    StrPut(q, query.Ptr + EVERYTHING_IPC_QUERY2_HEADER_SIZE, "UTF-16")
    ; COPYDATASTRUCT
    cds := Buffer(EVERYTHING_CDS_SIZE, 0)
    NumPut("ptr", EVERYTHING_IPC_COPYDATA_QUERY2W, cds, 0)       ; dwData
    NumPut("uint", querySize, cds, EVERYTHING_CDS_CB_OFFSET)     ; cbData
    NumPut("ptr", query.Ptr, cds, EVERYTHING_CDS_LP_OFFSET)      ; lpData
    ; 先把「等待中」状态与消息钩子挂好，再发：回复可能在 SendMessage 返回前就到
    LauncherEverythingPending := true
    LauncherEverythingPendingText := StrLower(q)
    LauncherEverythingPendingLimit := limit
    LauncherEverythingSentAt := now
    OnMessage(WM_COPYDATA, LauncherEverythingOnCopyData)
    ; ⚠️ 必须用 DllCall 的 SendMessageW：AHK 的 SendMessage(..., "ahk_id") 对 Everything 窗口
    ;    会报 "Target window not found"（该窗口不可见/属于别的进程）
    ret := 0
    try {
        ret := DllCall("SendMessageW", "ptr", hwnd, "uint", WM_COPYDATA
            , "ptr", A_ScriptHwnd, "ptr", cds.Ptr, "ptr")
    } catch as err {
        DebugLog("启动器: 发送 Everything 查询异常 - " err.Message)
    }
    if !ret {
        LauncherEverythingCancel("Everything 查询失败（IPC 未响应），改用内置索引")
        return false
    }
    SetTimer(LauncherEverythingPoll, EVERYTHING_QUERY_POLL_MS)
    return true
}

; 收下 Everything 的回复（WM_COPYDATA）
LauncherEverythingOnCopyData(wParam, lParam, msg, hwnd) {
    global LauncherEverythingPending, LauncherEverythingPendingText, LauncherEverythingPendingLimit
    global LauncherEverythingItems, LauncherEverythingItemsText, LauncherEverythingDoneCallback
    global EVERYTHING_CDS_CB_OFFSET, EVERYTHING_CDS_LP_OFFSET, EVERYTHING_REPLY_MESSAGE
    if !LauncherEverythingPending
        return ""
    if !lParam
        return ""
    ; 只认自己的回复：dwData 必须等于我们设的 reply_copydata_message
    dwData := NumGet(lParam, 0, "Ptr")
    if (dwData != EVERYTHING_REPLY_MESSAGE)
        return ""
    cbData := NumGet(lParam, EVERYTHING_CDS_CB_OFFSET, "UInt")
    lpData := NumGet(lParam, EVERYTHING_CDS_LP_OFFSET, "Ptr")
    parsed := LauncherEverythingParseList2(lpData, cbData)
    LauncherEverythingItems := parsed.items
    LauncherEverythingItemsText := LauncherEverythingPendingText
    LauncherEverythingPending := false
    SetTimer(LauncherEverythingPoll, 0)
    OnMessage(WM_COPYDATA, LauncherEverythingOnCopyData, 0)
    DebugLog("启动器: Everything 返回 " parsed.items.Length " 项（共 " parsed.totitems "）")
    ; 回调用局部变量转一手：属性里存函数对象再当方法调会把对象塞成第一个实参
    callback := LauncherEverythingDoneCallback
    if IsObject(callback)
        callback()
    return 1
}

; 超时 / 失败收尾：置冷却、记一行日志、摘掉钩子
LauncherEverythingCancel(reason) {
    global LauncherEverythingPending, EVERYTHING_COOLDOWN_MS
    global LauncherEverythingCooldownUntil
    SetTimer(LauncherEverythingPoll, 0)
    LauncherEverythingPending := false
    OnMessage(WM_COPYDATA, LauncherEverythingOnCopyData, 0)
    LauncherEverythingCooldownUntil := A_TickCount + EVERYTHING_COOLDOWN_MS
    if (reason != "") {
        DebugLog("启动器: " reason)
        ; 失败已进入冷却：把内置索引拉起来（Everything 还在跑，所以 force），
        ; 再让界面按内置索引重算一次，别让用户对着空列表等
        try LauncherFileIndexStart(true)
        LauncherEverythingRefresh()
    }
}

; 请求界面重新取一次结果（Everything 结果到达 / 查询失败降级时用）
LauncherEverythingRefresh() {
    global LauncherEverythingDoneCallback
    if IsObject(LauncherEverythingDoneCallback)
        try LauncherEverythingDoneCallback.Call()
}

; 轮询回复是否超时（发送后每 20ms 一拍，不阻塞输入）
LauncherEverythingPoll() {
    global LauncherEverythingPending, LauncherEverythingSentAt, EVERYTHING_QUERY_TIMEOUT_MS
    if !LauncherEverythingPending {
        SetTimer(LauncherEverythingPoll, 0)
        return
    }
    if (A_TickCount - LauncherEverythingSentAt > EVERYTHING_QUERY_TIMEOUT_MS)
        LauncherEverythingCancel("Everything 查询超时（IPC 未响应），改用内置索引")
}

; ------------------------------------------------------------------
; 对外：文件搜索（内置索引 + Everything 合并）
; ------------------------------------------------------------------

; Everything 查询的对外入口（接口约定名）。
; ⚠️ 语义说明：查询是**异步**的（按键处理里绝不许 Sleep 等 1.2 秒），
;    本函数只负责发起查询，并返回「目前已经拿到的同文本结果」——
;    首次调用通常返回空数组，真正的结果到了会走 LauncherEverythingDoneCallback 回调重刷界面。
LauncherEverythingQuery(text, limit) {
    LauncherFileEverythingQueryStart(text, limit)
    return LauncherEverythingCachedFor(text)
}

; 清空「命中缩小」状态（关闭窗口 / 重置索引时调用）
LauncherFileSearchReset() {
    global LauncherFileSearchLastQuery, LauncherFileSearchLastPaths
    LauncherFileSearchLastQuery := ""
    LauncherFileSearchLastPaths := Map()
}

; 文件搜索入口：返回排好序的结果项（kind="file" / "app"）。
; 引擎**二选一**（不是合并）：
;   - Everything 正在运行且可用 → 只用它的结果（全盘）；
;   - 否则 → 只用内置索引，范围是「桌面文件 + 开始菜单应用」。
; 唯一例外：Everything 在，但这次查询失败（IPC 无响应）→ 冷却期内自动落到内置索引。
; 只做同步计算（便于单测）；Everything 的结果是异步到达的，到了由 Launcher 回调重刷。
LauncherFileSearch(text, limit) {
    global LauncherFileSearchLastQuery, LauncherFileSearchLastPaths, LAUNCHER_FILE_NARROW_MIN
    global LAUNCHER_FILE_NARROW_MAX, LauncherEverythingEnabled
    q := Trim(text)
    if (q = "") {
        LauncherFileSearchReset()
        return []
    }
    qLower := StrLower(q)
    last := LauncherFileSearchLastQuery
    narrow := (StrLen(last) >= LAUNCHER_FILE_NARROW_MIN
        && StrLen(qLower) > StrLen(last)
        && SubStr(qLower, 1, StrLen(last)) = last
        && LauncherFileSearchLastPaths.Count > 0)
    restrict := narrow ? LauncherFileSearchLastPaths : 0
    if (LauncherEverythingEnabled && LauncherEverythingUsable()) {
        merged := LauncherFileMerge(q, [], LauncherEverythingCachedFor(q), limit, restrict)
    } else {
        internal := LauncherFileIndexSearch(q, limit, restrict)
        for item in LauncherAppMatches(q, limit, restrict)     ; 开始菜单应用也属内置范围
            internal.Push(item)
        merged := LauncherFileMerge(q, internal, [], limit, restrict)
    }
    ; 记录本次命中集（供下一次「输入更长前缀」时缩小范围）
    paths := Map()
    for item in merged {
        if (paths.Count >= LAUNCHER_FILE_NARROW_MAX)
            break
        paths[LauncherFilePathKey(item)] := true
    }
    LauncherFileSearchLastQuery := qLower
    LauncherFileSearchLastPaths := paths
    return merged
}

; Everything 进程是否在运行（只看窗口 + 版本号，不判查询能不能用）。
; 内置索引用它决定「要不要扫桌面」：有 Everything 就不扫，省一次无谓的 IO。
LauncherEverythingRunning() {
    return LauncherEverythingProbe()
}

; Everything 是否「此刻可以直接用」：开关打开 + 不在失败冷却期 + 探测通过。
; 冷却期判定很关键：IPC 不通时（本机 1.4.1.1032 就返回 FALSE）否则每次按键都会白等 1.2 秒。
LauncherEverythingUsable() {
    global LauncherEverythingEnabled, LauncherEverythingCooldownUntil
    if !LauncherEverythingEnabled
        return false
    if (A_TickCount < LauncherEverythingCooldownUntil)
        return false
    return LauncherEverythingProbe()
}

; 内置模式下参与文件搜索的开始菜单条目（应用 / 手写项 / UWP）。
; 直接复用 LauncherItems，不重复扫开始菜单；路径去重键与应用索引保持一致。
LauncherAppMatches(query, limit, restrictMap := 0) {
    global LauncherItems
    q := StrLower(Trim(query))
    ; IsSet：单测只加载文件搜索模块时 LauncherItems 尚未初始化，不能直接读（会抛未赋值）
    if (q = "" || limit < 1 || !IsSet(LauncherItems) || !IsObject(LauncherItems))
        return []
    qLen := StrLen(q)
    out := []
    for item in LauncherItems {
        if IsObject(restrictMap) && !restrictMap.Has(LauncherFilePathKey(item))
            continue
        ; 与应用搜索同样的廉价预筛：名字包含 或 首字母前缀
        if !InStr(item.key, q) && !(item.initials != "" && SubStr(item.initials, 1, qLen) = q)
            continue
        out.Push(item)
        if (out.Length >= limit * 2)      ; 交给 Merge 统一打分/截断，这里只防跑偏
            break
    }
    return out
}

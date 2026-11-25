; ==================================================================
; 启动器 —— 内置文件索引（文件搜索的主引擎 / 兜底引擎）
; 为什么要有它：Everything 不是人人装、装了也可能 IPC 不可用（本机实测 1.4.1.1032 的
;   WM_COPYDATA QUERY2W 返回 FALSE），文件搜索必须有「不依赖第三方」的可靠实现。
; 范围：Config.ahk 的 FileSearchFolders（内置常量，; 分隔，支持 %USERPROFILE% 这类环境变量）
; 扫描：
;   - 栈式迭代，**不用递归**（递归深度不可控、且无法在中途让出线程）；
;   - 每 tick 最多约 15ms（SetTimer 周期 10ms），扫不完下个 tick 继续，绝不卡输入；
;   - 启动器窗口可见时暂停（用户正在打字，扫盘让路），关窗后自动继续；
;   - 排除脚本自身目录及子目录：索引自己写出来的 Log\ / Data\ 毫无意义，还会自我放大。
; 缓存：Data\launcher_files.txt（UTF-8 无 BOM）
;   首行  #yyyyMMddHHmmss   —— 生成时刻，用于判定是否超过 RefreshMinutes
;   其余  一行一个完整路径；目录以尾部反斜杠标记（文件的完整路径不会以 \ 结尾，
;          这样读回时无需对几万条路径逐个 DirExist，省掉一次全量磁盘访问）
;   先写 .new 再改名：半截写坏时旧缓存仍可用（与 UWP 缓存同策略）。
; 写入时机：等键鼠空闲 2 秒再写（避免扫盘/打字期间抢磁盘），退出时若仍待写则立即写
;   （OnExit 支持多个回调，与 GlobalError.ahk 注册的那一个共存）。
; 依赖：Config.ahk（FileSearch* 参数）、Match.ahk（LauncherInitials）、DebugLog.ahk
; ==================================================================

; ----- 运行期参数（硬编码；范围等参数见 Config.ahk 的 FILE_SEARCH_* 常量）-----
LAUNCHER_FILE_CACHE          := A_ScriptDir "\Data\launcher_files.txt"   ; 缓存文件
LAUNCHER_FILE_TICK_MS        := 10    ; 扫描 tick 周期（毫秒）
LAUNCHER_FILE_TICK_BUDGET_MS := 15    ; 单 tick 最多占用（毫秒）；SetTimer 实际节拍约 15.6ms
LAUNCHER_FILE_START_DELAY_MS := 5000  ; 启动后延迟多久首次检查缓存（毫秒）：别和启动抢资源
LAUNCHER_FILE_WRITE_IDLE_MS  := 2000  ; 键鼠空闲多久后才写缓存（毫秒）
LAUNCHER_FILE_FLUSH_TICK_MS  := 1000  ; 等待空闲的轮询周期（毫秒）

; ----- 文件名打分档位（与应用名档位同构：完全相同 / 前缀 / 词首 / 包含）-----
LAUNCHER_FILE_SCORE_EXACT    := 100
LAUNCHER_FILE_SCORE_PREFIX   := 90
LAUNCHER_FILE_SCORE_INITIALS := 80
LAUNCHER_FILE_SCORE_CONTAINS := 60
LAUNCHER_FILE_SCORE_FLOOR    := 40    ; 包含档随位置前移而抬高的下限

; ----- 索引与扫描状态（初始化必须早于任何顶层调用，见 lessons-learned「全局初始化顺序」）-----
LauncherFileAutoStart     := true    ; 总开关：GUI/单测置 false，避免测试期扫盘、写缓存
LauncherFileItems         := []      ; 索引项 [{name, key, initials, path, isDir}]
LauncherFileReady         := false   ; 是否已有可用条目（缓存或扫描结果）
LauncherFileScanning      := false   ; 是否有一轮扫描在跑
LauncherFileScanStack     := []      ; 待遍历目录栈 [{dir, depth}]
LauncherFileScanSeen      := Map()   ; 已入栈目录（小写），防目录联接（junction）造成环路
LauncherFileScanOut       := []      ; 本轮扫描结果（完成后整体替换索引）
LauncherFileScanDepth     := 0       ; 本轮层数上限（0=不限）
LauncherFileScanMax       := 0       ; 本轮条目上限
LauncherFileScanExclude   := ""      ; 本轮排除根（小写）
LauncherFileScanTruncated := false   ; 本轮是否因条目上限提前收工
LauncherFileScanStartedAt := 0       ; 本轮开始时刻（A_TickCount）
LauncherFileCacheLoaded   := false   ; 缓存是否读过（只读一次）
LauncherFileCacheStamp    := ""      ; 缓存首行时间戳（yyyyMMddHHmmss）
LauncherFileDirty         := false   ; 索引有更新、尚未落盘
LauncherFileFlushArmed    := false   ; 「等空闲再写」的定时器是否已挂上

; ------------------------------------------------------------------
; 纯函数：环境变量展开 / 目录解析 / 缓存时间戳
; ------------------------------------------------------------------

; 展开字符串里的 %NAME%（不依赖 DllCall，便于单测；找不到的变量按空串处理）
LauncherFileExpandEnv(text) {
    out := ""
    pos := 1
    while RegExMatch(text, "%([^%]+)%", &m, pos) {
        out .= SubStr(text, pos, m.Pos - pos)
        out .= EnvGet(m[1])
        pos := m.Pos + m.Len
    }
    return out SubStr(text, pos)
}

; 去掉目录尾部反斜杠（驱动根目录 C:\ 保留：去掉会变成「C:」＝该盘当前目录，语义完全不同）
LauncherFileTrimDir(path) {
    if (StrLen(path) > 3 && SubStr(path, -1) = "\")
        return SubStr(path, 1, -1)
    return path
}

; 是否是驱动根目录（"C:\" 这种三字符写法）
LauncherFileIsDriveRoot(path) {
    return (StrLen(path) = 3 && SubStr(path, 2, 1) = ":" && SubStr(path, 3, 1) = "\")
}

; 解析 Folders 文本 → 目录数组（去空白、去引号、展开环境变量、去重；不检查目录是否存在）
LauncherFileResolveFolders(text) {
    global FILE_SEARCH_FOLDERS_DEFAULT
    source := Trim(text)
    if (source = "")
        source := FILE_SEARCH_FOLDERS_DEFAULT
    list := []
    seen := Map()
    for part in StrSplit(source, ";") {
        candidate := Trim(LauncherFileExpandEnv(Trim(part, " `t`"")), " `t`"")
        if (candidate = "")
            continue
        candidate := LauncherFileTrimDir(candidate)
        if (candidate = "")
            continue
        key := StrLower(candidate)
        if seen.Has(key)
            continue
        seen[key] := true
        list.Push(candidate)
    }
    return list
}

; path 是否等于 root 或位于其子目录（两者均须小写，纯字符串判断，无磁盘访问）
LauncherFileIsUnder(pathLower, rootLower) {
    if (rootLower = "")
        return false
    if (pathLower = rootLower)
        return true
    return SubStr(pathLower, 1, StrLen(rootLower) + 1) = rootLower "\"
}

; 缓存时间戳是否仍在有效期内（分钟）；时间戳缺失/非法一律判过期
LauncherFileCacheFresh(stamp, nowStamp, minutes) {
    if !RegExMatch(stamp, "^\d{14}$")
        return false
    try {
        diff := DateDiff(nowStamp, stamp, "Minutes")
    } catch {
        return false
    }
    if (diff < 0)          ; 时间戳在未来（改过系统时间）：当作新鲜，避免反复重建
        return true
    return diff <= minutes
}

; ------------------------------------------------------------------
; 纯函数：条目构建 / 打分 / 排序
; ------------------------------------------------------------------

; 由一个完整路径造索引项；文件名取不到（根目录等）时返回 0
LauncherFileMakeItem(path, isDir := false) {
    SplitPath(path, &fileName)
    if (fileName = "")
        return 0
    item := {name: fileName, path: path, isDir: isDir ? true : false, kind: "file"}
    item.key := StrLower(fileName)
    item.pathKey := StrLower(path)      ; 去重 / 命中缩小都按小写完整路径
    item.initials := LauncherInitials(fileName)
    return item
}

; 文件名打分（q / name 均须已小写；initials 为 name 的首字母串）
; 档位：完全相同 100 / 前缀 90 / 词首（首字母串前缀）80 / 包含 60（越靠前越高）/ 不匹配 0
LauncherFileScoreName(q, name, initials) {
    global LAUNCHER_FILE_SCORE_EXACT, LAUNCHER_FILE_SCORE_PREFIX
    global LAUNCHER_FILE_SCORE_INITIALS, LAUNCHER_FILE_SCORE_CONTAINS, LAUNCHER_FILE_SCORE_FLOOR
    qLen := StrLen(q)
    if (qLen = 0 || name = "")
        return 0
    if (name = q)
        return LAUNCHER_FILE_SCORE_EXACT
    if (SubStr(name, 1, qLen) = q)
        return LAUNCHER_FILE_SCORE_PREFIX
    if (initials != "" && SubStr(initials, 1, qLen) = q)
        return LAUNCHER_FILE_SCORE_INITIALS
    pos := InStr(name, q)
    if pos
        return Max(LAUNCHER_FILE_SCORE_FLOOR, LAUNCHER_FILE_SCORE_CONTAINS - (pos - 1))
    return 0
}

; 排序优先关系：分高 → 文件夹优先 → 路径短优先 → 路径字典序（保证结果稳定可复现）
; ⚠️ isDir 必须当「可能缺字段」处理：LauncherFileMerge 的输入里混着开始菜单应用项
;    （FileSearch.LauncherAppMatches 把 app/taskbar/manual/uwp 项 Push 进同一个数组），
;    那些项没有 isDir。这里是**排序阶段**，比渲染更早触发：只要两条同分就抛
;    "no property named isDir"，症状是「B 分支列表少几条 / 整段不出来」，极难归因。
;    兜底就地内联（不要抽公共函数：test_unit_filesearch.ahk 的 include 链不含 Launcher.ahk，
;    从那里调 Launcher.ahk 的函数会在「同分那一刻」抛 call to nonexistent function）。
LauncherFileEntryBetter(a, b) {
    if (a.score != b.score)
        return a.score > b.score
    aIsDir := (IsObject(a.item) && a.item.HasProp("isDir") && a.item.isDir)
    bIsDir := (IsObject(b.item) && b.item.HasProp("isDir") && b.item.isDir)
    if (aIsDir != bIsDir)
        return aIsDir
    la := StrLen(a.item.path)
    lb := StrLen(b.item.path)
    if (la != lb)
        return la < lb
    return StrCompare(StrLower(a.item.path), StrLower(b.item.path)) < 0
}

; ------------------------------------------------------------------
; 缓存：文本序列化 / 解析 / 读写
; ------------------------------------------------------------------

; 目录在缓存里的写法：尾部反斜杠（根目录本身已带，不重复加）
LauncherFileCacheLine(item) {
    if !item.isDir
        return item.path
    if (SubStr(item.path, -1) = "\" || LauncherFileIsDriveRoot(item.path))
        return item.path
    return item.path "\"
}

; 索引 → 缓存文本（首行时间戳，其余一行一路径）
LauncherFileCacheText(items) {
    text := "#" A_Now "`n"
    for item in items
        text .= LauncherFileCacheLine(item) "`n"
    return text
}

; 缓存文本 → {stamp, entries: [{path, isDir}]}；BOM 兼容、空行跳过、非时间戳首行视为无时间戳
LauncherFileParseCache(text) {
    stamp := ""
    entries := []
    first := true
    for line in StrSplit(text, "`n", "`r") {
        trimmed := line
        if (first && trimmed != "" && Ord(SubStr(trimmed, 1, 1)) = 0xFEFF)
            trimmed := SubStr(trimmed, 2)
        if (Trim(trimmed, " `t") = "")
            continue
        if (first && SubStr(trimmed, 1, 1) = "#") {
            candidate := Trim(SubStr(trimmed, 2))
            if RegExMatch(candidate, "^\d{14}$")
                stamp := candidate
            first := false
            continue
        }
        first := false
        ; 路径里可能有空格，只能去掉行尾空白（\r 已由 StrSplit 去掉）
        raw := RTrim(trimmed, " `t")
        if (raw = "")
            continue
        isDir := SubStr(raw, -1) = "\"
        path := raw
        if (isDir && !LauncherFileIsDriveRoot(raw))
            path := SubStr(raw, 1, -1)
        if (path = "")
            continue
        entries.Push({path: path, isDir: isDir})
    }
    return {stamp: stamp, entries: entries}
}

; 读缓存填充索引（只读一次）。文件缺失/读失败保持空索引，绝不抛错。
LauncherFileIndexEnsureLoaded() {
    global LAUNCHER_FILE_CACHE, LauncherFileCacheLoaded, LauncherFileItems
    global LauncherFileCacheStamp, LauncherFileReady
    if LauncherFileCacheLoaded
        return LauncherFileItems.Length
    LauncherFileCacheLoaded := true
    started := A_TickCount
    try {
        if !FileExist(LAUNCHER_FILE_CACHE)
            return 0
        parsed := LauncherFileParseCache(FileRead(LAUNCHER_FILE_CACHE, "UTF-8"))
        LauncherFileCacheStamp := parsed.stamp
        items := []
        for entry in parsed.entries {
            item := LauncherFileMakeItem(entry.path, entry.isDir)
            if IsObject(item)
                items.Push(item)
        }
        LauncherFileItems := items
        LauncherFileReady := items.Length > 0
        DebugLog("启动器: 文件索引缓存 " items.Length " 项，耗时 " (A_TickCount - started) " ms")
        return items.Length
    } catch as err {
        DebugLog("启动器: 读文件索引缓存失败 - " err.Message)
        return 0
    }
}

; 缓存是否缺失或过期（会顺带触发一次读缓存：判定新鲜度需要时间戳）
LauncherFileCacheStale() {
    global LauncherFileCacheStamp, FileSearchRefreshMinutes
    LauncherFileIndexEnsureLoaded()
    return !LauncherFileCacheFresh(LauncherFileCacheStamp, A_Now, FileSearchRefreshMinutes)
}

; 写缓存（先写 .new 再改名）；成功返回 true 并把 dirty 清零
LauncherFileCacheWrite() {
    global LAUNCHER_FILE_CACHE, LauncherFileItems, LauncherFileDirty, LauncherFileCacheStamp
    global LauncherFileFlushArmed
    if !LauncherFileDirty
        return false
    try {
        SplitPath(LAUNCHER_FILE_CACHE, , &dir)
        if (dir != "" && !DirExist(dir))
            DirCreate(dir)
        text := LauncherFileCacheText(LauncherFileItems)
        tmp := LAUNCHER_FILE_CACHE ".new"
        if FileExist(tmp)
            FileDelete(tmp)
        FileAppend text, tmp, "UTF-8-RAW"      ; 无 BOM：首行必须是可解析的 #时间戳
        if FileExist(LAUNCHER_FILE_CACHE)
            FileDelete(LAUNCHER_FILE_CACHE)
        FileMove tmp, LAUNCHER_FILE_CACHE
        LauncherFileDirty := false
        LauncherFileCacheStamp := SubStr(text, 2, 14)
        SetTimer(LauncherFileFlushTick, 0)
        LauncherFileFlushArmed := false
        DebugLog("启动器: 文件索引已写入缓存 " LauncherFileItems.Length " 项")
        return true
    } catch as err {
        DebugLog("启动器: 写文件索引缓存失败 - " err.Message)
        return false
    }
}

; 挂上「等空闲再写」的轮询（已在挂上时是空操作）
LauncherFileFlushArm() {
    global LauncherFileFlushArmed, LAUNCHER_FILE_FLUSH_TICK_MS
    if LauncherFileFlushArmed
        return
    LauncherFileFlushArmed := true
    SetTimer(LauncherFileFlushTick, LAUNCHER_FILE_FLUSH_TICK_MS)
}

; 键鼠空闲满 2s 才真正落盘；否则继续等下一拍
LauncherFileFlushTick() {
    global LauncherFileDirty, LauncherFileFlushArmed, LAUNCHER_FILE_WRITE_IDLE_MS
    if !LauncherFileDirty {
        SetTimer(LauncherFileFlushTick, 0)
        LauncherFileFlushArmed := false
        return
    }
    if (A_TimeIdlePhysical < LAUNCHER_FILE_WRITE_IDLE_MS)
        return
    LauncherFileCacheWrite()
}

; 退出时兜底落盘：OnExit 可以有多个回调，与 GlobalError / 输入法等互不影响
LauncherFileExitFlush(reason := "", code := 0) {
    global LauncherFileDirty
    if LauncherFileDirty
        LauncherFileCacheWrite()
}

OnExit(LauncherFileExitFlush)

; ------------------------------------------------------------------
; 扫描：栈式迭代 + 分 tick 让出线程
; ------------------------------------------------------------------

; 用给定参数开始一轮扫描（不挂定时器，便于单测同步驱动）；返回是否真的有活干
LauncherFileScanStartWith(foldersText, depth, maxEntries, excludeRoot) {
    global LauncherFileScanning, LauncherFileScanStack, LauncherFileScanSeen
    global LauncherFileScanOut, LauncherFileScanDepth, LauncherFileScanMax
    global LauncherFileScanExclude, LauncherFileScanTruncated, LauncherFileScanStartedAt
    global LauncherFileItems, LauncherFileReady
    LauncherFileScanStack := []
    LauncherFileScanSeen := Map()
    LauncherFileScanOut := []
    LauncherFileScanTruncated := false
    LauncherFileScanDepth := Max(0, depth)
    LauncherFileScanMax := Max(1, maxEntries)
    LauncherFileScanExclude := StrLower(LauncherFileTrimDir(excludeRoot))
    LauncherFileScanStartedAt := A_TickCount
    for root in LauncherFileResolveFolders(foldersText) {
        if !DirExist(root) {
            DebugLog("启动器: 文件索引目录不存在，已跳过 " root)
            continue
        }
        if LauncherFileIsUnder(StrLower(root), LauncherFileScanExclude) {
            DebugLog("启动器: 文件索引跳过自身目录 " root)
            continue
        }
        LauncherFileScanStack.Push({dir: root, depth: 0})
    }
    LauncherFileScanning := LauncherFileScanStack.Length > 0
    if !LauncherFileScanning {
        ; 没有任何可扫目录：清空索引并标记「已就绪」，免得每次按键都重试
        LauncherFileItems := []
        LauncherFileReady := true
        DebugLog("启动器: 文件索引没有可用目录")
        return false
    }
    return true
}

; 把一个目录的文件与子目录收进本轮结果；子目录按层数上限决定是否继续展开
LauncherFileVisitDir(dir, depth) {
    global LauncherFileScanOut, LauncherFileScanMax, LauncherFileScanStack
    global LauncherFileScanSeen, LauncherFileScanDepth, LauncherFileScanExclude
    global LauncherFileScanTruncated
    ; 先收文件（"F" 只匹配文件；实测 "D" 只匹配目录、"FD" 两者都给）
    Loop Files, dir "\*", "F" {
        if (LauncherFileScanOut.Length >= LauncherFileScanMax) {
            LauncherFileScanTruncated := true
            return
        }
        item := LauncherFileMakeItem(A_LoopFileFullPath, false)
        if IsObject(item)
            LauncherFileScanOut.Push(item)
    }
    ; 再收子目录（目录本身也进索引：同分时文件夹优先，回车可直接打开）
    Loop Files, dir "\*", "D" {
        childPath := A_LoopFileFullPath
        lower := StrLower(childPath)
        if LauncherFileIsUnder(lower, LauncherFileScanExclude)
            continue
        if LauncherFileScanSeen.Has(lower)
            continue
        LauncherFileScanSeen[lower] := true
        if (LauncherFileScanOut.Length < LauncherFileScanMax) {
            item := LauncherFileMakeItem(childPath, true)
            if IsObject(item)
                LauncherFileScanOut.Push(item)
        } else
            LauncherFileScanTruncated := true
        ; 层数：访问 depth 目录产出 depth+1 层条目；子目录还能展开的条件是 (depth+1) < 上限
        if (LauncherFileScanDepth = 0 || (depth + 1) < LauncherFileScanDepth)
            LauncherFileScanStack.Push({dir: childPath, depth: depth + 1})
    }
}

; 处理一个目录（受 tick 预算限制，返回前会让出线程）
LauncherFileScanStep() {
    global LauncherFileScanning, LauncherFileScanStack, LAUNCHER_FILE_TICK_BUDGET_MS
    if !LauncherFileScanning
        return false
    deadline := A_TickCount + LAUNCHER_FILE_TICK_BUDGET_MS
    while LauncherFileScanning {
        if !LauncherFileScanStack.Length {
            LauncherFileScanFinish()
            return false
        }
        if (A_TickCount >= deadline)
            break
        node := LauncherFileScanStack.Pop()
        LauncherFileVisitDir(node.dir, node.depth)
    }
    return LauncherFileScanning
}

; 收尾：结果整体替换索引 + 标记待落盘
LauncherFileScanFinish() {
    global LauncherFileScanning, LauncherFileScanOut, LauncherFileScanStack
    global LauncherFileItems, LauncherFileReady, LauncherFileDirty
    global LauncherFileScanTruncated, LauncherFileScanStartedAt, LauncherFileScanMax
    SetTimer(LauncherFileScanTick, 0)
    LauncherFileScanning := false
    LauncherFileItems := LauncherFileScanOut
    LauncherFileScanOut := []
    LauncherFileScanStack := []
    LauncherFileReady := true
    LauncherFileDirty := true
    DebugLog("启动器: 文件索引扫描完成 " LauncherFileItems.Length " 项"
        . (LauncherFileScanTruncated ? "（已达上限 " LauncherFileScanMax "）" : "")
        . "，耗时 " (A_TickCount - LauncherFileScanStartedAt) " ms")
    LauncherFileScanTruncated := false
    LauncherFileFlushArm()
}

; 定时器回调：窗口打开时让路（用户正在打字），关闭后继续
LauncherFileScanTick() {
    global LauncherFileScanning, LauncherGui
    if !LauncherFileScanning {
        SetTimer(LauncherFileScanTick, 0)
        return
    }
    if IsSet(LauncherGui) && LauncherGui
        return
    LauncherFileScanStep()
}

; 用配置里的范围/层数/上限开始一轮后台扫描（挂定时器）
LauncherFileScanBegin() {
    global LauncherFileScanning, LAUNCHER_FILE_TICK_MS
    global FileSearchFolders, FileSearchDepth, FileSearchMaxEntries
    if LauncherFileScanning
        return false
    if !LauncherFileScanStartWith(FileSearchFolders, FileSearchDepth, FileSearchMaxEntries, A_ScriptDir)
        return false
    SetTimer(LauncherFileScanTick, LAUNCHER_FILE_TICK_MS)
    return LauncherFileScanning
}

; 同步扫完（单测/探针用）：参数全给出，不读 config，也不挂定时器
LauncherFileScanSync(foldersText, depth, maxEntries, excludeRoot := "") {
    global LauncherFileItems, LauncherFileDirty
    exclude := (excludeRoot = "") ? A_ScriptDir : excludeRoot
    if !LauncherFileScanStartWith(foldersText, depth, maxEntries, exclude)
        return []
    while LauncherFileScanStep() {
        ; 同步推进，直到栈空（Step 内部仍有 tick 预算，只是不真的等待）
    }
    LauncherFileDirty := false      ; 单测不落盘：交由调用方显式验证序列化
    return LauncherFileItems
}

; ------------------------------------------------------------------
; 对外入口
; ------------------------------------------------------------------

; 启动入口（延迟 5s 后由定时器调用）：先用旧缓存，缺失/过期再后台重建。
; ⚠️ Everything 在跑时整段跳过：文件模式只用 Everything 的结果，扫桌面纯属白耗 IO。
; 等 Everything 被关掉/查询失败降级时，LauncherEverythingCancel 会再把它拉起来。
LauncherFileIndexStart(force := false) {
    global LauncherFileAutoStart, FileSearchEnabled
    if !LauncherFileAutoStart || !FileSearchEnabled
        return false
    if !force && LauncherEverythingRunning()
        return false
    LauncherFileIndexEnsureLoaded()
    if !LauncherFileCacheStale()
        return false
    return LauncherFileScanBegin()
}

; 延迟启动：启动后 5s 才检查，避免和启动闪屏/托盘初始化抢资源
LauncherFileDeferredStart() {
    LauncherFileIndexStart()
}

SetTimer(LauncherFileDeferredStart, -LAUNCHER_FILE_START_DELAY_MS)

; 索引条目数
LauncherFileIndexCount() {
    global LauncherFileItems
    return LauncherFileItems.Length
}

; 索引是否已有可用条目（缓存读到了或扫描完成）
LauncherFileIndexReady() {
    global LauncherFileReady
    return LauncherFileReady
}

; 是否正在扫描（状态行据此显示「正在建立文件索引…」而不是「没有匹配项」）
LauncherFileIndexScanning() {
    global LauncherFileScanning
    return LauncherFileScanning
}

; 按文件名检索内置索引。restrictMap 非 0 时只在该 Map（小写路径 → true）内打分（命中缩小）
LauncherFileIndexSearch(text, limit, restrictMap := 0) {
    global LauncherFileItems
    q := StrLower(Trim(text))
    if (q = "" || limit < 1)
        return []
    qLen := StrLen(q)
    best := []
    for item in LauncherFileItems {
        if IsObject(restrictMap) && !restrictMap.Has(item.pathKey)
            continue
        ; 先做廉价预筛（包含 + 首字母前缀），避免对几万条都跑一遍完整打分
        if !InStr(item.key, q) && !(item.initials != "" && SubStr(item.initials, 1, qLen) = q)
            continue
        score := LauncherFileScoreName(q, item.key, item.initials)
        if score <= 0
            continue
        entry := {score: score, item: item}
        pos := 1
        while (pos <= best.Length && LauncherFileEntryBetter(best[pos], entry))
            pos += 1
        if (pos <= limit) {
            best.InsertAt(pos, entry)
            if (best.Length > limit)
                best.Pop()
        }
    }
    out := []
    for entry in best
        out.Push(entry.item)
    return out
}

; 重置索引（单测 / 探针用）：paths 为完整路径数组（也可传 [{path, isDir}]），folders 覆盖扫描范围
LauncherFileIndexReset(paths := 0, folders := "") {
    global LauncherFileItems, LauncherFileReady, LauncherFileScanning, LauncherFileScanStack
    global LauncherFileCacheLoaded, LauncherFileDirty, FileSearchFolders
    SetTimer(LauncherFileScanTick, 0)
    LauncherFileScanning := false
    LauncherFileScanStack := []
    items := []
    seen := Map()
    if IsObject(paths) {
        for entry in paths {
            path := ""
            isDir := false
            if IsObject(entry) {
                path := entry.HasProp("path") ? entry.path : ""
                isDir := entry.HasProp("isDir") ? entry.isDir : false
            } else
                path := entry
            path := Trim(path, " `t`"")
            if (path = "")
                continue
            if !IsObject(entry)
                isDir := DirExist(path) ? true : false
            key := StrLower(path)
            if seen.Has(key)
                continue
            seen[key] := true
            item := LauncherFileMakeItem(LauncherFileTrimDir(path), isDir)
            if IsObject(item)
                items.Push(item)
        }
    }
    LauncherFileItems := items
    LauncherFileReady := true
    LauncherFileCacheLoaded := true      ; 单测里不要再回头读真实缓存
    LauncherFileDirty := false
    if (folders != "")
        FileSearchFolders := folders
    ; 命中缩小状态一并清掉（否则上一轮的命中集会误伤新索引）；
    ; FileSearch.ahk 与文件索引总是一起加载，这里仍用 try 兜一层以防单文件加载
    try LauncherFileSearchReset()
    return items.Length
}

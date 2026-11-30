; ==================================================================
; 启动器 —— 文件搜索：内置索引（桌面 + 下载）+ 开始菜单应用
;
; 为什么不用 Everything（2026-11-30 撤除）：
;   曾经完整实现过它的 WM_COPYDATA IPC（QUERY2W + LIST2 解析），但本机 Everything
;   1.4.1.1032 上 FindWindowW / WM_USER 版本查询都正常，**所有** WM_COPYDATA 查询却一律
;   返回 FALSE（连 voidtools 官方 SDK 的 Everything64.dll 也是 EVERYTHING_ERROR_IPC），
;   日志里长期刷「Everything 查询失败（IPC 未响应）」。与其挂一个会静默失败的第三方，
;   不如把内置索引做扎实 —— 扫描与缓存见 FileIndex.ahk。
; 本文件只负责「合并 + 打分 + 排序 + 命中缩小」：
;   - 输入：内置文件索引项（kind="file"，带 isDir）+ 开始菜单应用项（kind="app"，无 isDir）；
;   - 排序：分高 → 文件夹优先 → 路径短 → 路径字典序（稳定可复现）；
;   - 命中缩小：上一次查询 ≥3 字符且是新查询的前缀 → 只在上次命中集里打分。
; ==================================================================

; ----- 合并参数 -----
LAUNCHER_FILE_NARROW_MIN := 3     ; 命中缩小的最短上次查询长度
LAUNCHER_FILE_NARROW_MAX := 400   ; 命中集最多记多少条（防内存失控）

; ----- 状态（初始化必须早于任何顶层调用）-----
LauncherFileSearchLastQuery := ""      ; 上一次文件查询（小写，用于命中缩小）
LauncherFileSearchLastPaths := Map()   ; 上一次命中集（小写完整路径 → true）

; ------------------------------------------------------------------
; 纯函数：去重键 / 合并排序
; 说明：关键字分流（blank / file / cmd / url / text）统一在 Launcher.ahk 的 LauncherParse 里判定，
;   这里只负责「给定查询 → 排好序的结果」，避免两处各判一次 FileSearchEnabled。
; ------------------------------------------------------------------

; 索引项的去重键（小写完整路径）；历史项可能没带 pathKey，兜底现算
LauncherFilePathKey(item) {
    return item.HasProp("pathKey") ? item.pathKey : StrLower(item.path)
}

; 合并一路结果并排序取前 limit 名。
;   items       —— 内置文件索引项与开始菜单应用项的混合数组
;   restrictMap 非 0 时只保留其中的路径（命中缩小）
LauncherFileMerge(query, items, limit, restrictMap := 0) {
    q := StrLower(Trim(query))
    if (q = "" || limit < 1)
        return []
    byPath := Map()
    if IsObject(items) {
        for item in items {
            key := LauncherFilePathKey(item)
            if IsObject(restrictMap) && !restrictMap.Has(key)
                continue
            nameKey := item.HasProp("key") ? item.key : StrLower(item.name)
            initials := item.HasProp("initials") ? item.initials : LauncherInitials(item.name)
            score := LauncherFileScoreName(q, nameKey, initials)
            if score <= 0
                continue
            if !byPath.Has(key)
                byPath[key] := {score: score, item: item}
        }
    }
    ; 条目数最多 limit 的数量级，插入排序足够；不引入全量排序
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
; 对外：文件搜索
; ------------------------------------------------------------------

; 清空「命中缩小」状态（关闭窗口 / 重置索引时调用）
LauncherFileSearchReset() {
    global LauncherFileSearchLastQuery, LauncherFileSearchLastPaths
    LauncherFileSearchLastQuery := ""
    LauncherFileSearchLastPaths := Map()
}

; 文件搜索入口：返回排好序的结果项（kind="file" / "app"）。
; 范围 = 内置索引（桌面 + 下载，见 Config.ahk 的 FileSearchFolders）+ 开始菜单应用。
; 只做同步计算（便于单测）；结果条数的显示截断交给渲染层（LauncherBuildView）。
LauncherFileSearch(text, limit) {
    global LauncherFileSearchLastQuery, LauncherFileSearchLastPaths, LAUNCHER_FILE_NARROW_MIN
    global LAUNCHER_FILE_NARROW_MAX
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
    internal := LauncherFileIndexSearch(q, limit, restrict)
    for item in LauncherAppMatches(q, limit, restrict)     ; 开始菜单应用也属文件模式的范围
        internal.Push(item)
    merged := LauncherFileMerge(q, internal, limit, restrict)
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

; 参与文件搜索的开始菜单条目（应用 / 手写项 / UWP）。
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

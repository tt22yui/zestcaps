; ==================================================================
; 启动器 —— 名称匹配与排序（纯函数，无窗口、无全局状态）
; 打分分层是 Alfred / ALTRun 一类启动器的通用做法（只借思路，代码自写）：
;   100 完全相同 / 90 前缀 / 80 首字母串前缀 / 75 任一词前缀 / 60 包含 / 30 顺序字母
; 同分时短名优先、再按名称字母序 —— 保证同一输入的结果顺序稳定可复现。
; 最近使用（frecency）只做**同档位内的加权**：最终分 = 基础分 + boost（boost 上限 30），
;   匹配质量永远优先，使用习惯只在匹配档位相同时把常用的顶上来。
; 空查询走「最近使用」：只按 boost 降序取前 limit 条，无记录就是空结果。
; 这些函数都不读全局：boost 由调用方以函数对象传入（可为 0 = 不做加权），便于单测。
; ==================================================================

; 归一化查询串：去首尾空白 + 转小写（索引项的 key 在建索引时用同一套规则）
LauncherNormalizeQuery(text) {
    return StrLower(Trim(text))
}

; 名称首字母串（"Visual Studio Code" → "vsc"）：按分隔符切词，各取首字符
; 中文名取每个分段的第一个汉字（"微信 开发版" → "微信开"），只支持按字面输入匹配
LauncherInitials(name) {
    out := ""
    for word in StrSplit(name, [" ", "-", "_", ".", ",", "(", ")", "[", "]", "&", "·"])
        if word != ""
            out .= SubStr(word, 1, 1)
    return StrLower(out)
}

; q 的字符是否按顺序出现在 text 中（"vsc" → "Visual Studio Code"）
LauncherIsSubsequence(q, text) {
    qLen := StrLen(q)
    if qLen = 0
        return true
    qi := 1
    Loop StrLen(text) {
        if SubStr(text, A_Index, 1) = SubStr(q, qi, 1) {
            qi += 1
            if qi > qLen
                return true
        }
    }
    return false
}

; 单项打分；q 与 item.key 均须已小写。0 表示不匹配（不进入结果）
LauncherScore(q, item) {
    if q = ""
        return 1
    name := item.key
    qLen := StrLen(q)
    if name = q
        return 100
    if SubStr(name, 1, qLen) = q
        return 90
    if SubStr(item.initials, 1, qLen) = q
        return 80
    ; 任一词以 q 开头（"studio" 命中 "Visual Studio Code"）
    for word in StrSplit(name, [" ", "-", "_", ".", ",", "(", ")", "[", "]", "&", "·"])
        if word != "" && SubStr(word, 1, qLen) = q
            return 75
    if InStr(name, q)
        return 60
    if LauncherIsSubsequence(q, name)
        return 30
    return 0
}

; 排序优先关系：a 是否应排在 b 之前（分数高 → 名称短 → 字母序）
LauncherEntryBetter(a, b) {
    if a.score != b.score
        return a.score > b.score
    la := StrLen(a.item.name)
    lb := StrLen(b.item.name)
    if la != lb
        return la < lb
    ; ⚠️ AHK v2 的 < / > 只做数值比较（字符串会抛 "Expected a Number"），
    ;    字符串字典序必须走 StrCompare
    return StrCompare(a.item.key, b.item.key) < 0
}

; 单项最终分：基础匹配分 + 使用习惯加权。boostFn 为 0 / 非函数时不加权。
; boostFn 必须接收索引项（{name, path, kind, key, initials}）并返回整数。
LauncherScoreTotal(q, item, boostFn) {
    base := LauncherScore(q, item)
    if (base <= 0 || !boostFn)
        return base
    return base + boostFn(item)
}

; 取前 limit 名。⚠️ 不做全量排序：AHK v2 没有内置 sort，400 条全量插入排序
; 在每次按键时都要跑一遍；这里只维护一个长度 ≤ limit 的有序小数组（O(n·limit)）。
; boostFn：可选的「使用习惯加权」函数（见 Usage.ahk 的 LauncherUsageBoost），0 = 不用
LauncherRank(items, q, limit, boostFn := 0) {
    ; 空查询没有可匹配的文本，改走「最近使用」列表
    if q = ""
        return LauncherRankRecent(items, limit, boostFn)
    best := []
    for item in items {
        score := LauncherScoreTotal(q, item, boostFn)
        if score <= 0
            continue
        entry := {score: score, item: item}
        pos := 1
        while pos <= best.Length && LauncherEntryBetter(best[pos], entry)
            pos += 1
        if pos <= limit {
            best.InsertAt(pos, entry)
            if best.Length > limit
                best.Pop()
        }
    }
    out := []
    for entry in best
        out.Push(entry.item)
    return out
}

; 「最近使用」：按 boost 降序取前 limit 条（同分保持索引原序，保证顺序稳定可复现）。
; 没有 boostFn 或全部无记录时返回空数组 —— 空查询下不展示无意义的全量列表。
LauncherRankRecent(items, limit, boostFn) {
    best := []
    if (!boostFn || limit < 1)
        return best
    for item in items {
        boost := boostFn(item)
        if (boost <= 0)
            continue
        entry := {score: boost, item: item}
        ; 只按分数降序、同分后到者排后（>= 而不是 >），即稳定插入
        pos := 1
        while (pos <= best.Length && best[pos].score >= entry.score)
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

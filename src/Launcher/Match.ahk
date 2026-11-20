; ==================================================================
; 启动器 —— 名称匹配与排序（纯函数，无窗口、无全局状态）
; 打分分层是 Alfred / ALTRun 一类启动器的通用做法（只借思路，代码自写）：
;   100 完全相同 / 90 前缀 / 80 首字母串前缀 / 75 任一词前缀 / 60 包含 / 30 顺序字母
; 同分时短名优先、再按名称字母序 —— 保证同一输入的结果顺序稳定可复现。
; 原型不做 frecency（使用频率学习），故排序只由「输入 + 名称」决定，可单测。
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

; 取前 limit 名。⚠️ 不做全量排序：AHK v2 没有内置 sort，400 条全量插入排序
; 在每次按键时都要跑一遍；这里只维护一个长度 ≤ limit 的有序小数组（O(n·limit)）。
LauncherRank(items, q, limit) {
    best := []
    for item in items {
        score := LauncherScore(q, item)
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

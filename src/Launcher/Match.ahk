; ==================================================================
; 启动器 —— 名称匹配与排序（纯函数，无窗口、无全局状态）
; 打分分层是 Alfred / ALTRun 一类启动器的通用做法（只借思路，代码自写）：
;   100 完全相同 / 90 前缀 / 80 首字母串前缀 / 75 任一词前缀 / 60 包含 / 30 顺序字母（相邻最多隔 3 字符）
; 拼音（中文名）另开一路，只对纯小写字母查询生效：92 全拼相等 / 88 全拼前缀 /
;   87 首字母相等 / 85 首字母前缀 / 50 全拼包含；最终分取两路的最大值（见 LauncherScorePinyin）。
; 同分时短名优先、再按名称字母序 —— 保证同一输入的结果顺序稳定可复现。
; 最近使用（frecency）只做**同档位内的加权**：最终分 = 基础分 + boost（boost 上限 30），
;   匹配质量永远优先，使用习惯只在匹配档位相同时把常用的顶上来。
; 空查询走「最近使用」：只按 boost 降序取前 limit 条，无记录就是空结果。
; 这些函数都不读全局：boost 由调用方以函数对象传入（可为 0 = 不做加权），便于单测。
; 唯一的例外是拼音档位 —— 它按需向 Pinyin.ahk 查「汉字 → 音节」表（首次建表后只读，
; 不在这里缓存任何状态），所以本文件自身仍然没有状态，单测可以随便调。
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

; q 的字符是否按顺序出现、且相邻命中之间最多跳过 gapMax 个字符。
; ⚠️ 必须限制间隔：不加约束时，只要首字母相同，任何 3~4 个字母散落在长名称里都能命中 ——
;    实测 "geek" 会以 30 分命中 "Git FAQs (Frequently Asked Questions)"（g…e…e…k 相隔二十多个字符），
;    列表里只有这一条时非常误导。现在允许跳过 3 个字符（"npd" → "notepad" 仍可用），
;    像 "geek" 这种要靠「frequently」里的 e 兜底的就不再匹配。
LAUNCHER_SUBSEQ_GAP_MAX := 3
LauncherIsSubsequence(q, text, gapMax := LAUNCHER_SUBSEQ_GAP_MAX) {
    qLen := StrLen(q)
    textLen := StrLen(text)
    if qLen = 0
        return true
    if qLen > textLen
        return false
    pos := 0
    Loop qLen {
        ch := SubStr(q, A_Index, 1)
        ; 第一个字母不限位置（"pad" → "notepad" 的 p 在第 5 位），之后每个字母必须在 gapMax 内
        limit := (A_Index = 1) ? 0 : pos + gapMax + 1
        found := 0
        i := pos + 1
        while (i <= textLen) {
            if (limit && i > limit)
                break
            if SubStr(text, i, 1) = ch {
                found := i
                break
            }
            i += 1
        }
        if !found
            return false
        pos := found
    }
    return true
}

; 单项打分；q 与 item.key 均须已小写。0 表示不匹配（不进入结果）
; 两路取最大：文本分（打看得见的字）与拼音分（打中文的读音）。纯英文条目拼音分为 0，
; 于是 Max(文本分, 0) 与加拼音之前完全一致。
LauncherScore(q, item) {
    if q = ""
        return 1
    return Max(LauncherScoreText(q, item), LauncherScorePinyin(q, item))
}

; 文本分六档：100 完全相同 / 90 前缀 / 80 首字母串前缀 / 75 任一词前缀 / 60 包含 / 30 顺序字母
LauncherScoreText(q, item) {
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

; 拼音分五档：全拼完全相等 92 / 全拼前缀 88 / 首字母完全相等 87 / 首字母前缀 85 / 全拼包含 50
;
; 为什么首字母（85/87）高于英文词首缩写（80）、低于文本前缀（90）：
;   - 高于 80：中文名根本没有「字母文本」可打，wx 是用户唯一能敲出来的入口；
;     而 80 那一档（Visual Studio Code → vsc）在长名称里同分项很多、歧义大，
;     两者撞档会让「wx」被一堆英文缩写压住，中文应用永远排不到前面。
;   - 低于 90：文本前缀是「用户确实在按看得见的字打」，确定性最高，不能被拼音顶掉 ——
;     例如已有「Weibo」这类英文名应用时（key="weibo"，打 wei 命中文本前缀 90），
;     应先出它，再出拼音为 weixin 的「微信」（全拼前缀 88）。
;   - 全拼（88/92）比首字母（85/87）高半档：全拼更长、更具体，误命中概率更低。
;   - 全拼包含 50 低于文本包含 60：拼音的「模糊包含」比文本更虚，故压在文本包含之下。
; 只对纯小写字母查询生效：大写/带空格/带标点的查询仍只走文本档位（与加拼音前一致）。
LauncherScorePinyin(q, item) {
    if !LauncherIsPinyinQuery(q)
        return 0
    ; HasProp 兜底：万一有历史索引项没带这两个字段，也不该抛错打断整次刷新。
    ; ⚠️ 两个字段都要兜底（QA 实测过只兜 pyFull 会抛
    ;    「This value of type "Object" has no property named "pyInitials"」）
    pyFull := item.HasProp("pyFull") ? item.pyFull : ""
    if (pyFull = "")
        return 0
    pyInitials := item.HasProp("pyInitials") ? item.pyInitials : ""
    qLen := StrLen(q)
    if (pyFull = q)
        return 92
    if (SubStr(pyFull, 1, qLen) = q)
        return 88
    if (pyInitials = q)
        return 87
    if (SubStr(pyInitials, 1, qLen) = q)
        return 85
    if InStr(pyFull, q)
        return 50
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
; boostFn 必须接收索引项（{name, path, kind, key, initials, pyFull, pyInitials}）并返回整数。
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

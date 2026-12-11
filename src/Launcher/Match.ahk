; ==================================================================
; 启动器 —— 名称匹配与排序（纯函数，无窗口、无全局状态）
; 打分分层是 Alfred / ALTRun 一类启动器的通用做法（只借思路，代码自写）：
;   100 完全相同 / 90 前缀 / 80 首字母串前缀 / 75 任一词前缀 / 60 包含 / 30 顺序字母（相邻最多隔 3 字符）
; 拼音（中文名）另开一路，只对纯小写字母查询生效：92 全拼相等 / 88 全拼前缀 /
;   87 首字母相等 / 85 首字母前缀 / 50 全拼包含；最终分取两路的最大值（见 LauncherScorePinyin）。
; 中文别名再开一路（英文显示名的系统工具）：对 alias 辅助对象跑同样两路打分后**扣 2 分**
;   （见 LauncherScore / LAUNCHER_ALIAS_PENALTY），保证真名命中始终压过别名命中。
; 同分时短名优先、再按名称字母序 —— 保证同一输入的结果顺序稳定可复现。
; 使用习惯（「常用」）只做**同档位内的加权**：最终分 = 基础分 + boost（boost 上限 30），
;   匹配质量永远优先，使用习惯只在匹配档位相同时把常用的顶上来。
; 空查询走「首页常用」：own（半衰期衰减次数，见 Usage.ahk 的 LauncherUsageDecay）+ 系统
;   用量先验（见 Prior.ahk），三档排序见 LauncherRankHome —— 先验只补空位，不挤真实用过的项。
; 这些函数都不读全局：boost / 用量统计都由调用方以函数对象传入（可为 0 = 不做加权），便于单测。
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
;
; 第三路是**中文别名**（英文显示名的系统工具，见 Index.ahk 的 LauncherApplyAlias）：
;   item.alias 是与索引项同形的辅助对象（key / initials / pyFull / pyInitials），
;   所以直接把 alias 传给下面两个打分函数即可 —— 它们只读这四个字段，
;   不需要第二套打分逻辑（多一套就必然与主路径走偏）。
;   别名命中固定扣 LAUNCHER_ALIAS_PENALTY 分（见下），保证「真名命中」永远压过「别名命中」：
;   用户真按得出来的字优先（例如「计算器」这条 UWP 应用 100 分，Calculator 的别名只有 98 分）。
; ⚠️ 没有 alias 的条目（HasProp 为假 / 挂的不是对象）得分必须与加别名之前**逐字节一致**。
LauncherScore(q, item) {
    if q = ""
        return 1
    score := Max(LauncherScoreText(q, item), LauncherScorePinyin(q, item))
    if !item.HasProp("alias")
        return score
    alias := item.alias
    if !IsObject(alias)
        return score
    aliasScore := Max(LauncherScoreText(q, alias), LauncherScorePinyin(q, alias))
    if (aliasScore <= 0)
        return score
    ; ⚠️ LAUNCHER_ALIAS_PENALTY 定义在 Index.ahk，而本文件可能**先于**它被 include
    ;    （Launcher.ahk 与单测都是先 include Match.ahk）：全局作用域引用它会在加载期就抛
    ;    「This global variable has not been assigned a value」，只能在函数里现取；
    ;    用 IsSet 判一次、缺省兜底 2 分，保证「只 include Match.ahk」的探针也能跑。
    global LAUNCHER_ALIAS_PENALTY
    penalty := IsSet(LAUNCHER_ALIAS_PENALTY) ? LAUNCHER_ALIAS_PENALTY : 2
    return Max(score, aliasScore - penalty)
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
; statFn：只在空查询（首页「常用」）分支用得上，见 LauncherRankHome。
;   未传 statFn 时空查询就返回空数组；生产路径的空查询由 LauncherBlankBuild 直接调
;   LauncherRankHome（LauncherParse 把空输入判成 blank，不会走到这里）。
LauncherRank(items, q, limit, boostFn := 0, statFn := 0) {
    ; 空查询没有可匹配的文本，改走「常用」列表
    if q = ""
        return LauncherRankHome(items, limit, statFn)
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

; a 是否应排在 b 之前：tier 降序 → 有效分降序 → 最近使用时刻降序。
; ⚠️ AHK v2 的 < / > 只做数值比较（字符串会抛 "Expected a Number"），
;    时刻是 14 位数字串，用 StrCompare 比才有字典序语义（空串排在最末）。
LauncherHomeBefore(a, b) {
    if (a.tier != b.tier)
        return a.tier > b.tier
    if (a.score != b.score)
        return a.score > b.score
    return StrCompare(a.last, b.last) > 0
}

; 首页「常用」排序（空查询）。三档，**tier 是硬隔离**：
;   tier 1 = 真的用过（own ≥ floor）；tier 0 = 没用过 / 久到不算用过（own < floor）
;   同 tier 内：score = own + ε·prior 降序 → 最近使用时刻降序 → 索引原序（稳定）
; 为什么分层而不是把先验直接加进 own：
;   直接相加时「Windows 里切过 5619 次、但本程序一次没点」的项会压过「本程序刚点过 1 次」
;   的项，用户体感是「我刚用的应用被挤下去了」。分层之后先验只在**空位**里决定顺序：
;   首次打开靠它铺满 12 格，之后每用一个新应用就顶掉一个纯先验项，直到 12 格全是自己用过的。
; statFn(item) → {n, last}（见 Usage.ahk 的 LauncherUsageStat）；priorFn(item) → 0..1
;   （见 Prior.ahk 的 LauncherItemPrior，可为 0 = 不用先验）。
;   opts: Map("now","halfLife","floor","epsilon") 全部可选（单测用来钉参数）。
; 既没用过、也没有先验的项**直接不参与**（返回的条数可能小于 limit）：首页空位由调用方的
;   默认清单兜底，而不是拿「随机 12 个装了没碰过的应用」凑数。
; 没有 statFn 时返回空数组 —— 空查询下不展示无意义的全量列表。
LauncherRankHome(items, limit, statFn, priorFn := 0, opts := 0) {
    global LAUNCHER_HOME_HALF_LIFE_DAYS, LAUNCHER_HOME_OWN_FLOOR, LAUNCHER_HOME_PRIOR_EPSILON
    best := []
    if (!statFn || limit < 1)
        return best
    halfLife := LAUNCHER_HOME_HALF_LIFE_DAYS
    ; ⚠️ 别把局部变量叫 floor：AHK v2 自带 Floor()，同名会触发
    ;    「local variable has the same name as a global variable」警告
    ownFloor := LAUNCHER_HOME_OWN_FLOOR
    epsilon := LAUNCHER_HOME_PRIOR_EPSILON
    now := ""
    if IsObject(opts) {
        halfLife := opts.Get("halfLife", halfLife)
        ownFloor := opts.Get("floor", ownFloor)
        epsilon := opts.Get("epsilon", epsilon)
        now := opts.Get("now", now)
    }
    for item in items {
        stat := statFn(item)
        if !IsObject(stat)
            continue
        own := LauncherUsageDecay(stat.n, stat.last, now, halfLife)
        prior := 0.0
        if (priorFn)
            prior := priorFn(item)
        tier := (own >= ownFloor) ? 1 : 0
        ; 既没用过、系统里也没有记录的项**不参与首页**：首页只有 12 格，把「随机 12 个装了
        ;   但没碰过的应用」摊上去等于没排；空位留给调用方的默认清单兜底（见 LauncherHomePick）
        if (tier = 0 && prior <= 0)
            continue
        entry := {tier: tier, score: own + epsilon * prior, last: stat.last, item: item}
        ; 只维护一个长度 ≤ limit 的有序小数组：pos 之前的都比 entry 更该靠前
        pos := 1
        while (pos <= best.Length && !LauncherHomeBefore(entry, best[pos]))
            pos += 1
        if (pos <= limit) {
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

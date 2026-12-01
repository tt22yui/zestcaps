; ==================================================================
; 剪贴板列表 —— 纯函数层（无副作用，可直接单测）
; 职责：文本清洗 / 落盘记录编解码 / 预览与截断 / 条数上限 / 保留时间 / 排序
; 本文件所有函数都不读写文件、不触碰剪贴板、不依赖 GUI 与窗口消息，
; 因此可被 test\Clipboard\test_unit_clipboard.ahk 直接调用
; ==================================================================

; ----- 落盘记录格式（一行一条）-----
; <14 位时间戳><TAB><置顶标志 0/1><TAB><转义后的文本>
; 必须转义：文本自身可含换行 / 制表符 / 反斜杠，不转义则一行一条的格式无法还原
CLIP_BACKSLASH := Chr(92)          ; 反斜杠常量（AHK 字符串里写 "\" 虽合法但易与转义符混淆，统一用常量）
CLIP_TS_PATTERN := "^\d{14}$"      ; 时间戳格式：yyyyMMddHHmmss（14 位）
CLIP_NEWLINE_MARK := "↵"           ; 预览里的换行占位符（U+21B5 向下箭头，Microsoft YaHei 收录）

; 单条文本长度上限：超出截断并打标记（防止一段日志/大段代码把浮窗和落盘撑爆）
CLIP_MAX_ITEM_CHARS := 20000

; ------------------------------------------------------------------
; 纯文本清洗：去掉首尾空白（空格 / 制表符 / 换行），内部空白原样保留
; 行内「纯文本粘贴」按钮与原纯文本粘贴热键共用此语义
; ------------------------------------------------------------------
PlainTextClean(text) {
    return Trim(text, " `t`r`n")
}

; ------------------------------------------------------------------
; 落盘转义：反斜杠先行（必须最先，否则会把后面转义出来的反斜杠再转义一次）
; ------------------------------------------------------------------
ClipEscape(text) {
    s := StrReplace(text, CLIP_BACKSLASH, CLIP_BACKSLASH CLIP_BACKSLASH)
    s := StrReplace(s, "`r", CLIP_BACKSLASH "r")
    s := StrReplace(s, "`n", CLIP_BACKSLASH "n")
    s := StrReplace(s, "`t", CLIP_BACKSLASH "t")
    return s
}

; ------------------------------------------------------------------
; 落盘反转义：逐字符扫描的显式状态机
; 不用 RegExReplace 链是因为「未知转义」需要原样保留（不能被静默吞掉字符），
; 而正则逐条替换做不到「按遇到顺序只处理一次」
; ------------------------------------------------------------------
ClipUnescape(text) {
    if !InStr(text, CLIP_BACKSLASH)
        return text
    out := ""
    n := StrLen(text)
    i := 1
    while i <= n {
        if SubStr(text, i, 1) != CLIP_BACKSLASH {
            out .= SubStr(text, i, 1)
            i += 1
            continue
        }
        ; 末尾是孤立反斜杠（截断/手改文件导致）：原样保留
        if i >= n {
            out .= CLIP_BACKSLASH
            i += 1
            continue
        }
        nxt := SubStr(text, i + 1, 1)
        if nxt = "n" {
            out .= "`n"
        } else if nxt = "r" {
            out .= "`r"
        } else if nxt = "t" {
            out .= "`t"
        } else if nxt = CLIP_BACKSLASH {
            out .= CLIP_BACKSLASH
        } else {
            ; 未知转义：反斜杠与后继字符都原样保留（不吞字符）
            out .= CLIP_BACKSLASH
            i += 1
            continue
        }
        i += 2
    }
    return out
}

; ------------------------------------------------------------------
; 组装一条落盘记录（不含行尾换行，由 Store 统一拼接）
; ------------------------------------------------------------------
ClipBuildRecord(ts, pinned, text) {
    return ts "`t" (pinned ? 1 : 0) "`t" ClipEscape(text)
}

; ------------------------------------------------------------------
; 解析一条落盘记录：成功返回 true 并输出 pinned / text，失败返回 false
; 失败情形（调用方只记日志并跳过该行，绝不让一条坏行导致整个历史加载失败）：
;   - 字段数不是 3（文本被转义过，制表符不可能出现在正文里，故切分必然恰好 3 段）
;   - 时间戳不是 14 位数字
;   - 置顶标志不是 0/1
; ------------------------------------------------------------------
ClipParseRecord(line, &pinned, &outText) {
    pinned := false
    outText := ""
    if !InStr(line, "`t")
        return false
    parts := StrSplit(line, "`t")
    if parts.Length != 3
        return false
    if !RegExMatch(parts[1], CLIP_TS_PATTERN)
        return false
    if parts[2] != "0" && parts[2] != "1"
        return false
    pinned := parts[2] = "1"
    outText := ClipUnescape(parts[3])
    return true
}

; ------------------------------------------------------------------
; 截断到指定长度（超长补省略号）
; ⚠️ 截断点不得落在代理对中间：AHK 字符串是 UTF-16，BMP 外字符（emoji 等）占两个码元，
;    逐码元截断会把高位代理单独留下，界面上显示成「�」（ClipPreviewByPx 已按同一口径处理，
;    这里补齐：两条截断路径共用同一条「绝不留半个字符」的约定）。
;    命中时把高位代理一并丢掉 —— 少一个半角位，比留半个乱码字符好。
; ------------------------------------------------------------------
ClipTruncate(text, maxChars) {
    if maxChars <= 0
        return ""
    if StrLen(text) <= maxChars
        return text
    out := SubStr(text, 1, maxChars)
    head := Ord(SubStr(out, StrLen(out), 1))
    if (head >= 0xD800 && head <= 0xDBFF)
        out := SubStr(out, 1, StrLen(out) - 1)
    return out "…"
}

; ------------------------------------------------------------------
; 生成行内预览文本：换行/回车折成 ↵、制表符折成空格、首尾裁剪、按宽度截断
; ------------------------------------------------------------------
ClipPreviewText(text, maxChars) {
    s := StrReplace(text, "`r`n", CLIP_NEWLINE_MARK)
    s := StrReplace(s, "`r", CLIP_NEWLINE_MARK)
    s := StrReplace(s, "`n", CLIP_NEWLINE_MARK)
    s := StrReplace(s, "`t", " ")
    return ClipTruncate(s, maxChars)
}

; ------------------------------------------------------------------
; 行内预览的「像素宽度」截断
; 为什么不能只看字符数：浮窗行高是固定像素，同样 40 个字符在半角文本里只占半行、
;   在全角文本里会顶满一行 —— 只按字符数截断要么浪费半行、要么被控件裁掉（长日志
;   / 代码尤其明显）。实测宽度需要 GDI 调用，对一行 26px 的预览不值得，故按估算宽度。
; ------------------------------------------------------------------
CLIP_PREVIEW_UNIT_PX := 6      ; 一个「半角单位」在 9pt Microsoft YaHei 下的估算像素宽

; 单字符占几个半角单位：ASCII 与拉丁扩展记 1，其余（汉字 / 全角标点 / 韩文等）记 2
ClipCharUnits(ch) {
    if ch = ""
        return 0
    return Ord(ch) < 0x1100 ? 1 : 2
}

; 按像素宽度生成预览：先折叠换行 / 制表符（与 ClipPreviewText 同一套），再按估算宽度截断
ClipPreviewByPx(text, maxPx) {
    s := ClipPreviewText(text, 0x7FFFFFFF)   ; 只折叠控制字符，不按字符数截断
    if maxPx <= 0 || s = ""
        return ""
    budget := Floor(maxPx / CLIP_PREVIEW_UNIT_PX)
    if budget < 2
        budget := 2
    out := ""
    used := 0
    i := 1
    n := StrLen(s)
    while i <= n {
        ch := SubStr(s, i, 1)
        if (Ord(ch) >= 0xD800 && Ord(ch) <= 0xDBFF) {
            ; BMP 外字符（emoji 等）：`SubStr(s, i, 1)` 只取到高位代理，单独塞进预览会显示成「�」；
            ;   合法的代理对必须两半一起取，单位数按「两半各 2」记（共 4），与逐码元计数保持一致。
            pair := SubStr(s, i, 2)
            lo := StrLen(pair) = 2 ? Ord(SubStr(pair, 2, 1)) : 0
            if (lo < 0xDC00 || lo > 0xDFFF)
                return out "…"          ; 尾部 / 中间残缺的代理：整体截断，绝不留半字符
            if used + 4 > budget
                return out "…"
            out .= pair
            used += 4
            i += 2
            continue
        }
        w := ClipCharUnits(ch)
        if used + w > budget
            return out "…"
        out .= ch
        used += w
        i += 1
    }
    return out
}

; ------------------------------------------------------------------
; 构造一条历史项（超长文本在此截断并打标记，UI 据此显示「已截断」角标）
; 返回对象：{ts, pinned, text, truncated}
; ------------------------------------------------------------------
ClipNewItem(ts, pinned, text) {
    truncated := false
    if StrLen(text) > CLIP_MAX_ITEM_CHARS {
        text := SubStr(text, 1, CLIP_MAX_ITEM_CHARS)
        truncated := true
    }
    return {ts: ts, pinned: pinned ? true : false, text: text, truncated: truncated}
}

; ------------------------------------------------------------------
; 显示排序：置顶项在前（组内按新→旧），普通项在后（组内按新→旧）
; 不改动传入的数组（返回新数组），调用方无需担心副作用
; ------------------------------------------------------------------
ClipDisplayOrder(items) {
    pinned := []
    rest := []
    for it in items {
        if it.pinned
            pinned.Push(it)
        else
            rest.Push(it)
    }
    out := []
    for it in pinned
        out.Push(it)
    for it in rest
        out.Push(it)
    return out
}

; ------------------------------------------------------------------
; 显示行号 -> ClipItems 下标 的换算（纯函数，不改动入参；返回 0 表示越界）
; 为什么需要它：ClipItems 保持「新→旧」新近顺序，显示视图却把置顶项提前，
; 两个下标并不相同（删除某条时必须按新近下标 RemoveAt）。
; 实现上「按与 ClipDisplayOrder 完全相同的分区顺序再数一遍」，
; 避免依赖对象身份比较 —— AHK 的 == 对对象是按值比较，
; 同秒同文的两条会被误判成同一条。
; ------------------------------------------------------------------
ClipDisplayIndex(items, row) {
    if row < 1
        return 0
    n := 0
    for i, it in items {
        if !it.pinned
            continue
        n += 1
        if n = row
            return i
    }
    for i, it in items {
        if it.pinned
            continue
        n += 1
        if n = row
            return i
    }
    return 0
}

; ------------------------------------------------------------------
; 条数上限：置顶项永久保留（不计入上限），普通项最多保留 limit 条（取最新的）
; 这是「存储裁剪」，与「浮窗只显示若干行 + 滚动」是两件事，互不干扰
; ------------------------------------------------------------------
ClipApplyLimit(items, limit) {
    if limit < 1
        limit := 1
    out := []
    slots := limit
    for it in items {
        if it.pinned {
            out.Push(it)
            continue
        }
        if slots <= 0
            continue
        out.Push(it)
        slots -= 1
    }
    return out
}

; ------------------------------------------------------------------
; 保留时间裁剪：删除超过 keepDays 天的「普通（非置顶）历史」；置顶项永久保留
; 这是「存储裁剪」，与「浮窗只显示若干行 + 滚动」无关；与条数上限 ClipApplyLimit 相互独立、叠加生效
; keepDays <= 0 表示不限（全部保留）；同样返回新数组、不改动入参
; 安全策略（时间戳异常绝不触发误删，对齐回收站清理的保守取舍）：
;   - 时间戳不是 14 位数字 → 保留（不删）
;   - 严格早于「now - keepDays 天」才删除；正好等于阈值（保留期边界）保留
; now：yyyyMMddHHmmss（本地时间，与条目 ts 同一套口径）
; ------------------------------------------------------------------
ClipApplyKeepDays(items, keepDays, now) {
    out := []
    for it in items {
        if it.pinned || !ClipTsExpired(it.ts, keepDays, now)
            out.Push(it)
    }
    return out
}

; 某时间戳是否已超过保留天数（纯函数，便于单测）
ClipTsExpired(ts, keepDays, now) {
    if keepDays <= 0
        return false
    if !RegExMatch(ts, CLIP_TS_PATTERN)
        return false
    return ts < DateAdd(now, -keepDays, "Days")
}

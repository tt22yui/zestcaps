; ==================================================================
; 启动器 —— 「常用」使用记录存储（纯次数口径，不做时间衰减）
; 落盘：Data\launcher_usage.ini，段 [Usage]，每项「名称=次数|最后使用时刻」
;   - 名称做小写 + 去 ini 危险字符后作为键（与索引的去重口径一致）；
;   - 时刻用 A_Now 的 14 位写法（如 20261120213000）。**它只用于同次数时的排序**，
;     不参与打分 —— 用户口径是「常用 = 用得多的」，不是「用得近的」。
;   - 写盘只写「刚用过的那一项」，不做整段重写，避免并发/半截写坏其它记录。
; 常用度（LauncherUsageBoostFor，纯函数）：次数封顶 10 × 权重 3，合计上限 30。
;   为什么还留着 boost 而不让「常用」直接决定顺序：boost 是**同档位内的加权**，
;   最终分 = 匹配分 + boost。档位间距是 5~30，上限 30 只够把同一档里的常用项顶到前面，
;   不足以翻过更高的匹配档（例：包含档 60 + 30 = 90，仍压不过完全相同档 100）。
;   即「匹配质量优先、使用习惯只做同档位加权」。
;   空查询（首页「常用」段）另有一套纯次数排序，见 Match.ahk 的 LauncherRankFrequent。
; 依赖：Config.ahk（IsIntText / IniReadText）、DebugLog.ahk（函数，加载顺序见 Main.ahk）
; ==================================================================

; ----- 存储位置与打分参数（硬编码；路径基于 A_ScriptDir，不依赖工作目录）-----
LAUNCHER_USAGE_FILE          := A_ScriptDir "\Data\launcher_usage.ini"
LAUNCHER_USAGE_SECTION       := "Usage"
LAUNCHER_USAGE_MIN_COUNT     := 2      ; 进「常用」的次数门槛（只过 1 次不算常用）
LAUNCHER_USAGE_COUNT_CAP     := 10     ; 次数封顶（再多也不给更多 boost，避免一次爆发刷满）
LAUNCHER_USAGE_COUNT_WEIGHT  := 3      ; 每次使用的加分
LAUNCHER_USAGE_BOOST_CAP     := 30     ; boost 上限（必须 ≤ 匹配档位的最小间距，见文件头）

; 当前会话的内存快照（LauncherOpen 时读一次，避免每次按键都读盘）。
; 初始化必须早于任何顶层调用（见 lessons-learned「全局状态的初始化顺序」）。
LauncherUsage := Map()

; ------------------------------------------------------------------
; 纯函数：解析 / 格式化 / 加分
; ------------------------------------------------------------------

; 名称归一化成存储键：去首尾空白、把 ini 不安全字符（= [ ] ; 换行 制表）换成空格、转小写
LauncherUsageKey(name) {
    cleaned := RegExReplace(Trim(name), "[=\[\];`r`n`t]", " ")
    return StrLower(Trim(cleaned))
}

; 解析单条值「次数|时刻」；任何一段非法都只丢那一段，绝不抛错
LauncherUsageParseValue(text) {
    parts := StrSplit(Trim(text), "|")
    count := 0
    last := ""
    if (parts.Length >= 1 && IsIntText(parts[1]))
        count := Integer(parts[1])
    if (parts.Length >= 2) {
        candidate := Trim(parts[2])
        if RegExMatch(candidate, "^\d{14}$")
            last := candidate
    }
    return {count: count, last: last}
}

; 格式化成落盘值「次数|时刻」
LauncherUsageFormatValue(count, last) {
    return Format("{:d}|{:s}", count, last)
}

; 解析整个段文本（IniRead 取回的「键=值」多行文本）→ Map(小写名 → {count, last})
; 空行 / 注释行 / 缺等号行 / 空键一律跳过；同名重复时后者覆盖前者
LauncherUsageParseSection(text) {
    out := Map()
    if (text = "")
        return out
    for line in StrSplit(text, "`n", "`r") {
        trimmed := Trim(line)
        if (trimmed = "" || SubStr(trimmed, 1, 1) = ";")
            continue
        eq := InStr(trimmed, "=")
        if !eq
            continue
        key := LauncherUsageKey(SubStr(trimmed, 1, eq - 1))
        if (key = "")
            continue
        out[key] := LauncherUsageParseValue(SubStr(trimmed, eq + 1))
    }
    return out
}

; 单项 boost 分数（纯函数，便于单测钉住权重与上限）。
; 只按次数算：时间不参与打分，只在「常用」排序里做同次数的次序键（见 LauncherRankFrequent）。
LauncherUsageBoostFor(count) {
    return Min(Min(Max(count, 0), LAUNCHER_USAGE_COUNT_CAP) * LAUNCHER_USAGE_COUNT_WEIGHT
        , LAUNCHER_USAGE_BOOST_CAP)
}

; ------------------------------------------------------------------
; 读写
; ------------------------------------------------------------------

; 读全部记录 → Map(小写名 → {count, last})；文件/段/键缺失或读取失败一律返回空 Map
; ⚠️ 整段读取只能省略 Key（IniRead(file, section)）；显式传空 Key 会抛
;    「The requested key, section or file was not found.」（v2 实测），故不能用 ""。
LauncherUsageLoad() {
    global LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION
    try {
        text := IniRead(LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION)
        return LauncherUsageParseSection(text)
    } catch {
        return Map()
    }
}

; 记一次使用：次数 +1、时刻置为现在，并立即写盘（失败只记日志，绝不打断启动流程）
LauncherUsageRecord(name) {
    global LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION
    key := LauncherUsageKey(name)
    if (key = "")
        return false
    try {
        ; 目录可能不存在（用户删过 Data\）：FileAppend / IniWrite 都不会自动建目录
        SplitPath(LAUNCHER_USAGE_FILE, , &dir)
        if (dir != "" && !DirExist(dir))
            DirCreate(dir)
        previous := LauncherUsageParseValue(IniReadText(LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION, key, ""))
        value := LauncherUsageFormatValue(previous.count + 1, A_Now)
        IniWrite value, LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION, key
        return true
    } catch as err {
        DebugLog("启动器: 记录使用失败 [" name "] - " err.Message)
        return false
    }
}

; 某个名称当前的 boost（读本会话已加载的快照；无记录返回 0）
; 用具名函数而不是箭头函数：箭头函数里读模块全局会被当成未赋值的局部变量
LauncherUsageBoost(name) {
    global LauncherUsage
    key := LauncherUsageKey(name)
    if (key = "")
        return 0
    entry := LauncherUsage.Get(key, 0)
    if !IsObject(entry)
        return 0
    return LauncherUsageBoostFor(entry.count)
}

; 某个名称的用量统计 {n: 次数, last: 时刻}（无记录返回 {n:0, last:""}）。
; 供 Match.ahk 的 LauncherRankFrequent 排序用：过滤 n >= LAUNCHER_USAGE_MIN_COUNT，
; 同次数按 last 降序。这里只读本会话快照，不碰磁盘。
LauncherUsageStat(name) {
    global LauncherUsage
    key := LauncherUsageKey(name)
    entry := (key = "") ? 0 : LauncherUsage.Get(key, 0)
    if !IsObject(entry)
        return {n: 0, last: ""}
    return {n: entry.count, last: entry.last}
}

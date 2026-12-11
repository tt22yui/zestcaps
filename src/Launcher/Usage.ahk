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
; 空查询（首页「常用」段）另有一套排序：半衰期衰减的 own + Windows 系统用量先验，
;   见本文件的 LauncherUsageDecay 与 Match.ahk 的 LauncherRankHome。
; 依赖：Config.ahk（IsIntText / IniReadText）、DebugLog.ahk（函数，加载顺序见 Main.ahk）
; ==================================================================

; ----- 存储位置与打分参数（硬编码；路径基于 A_ScriptDir，不依赖工作目录）-----
LAUNCHER_USAGE_FILE          := A_ScriptDir "\Data\launcher_usage.ini"
LAUNCHER_USAGE_SECTION       := "Usage"
LAUNCHER_USAGE_COUNT_CAP     := 10     ; 次数封顶（再多也不给更多 boost，避免一次爆发刷满）
LAUNCHER_USAGE_COUNT_WEIGHT  := 3      ; 每次使用的加分
LAUNCHER_USAGE_BOOST_CAP     := 30     ; boost 上限（必须 ≤ 匹配档位的最小间距，见文件头）

; ----- 首页「常用」的排序参数（见 LauncherUsageDecay / Match.ahk 的 LauncherRankHome）-----
; 半衰期 10 天：两周不用 → 权重降到 ~0.38，三周 → ~0.23。
;   选 10 天而不是 Firefox 的 30 天：桌面启动器的「常用」是**当下**的工作面，
;   一个月前的习惯不该继续占 12 格里的位置；30 天更适合「历史记录」这种要长期可检索的列表。
LAUNCHER_HOME_HALF_LIFE_DAYS := 10
; 「真的用过」的下限：own < 0.05 ≈ 超过 4 个半衰期（≈6 周）没碰过 —— 视同没用过，
;   把位置让给先验，否则「半年点过一次」的应用会永远压着一堆没用过的候选（tier 是硬隔离）。
LAUNCHER_HOME_OWN_FLOOR      := 0.05
; 先验在**同一 tier 内**只做微调（0.2 个半衰期点击当量），不会影响 tier 归属
LAUNCHER_HOME_PRIOR_EPSILON  := 0.2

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
; 只按次数算：时间不参与 boost（同档位内的加权要稳定），只影响首页「常用」的排序
; （见 Match.ahk 的 LauncherRankHome 与 LauncherUsageDecay）。
LauncherUsageBoostFor(count) {
    return Min(Min(Max(count, 0), LAUNCHER_USAGE_COUNT_CAP) * LAUNCHER_USAGE_COUNT_WEIGHT
        , LAUNCHER_USAGE_BOOST_CAP)
}

; 首页「常用」的有效次数（纯函数）：次数按「距最后一次使用的天数」做半衰期衰减
;   own = n · 0.5^(Δ天 / 半衰期)
; 为什么用「n × 最后一次的时间」近似逐次衰减：落盘只存了次数与最后时刻（见文件头），
;   没有逐次时间戳。这个近似把全部次数当成发生在最后一次 —— 对「最近还在用」的应用略保守
;   （实际更近），对「很久没用」的应用略乐观，两个方向都不会改变 tier 归属（看的是量级）。
; last / now 为 14 位时刻串；非法时**不做衰减**（Δ=0），宁可保留用户的历史记录也不静默清零。
LauncherUsageDecay(n, last, now := "", halfLifeDays := 0) {
    global LAUNCHER_HOME_HALF_LIFE_DAYS
    if (n <= 0)
        return 0.0
    if (halfLifeDays <= 0)
        halfLifeDays := LAUNCHER_HOME_HALF_LIFE_DAYS
    if (now = "")
        now := A_Now
    days := 0.0
    ; ⚠️ DateDiff 对非法入参**不抛错**（实测空串返回 -2889 这种鬼值），先自己校验格式
    if (RegExMatch(now, "^\d{14}$") && RegExMatch(last, "^\d{14}$"))
        days := DateDiff(now, last, "Seconds") / 86400
    if (days < 0)
        days := 0.0
    return n * (0.5 ** (days / halfLifeDays))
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
; 供 Match.ahk 的 LauncherRankHome 排序（own = LauncherUsageDecay(n, last)）与
; 首页先验判定用。这里只读本会话快照，不碰磁盘。
LauncherUsageStat(name) {
    global LauncherUsage
    key := LauncherUsageKey(name)
    entry := (key = "") ? 0 : LauncherUsage.Get(key, 0)
    if !IsObject(entry)
        return {n: 0, last: ""}
    return {n: entry.count, last: entry.last}
}

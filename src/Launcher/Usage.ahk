; ==================================================================
; 启动器 —— 最近使用（frecency）存储
; 落盘：Data\launcher_usage.ini，段 [Usage]，每项「名称=次数|最后使用时刻」
;   - 名称做小写 + 去 ini 危险字符后作为键（与索引的去重口径一致）；
;   - 时刻用 A_Now 的 14 位写法（如 20261120213000），便于 DateDiff 直接算天数；
;   - 写盘只写「刚用过的那一项」，不做整段重写，避免并发/半截写坏其它记录。
; 打分（LauncherUsageBoostFor，纯函数）：
;   近 3 天 +20 / 近 14 天 +10；次数加分 Min(次数, 10) × 2；合计上限 +30。
;   为什么这么分：新鲜度决定「刚才用过的排最前」，次数决定「长期高频不被偶发使用顶掉」，
;   上限 30 保证 boost 永远不会压过匹配分（最近档 30 < 包含档 60 与顺序字母档 30 之上的量级），
;   即「匹配质量优先、使用习惯只做同档位内的加权」。
; 依赖：Config.ahk（IsIntText / IniReadText）、DebugLog.ahk（函数，加载顺序见 Main.ahk）
; ==================================================================

; ----- 存储位置与打分参数（硬编码；路径基于 A_ScriptDir，不依赖工作目录）-----
LAUNCHER_USAGE_FILE          := A_ScriptDir "\Data\launcher_usage.ini"
LAUNCHER_USAGE_SECTION       := "Usage"
LAUNCHER_USAGE_RECENT_DAYS   := 3      ; 「最近」窗口（天）
LAUNCHER_USAGE_MID_DAYS      := 14     ; 「较近」窗口（天）
LAUNCHER_USAGE_BOOST_RECENT  := 20     ; 最近窗口内的新鲜度加分
LAUNCHER_USAGE_BOOST_MID     := 10     ; 较近窗口内的新鲜度加分
LAUNCHER_USAGE_COUNT_CAP     := 10     ; 次数加分的封顶次数
LAUNCHER_USAGE_COUNT_WEIGHT  := 2      ; 每次使用的加分
LAUNCHER_USAGE_BOOST_CAP     := 30     ; boost 总分上限
LAUNCHER_USAGE_DAYS_UNKNOWN  := 9999   ; 时刻缺失/非法时按「很久以前」处理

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

; 距今天数：时刻非法或算不出来时返回 LAUNCHER_USAGE_DAYS_UNKNOWN；
; 记录时刻晚于现在（改过系统时间）按 0 天处理，即「刚用过」
LauncherUsageDaysSince(last, nowStamp) {
    if (last = "" || !RegExMatch(last, "^\d{14}$"))
        return LAUNCHER_USAGE_DAYS_UNKNOWN
    try {
        days := DateDiff(nowStamp, last, "Days")
    } catch {
        return LAUNCHER_USAGE_DAYS_UNKNOWN
    }
    return (days < 0) ? 0 : days
}

; 单项 boost 分数（纯函数，便于单测钉住档位与上限）
LauncherUsageBoostFor(count, last, nowStamp) {
    total := Min(Max(count, 0), LAUNCHER_USAGE_COUNT_CAP) * LAUNCHER_USAGE_COUNT_WEIGHT
    days := LauncherUsageDaysSince(last, nowStamp)
    if (days <= LAUNCHER_USAGE_RECENT_DAYS)
        total += LAUNCHER_USAGE_BOOST_RECENT
    else if (days <= LAUNCHER_USAGE_MID_DAYS)
        total += LAUNCHER_USAGE_BOOST_MID
    return Min(total, LAUNCHER_USAGE_BOOST_CAP)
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
    return LauncherUsageBoostFor(entry.count, entry.last, A_Now)
}

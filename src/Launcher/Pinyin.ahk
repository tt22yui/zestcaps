; ==================================================================
; 启动器 —— 中文拼音支持（首字母 + 全拼）
; 目标：让「微信」这类中文应用能用 wx（首字母）或 weixin（全拼）搜到；
;       纯英文应用完全不走这条路，行为与加拼音前一致。
; 分工：
;   PinyinData.ahk  纯数据（GB2312 常用字 6763 个，按音节分组，由 scripts\gen-pinyin-data.ps1 生成）
;   本文件          把数据整理成「汉字 → 音节」的查询表，并从名称派生出全拼 / 首字母
; include 顺序：本文件在前、PinyinData.ahk 在后（数据文件用顶层语句调用本文件的
;               LauncherPinyinGroup() 往 LauncherPinyinGroups 里追加，反过来会读不到变量）
; 设计取舍：
;   - 建表是**惰性**的：索引在首次打开启动器时才建（Launcher.ahk 的 LauncherOpen），
;     所以这份 6763 项的表也只在那一刻整理一次，不占启动耗时（DoNothing 的模块加载阶段零成本）；
;   - 只做「字符级」映射，不做多音字消歧（数据里每个字只留第一读音）：
;     启动器的目标是「打得出来就搜得到」，多音字取错读音只是少一个入口，不会误命中；
;   - 生僻字（不在 GB2312 表内）查不到读音，派生时**跳过该字**而不是整名放弃：
;     「鑫海办公」里若「鑫」不在表内，"海办公" 依然能贡献 haibangong / hbg。
; 依赖：无（本文件不读配置、不碰窗口，纯逻辑，可直接单测）
; ==================================================================

; ----- 拼音数据（由 PinyinData.ahk 的顶层 LauncherPinyinGroup() 调用填充；勿手工改）-----
LauncherPinyinGroups := []   ; 数组元素：{syllable: "wei", chars: "危威微…"}

; ----- 派生用的查询表（惰性构建，初始化必须早于任何顶层调用）-----
LauncherPinyinMap   := Map()   ; 汉字 → 无调音节（如 "微" → "wei"）
LauncherPinyinBuilt := false   ; 是否已把 LauncherPinyinGroups 整理成 LauncherPinyinMap

; 合法拼音查询串：全小写字母（拼音档位只对这个形状的查询生效）
LAUNCHER_PINYIN_QUERY_PATTERN := "^[a-z]+$"
; CJK 统一表意文字基本区：只有含这类字符的名称才值得算拼音
LAUNCHER_CJK_PATTERN := "[\x{4E00}-\x{9FFF}]"

; ------------------------------------------------------------------
; 数据装载
; ------------------------------------------------------------------

; 追加一个音节分组。仅供 PinyinData.ahk 的顶层语句调用（数据文件一行一个音节）。
LauncherPinyinGroup(syllable, chars) {
    global LauncherPinyinGroups
    LauncherPinyinGroups.Push({syllable: syllable, chars: chars})
}

; 惰性建表：首次调用把 6763 个字摊平成 Map(汉字 → 音节)，之后直接复用。
; 返回这张表（调用方拿局部变量查更快，省掉每次都进函数取全局）。
LauncherPinyinEnsure() {
    global LauncherPinyinGroups, LauncherPinyinMap, LauncherPinyinBuilt
    if LauncherPinyinBuilt
        return LauncherPinyinMap
    table := Map()
    for group in LauncherPinyinGroups {
        syllable := group.syllable
        ; 组内每个字都归到这个音节（数据文件已保证一字只出现一次）
        Loop Parse, group.chars
            table[A_LoopField] := syllable
    }
    LauncherPinyinMap := table
    LauncherPinyinBuilt := true
    return LauncherPinyinMap
}

; ------------------------------------------------------------------
; 查询
; ------------------------------------------------------------------

; 单个汉字的第一读音（无调、ü 写作 v）；非汉字或生僻字返回空串。
; 空串是正常结果（表内没有这个字），调用方按「无拼音」跳过即可，不抛错。
LauncherPinyinOf(char) {
    if (char = "")
        return ""
    return LauncherPinyinEnsure().Get(char, "")
}

; 文本里是否含汉字。纯英文名不必算拼音：既省时间，也保证英文条目行为完全不变。
LauncherHasCjk(text) {
    global LAUNCHER_CJK_PATTERN
    if (text = "")
        return false
    return RegExMatch(text, LAUNCHER_CJK_PATTERN) > 0
}

; 查询串是不是「纯小写字母」（拼音档位的启用条件）
LauncherIsPinyinQuery(query) {
    global LAUNCHER_PINYIN_QUERY_PATTERN
    if (query = "")
        return false
    return RegExMatch(query, LAUNCHER_PINYIN_QUERY_PATTERN) > 0
}

; ------------------------------------------------------------------
; 名称 → 拼音字段
; ------------------------------------------------------------------

; 从应用名派生「全拼」与「首字母」（输出参数 + 引用，见 lessons-learned「输出参数必须传引用」）。
;   纯中文：微信        → full=weixin        initials=wx
;   中英混排：Axure 原型 → full=axureyuanxing initials=ayx   （英文每词只取首字母进 initials）
;   规则：汉字取读音；ASCII 字母全拼追加小写、首字母取每个英文词的第一个字母；
;         空格 / 标点 / 数字一律忽略（并结束当前英文词）；生僻字跳过不影响其它字。
LauncherPinyinFields(name, &full, &initials) {
    full := ""
    initials := ""
    length := StrLen(name)
    if !length
        return
    ; 一次拿到表，逐字查 Map（比每次都进 LauncherPinyinOf 取全局快一倍以上）
    table := LauncherPinyinEnsure()
    inWord := false            ; 是否正处在一个英文词中间（决定要不要再收首字母）
    Loop length {
        char := SubStr(name, A_Index, 1)
        code := Ord(char)
        if (code >= 0x4E00 && code <= 0x9FFF) {
            syllable := table.Get(char, "")
            inWord := false    ; 汉字结束了前面那个英文词
            if (syllable = "")
                continue       ; 生僻字：跳过它，后面的字照常拼
            full .= syllable
            initials .= SubStr(syllable, 1, 1)
            continue
        }
        ; ⚠️ 别用 isUpper / isLower 当变量名：AHK 有同名内置函数，变量与函数共用命名空间
        ;    （/validate 的 #Warn All 会直接报「局部变量与全局变量同名」）
        if ((code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A)) {
            lower := StrLower(char)
            full .= lower
            if !inWord {
                initials .= lower
                inWord := true
            }
            continue
        }
        ; 空格 / 标点 / 数字 / 其它符号：忽略，同时视为英文词的边界
        inWord := false
    }
}

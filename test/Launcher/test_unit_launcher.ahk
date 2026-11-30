; ==================================================================
; 单元测试：Launcher 模块 —— 打分档位 / 取前 N / 常用（次数）加权 / 落位锚点 / UWP 清单解析 /
;           中文拼音（查表、全拼与首字母派生、拼音打分档位）
; 覆盖纯函数：
;   Match.ahk   —— LauncherScore、LauncherScoreText、LauncherScorePinyin、LauncherRank、LauncherRankFrequent
;   Pinyin.ahk  —— LauncherPinyinEnsure / PinyinOf / HasCjk / IsPinyinQuery / PinyinFields
;   Index.ahk   —— LauncherApplyPinyin / LauncherUwpParse / LauncherUwpStampOf / LauncherUwpFresh
;   Usage.ahk   —— LauncherUsageParseValue / ParseSection / BoostFor / Stat / Record / Load
;   Launcher.ahk —— LauncherParse（关键字解析：blank/file/cmd/url/text）/ LauncherPlaceFit（落位与
;                   可用高度上限）/ LauncherAnchorPointPure（落位锚点：前台窗口中心 / 光标兜底）/
;                   LauncherFlow 的行过滤与上界夹取 / LauncherItemsFromFiles（应用项兜底）/
;                   LauncherIconBitmap（图标位图：正好 px×px / 惰性缓存 / 取不到只降级）/
;                   LauncherLinkTargetOf + LauncherCanRevealTarget（右键「打开目标」的可用性）
; 单跑：AutoHotkey64 test\Launcher\test_unit_launcher.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; 判定：失败数 > 0 时退出码非 0；详细结果见 junit_unit_launcher.xml 与 stdout
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false                 ; 屏蔽日志写入，避免污染正式日志
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Launcher\Pinyin.ahk"     ; 必须先于 PinyinData.ahk（与 Launcher.ahk 的 include 顺序一致）
#Include "..\..\src\Launcher\PinyinData.ahk"
#Include "..\..\src\Launcher\Match.ahk"
#Include "..\..\src\Launcher\Index.ahk"
#Include "..\..\src\Launcher\Usage.ahk"
; LauncherParse（关键字解析）住在 Launcher.ahk 里；上面几个模块已被加载，这里重复 include 会被去重
#Include "..\..\src\Launcher\Launcher.ahk"

; 测试隔离：不扫盘、不写缓存、不联网（Launcher.ahk 的顶层 SetTimer 会在 5s 后调到这里）
LauncherFileAutoStart := false
LauncherUwpAutoRefresh := false
LauncherIndexAutoRefresh := false
LauncherEverythingEnabled := false
LauncherWebIconAutoRefresh := false          ; 引擎图标：单测绝不联网、绝不拉 PowerShell
LAUNCHER_FILE_CACHE := A_Temp "\_tmp_launcher_files_unit.txt"
LAUNCHER_WEBICON_DIR := A_Temp "\_tmp_launcher_icons_unit"   ; 也不许碰用户真实的 Data\launcher_icons

; 测试用的 usage 文件：指到临时目录，绝不碰用户真实的 Data\launcher_usage.ini
LAUNCHER_USAGE_FILE := A_Temp "\_tmp_launcher_usage_unit.ini"

; 测试用的 boost 表与 boost 函数
; ⚠️ 必须是具名函数 + global：箭头函数里读模块全局会被当成未赋值的局部变量
TestBoostTable := Map()
TestBoostOf(item) {
    global TestBoostTable
    return TestBoostTable.Get(item.name, 0)
}

; 测试用的用量表（名 → {n: 次数, last: 时刻}）与统计函数，供 LauncherRankFrequent 用。
; ⚠️ 返回的必须是**对象字面量**（LauncherRankFrequent 按 stat.n / stat.last 取字段，
;    对象字面量不支持 stat["n"]，见 lessons-learned）
TestStatTable := Map()
TestStatOf(item) {
    global TestStatTable
    if !TestStatTable.Has(item.name)
        return {n: 0, last: ""}
    return TestStatTable[item.name]
}

; 造一个假索引项（字段与 Index.ahk 真实产出保持一致：key / initials / pyFull / pyInitials）
; 拼音字段走 LauncherApplyPinyin（生产代码同一条路），避免测试自己另造一套口径
; kind 可指定（taskbar / desktop / quicklaunch / app）：首页「常用」的夹具需要 taskbar 种类
MakeFakeItem(name, kind := "app") {
    item := {name: name, path: "C:\fake\" name ".lnk", kind: kind}
    item.key := StrLower(name)
    item.initials := LauncherInitials(name)
    LauncherApplyPinyin(item)
    return item
}

class LauncherUnitTest {
    ; ---- 打分档位：100 完全相同 / 90 前缀 / 80 首字母串 / 75 词前缀 / 60 包含 / 30 顺序字母 / 0 不匹配 ----
    test_打分档位() {
        exact := MakeFakeItem("code")
        Yunit.Assert(LauncherScore("code", exact) = 100, "完全相同应为 100，实际 " LauncherScore("code", exact))
        prefix := MakeFakeItem("codeblocks")
        Yunit.Assert(LauncherScore("code", prefix) = 90, "前缀应为 90，实际 " LauncherScore("code", prefix))
        initials := MakeFakeItem("Visual Studio Code")
        Yunit.Assert(LauncherScore("vsc", initials) = 80, "首字母串应为 80，实际 " LauncherScore("vsc", initials))
        wordPrefix := MakeFakeItem("Visual Studio Code")
        Yunit.Assert(LauncherScore("studio", wordPrefix) = 75, "词前缀应为 75，实际 " LauncherScore("studio", wordPrefix))
        containsHit := MakeFakeItem("Visual Studio Code")
        Yunit.Assert(LauncherScore("isual", containsHit) = 60, "包含应为 60，实际 " LauncherScore("isual", containsHit))
        subsequence := MakeFakeItem("notepad")
        Yunit.Assert(LauncherScore("npd", subsequence) = 30, "顺序字母应为 30，实际 " LauncherScore("npd", subsequence))
        Yunit.Assert(LauncherScore("zzz", subsequence) = 0, "不匹配应为 0")
    }

    ; ---- 取前 N：结果条数不超过 limit，且按分数降序 ----
    test_rank_limit() {
        items := []
        Loop 30
            items.Push(MakeFakeItem(Format("app{:02}", A_Index)))
        limited := LauncherRank(items, "app", 5)
        Yunit.Assert(limited.Length = 5, "limit=5 应只返回 5 条，实际 " limited.Length)
        Yunit.Assert(LauncherRank(items, "app", 8).Length = 8, "limit=8 应返回 8 条")
        Yunit.Assert(LauncherRank(items, "zzz", 8).Length = 0, "无匹配应返回空数组")
        ; 分数确实降序：把结果换算回分数逐对比较
        ranked := LauncherRank(items, "app1", 8)
        Loop ranked.Length - 1 {
            cur := LauncherScore("app1", ranked[A_Index])
            nxt := LauncherScore("app1", ranked[A_Index + 1])
            Yunit.Assert(cur >= nxt, "结果应按分数降序（第 " A_Index " 名 " cur " < 第 " (A_Index + 1) " 名 " nxt "）")
        }
    }

    ; ---- boost 只做同档位加权：加分后能改序，但不该跨两个档位翻盘 ----
    test_boost排序() {
        global TestBoostTable
        lowUsed := MakeFakeItem("appalpha")      ; 名字更长，同分时应排后
        highUsed := MakeFakeItem("appbeta")
        TestBoostTable := Map("appalpha", 0, "appbeta", 30)
        ranked := LauncherRank([lowUsed, highUsed], "app", 8, TestBoostOf)
        Yunit.Assert(ranked.Length = 2, "两条都应命中")
        Yunit.Assert(ranked[1].name = "appbeta", "常用项应排第一，实际 " ranked[1].name)
        ; 百分档不会被 30 分 boost 的两档差距翻过去：100 分（无 boost）仍压过 90 分 + 30
        exact := MakeFakeItem("app")
        nearHit := MakeFakeItem("myappx")
        TestBoostTable := Map("myappx", 30)
        ranked2 := LauncherRank([nearHit, exact], "app", 8, TestBoostOf)
        Yunit.Assert(ranked2[1].name = "app", "完全匹配应仍排第一，实际 " ranked2[1].name)
    }

    ; ---- 空查询 = 常用：只收次数 ≥ 2 的项，次数降序 → 最近使用降序 → 索引原序 ----
    ; 用户口径：常用 = 用得多的（纯次数），不是「用得近的」；不做时间衰减。
    test_空查询常用() {
        global TestStatTable
        a := MakeFakeItem("WeChat")
        b := MakeFakeItem("Terminal")
        c := MakeFakeItem("Typora")
        d := MakeFakeItem("OnlyOnce")
        TestStatTable := Map(
            "WeChat", {n: 3, last: "20261120213000"},
            "Terminal", {n: 7, last: "20261101213000"},
            "Typora", {n: 3, last: "20261125213000"},
            "OnlyOnce", {n: 1, last: "20261126000000"})
        frequent := LauncherRankFrequent([a, b, c, d], 8, TestStatOf, LAUNCHER_USAGE_MIN_COUNT)
        Yunit.Assert(frequent.Length = 3, "只收次数 ≥ 2 的项（OnlyOnce 应被排除），实际 " frequent.Length)
        Yunit.Assert(frequent[1].name = "Terminal", "次数最多的应排第一，实际 " frequent[1].name)
        ; 同为 3 次时按最近一次使用降序：Typora(1125) 比 WeChat(1120) 更近
        Yunit.Assert(frequent[2].name = "Typora", "同次数应按最近使用降序，实际 " frequent[2].name)
        Yunit.Assert(frequent[3].name = "WeChat", "同次数里较旧的应排后，实际 " frequent[3].name)

        ; 次数与时刻都相同 → 索引原序（稳定，不因遍历顺序抖动）
        TestStatTable := Map(
            "WeChat", {n: 2, last: "20261120213000"},
            "Terminal", {n: 2, last: "20261120213000"},
            "Typora", {n: 2, last: "20261120213000"})
        stable := LauncherRankFrequent([a, b, c], 8, TestStatOf, LAUNCHER_USAGE_MIN_COUNT)
        Yunit.Assert(stable.Length = 3, "三项都应进常用，实际 " stable.Length)
        Yunit.Assert(stable[1].name = "WeChat" && stable[2].name = "Terminal" && stable[3].name = "Typora"
            , "同次数同时刻应保持索引原序，实际 " stable[1].name "/" stable[2].name "/" stable[3].name)

        ; 没有任何记录 → 空数组（空查询下不展示「全量列表」）
        TestStatTable := Map()
        Yunit.Assert(LauncherRankFrequent([a, b, c], 8, TestStatOf, LAUNCHER_USAGE_MIN_COUNT).Length = 0
            , "全部无记录时应返回空数组")
        ; 没有 statFn → 同样是空数组（与旧「没有 boostFn 返回空」的语义一致）
        Yunit.Assert(LauncherRankFrequent([a, b, c], 8, 0, LAUNCHER_USAGE_MIN_COUNT).Length = 0
            , "没有 statFn 时应返回空数组")
        ; limit 同样生效
        TestStatTable := Map(
            "WeChat", {n: 3, last: "20261120213000"},
            "Terminal", {n: 7, last: "20261101213000"},
            "Typora", {n: 3, last: "20261125213000"})
        Yunit.Assert(LauncherRankFrequent([a, b, c], 1, TestStatOf, LAUNCHER_USAGE_MIN_COUNT).Length = 1
            , "limit=1 应只返回 1 条")
        ; LauncherRank 传空查询时也要走「常用」（不静默退化成空列表）
        Yunit.Assert(LauncherRank([a, b, c], "", 8, 0, TestStatOf, LAUNCHER_USAGE_MIN_COUNT).Length = 3
            , "LauncherRank 空查询应走常用排序，实际 "
                . LauncherRank([a, b, c], "", 8, 0, TestStatOf, LAUNCHER_USAGE_MIN_COUNT).Length)
        TestStatTable := Map()
    }

    ; ---- usage 解析：格式化成对、非法段各自丢弃 ----
    test_usage解析() {
        entry := LauncherUsageParseValue("3|20261120213000")
        Yunit.Assert(entry.count = 3, "次数解析失败：" entry.count)
        Yunit.Assert(entry.last = "20261120213000", "时刻解析失败：" entry.last)
        bad := LauncherUsageParseValue("abc")
        Yunit.Assert(bad.count = 0 && bad.last = "", "非法值应回落到 0 / 空串")
        onlyCount := LauncherUsageParseValue("7")
        Yunit.Assert(onlyCount.count = 7 && onlyCount.last = "", "只有次数时时刻应为空")
        badStamp := LauncherUsageParseValue("7|2026")
        Yunit.Assert(badStamp.count = 7 && badStamp.last = "", "时刻形状不对应丢弃时刻")
        Yunit.Assert(LauncherUsageFormatValue(5, "20261120213000") = "5|20261120213000", "格式化输出不符")

        section := "微信=2|20261120213000`nTypora=1|20261119213000`n坏行没有等号`n; 注释行`n=无键"
        parsed := LauncherUsageParseSection(section)
        Yunit.Assert(parsed.Count = 2, "段解析应得 2 条，实际 " parsed.Count)
        Yunit.Assert(parsed.Has("微信"), "中文名应转小写后仍存在")
        Yunit.Assert(parsed["typora"].count = 1, "大小写归一化后应能取到 typora")
        ; ini 危险字符在键里被替换成空格（否则写进 ini 会破坏格式）
        Yunit.Assert(LauncherUsageKey("a=b;c") = "a b c", "危险字符替换失败：" LauncherUsageKey("a=b;c"))
    }

    ; ---- usage 加分：纯次数（次数封顶 10 × 权重 3，上限 30），不看时间 ----
    ; 签名只有次数：时间不参与打分（只在「常用」排序里做同次数的次序键，见 LauncherRankFrequent）
    test_usage加分() {
        Yunit.Assert(LauncherUsageBoostFor(0) = 0, "没用过应是 0")
        Yunit.Assert(LauncherUsageBoostFor(1) = 3, "1 次 = 3，实际 " LauncherUsageBoostFor(1))
        Yunit.Assert(LauncherUsageBoostFor(2) = 6, "2 次 = 6，实际 " LauncherUsageBoostFor(2))
        Yunit.Assert(LauncherUsageBoostFor(5) = 15, "5 次 = 15，实际 " LauncherUsageBoostFor(5))
        Yunit.Assert(LauncherUsageBoostFor(10) = 30, "10 次 = 30（正好封顶）")
        Yunit.Assert(LauncherUsageBoostFor(20) = 30, "次数加分封顶后仍受总上限约束")
        Yunit.Assert(LauncherUsageBoostFor(-3) = 0, "负数按 0 次处理")
        ; 记录里带着的时刻不参与打分：同一次数永远同一个分（这条钉住「不做时间衰减」）
        sameCount := LauncherUsageParseSection("Typora=4|20200101000000`n微信=4|20261120213000")
        Yunit.Assert(LauncherUsageBoostFor(sameCount["typora"].count)
            = LauncherUsageBoostFor(sameCount["微信"].count)
            , "同一次数（时刻相差多年）应得同一分数，实际 "
                . LauncherUsageBoostFor(sameCount["typora"].count) " vs "
                . LauncherUsageBoostFor(sameCount["微信"].count))
        Yunit.Assert(LAUNCHER_USAGE_MIN_COUNT = 2, "常用门槛应为 2 次，实际 " LAUNCHER_USAGE_MIN_COUNT)
    }

    ; ---- usage 统计：LauncherUsageStat 供「常用」排序用，只读内存快照 ----
    test_usage统计() {
        global LauncherUsage
        saved := LauncherUsage
        try {
            LauncherUsage := LauncherUsageParseSection(
                "Typora=3|20261120213000`n微信=1|20261121213000")
            stat := LauncherUsageStat("Typora")
            Yunit.Assert(stat.n = 3, "次数应为 3，实际 " stat.n)
            Yunit.Assert(stat.last = "20261120213000", "时刻不符：" stat.last)
            ; 名称归一化：大小写与 ini 危险字符都按 LauncherUsageKey 的口径
            Yunit.Assert(LauncherUsageStat("typora").n = 3, "小写名应能取到同一条记录")
            missing := LauncherUsageStat("没有这个应用")
            Yunit.Assert(missing.n = 0 && missing.last = "", "无记录应返回次数 0 与空时刻")
            Yunit.Assert(LauncherUsageStat("").n = 0, "空名应返回 0 次（不得抛错）")
        } finally {
            LauncherUsage := saved
        }
    }

    ; ---- 关键字解析：文件模式是「模式」，空输入也要判成 file ----
    ; 回归背景：早先 LauncherParse 把「空文本」判在文件模式之前，按空格进文件模式后
    ; text="" → 返回 blank → 界面与首页毫无区别、LauncherFileActive 也是 false（Esc 退化成关窗）
    test_Parse关键字解析() {
        global LauncherFileModeFlag, FileSearchEnabled
        savedFlag := LauncherFileModeFlag
        savedEnabled := FileSearchEnabled
        try {
            FileSearchEnabled := true

            ; 普通搜索态
            LauncherFileModeFlag := false
            blankEmpty := LauncherParse("")
            Yunit.Assert(blankEmpty["kind"] = "blank", "空串应为 blank，实际 " blankEmpty["kind"])
            Yunit.Assert(blankEmpty["q"] = "", "空串的 q 应为空")
            blankSpace := LauncherParse("   ")
            Yunit.Assert(blankSpace["kind"] = "blank", "纯空格应为 blank，实际 " blankSpace["kind"])
            cmdParsed := LauncherParse(">ping")
            Yunit.Assert(cmdParsed["kind"] = "cmd", "> 开头应为 cmd，实际 " cmdParsed["kind"])
            Yunit.Assert(cmdParsed["q"] = "ping", "命令应去掉前导 > 与空格，实际 [" cmdParsed["q"] "]")
            urlParsed := LauncherParse("github.com")
            Yunit.Assert(urlParsed["kind"] = "url", "裸域名应为 url，实际 " urlParsed["kind"])
            Yunit.Assert(urlParsed["url"] = "https://github.com", "裸域名应补 https，实际 " urlParsed["url"])
            textParsed := LauncherParse("报告")
            Yunit.Assert(textParsed["kind"] = "text", "中文关键词应为 text，实际 " textParsed["kind"])
            ; 回归：' 前缀曾有第二个文件模式入口（两套入口 = 两倍记忆成本），现已砍掉
            quotePlain := LauncherParse("'报告")
            Yunit.Assert(quotePlain["kind"] = "text", "' 前缀不应再进入文件模式，实际 " quotePlain["kind"])

            ; 文件模式：空输入仍是 file（编辑器内容为空，q 也应为空）
            LauncherFileModeFlag := true
            fileEmpty := LauncherParse("")
            Yunit.Assert(fileEmpty["kind"] = "file", "文件模式空输入应为 file，实际 " fileEmpty["kind"])
            Yunit.Assert(fileEmpty["q"] = "", "文件模式空输入的 q 应为空，实际 [" fileEmpty["q"] "]")
            fileText := LauncherParse("  报告  ")
            Yunit.Assert(fileText["kind"] = "file", "文件模式下有关键词仍应为 file，实际 " fileText["kind"])
            Yunit.Assert(fileText["q"] = "报告", "文件查询应去掉首尾空白，实际 [" fileText["q"] "]")
            ; 文件模式优先于命令前缀：整段都是文件查询，不能因为以 > 开头就去执行命令
            fileCmd := LauncherParse(">ping")
            Yunit.Assert(fileCmd["kind"] = "file", "文件模式下 > 开头也应是文件查询，实际 " fileCmd["kind"])
            ; 文件模式里 ' 就是普通字符（不再剥前缀）
            fileQuote := LauncherParse("'报告")
            Yunit.Assert(fileQuote["kind"] = "file" && fileQuote["q"] = "'报告"
                , "文件模式里 ' 应原样保留，实际 kind=" fileQuote["kind"] " q=[" fileQuote["q"] "]")

            ; 关掉「启用文件搜索」后，标记残留也不该生效（否则设置项与行为不符）
            FileSearchEnabled := false
            disabled := LauncherParse("")
            Yunit.Assert(disabled["kind"] = "blank", "文件搜索关闭时应退回 blank，实际 " disabled["kind"])
        } finally {
            ; 断言失败会抛异常中断本用例：全局状态必须无论如何都复原，否则会污染后续用例
            LauncherFileModeFlag := savedFlag
            FileSearchEnabled := savedEnabled
        }
    }

    ; ---- 落位与可用高度（纯几何，夹具硬编码）：主屏 + 偏移副屏两组 ----
    ; 期望值一律写字面量：在断言里用同一套公式再算一遍等于和实现同源，恒绿抓不到错。
    ; 纵向锚点是工作区高度的 30%（LAUNCHER_ANCHOR_Y_PCT）。
    ; 偏移副屏那组是唯一能抓「(wb-wt) 写成 wb」「漏除 wt/scale」两类错的用例 ——
    ; 主屏 wt=0 对这两类错完全免疫，而这次修的正是异缩放/偏移显示器场景。
    test_落位与可用高度() {
        ; ① 主屏 1366×728、125%：x = Round(683/1.25 - 380) = 166
        ;                    y = Round(728×0.30/1.25) = Round(174.72) = 175
        ;                    maxH = Floor(728/1.25) - 175 - 8 = 582 - 183 = 399
        p1 := LauncherPlaceFit(0, 0, 1366, 728, 1.25)
        Yunit.Assert(p1["x"] = 166, "主屏 x 应为 166（683/1.25−380），实际 " p1["x"])
        Yunit.Assert(p1["y"] = 175, "主屏 y 应为 175（728×0.30/1.25），实际 " p1["y"])
        Yunit.Assert(p1["maxH"] = 399, "主屏 maxH 应为 399（582−175−8），实际 " p1["maxH"])
        ; ② 偏移副屏（工作区在 y=1080、高仍 728）：y = Round(1080/1.25 + 174.72) = 1039
        ;                            maxH = Floor(1808/1.25) - 1039 - 8 = 1446 - 1047 = 399
        p2 := LauncherPlaceFit(0, 1080, 1366, 1808, 1.25)
        Yunit.Assert(p2["y"] = 1039, "偏移屏 y 应为 1039（864+174.72），实际 " p2["y"])
        Yunit.Assert(p2["maxH"] = 399, "偏移屏 maxH 应仍为 399（1446−1039−8），实际 " p2["maxH"])
        ; ③ 100% 缩放：同样的工作区，落位与上限翻倍（缩放真的参与了换算）
        ;    x = 683−380 = 303；y = Round(728×0.30) = Round(218.4) = 218；maxH = 728−218−8 = 502
        p3 := LauncherPlaceFit(0, 0, 1366, 728, 1.0)
        Yunit.Assert(p3["x"] = 303, "100% 下 x 应为 303（683−380），实际 " p3["x"])
        Yunit.Assert(p3["y"] = 218, "100% 下 y 应为 218（728×0.30），实际 " p3["y"])
        Yunit.Assert(p3["maxH"] = 502, "100% 下 maxH 应为 502（728−218−8），实际 " p3["maxH"])
    }

    ; ---- 落位锚点（纯函数）：前台窗口可用就用它的中心，否则退回光标 ----
    ; 多屏下「光标在 B 屏、正在看 A 屏」是常态，锚点取错就会把窗口开在另一块屏上，
    ; 而这条逻辑在真机上没法稳定复现（要两块屏 + 不同的缩放），只能靠纯函数钉住。
    test_落位锚点() {
        fg := LauncherAnchorPointPure(true, 2400, 700, 100, 200)
        Yunit.Assert(fg["x"] = 2400 && fg["y"] = 700
            , "前台窗口可用时应取窗口中心，实际 " fg["x"] "," fg["y"])
        cur := LauncherAnchorPointPure(false, 2400, 700, 100, 200)
        Yunit.Assert(cur["x"] = 100 && cur["y"] = 200
            , "前台窗口不可用时应退回光标，实际 " cur["x"] "," cur["y"])
        ; 前台坐标即使是负值（左侧副屏）也照用，不做额外夹取
        left := LauncherAnchorPointPure(true, -1200, 540, 0, 0)
        Yunit.Assert(left["x"] = -1200 && left["y"] = 540
            , "左侧副屏（负坐标）应原样使用，实际 " left["x"] "," left["y"])
    }

    ; ---- 流速布局：行过滤（主机制）+ 上界夹取（保险丝）----
    ; 夹具用两段**通用**网格（与首页无关，首页现在是单段「常用」）：
    ; 段标题只影响「有没有 26px 段头」，用假名即可，别借产品文案当夹具
    test_高度上限行过滤() {
        layout := LauncherLayout()
        ; 两段各 1 行 = 66 + (26+104) + 6 + (26+104) + 10 + 34 = 376
        ; ⚠️ Flow 的段是 Map（不是对象字面量）：用 {..} 会让 sec["title"] 抛 "no property named __Item"
        secs := [Map("type", "grid", "count", 6, "kind", "app", "title", "段一", "empty", 0)
            , Map("type", "grid", "count", 6, "kind", "app", "title", "段二", "empty", 0)]
        Yunit.Assert(LauncherFlow(layout, secs)["h"] = 376
            , "两段各 1 行应算出 376，实际 " LauncherFlow(layout, secs)["h"])
        Yunit.Assert(LauncherFlow(layout, secs, 0)["h"] = 376, "maxH=0 表示不限制，不应过滤")
        ; 注入 353（≈800×480 屏的可用高度）：第二段的第一行底 332 + bottomPad 10 + statusH 34
        ; = 376 > 353 → 该行放不下 → 整段丢弃（不留只有标题的空段），高度落到最小高度
        tight := LauncherFlow(layout, secs, 353)
        Yunit.Assert(tight["secs"].Length = 1
            , "放不下的段应整段丢弃，实际剩 " tight["secs"].Length " 段")
        Yunit.Assert(tight["h"] = layout["minH"]
            , "丢弃后内容只有 246（196 + 段间 6 + 留白 10 + 状态栏 34，被丢弃的段仍先加了 secGap），"
                . "应被最小高度夹到 " layout["minH"] "，实际 " tight["h"])

        ; bodyLimit 必须含 bottomPad（这道钉子已无法由首页几何咬住：首页现在是单段，
        ; 「两行 = 344」与「第二行底 300 ≤ bodyLimit」在 maxH ≥ 344 时等价）。
        ; 370：正确实现 bodyLimit = 370−34−10 = 326 < 332（第二段那行底）→ 整段丢弃 → h = 246 → minH；
        ;      漏掉 10px 留白的实现得 336 ≥ 332 → 保留 → h = 376 被夹到 370。终值差 120px。
        ; ⚠️ 246 而不是 240：被丢弃的段**先**执行了 y += secGap 才被 break，那 6px 留在 total 里
        ;    （见 Layout.ahk 的 LauncherFlow 注释）。这是既有行为，靠 minH 兜住，无可视影响。
        padCase := LauncherFlow(layout, secs, 370)
        Yunit.Assert(padCase["secs"].Length = 1
            , "maxH=370 时第二段应整段丢弃（bodyLimit 必须含 bottomPad），实际剩 "
                . padCase["secs"].Length " 段")
        Yunit.Assert(padCase["h"] = layout["minH"]
            , "丢弃第二段后高 246 < minH，应夹到 " layout["minH"]
                . "（若为 370，说明 bodyLimit 漏了 bottomPad），实际 " padCase["h"])

        ; B 分支（两个引擎磁贴并排 + 文件）：271 + 39n。引擎磁贴占一格 104（旧并排卡片只有 58，故整体高 46）；
        ;   2 个引擎并排仍只占 1 行，几何与只有 1 个引擎时完全一致。
        ;   maxH=320 → bodyLimit = 320 − 34 − 10 = 276：引擎磁贴那行底 196 ≤ 276 留下；
        ;   文件第 1 行底 228+38 = 266 ≤ 276 留下，第 2 行底 305 > 276 丢掉 ⇒ 只剩 1 行、h = 310
        bSecs := [Map("type", "grid", "title", "网页搜索", "kind", "web", "count", 2, "empty", 0)
            , Map("type", "list", "title", "文件", "kind", "file", "count", 10, "empty", 0)]
        bFit := LauncherFlow(layout, bSecs, 320)
        Yunit.Assert(bFit["secs"].Length = 2
            , "上限 320 时引擎段与文件段都应保留，实际 " bFit["secs"].Length)
        Yunit.Assert(bFit["secs"][1]["rows"].Length = 1
            , "两个引擎磁贴应排在同一行（仍只占 1 行），实际 " bFit["secs"][1]["rows"].Length " 行")
        Yunit.Assert(bFit["secs"][2]["rows"].Length = 1
            , "上限 320 时文件段应只剩 1 行，实际 " bFit["secs"][2]["rows"].Length)
        Yunit.Assert(bFit["h"] = 310, "上限 320 时窗口高应为 310（271+39×1），实际 " bFit["h"])
        ; 被丢掉的行不许留下痕迹：行数 × 行高 + 底部留白 + 状态栏不得越过上限
        lastRow := bFit["secs"][2]["rows"][1]
        Yunit.Assert(lastRow["y"] + lastRow["h"] + layout["bottomPad"] + layout["statusH"] <= 320
            , "最后一行底 + 留白 + 状态栏应落在上限内，实际 "
                . (lastRow["y"] + lastRow["h"] + layout["bottomPad"] + layout["statusH"]))

        ; 下限仍生效：内容很短时窗口不塌成一条
        shortSecs := [Map("type", "list", "count", 1, "kind", "file", "title", "", "empty", 0)]
        Yunit.Assert(LauncherFlow(layout, shortSecs)["h"] = layout["minH"]
            , "内容极短时应夹到最小高度 " layout["minH"] "，实际 " LauncherFlow(layout, shortSecs)["h"])
    }

    ; ---- 首页只有一段「常用」：任务栏固定项不再单独成段（用户口径：常驻去掉，只要常用）----
    ; 夹具直接把「次数|时刻」写进用量文件、再让会话快照重读一次：
    ; 走 LauncherUsageRecord 累加的话，次数只能靠循环堆、且同次数项只能靠 A_Now（秒级）定序，
    ; 跨秒就翻转 —— 断言会偶发红。这里次数互不相同，顺序与时间无关。
    test_首页只有常用一段() {
        global LauncherItems, LauncherUsage, LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION
        global LAUNCHER_GRID_MAX, LAUNCHER_IDLE_TEXT
        savedItems := LauncherItems
        savedUsage := LauncherUsage
        try {
            if FileExist(LAUNCHER_USAGE_FILE)
                FileDelete LAUNCHER_USAGE_FILE
            IniWrite LauncherUsageFormatValue(3, "20260101110000"), LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION, LauncherUsageKey("常用样例")
            IniWrite LauncherUsageFormatValue(2, "20260101120000"), LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION, LauncherUsageKey("任务栏样例")
            IniWrite LauncherUsageFormatValue(1, "20260101130000"), LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION, LauncherUsageKey("一次样例")
            LauncherUsage := LauncherUsageLoad()
            LauncherItems := [MakeFakeItem("任务栏样例", "taskbar")
                , MakeFakeItem("常用样例")
                , MakeFakeItem("一次样例")]

            blank := LauncherBlankBuild(LAUNCHER_GRID_MAX)
            Yunit.Assert(blank["secs"].Length = 1
                , "首页只应有 1 段（常驻段已去掉），实际 " blank["secs"].Length " 段")
            Yunit.Assert(blank["secs"][1]["title"] = "常用"
                , "首页唯一的一段应是「常用」，实际 [" blank["secs"][1]["title"] "]")
            Yunit.Assert(blank["secs"][1]["type"] = "grid" && blank["secs"][1]["kind"] = "app"
                , "常用段应是应用网格，实际 [" blank["secs"][1]["type"] "/" blank["secs"][1]["kind"] "]")
            Yunit.Assert(blank["items"].Length = blank["secs"].Length
                , "items 应与 secs 一一对应，实际 " blank["items"].Length " vs " blank["secs"].Length)
            ; 门槛：只开过 1 次的不进（常驻段没了，也不许因此放宽门槛）
            Yunit.Assert(blank["secs"][1]["count"] = 2
                , "常用只应收用过 ≥2 次的 2 项（一次样例只有 1 次），实际 " blank["secs"][1]["count"])
            Yunit.Assert(blank["items"][1].Length = 2, "常用段应带 2 项，实际 " blank["items"][1].Length)
            Yunit.Assert(blank["items"][1][1]["name"] = "常用样例"
                , "次数多（3 次）的应排第 1，实际 [" blank["items"][1][1]["name"] "]")
            ; 任务栏固定项靠「次数」进常用，不再靠 kind 直接占一段（Index.ahk 的 kind 口径没改）
            Yunit.Assert(blank["items"][1][2]["name"] = "任务栏样例"
                , "taskbar 种类应照旧计入次数并进常用（排第 2），实际 [" blank["items"][1][2]["name"] "]")
            Yunit.Assert(blank["items"][1][2]["kind"] = "taskbar"
                , "taskbar 项的 kind 不应被改写，实际 [" blank["items"][1][2]["kind"] "]")
            Yunit.Assert(!IsObject(blank["secs"][1]["empty"]), "有结果时不应带空态文案")
            ; 满额取 gridMax 条（不再「多取若干条用于去重」）
            capped := LauncherBlankBuild(1)
            Yunit.Assert(capped["secs"][1]["count"] = 1 && capped["items"][1].Length = 1
                , "gridMax=1 时应只取 1 项，实际 " capped["secs"][1]["count"])
            Yunit.Assert(capped["items"][1][1]["name"] = "常用样例"
                , "gridMax=1 时应取次数最多的那项，实际 [" capped["items"][1][1]["name"] "]")
            ; 空态：一点记录都没有时只有一段空「常用」
            LauncherUsage := Map()
            none := LauncherBlankBuild(LAUNCHER_GRID_MAX)
            Yunit.Assert(none["secs"].Length = 1 && none["secs"][1]["count"] = 0
                , "无记录时应仍是 1 段空「常用」，实际 " none["secs"].Length " 段、" none["secs"][1]["count"] " 项")
            Yunit.Assert(IsObject(none["secs"][1]["empty"])
                && none["secs"][1]["empty"]["t1"] = "还没有常用应用"
                && none["secs"][1]["empty"]["t2"] = LAUNCHER_IDLE_TEXT
                , "空态应给出「还没有常用应用」+ 门槛引导文案")
        } finally {
            LauncherItems := savedItems
            LauncherUsage := savedUsage
            if FileExist(LAUNCHER_USAGE_FILE)
                try FileDelete LAUNCHER_USAGE_FILE
        }
    }

    ; ---- C 分支：两个引擎磁贴并入「应用」网格（应用在前 + 两个引擎并排垫底，单段）----
    ;   为什么合并：引擎若单独成段，要多付一个段头 26 + 段间 6，1366×768@150%（maxH 331）
    ;   上两段要 376 装不下 → 引擎被整段过滤，「换引擎入口」在界面上消失。
    ;   这里钉四件事：① 只有 1 段且 kind=app；② 第 1 项永远是应用（默认回车不许变成搜索）；
    ;   ③ 末两格是并排的两个引擎、封顶只砍应用（12 项 = 10 应用 + 2 引擎）；
    ;   ④ 两行装不下时收成一行，但**两个引擎都必须在**（宁可少显示两个应用）。
    test_C分支引擎并入应用网格() {
        global LauncherItems, LauncherMaxH, LauncherActiveEngineId, LauncherView
        global LauncherResults, LauncherLastQuery, LAUNCHER_MIN_H
        savedItems := LauncherItems
        savedMaxH := LauncherMaxH
        savedEngine := LauncherActiveEngineId
        savedQuery := LauncherLastQuery
        try {
            LauncherActiveEngineId := "bing"
            fakeItems := []
            Loop 12
                fakeItems.Push(MakeFakeItem("合并样例" Format("{:02d}", A_Index)))
            LauncherItems := fakeItems

            ; ① 不限高：单段；总数按两行封顶 12 项（10 应用 + 2 引擎）；h = 344
            LauncherMaxH := 0
            LauncherLastQuery := ""
            LauncherBuildView("合并样例")
            secs := LauncherView["secs"]
            Yunit.Assert(secs.Length = 1
                , "C 分支只应有 1 段（引擎并入应用网格），实际 " secs.Length " 段")
            Yunit.Assert(secs[1]["type"] = "grid" && secs[1]["kind"] = "app"
                , "唯一一段应是应用网格（grid/app），实际 [" secs[1]["type"] "/" secs[1]["kind"] "]")
            Yunit.Assert(secs[1]["countText"] = "12 项"
                , "应用 12 项时总数应封顶在两行 12 项（10 应用 + 2 引擎），实际 ["
                    . secs[1]["countText"] "]")
            Yunit.Assert(LauncherResults.Length = 12
                , "结果条数应与段条数一致，实际 " LauncherResults.Length)
            Yunit.Assert(LauncherItemType(LauncherResults[1]) = "app"
                , "第一项必须是应用（默认选中它，回车不许变成搜索），实际 ["
                    . LauncherItemType(LauncherResults[1]) "]")
            Yunit.Assert(LauncherItemType(LauncherResults[LauncherResults.Length]) = "engine"
                , "最后一项必须是引擎磁贴（第二个引擎），实际 ["
                    . LauncherItemType(LauncherResults[LauncherResults.Length]) "]")
            Yunit.Assert(LauncherItemType(LauncherResults[LauncherResults.Length - 1]) = "engine"
                , "倒数第 2 项必须是引擎磁贴（默认引擎），实际 ["
                    . LauncherItemType(LauncherResults[LauncherResults.Length - 1]) "]")
            ; 封顶只砍应用：12 格 = 10 应用 + 2 引擎，故第 10 项仍是应用、第 11 项起才是引擎
            Yunit.Assert(LauncherItemType(LauncherResults[10]) = "app"
                , "封顶后第 10 项应仍是应用（只砍应用、不砍引擎），实际 ["
                    . LauncherItemType(LauncherResults[10]) "]")
            Yunit.Assert(LauncherItemType(LauncherResults[11]) = "engine"
                , "封顶后第 11 项就该是第一个引擎（12 格 = 10 应用 + 2 引擎），实际 ["
                    . LauncherItemType(LauncherResults[11]) "]")
            Yunit.Assert(LauncherView["h"] = 344, "两行网格应算出 344，实际 " LauncherView["h"])

            ; ② 1366×768@150% 的 maxH=331：两行（344）装不下 → 收成一行；两个引擎都必须在
            LauncherMaxH := 331
            LauncherBuildView("合并样例")
            secs := LauncherView["secs"]
            Yunit.Assert(secs.Length = 1, "收行后仍应是 1 段（不许整段消失），实际 " secs.Length " 段")
            Yunit.Assert(LauncherResults.Length = 6
                , "收成 1 行应是 4 应用 + 2 引擎共 6 项，实际 " LauncherResults.Length)
            Yunit.Assert(LauncherItemType(LauncherResults[1]) = "app"
                , "收行后第 1 项仍必须是应用，实际 [" LauncherItemType(LauncherResults[1]) "]")
            Yunit.Assert(LauncherItemType(LauncherResults[LauncherResults.Length]) = "engine"
                , "收行后第二个引擎仍必须可见，实际末项 ["
                    . LauncherItemType(LauncherResults[LauncherResults.Length]) "]")
            Yunit.Assert(LauncherItemType(LauncherResults[LauncherResults.Length - 1]) = "engine"
                , "收行后默认引擎仍必须可见（宁可少两个应用），实际倒数第 2 项 ["
                    . LauncherItemType(LauncherResults[LauncherResults.Length - 1]) "]")
            Yunit.Assert(LauncherView["h"] = LAUNCHER_MIN_H
                , "1 行内容 240 应被夹到最小高度 " LAUNCHER_MIN_H "，实际 " LauncherView["h"])
        } finally {
            LauncherItems := savedItems
            LauncherMaxH := savedMaxH
            LauncherActiveEngineId := savedEngine
            LauncherLastQuery := savedQuery
        }
    }

    ; ---- 下限不许反压上限：minH 也不能把窗口顶出工作区 ----
    ; 回归背景（本次 0.30 锚点改动把它从不可达变成可达）：800×480 的工作区在 125% 下
    ; 逻辑高只有 352，落位 y=106 → maxH=238 < minH=250。旧实现「total := minH」会把窗口
    ; 抬到 250，底边 106+250=356 > 352 —— 整条状态栏（「空格 搜文件」这个唯一入口）被压住。
    ; 0.30 锚点的危险区间是 L < 357（0.18 时代是 L < 305），800×480@125%/150%、
    ; 1024×600@175%、1280×720@200% 全在区间内，不是长尾。
    test_下限不越过上限() {
        layout := LauncherLayout()
        fit := LauncherPlaceFit(0, 0, 800, 440, 1.25)
        Yunit.Assert(fit["y"] = 106, "800×480@125% 的 y 应为 106（440×0.30/1.25），实际 " fit["y"])
        Yunit.Assert(fit["maxH"] = 238, "800×480@125% 的 maxH 应为 238（352−106−8），实际 " fit["maxH"])
        secs := [Map("type", "grid", "count", 6, "kind", "app", "title", "段一", "empty", 0)
            , Map("type", "grid", "count", 6, "kind", "app", "title", "段二", "empty", 0)]
        tight := LauncherFlow(layout, secs, 238)
        Yunit.Assert(tight["h"] = 238
            , "maxH=238 时窗口高应夹到 238（minH=250 不许反压），实际 " tight["h"])
        ; 不变式：留下的每一行都必须落在上限内（一行都放不下时整段丢弃，此式仍然成立）
        lastBottom := 0
        for sec in tight["secs"] {
            row := sec["rows"][sec["rows"].Length]
            lastBottom := Max(lastBottom, row["y"] + row["h"])
        }
        Yunit.Assert(lastBottom + layout["bottomPad"] + layout["statusH"] <= 238
            , "最后一行底 + 留白 + 状态栏应落在 238 内，实际 "
                . (lastBottom + layout["bottomPad"] + layout["statusH"]))
        ; 端到端：落位 y + 窗口高 不得越过工作区逻辑底（440/1.25 = 352）
        Yunit.Assert(fit["y"] + tight["h"] <= 352
            , "窗口底边不得越过工作区底 352，实际 " (fit["y"] + tight["h"]))
        ; 上限充裕时下限照旧生效（别把 minH 一起废掉）
        Yunit.Assert(LauncherFlow(layout, secs, 400)["h"] = 376
            , "上限充裕时不应夹取，实际 " LauncherFlow(layout, secs, 400)["h"])
        Yunit.Assert(LauncherFlow(layout, secs, 0)["h"] = 376
            , "maxH=0（不限）时也不应夹取，实际 " LauncherFlow(layout, secs, 0)["h"])
        shortSecs := [Map("type", "list", "count", 1, "kind", "file", "title", "", "empty", 0)]
        Yunit.Assert(LauncherFlow(layout, shortSecs)["h"] = layout["minH"]
            , "maxH=0 时内容极短仍应夹到 minH " layout["minH"] "，实际 "
                . LauncherFlow(layout, shortSecs)["h"])
        Yunit.Assert(LauncherFlow(layout, shortSecs, 600)["h"] = layout["minH"]
            , "maxH 宽裕时内容极短也应夹到 minH，实际 " LauncherFlow(layout, shortSecs, 600)["h"])
    }

    ; ---- 文件结果转换：应用项（没有 isDir）混进来时不许抛 ----
    test_文件结果转换容错() {
        mixed := LauncherItemsFromFiles([{name: "微信", path: A_Temp "\_tmp_launcher_mixed_微信.lnk", kind: "app"}
            , {name: "报告.pdf", path: A_Temp "\_tmp_launcher_mixed_报告.pdf", kind: "file", isDir: false}])
        Yunit.Assert(mixed.Length = 2, "应转换出 2 项，实际 " mixed.Length)
        Yunit.Assert(mixed[1]["kind"] = "app", "应用项 kind 应保持 app，实际 " mixed[1]["kind"])
        Yunit.Assert(mixed[1]["tag"] = "LNK", "应用项标签应取自扩展名，实际 " mixed[1]["tag"])
        Yunit.Assert(mixed[2]["kind"] = "file", "文件项 kind 应为 file，实际 " mixed[2]["kind"])
        Yunit.Assert(mixed[2]["tag"] = "PDF", "文件项标签应为 PDF，实际 " mixed[2]["tag"])
    }

    ; ---- 记录读写：次数累加、中文名可回读、非法名不写 ----
    test_usage记录读写() {
        global LAUNCHER_USAGE_FILE
        if FileExist(LAUNCHER_USAGE_FILE)
            try FileDelete(LAUNCHER_USAGE_FILE)
        Yunit.Assert(LauncherUsageRecord("Typora"), "第一次记录应成功")
        Yunit.Assert(LauncherUsageRecord("Typora"), "第二次记录应成功")
        Yunit.Assert(LauncherUsageRecord("微信"), "中文名记录应成功")
        loaded := LauncherUsageLoad()
        Yunit.Assert(loaded.Count = 2, "应有 2 条记录，实际 " loaded.Count)
        Yunit.Assert(loaded["typora"].count = 2, "Typora 次数应为 2，实际 " loaded["typora"].count)
        Yunit.Assert(StrLen(loaded["微信"].last) = 14, "最后使用时刻应为 14 位时间戳")
        Yunit.Assert(!LauncherUsageRecord("   "), "空名不应写入")
        if FileExist(LAUNCHER_USAGE_FILE)
            try FileDelete(LAUNCHER_USAGE_FILE)
    }

    ; ---- 手写项：回归「整段读取传空 Key 会抛错，导致 [LauncherApps] 永远不生效」----
    ; 该 bug 在原型阶段一直存在（异常被 try 吞掉、表现为「配了也不出现」），必须钉住
    ; ---- 索引来源：顺序即去重优先级（任务栏 > 桌面 > 快速启动 > 开始菜单）----
    ; 回归背景：原来只扫开始菜单，用户钉在任务栏 / 放在桌面的快捷方式根本搜不到；
    ; 扩源后如果顺序错了，桌面/任务栏上改过名的项会被开始菜单里的同名项盖掉
    test_索引来源顺序() {
        roots := LauncherAppSourceRoots()
        Yunit.Assert(roots.Length = 6, "应有 6 个来源目录，实际 " roots.Length)
        Yunit.Assert(roots[1].kind = "taskbar", "第一优先应是任务栏，实际 " roots[1].kind)
        Yunit.Assert(roots[2].kind = "desktop" && roots[3].kind = "desktop", "桌面（用户/公共）应排第二三")
        Yunit.Assert(roots[4].kind = "quicklaunch", "第四应是快速启动，实际 " roots[4].kind)
        Yunit.Assert(roots[5].kind = "app" && roots[6].kind = "app", "开始菜单应排最后两位")
        Yunit.Assert(!roots[4].recurse, "Quick Launch 根目录不该递归（它下面还有 User Pinned，扫了是重复）")
        ; 四类快捷方式来源都算「应用」：图标解析、ShellExecute 运行、计入使用次数（「常用」）都走同一分支
        for kind in ["app", "taskbar", "desktop", "quicklaunch"]
            Yunit.Assert(LauncherKindIsApp(kind), "应算作应用来源: " kind)
        for kind in ["manual", "uwp", "file", "url"]
            Yunit.Assert(!LauncherKindIsApp(kind), "不应算作应用来源: " kind)
    }

    ; ---- 扫描去重：先扫到的赢，后扫到的同名项整个丢弃 ----
    test_扫描去重按顺序() {
        dirA := A_Temp "\_tmp_launcher_src_a"
        dirB := A_Temp "\_tmp_launcher_src_b"
        try DirDelete(dirA, true)
        try DirDelete(dirB, true)
        DirCreate(dirA)
        DirCreate(dirB)
        try {
            for n in ["微信", "记事本"]
                FileAppend "", dirA "\" n ".lnk"
            for n in ["微信", "计算器"]
                FileAppend "", dirB "\" n ".lnk"

            items := []
            seen := Map()
            ; 先「桌面」后「开始菜单」：同名微信应保留桌面那份
            LauncherScanShortcuts(dirA, &items, seen, "desktop")
            LauncherScanShortcuts(dirB, &items, seen, "app")

            Yunit.Assert(items.Length = 3, "同名应合并，3 条不同名称，实际 " items.Length)
            winner := ""
            for it in items
                if (it.name = "微信")
                    winner := it
            Yunit.Assert(IsObject(winner) && InStr(winner.path, "_tmp_launcher_src_a")
                , "同名项应保留先扫到的桌面那份，实际 [" (IsObject(winner) ? winner.path : "") "]")
            Yunit.Assert(winner.kind = "desktop", "保留项的 kind 应是 desktop，实际 " winner.kind)
            ; 换顺序后结论反过来：说明「优先级」完全由调用顺序决定
            reversed := []
            seen2 := Map()
            LauncherScanShortcuts(dirB, &reversed, seen2, "app")
            LauncherScanShortcuts(dirA, &reversed, seen2, "desktop")
            for it in reversed
                if (it.name = "微信")
                    winner := it
            Yunit.Assert(InStr(winner.path, "_tmp_launcher_src_b")
                , "调用顺序反过来时应保留 b 目录那份，实际 [" winner.path "]")
        } finally {
            try DirDelete(dirA, true)
            try DirDelete(dirB, true)
        }
    }

    test_手写项解析() {
        global CONFIG_FILE
        original := CONFIG_FILE
        tempIni := A_Temp "\_tmp_launcher_config_unit.ini"
        if FileExist(tempIni)
            try FileDelete(tempIni)
        try {
            IniWrite "https://example.com", tempIni, "LauncherApps", "项目主页"
            IniWrite "\" A_WinDir "\System32\notepad.exe", tempIni, "LauncherApps", "记事本"
            CONFIG_FILE := tempIni
            items := []
            seen := Map()
            LauncherLoadManual(&items, seen)
            Yunit.Assert(items.Length = 2, "应读到 2 条手写项，实际 " items.Length)
            Yunit.Assert(items[1].kind = "manual", "手写项 kind 应为 manual")
            Yunit.Assert(seen.Has("项目主页"), "手写项应登记到去重集合（小写）")
            ; 与索引其它来源同名时只留先到者：已占用的名字不应重复加入
            items2 := []
            seen2 := Map("记事本", true)
            LauncherLoadManual(&items2, seen2)
            Yunit.Assert(items2.Length = 1, "已占用的名字应被跳过，实际 " items2.Length)
        } finally {
            CONFIG_FILE := original
            if FileExist(tempIni)
                try FileDelete(tempIni)
        }
    }

    ; ---- 顺序字母档（30）：相邻命中最多隔 3 个字符 ----
    ; 回归背景：不加间隔约束时，"geek" 会以 30 分命中
    ; "Git FAQs (Frequently Asked Questions)"（g…e…e…k 相隔二十多个字符），列表里只有它时非常误导
    test_顺序字母档限制间隔() {
        long := {name: "Git FAQs (Frequently Asked Questions)"
            , key: "git faqs (frequently asked questions)", initials: "gffaq"
            , path: "x", kind: "app", pyFull: "", pyInitials: ""}
        Yunit.Assert(LauncherScore("geek", long) = 0
            , "散落字母不应命中长名称，实际 " LauncherScore("geek", long))
        Yunit.Assert(LauncherScore("gfaq", long) = 30
            , "真正的缩写 gfaq 仍应命中 30 档，实际 " LauncherScore("gfaq", long))
        note := {name: "Notepad", key: "notepad", initials: "n"
            , path: "x", kind: "app", pyFull: "", pyInitials: ""}
        Yunit.Assert(LauncherScore("npd", note) = 30
            , "npd → notepad 应保留 30 档，实际 " LauncherScore("npd", note))
        Yunit.Assert(LauncherScore("ntpd", note) = 30
            , "ntpd → notepad 应保留 30 档，实际 " LauncherScore("ntpd", note))
    }

    ; ---- UWP 清单解析：首行时间戳、TSV、坏行跳过、同名去重 ----
    test_uwp清单解析() {
        text := "#20261120213000`n"
            . "计算器`tMicrosoft.WindowsCalculator_8wekyb3d8bbwe!App`n"
            . "终端`tMicrosoft.WindowsTerminal_8wekyb3d8bbwe!App`n"
            . "坏行没有制表符`n"
            . "`t只有AppID`n"
            . "计算器`t重复项应被去重`n"
        items := LauncherUwpParse(text)
        Yunit.Assert(items.Length = 2, "应解析出 2 条，实际 " items.Length)
        Yunit.Assert(items[1].name = "计算器", "第一项名称不符：" items[1].name)
        Yunit.Assert(items[1].appid = "Microsoft.WindowsCalculator_8wekyb3d8bbwe!App", "第一项 AppID 不符")
        Yunit.Assert(items[2].name = "终端", "第二项名称不符：" items[2].name)
        Yunit.Assert(LauncherUwpStampOf(text) = "20261120213000", "时间戳行解析失败")
        Yunit.Assert(LauncherUwpStampOf("计算器`tX!App") = "", "首行不是时间戳时应返回空串")
        Yunit.Assert(LauncherUwpParse("").Length = 0, "空文本应得空数组")
    }

    ; ---- UWP 清单只保留 shell:AppsFolder 能启动的条目 ----
    ; 回归背景：Get-StartApps 的 AppID 不全是 AUMID，开始菜单里的程序/网址会给成路径、URL、
    ; {CLSID}\... 形式。混进来会导致状态行标「UWP」但 Enter 直接失败（本机 337 条里有 227 条这种）
    test_uwp清单只保留可启动项() {
        text := "#20261123000000`n"
            . "计算器`tMicrosoft.WindowsCalculator_8wekyb3d8bbwe!App`n"
            . "Git Bash`tMicrosoft.AutoGenerated.{0FDD9C6B-656B-0F1F-AB08-B1CDBB7067B3}`n"
            . "Git FAQs`thttps://gitforwindows.org/faq`n"
            . "zgit`tD://Tools//zgit//zgit.exe`n"
            . "Git GUI`t{6D809377-6AF0-444B-8957-A3773F02200E}\Git\cmd\git-gui.exe`n"
        items := LauncherUwpParse(text)
        Yunit.Assert(items.Length = 2, "应只保留 2 条可启动项，实际 " items.Length)
        Yunit.Assert(items[1].name = "计算器", "第一项应为计算器，实际 " items[1].name)
        Yunit.Assert(items[2].name = "Git Bash", "第二项应为 Git Bash，实际 " items[2].name)
        Yunit.Assert(!LauncherUwpIsLaunchable("https://x/y"), "URL 不应算可启动")
        Yunit.Assert(!LauncherUwpIsLaunchable("D://a//b.exe"), "路径不应算可启动")
        Yunit.Assert(LauncherUwpIsLaunchable("Microsoft.AutoGenerated.{GUID}"), "AutoGenerated 应算可启动")
    }

    ; ---- 应用索引过期判定：从未构建 / 刚构建完 / TTL 超时 ----
    ; 回归背景：开始菜单里新增 .lnk 不会触发通知，索引只在首次打开时建一次，
    ; 于是「刚装完软件立刻搜」= 没有匹配项（实测 geek64.lnk 建好后 31 秒内搜不到）
    test_索引过期判定() {
        global LauncherIndexBuiltAt
        savedBuiltAt := LauncherIndexBuiltAt
        LauncherIndexBuiltAt := 0
        Yunit.Assert(LauncherIndexStale(), "从未构建过应判为过期")
        items := LauncherBuildIndex()
        Yunit.Assert(items.Length > 0, "开始菜单应至少索引到一项，实际 " items.Length)
        Yunit.Assert(!LauncherIndexStale(), "刚构建完且目录未变时不应判为过期")
        Yunit.Assert(LauncherIndexSignature() != "", "目录签名不应为空")
        LauncherIndexBuiltAt := savedBuiltAt
    }

    ; ---- UWP 缓存新鲜度：7 天内算新，缺失/非法/超期算过期 ----
    test_uwp缓存新鲜度() {
        Yunit.Assert(LauncherUwpFresh("20261120213000", "20261121000000", 7), "1 天内应算新鲜")
        Yunit.Assert(LauncherUwpFresh("20261120213000", "20261127000000", 7), "6 天多应算新鲜")
        Yunit.Assert(!LauncherUwpFresh("20261120213000", "20261205000000", 7), "14 天应算过期")
        Yunit.Assert(!LauncherUwpFresh("", "20261121000000", 7), "时间戳缺失应算过期")
        Yunit.Assert(!LauncherUwpFresh("2026", "20261121000000", 7), "时间戳非法应算过期")
        Yunit.Assert(LauncherUwpFresh("20261120213000", "20261119000000", 7), "时间戳在未来应按新鲜处理")
    }

    ; ---- 拼音查表：常用字读音正确、多音字取第一读音、表外字返回空串且不抛 ----
    test_拼音查表() {
        Yunit.Assert(LauncherPinyinOf("微") = "wei", "微应为 wei，实际 [" LauncherPinyinOf("微") "]")
        Yunit.Assert(LauncherPinyinOf("信") = "xin", "信应为 xin，实际 [" LauncherPinyinOf("信") "]")
        Yunit.Assert(LauncherPinyinOf("算") = "suan", "算应为 suan，实际 [" LauncherPinyinOf("算") "]")
        Yunit.Assert(LauncherPinyinOf("行") = "xing", "行应取第一读音 xing，实际 [" LauncherPinyinOf("行") "]")
        Yunit.Assert(LauncherPinyinOf("重") = "zhong", "重应取第一读音 zhong，实际 [" LauncherPinyinOf("重") "]")
        Yunit.Assert(LauncherPinyinOf("绿") = "lv", "ü 应写作 v（绿 → lv），实际 [" LauncherPinyinOf("绿") "]")
        ; 表外字 / 非汉字 / 空串一律空串，且绝不能抛（生僻字是常态，不是异常）
        Yunit.Assert(LauncherPinyinOf("丂") = "", "丂不在 GB2312 表内，应返回空串")
        Yunit.Assert(LauncherPinyinOf("A") = "", "非汉字应返回空串")
        Yunit.Assert(LauncherPinyinOf("") = "", "空串应返回空串")
        ; 表规模：GB2312 常用字 6763 个（数据文件由 scripts\gen-pinyin-data.ps1 生成）
        pinyinTable := LauncherPinyinEnsure()
        Yunit.Assert(pinyinTable.Count = 6763, "拼音表应有 6763 个字，实际 " pinyinTable.Count)
        Yunit.Assert(LauncherPinyinGroups.Length >= 390
            , "音节分组数异常（应 ≥390），实际 " LauncherPinyinGroups.Length)
        ; 汉字判定与「纯小写字母查询」判定
        Yunit.Assert(LauncherHasCjk("记事本 Test"), "含汉字的名称应判为 true")
        Yunit.Assert(!LauncherHasCjk("Visual Studio Code"), "纯英文名称应判为 false")
        Yunit.Assert(!LauncherHasCjk(""), "空串应判为 false")
        Yunit.Assert(LauncherIsPinyinQuery("wx"), "纯小写字母应判为拼音查询")
        Yunit.Assert(!LauncherIsPinyinQuery("w x"), "带空格不应判为拼音查询")
        Yunit.Assert(!LauncherIsPinyinQuery("WX"), "大写不应判为拼音查询")
        Yunit.Assert(!LauncherIsPinyinQuery("微信"), "汉字不应判为拼音查询")
        Yunit.Assert(!LauncherIsPinyinQuery(""), "空串不应判为拼音查询")
    }

    ; ---- 名称 → 全拼 / 首字母（含中英混排、生僻字与标点）----
    test_拼音字段() {
        pinyinFull := ""
        pinyinInitials := ""
        LauncherPinyinFields("微信", &pinyinFull, &pinyinInitials)
        Yunit.Assert(pinyinFull = "weixin", "微信全拼应为 weixin，实际 [" pinyinFull "]")
        Yunit.Assert(pinyinInitials = "wx", "微信首字母应为 wx，实际 [" pinyinInitials "]")

        LauncherPinyinFields("微信 开发版", &pinyinFull, &pinyinInitials)
        Yunit.Assert(pinyinFull = "weixinkaifaban", "全拼应忽略空格，实际 [" pinyinFull "]")
        Yunit.Assert(pinyinInitials = "wxkfb", "首字母应为 wxkfb，实际 [" pinyinInitials "]")

        ; 中英混排：英文全拼按小写追加，首字母只取每个英文词的第一个字母
        LauncherPinyinFields("Axure 原型", &pinyinFull, &pinyinInitials)
        Yunit.Assert(pinyinFull = "axureyuanxing", "混排全拼不符，实际 [" pinyinFull "]")
        Yunit.Assert(pinyinInitials = "ayx", "混排首字母不符，实际 [" pinyinInitials "]")

        ; 生僻字与标点被跳过，不影响其它字（丂 不在表内）
        LauncherPinyinFields("丂测试 (测试)", &pinyinFull, &pinyinInitials)
        Yunit.Assert(pinyinFull = "ceshiceshi", "生僻字/标点应被跳过，实际 [" pinyinFull "]")
        Yunit.Assert(pinyinInitials = "cscs", "首字母应跳过生僻字，实际 [" pinyinInitials "]")

        ; 纯英文名本函数也拼得出来，但生产路径（LauncherApplyPinyin）不会对它调用
        LauncherPinyinFields("Visual Studio Code", &pinyinFull, &pinyinInitials)
        Yunit.Assert(pinyinFull = "visualstudiocode", "英文全拼不符，实际 [" pinyinFull "]")
        Yunit.Assert(pinyinInitials = "vsc", "英文首字母应为 vsc，实际 [" pinyinInitials "]")

        ; 空名不应抛，两个输出参数都应是空串
        LauncherPinyinFields("", &pinyinFull, &pinyinInitials)
        Yunit.Assert(pinyinFull = "" && pinyinInitials = "", "空名应得两个空串")
    }

    ; ---- LauncherApplyPinyin：含汉字才算，纯英文条目 pyFull 留空（打分行为不变）----
    test_拼音字段挂载() {
        englishItem := MakeFakeItem("Visual Studio Code")
        Yunit.Assert(englishItem.pyFull = "", "纯英文条目 pyFull 应为空，实际 [" englishItem.pyFull "]")
        Yunit.Assert(englishItem.pyInitials = "", "纯英文条目 pyInitials 应为空")
        chineseItem := MakeFakeItem("微信")
        Yunit.Assert(chineseItem.pyFull = "weixin", "中文条目 pyFull 应为 weixin")
        Yunit.Assert(chineseItem.pyInitials = "wx", "中文条目 pyInitials 应为 wx")
    }

    ; ---- 拼音打分档位：92 全拼相等 / 88 全拼前缀 / 87 首字母相等 / 85 首字母前缀 / 50 全拼包含 ----
    test_拼音打分() {
        shortCn := MakeFakeItem("微信")        ; pyFull=weixin      pyInitials=wx
        longCn := MakeFakeItem("微信 测试")    ; pyFull=weixinceshi pyInitials=wxcs
        Yunit.Assert(LauncherScore("weixin", shortCn) = 92
            , "全拼完全相等应为 92，实际 " LauncherScore("weixin", shortCn))
        Yunit.Assert(LauncherScore("weix", shortCn) = 88
            , "全拼前缀应为 88，实际 " LauncherScore("weix", shortCn))
        Yunit.Assert(LauncherScore("wx", shortCn) = 87
            , "首字母完全相等应为 87，实际 " LauncherScore("wx", shortCn))
        Yunit.Assert(LauncherScore("wx", longCn) = 85
            , "首字母前缀应为 85，实际 " LauncherScore("wx", longCn))
        Yunit.Assert(LauncherScore("weixin", longCn) = 88
            , "全拼前缀也应为 88，实际 " LauncherScore("weixin", longCn))
        Yunit.Assert(LauncherScore("ixince", longCn) = 50
            , "全拼包含应为 50，实际 " LauncherScore("ixince", longCn))
        Yunit.Assert(LauncherScore("wechat", shortCn) = 0
            , "不相关查询不应命中中文条目，实际 " LauncherScore("wechat", shortCn))
        ; 文本档位照旧：直接打汉字仍是「完全相同 / 前缀」
        Yunit.Assert(LauncherScore("微信", shortCn) = 100
            , "汉字完全相同仍应为 100，实际 " LauncherScore("微信", shortCn))
        Yunit.Assert(LauncherScore("微信", longCn) = 90
            , "汉字前缀仍应为 90，实际 " LauncherScore("微信", longCn))

        ; 纯英文条目：拼音分恒为 0，文本档位一字不差
        englishItem := MakeFakeItem("Visual Studio Code")
        Yunit.Assert(LauncherScorePinyin("vsc", englishItem) = 0, "纯英文条目的拼音分应为 0")
        Yunit.Assert(LauncherScore("vsc", englishItem) = 80
            , "vsc 应仍为 80，实际 " LauncherScore("vsc", englishItem))
        Yunit.Assert(LauncherScore("studio", englishItem) = 75
            , "studio 应仍为 75，实际 " LauncherScore("studio", englishItem))
        Yunit.Assert(LauncherScore("isual", englishItem) = 60
            , "isual 应仍为 60，实际 " LauncherScore("isual", englishItem))

        ; 查询不是纯小写字母时，拼音档位完全不参与
        Yunit.Assert(LauncherScorePinyin("WX", shortCn) = 0, "大写查询不进拼音档位")
        Yunit.Assert(LauncherScorePinyin("wx ", shortCn) = 0, "带空格查询不进拼音档位")

        ; 端到端：wx 只命中中文条目，且排第一
        phrase := MakeFakeItem("Visual Studio Code")
        chineseItem := MakeFakeItem("微信")
        pinyinRanked := LauncherRank([phrase, chineseItem], "wx", 8)
        Yunit.Assert(pinyinRanked.Length = 1, "wx 应只命中中文条目，实际 " pinyinRanked.Length)
        Yunit.Assert(pinyinRanked[1].name = "微信", "wx 应命中微信，实际 " pinyinRanked[1].name)
    }

    ; ---- 回归：索引项只带一半拼音字段时不许抛异常（QA 实测过的潜伏缺陷）----
    ; 曾用 item.pyInitials 直接读，缺字段时抛
    ;   「This value of type "Object" has no property named "pyInitials"」，
    ; 而 LauncherScorePinyin 的注释承诺「历史索引项没带字段也不该抛错打断整次刷新」。
    ; 缺一半 ⇒ 该字段按空串看待 ⇒ 拼音不参与这一档匹配，绝不能把整次刷新打断。
    test_拼音字段缺失兜底() {
        ; ① 只有 pyFull：全拼档仍可用（前缀/相等），首字母档按空串跳过
        onlyFull := {name: "微信", path: "x", kind: "app", key: "微信", initials: "微信", pyFull: "weixin"}
        caught := ""
        wxCn := 0
        try {
            wxCn := LauncherScore("wx", onlyFull)
        } catch as err {
            caught := err.Message
        }
        Yunit.Assert(caught = "", "缺 pyInitials 不应抛异常，实际：" caught)
        Yunit.Assert(wxCn = 0, "缺 pyInitials 时首字母档不参与（wx 应为 0），实际 " wxCn)
        caught := ""
        fullCn := 0
        try {
            fullCn := LauncherScore("weixin", onlyFull)
        } catch as err {
            caught := err.Message
        }
        Yunit.Assert(caught = "", "缺 pyInitials 时全拼查询不应抛异常，实际：" caught)
        Yunit.Assert(fullCn = 92, "缺 pyInitials 不影响全拼档（weixin 应为 92），实际 " fullCn)
        caught := ""
        wxRanked := []
        try {
            wxRanked := LauncherRank([onlyFull], "wx", 8)
        } catch as err {
            caught := err.Message
        }
        Yunit.Assert(caught = "", "缺 pyInitials 时 LauncherRank 不应抛异常，实际：" caught)
        Yunit.Assert(wxRanked.Length = 0, "缺 pyInitials 时 wx 应得空结果，实际 " wxRanked.Length)

        ; ② 反向对照：只有 pyInitials 没有 pyFull —— pyFull 那条半边兜底必须继续成立
        onlyInitials := {name: "微信", path: "x", kind: "app", key: "微信", initials: "微信", pyInitials: "wx"}
        caught := ""
        initialsScore := -1
        try {
            initialsScore := LauncherScore("wx", onlyInitials)
        } catch as err {
            caught := err.Message
        }
        Yunit.Assert(caught = "", "缺 pyFull 不应抛异常，实际：" caught)
        Yunit.Assert(initialsScore = 0, "缺 pyFull 时拼音档整体不参与（wx 应为 0），实际 " initialsScore)
    }

    ; ---- 展示类别（type）：显式 type 优先，否则按 kind 派生 ----
    ;   引擎项是唯一的「两个字段各管一半」的现实用例：kind=web 决定启动/提权/常用口径，
    ;   type=engine 决定画成 app 同款磁贴、右键第一项写「搜索」、去吃 favicon 图标。
    ;   派生规则一旦写错（比如把 web 派生成 app），引擎就会进「常用」、右键出现「用管理员打开」。
    test_展示类别派生() {
        Yunit.Assert(LauncherKindToType("file") = "file", "file → file")
        Yunit.Assert(LauncherKindToType("cmd") = "cmd", "cmd → cmd")
        Yunit.Assert(LauncherKindToType("url") = "url", "url → url")
        Yunit.Assert(LauncherKindToType("web") = "engine", "web → engine")
        ; 其余启动通道（含任务栏 / 桌面 / 快速启动 / 手写 / UWP）在展示上都是 app
        for kind in ["app", "taskbar", "desktop", "quicklaunch", "manual", "uwp", ""]
            Yunit.Assert(LauncherKindToType(kind) = "app", "[" kind "] 应派生为 app")
        ; 显示项只有 kind 时走派生
        Yunit.Assert(LauncherItemType(Map("name", "x", "kind", "web")) = "engine"
            , "未显式给 type 的 web 项应派生为 engine")
        ; 显式 type 优先于 kind（引擎项就是这条）
        Yunit.Assert(LauncherItemType(Map("name", "x", "kind", "web", "type", "engine")) = "engine"
            , "显式 type 优先")
        ; 索引项是对象字面量（不是 Map）：两条读法都要认
        Yunit.Assert(LauncherItemType({name: "x", kind: "file"}) = "file"
            , "对象字面量（索引项）也应能派生")
        ; 空值不许抛（右键落在空白 / 单测传 0）
        Yunit.Assert(LauncherItemType(0) = "", "空项应返回空串")
    }

    ; ---- 引擎项字段契约：kind 保持 web、type 是 engine、path 指向 favicon 缓存 ----
    ;   两个引擎**各出一项**（并排显示，用户拍板的方案 3），且顺序 = 「默认引擎排最左」：
    ;   第一项恒为 LauncherEngineActive()，其余按引擎表顺序 —— Alt+1/2 的序号就是从这里来的。
    test_引擎项字段() {
        global LauncherActiveEngineId, LAUNCHER_WEBICON_DIR, LAUNCHER_PREFS_FILE
        savedEngine := LauncherActiveEngineId
        savedDir := LAUNCHER_WEBICON_DIR
        savedPrefs := LAUNCHER_PREFS_FILE
        tempPrefs := A_Temp "\_tmp_launcher_prefs_engine_unit.ini"
        try {
            LAUNCHER_WEBICON_DIR := A_Temp "\_tmp_launcher_icons_unit"
            LAUNCHER_PREFS_FILE := tempPrefs
            if FileExist(tempPrefs)
                FileDelete tempPrefs
            ; ① 偏好为空 → 默认引擎是引擎表第一家（Bing），它必须排第一
            LauncherActiveEngineId := ""
            engines := LauncherItemsFromEngines("报告")
            Yunit.Assert(engines.Length = 2, "两个引擎应各出一项，实际 " engines.Length)
            Yunit.Assert(engines[1]["name"] = "Bing"
                , "默认引擎应排第一（Bing），实际 [" engines[1]["name"] "]")
            Yunit.Assert(engines[2]["name"] = "Google"
                , "其余按引擎表顺序（Google），实际 [" engines[2]["name"] "]")
            engItem := engines[1]
            Yunit.Assert(engItem["kind"] = "web", "引擎项 kind 应保持 web（启动/提权/常用口径不变），实际 [" engItem["kind"] "]")
            Yunit.Assert(engItem["type"] = "engine", "引擎项 type 应为 engine，实际 [" engItem["type"] "]")
            Yunit.Assert(engItem["path"] = LAUNCHER_WEBICON_DIR "\bing.ico"
                , "path 应指向 favicon 缓存，实际 [" engItem["path"] "]")
            Yunit.Assert(engines[2]["path"] = LAUNCHER_WEBICON_DIR "\google.ico"
                , "第二项的 path 应指向 google.ico，实际 [" engines[2]["path"] "]")
            ; 键帽字段已退休：UI 上不再画 Alt+N 键帽（两个磁贴都在眼前，Alt+N 对应第 N 格）
            Yunit.Assert(engItem["alt"] = "", "引擎项不该再带键帽（alt 应为空），实际 [" engItem["alt"] "]")
            Yunit.Assert(engines[2]["alt"] = "", "第二项也不该带键帽，实际 [" engines[2]["alt"] "]")
            Yunit.Assert(!LauncherCanRunAsAdmin(engItem), "引擎项不支持「用管理员打开」")
            ; 两家的 url 必须各指向自己的搜索接口，且都带上当前关键词
            Yunit.Assert(InStr(engItem["url"], "bing.com/search?q=") > 0
                , "第一项 url 应指向 Bing 搜索接口，实际 " engItem["url"])
            Yunit.Assert(InStr(engines[2]["url"], "google.com/search?q=") > 0
                , "第二项 url 应指向 Google 搜索接口，实际 " engines[2]["url"])
            ; 缓存文件不存在时必须降级（0），不能抛错，也不能因为「kind=web」就走 UWP / 解析分支
            Yunit.Assert(LauncherIconBitmap(engItem, 40) = 0
                , "favicon 还没下载时应返回 0（绘制层退回品牌色块 + 首字母）")

            ; ② 换默认引擎 → 顺序跟着换：Google 排第一（Alt+1 就打中它）
            LauncherWebEngineSave("google", tempPrefs)
            LauncherActiveEngineId := ""
            engines2 := LauncherItemsFromEngines("报告")
            Yunit.Assert(engines2.Length = 2, "换引擎后仍应是 2 项，实际 " engines2.Length)
            Yunit.Assert(engines2[1]["name"] = "Google"
                , "新的默认引擎应排第一（Google），实际 [" engines2[1]["name"] "]")
            Yunit.Assert(engines2[2]["name"] = "Bing"
                , "剩下那家排第二（Bing），实际 [" engines2[2]["name"] "]")
            Yunit.Assert(InStr(engines2[1]["url"], "google.com/search?q=") > 0
                , "第一项的 url 应跟着换成 google，实际 " engines2[1]["url"])
            ; LauncherEnginesOrdered 就是「屏幕顺序」的唯一来源，两处必须一致
            ordered := LauncherEnginesOrdered()
            Yunit.Assert(ordered[1]["id"] = "google"
                , "LauncherEnginesOrdered 第 1 个应是新默认引擎 google，实际 [" ordered[1]["id"] "]")
            Yunit.Assert(ordered[2]["id"] = "bing"
                , "LauncherEnginesOrdered 第 2 个应是 bing，实际 [" ordered[2]["id"] "]")
        } finally {
            ; 复位：会话缓存 + 隔离的偏好文件都不留给后面的用例
            LauncherActiveEngineId := savedEngine
            LAUNCHER_WEBICON_DIR := savedDir
            LAUNCHER_PREFS_FILE := savedPrefs
            if FileExist(tempPrefs)
                try FileDelete tempPrefs
        }
    }

    ; ---- 图标位图契约（LauncherIconBitmap）：正好 px×px / 惰性缓存 / 取不到只降级 ----
    ;   为什么用 A_AhkPath 当夹具：它是当前解释器本身，任何机器上必然存在且必然带图标资源，
    ;   比 notepad.exe 这类「可能被精简系统拿掉」的路径稳。
    test_图标位图契约() {
        ; ① 正常项：返回正好 px×px 的位图（「不再二次放大」的硬约束）
        app := Map("kind", "app", "path", A_AhkPath, "name", "AutoHotkey")
        bmp := LauncherIconBitmap(app, 50)
        Yunit.Assert(bmp != 0, "解释器自身应能取到图标（50px）")
        if bmp {
            bmpW := 0
            bmpH := 0
            Gdip_GetImageDimensions(bmp, &bmpW, &bmpH)
            Yunit.Assert(bmpW = 50 && bmpH = 50, "图标位图应正好 50×50，实际 " bmpW "×" bmpH)
            ; ② 惰性缓存：同项同尺寸第二次调用返回同一个指针（不重新提取）
            again := LauncherIconBitmap(app, 50)
            Yunit.Assert(again = bmp, "同项同尺寸第二次调用应命中缓存（返回同一指针）")
            ; ③ 尺寸是缓存键的一部分：换尺寸必须重新生成一张不同尺寸的位图
            bmp28 := LauncherIconBitmap(app, 28)
            Yunit.Assert(bmp28 != 0 && bmp28 != bmp, "不同尺寸应各自缓存（28 ≠ 50）")
            if bmp28 {
                w28 := 0
                h28 := 0
                Gdip_GetImageDimensions(bmp28, &w28, &h28)
                Yunit.Assert(w28 = 28 && h28 = 28, "28px 位图应正好 28×28，实际 " w28 "×" h28)
            }
        }
        ; ④ 取不到图只能降级（返回 0），绝不抛错
        caught := ""
        missing := -1
        try missing := LauncherIconBitmap(Map("kind", "file", "path", "C:\__nope__\x.exe"), 50)
        catch as err {
            caught := err.Message
        }
        Yunit.Assert(caught = "", "不存在的路径不应抛异常，实际：" caught)
        Yunit.Assert(missing = 0, "不存在的路径应返回 0，实际 " missing)
        ; ⑤ cmd / 文件夹 / 空路径：本来就没有图标
        Yunit.Assert(LauncherIconBitmap(Map("kind", "cmd", "path", ">whoami"), 50) = 0, "cmd 项不该有图标")
        Yunit.Assert(LauncherIconBitmap(Map("kind", "file", "path", A_ScriptDir, "isDir", true), 50) = 0
            , "文件夹不该有图标")
        Yunit.Assert(LauncherIconBitmap(Map("kind", "app", "path", ""), 50) = 0, "空路径不该有图标")
        ; ⑥ 穿过「显示项 → src」这一层（真实结构：kind 与 path 分居两层）
        dispApp := LauncherDisplayItem("记事本", "", "app", "", "记", "", "", {name: "记事本", path: A_AhkPath, kind: "app"})
        Yunit.Assert(LauncherIconBitmap(dispApp, 50) != 0, "显示项（path 在 src 里）也应取到图标")
        ; 文件项正好相反：kind 在显示项（"file"）、src 的文件对象没有 kind —— 不能因此判成没图标
        dispFile := LauncherDisplayItem("AutoHotkey.exe", A_ScriptDir, "file", "", "EXE", "", ""
            , {name: "AutoHotkey.exe", path: A_AhkPath, isDir: false})
        dispFile["isDir"] := false
        Yunit.Assert(LauncherIconBitmap(dispFile, 50) != 0
            , "文件显示项（kind 在显示项、path 在 src）也应取到图标")
        ; ⑦ 释放后缓存清空（窗口关闭语义）：再取会重新生成
        LauncherIconCacheRelease()
        Yunit.Assert(LauncherIconBitmaps.Count = 0, "释放后缓存应为空，实际 " LauncherIconBitmaps.Count)
        bmpAfter := LauncherIconBitmap(app, 50)
        Yunit.Assert(bmpAfter != 0, "释放后重新取图应仍然可用")
    }

    ; ---- .lnk 应用项必须取到图标（任务栏/桌面/开始菜单里绝大多数应用项都是快捷方式）----
    ;   PrivateExtractIconsW 不跟随快捷方式（实测 .lnk 直喂 256/128/48/32 四档全 0，
    ;   而同一 .lnk 的 TargetPath 四档全中），所以这条路径只能靠「先解析 TargetPath 再取图」。
    ;   夹具用 A_AhkPath 现造一个 .lnk，与机器上装了什么无关。
    test_图标_快捷方式取图() {
        lnkPath := A_Temp "\_tmp_launcher_icon_unit.lnk"
        if FileExist(lnkPath)
            try FileDelete lnkPath
        lnkMade := false
        try {
            lnkShell := ComObject("WScript.Shell")
            lnkShot := lnkShell.CreateShortcut(lnkPath)
            lnkShot.TargetPath := A_AhkPath
            lnkShot.Save()
            lnkMade := FileExist(lnkPath) ? true : false
        } catch as err {
            lnkMade := false
        }
        Yunit.Assert(lnkMade, "前置：应能创建测试用 .lnk（" lnkPath "）")
        bmpLnk := LauncherIconBitmap(Map("kind", "app", "path", lnkPath, "name", "快捷方式"), 50)
        try FileDelete lnkPath
        Yunit.Assert(bmpLnk != 0
            , ".lnk 应用项应取到图标（必须先解析 TargetPath 再取图），实际 0 —— 图标会退化成色块")
        lnkW := 0
        lnkH := 0
        Gdip_GetImageDimensions(bmpLnk, &lnkW, &lnkH)
        Yunit.Assert(lnkW = 50 && lnkH = 50, ".lnk 取到的位图应正好 50×50，实际 " lnkW "×" lnkH)
    }

    ; ---- 关窗释放链路：LauncherPaintRelease（窗口关闭时调用）必须把图标缓存一起清掉 ----
    ;   钉的是 Paint.ahk 里那次 LauncherIconCacheRelease() 调用；注掉它必须变红，
    ;   否则缓存位图（及其 GDI+ 句柄）会跨会话泄漏。
    test_图标_关窗释放缓存() {
        app := Map("kind", "app", "path", A_AhkPath, "name", "AutoHotkey")
        Yunit.Assert(LauncherIconBitmap(app, 50) != 0, "前置：应能取到图标位图")
        Yunit.Assert(LauncherIconBitmaps.Count > 0, "前置：缓存里应有条目，实际 " LauncherIconBitmaps.Count)
        LauncherPaintRelease()
        Yunit.Assert(LauncherIconBitmaps.Count = 0
            , "关窗（LauncherPaintRelease）后图标缓存应清空，实际 " LauncherIconBitmaps.Count)
    }

    ; ---- 右键菜单：哪些项支持「用管理员打开」----
    ;   文件夹提权无意义（会另起一个 explorer 进程）、网址由浏览器承接、UWP 走 AppsFolder 激活，
    ;   这三类在菜单里置灰；.lnk / exe / 手写命令 / 普通文件走 ShellExecute runas。
    test_右键菜单_管理员启动可用性() {
        Yunit.Assert(LauncherCanRunAsAdmin(Map("kind", "app", "src", Map("path", "C:\\a.lnk"))), "应用（.lnk）应支持提权")
        Yunit.Assert(LauncherCanRunAsAdmin(Map("kind", "manual", "src", Map("path", "notepad.exe"))), "手写项应支持提权")
        Yunit.Assert(LauncherCanRunAsAdmin(Map("kind", "cmd", "src", Map("path", "ipconfig"))), "命令应支持提权")
        Yunit.Assert(LauncherCanRunAsAdmin(Map("kind", "file", "src", Map("path", "C:\\a.txt"))), "普通文件应支持提权")

        ; 文件夹：isDir 只存在于文件项上（src 是 FileIndex 造的对象字面量）
        Yunit.Assert(!LauncherCanRunAsAdmin(Map("kind", "file", "src", {path: "C:\\dir", isDir: true}))
            , "文件夹不应支持提权")
        Yunit.Assert(!LauncherCanRunAsAdmin(Map("kind", "url", "src", 0)), "网址不应支持提权")
        Yunit.Assert(!LauncherCanRunAsAdmin(Map("kind", "web", "src", "")), "网页搜索不应支持提权")
        Yunit.Assert(!LauncherCanRunAsAdmin(Map("kind", "uwp", "src", Map("path", "AUMID"))), "UWP 不应支持提权")
        ; 空值不能抛异常（右键落在空白处时菜单不该炸）
        Yunit.Assert(!LauncherCanRunAsAdmin(0), "空项应返回 false")
    }

    ; ---- 右键菜单「打开目标」：定位 .lnk 指向的目标程序；非 .lnk / 目标解析不到一律置灰 ----
    ;   与「打开目录」的分工：「打开目录」定位 .lnk 自身，「打开目标」定位它指向的 exe。
    ;   判据走路径后缀（不是 kind），所以手写项、文件结果里的 .lnk 也自然支持；
    ;   解析不到目标（目标为空 / 指向目录 / 目标不存在）必须**静默返回 ""**，
    ;   让菜单项自然置灰 —— 绝不能抛异常（右键会整个炸掉）。
    test_右键菜单_打开目标可用性() {
        lnkExe := A_Temp "\_tmp_launcher_target_unit.lnk"        ; 指向真实文件（解释器自身）
        lnkMissing := A_Temp "\_tmp_launcher_target_missing.lnk" ; 指向不存在的路径
        lnkDir := A_Temp "\_tmp_launcher_target_dir.lnk"         ; 指向目录
        for p in [lnkExe, lnkMissing, lnkDir]
            if FileExist(p)
                try FileDelete p
        try {
            ; 前置：FileCreateShortcut 允许 target 不存在，故三个快捷方式都建得出来
            FileCreateShortcut A_AhkPath, lnkExe, A_ScriptDir
            FileCreateShortcut A_Temp "\_tmp_launcher_no_such_target.exe", lnkMissing, A_ScriptDir
            FileCreateShortcut A_Temp, lnkDir, A_ScriptDir
            for p in [lnkExe, lnkMissing, lnkDir]
                Yunit.Assert(FileExist(p) ? true : false, "前置：应能创建测试用 .lnk（" p "）")

            ; ① 真 .lnk → 目标解析成功：path 挂在项上（单测/索引项形状）
            flat := {name: "x", path: lnkExe, kind: "app"}
            Yunit.Assert(LauncherCanRevealTarget(flat), "指向真实文件的 .lnk 应支持「打开目标」")
            Yunit.Assert(LauncherLinkTargetOf(flat) = A_AhkPath
                , ".lnk 应解析出解释器自身路径，实际 [" LauncherLinkTargetOf(flat) "]")
            ; ② 生产形状：展示项把 path 放在 src 里（LauncherDisplayItem 的结构）
            disp := LauncherDisplayItem("AutoHotkey", "", "app", "", "A", "", "", {name: "AutoHotkey", path: lnkExe, kind: "app"})
            Yunit.Assert(LauncherCanRevealTarget(disp), "展示项（path 在 src 里）也应支持「打开目标」")
            Yunit.Assert(LauncherLinkTargetOf(disp) = A_AhkPath
                , "展示项也应解析出同一个目标，实际 [" LauncherLinkTargetOf(disp) "]")

            ; ③ 目标不存在 → 降级为不可用（LauncherLinkTarget 的 FileExist 分支），且不抛
            Yunit.Assert(!LauncherCanRevealTarget({name: "x", path: lnkMissing, kind: "app"})
                , "目标不存在的 .lnk 应置灰")
            Yunit.Assert(LauncherLinkTargetOf({name: "x", path: lnkMissing, kind: "app"}) = ""
                , "目标不存在的 .lnk 应解析为空串")
            ; ④ 目标指向目录 → 同样不可用（DirExist 降级，否则会把目录当 exe 去 /select）
            Yunit.Assert(!LauncherCanRevealTarget({name: "x", path: lnkDir, kind: "app"})
                , "目标指向目录的 .lnk 应置灰")
            Yunit.Assert(LauncherLinkTargetOf({name: "x", path: lnkDir, kind: "app"}) = ""
                , "目标指向目录的 .lnk 应解析为空串")

            ; ⑤ 非 .lnk：exe / 网址 / UWP / 空路径 / 命令 → 全为假，且都不抛
            notLink := [{name: "exe", path: A_AhkPath, kind: "app"}
                , {name: "url", path: "https://a.b", kind: "manual"}
                , {name: "uwp", path: "", kind: "uwp"}
                , {name: "cmd", path: ">ipconfig", kind: "cmd"}
                , Map("kind", "web", "src", "报告")]
            for it in notLink {
                caught := ""
                revealed := true
                try {
                    revealed := LauncherCanRevealTarget(it)
                } catch as err {
                    caught := err.Message
                }
                Yunit.Assert(caught = "", "非 .lnk 项不应抛异常（" LauncherItemProp(it, "name") "），实际：" caught)
                ; 大小写也要认（.LNK 同样是快捷方式），但这里造的是非 .lnk，只断言不命中
                Yunit.Assert(!revealed, "非 .lnk 项不应支持「打开目标」：" LauncherItemProp(it, "name"))
            }
            ; ⑥ 后缀判据只认 .lnk：名字里带 lnk、或只有 "lnk" 三个字母都不算
            Yunit.Assert(LauncherLinkTargetOf({name: "x", path: "C:\a.lnk.txt", kind: "file"}) = ""
                , "以 .lnk.txt 结尾不应被当成快捷方式")
            Yunit.Assert(LauncherLinkTargetOf({name: "x", path: "lnk", kind: "file"}) = ""
                , "路径过短（< 4 字符）不应被当成快捷方式")
            ; ⑦ 空值不能抛（菜单在空白处调用时）
            Yunit.Assert(!LauncherCanRevealTarget(0), "空项应返回 false")
            Yunit.Assert(LauncherLinkTargetOf(0) = "", "空项应解析为空串")
        } finally {
            ; 按具体文件名逐个删除（不用通配），避免误删其它临时文件
            for p in [lnkExe, lnkMissing, lnkDir]
                if FileExist(p)
                    try FileDelete p
        }
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_launcher.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(LauncherUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

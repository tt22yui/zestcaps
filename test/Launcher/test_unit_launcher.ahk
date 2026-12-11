; ==================================================================
; 单元测试：Launcher 模块 —— 打分档位 / 取前 N / 常用（次数）加权 / 落位锚点 / UWP 清单解析 /
;           中文拼音（查表、全拼与首字母派生、拼音打分档位）
; 覆盖纯函数：
;   Match.ahk   —— LauncherScore、LauncherScoreText、LauncherScorePinyin、LauncherRank、LauncherRankHome
;   Pinyin.ahk  —— LauncherPinyinEnsure / PinyinOf / HasCjk / IsPinyinQuery / PinyinFields
;   Index.ahk   —— LauncherApplyPinyin / LauncherUwpParse / LauncherUwpStampOf / LauncherUwpFresh
;   Usage.ahk   —— LauncherUsageParseValue / ParseSection / BoostFor / Stat / Record / Load /
;                   LauncherUsageDecay（半衰期衰减，纯函数）
;   Prior.ahk   —— LauncherPriorTokens（注册表键 / 索引项 → token）/ LauncherPriorBuild（对数归一化）
;   Launcher.ahk —— LauncherParse（关键字解析：blank/file/cmd/url/text）/ LauncherPlaceFit（落位与
;                   可用高度上限）/ LauncherAnchorPointPure（落位锚点：光标位置 / 后备点）/
;                   LauncherFlow 的行过滤与上界夹取 /
;                   LauncherHomePick + LauncherHomeDefaults（默认清单补齐，只在不够格数时用）/
;                   LauncherIconBitmap（图标位图：正好 px×px / 惰性缓存 / 取不到只降级）/
;                   LauncherLinkTargetOf + LauncherCanRevealTarget（右键「打开目标」的可用性）/
;                   LauncherSourceLabel + LauncherUpdateStatus（设置项徽章与状态栏正文）/
;                   LauncherCanRunAsAdmin（设置项置灰）
;   设置项（控制面板 + Windows 设置页）：LauncherShellTargetKind 分流规则 /
;                   LauncherUwpIsLaunchable 与它同源（口径钉子）/ LauncherUwpParse 混装三类 /
;                   LauncherMergeShellCache 合并去重 / LauncherKindIsApp("setting") 为假
;   中文搜索别名（英文显示名的系统工具靠它支持中文查询）：LauncherAliasTable 表完整性 /
;                   LauncherApplyAlias 挂载与不挂载 / 大小写 / 别名扣 2 分的四个档位 /
;                   真名压过别名 / 别名不参与去重 / LauncherItemsFromApps 的副标题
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
LauncherUwpAutoRefresh := false
LauncherIndexAutoRefresh := false

; 测试用的 usage 文件：指到临时目录，绝不碰用户真实的 Data\launcher_usage.ini
LAUNCHER_USAGE_FILE := A_Temp "\_tmp_launcher_usage_unit.ini"

; 测试用的 boost 表与 boost 函数
; ⚠️ 必须是具名函数 + global：箭头函数里读模块全局会被当成未赋值的局部变量
TestBoostTable := Map()
TestBoostOf(item) {
    global TestBoostTable
    return TestBoostTable.Get(item.name, 0)
}

; 测试用的用量表（名 → {n: 次数, last: 时刻}）与统计函数，供 LauncherRankHome 用。
; ⚠️ 返回的必须是**对象字面量**（LauncherRankHome 按 stat.n / stat.last 取字段，
;    对象字面量不支持 stat["n"]，见 lessons-learned）
TestStatTable := Map()
TestStatOf(item) {
    global TestStatTable
    if !TestStatTable.Has(item.name)
        return {n: 0, last: ""}
    return TestStatTable[item.name]
}

; 测试用的先验表（名 → 0..1），替代生产里的 LauncherItemPrior（那张表要读注册表）
TestPriorTable := Map()
TestPriorOf(item) {
    global TestPriorTable
    return TestPriorTable.Get(item.name, 0.0)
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

; 造一个「走过生产别名链路」的索引项：MakeFakeItem（含拼音）+ LauncherApplyAlias
; ⚠️ 刻意不改 MakeFakeItem 本身：既有 44 条断言用的都是「没有别名」的项，
;    给夹具统一挂别名等于把那些断言的对照条件换掉（它们钉的正是「无别名时行为不变」）。
MakeAliasedItem(name, kind := "app") {
    item := MakeFakeItem(name, kind)
    LauncherApplyAlias(item)
    return item
}

; 在数组里按显示名（大小写不敏感）找一项；找不到返回 0（调用方用 IsObject 判断）
QaFindByName(items, name) {
    for item in items
        if (StrLower(item.name) = StrLower(name))
            return item
    return 0
}

; 用例里的「跳过」备注：Yunit 通过时不回显失败信息，所以跳过原因单独打到 stdout
QaNote(text) {
    try FileAppend("NOTE: " text "`n", "*")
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

    ; ---- 首页常用：三档（真实用过的 → 系统先验 → 不参与），先验只补空位 ----
    ;   ① tier 1 = own ≥ floor：按 own + ε·先验 降序 → 最近使用降序 → 索引原序；
    ;   ② tier 0 = 没用过但系统里有记录：按先验降序（冷启动铺满 12 格靠它）；
    ;   ③ 既没用过、也没有先验 → 不参与（空位留给默认清单，见 LauncherHomePick）
    ;   own = n · 0.5^(距今天数 / 半衰期)，半衰期默认 10 天（LAUNCHER_HOME_HALF_LIFE_DAYS）
    test_首页常用排序() {
        global TestStatTable, TestPriorTable
        opts := Map("now", "20261211120000", "halfLife", 10, "floor", 0.05, "epsilon", 0.2)
        a := MakeFakeItem("WeChat")
        b := MakeFakeItem("Terminal")
        c := MakeFakeItem("Typora")
        d := MakeFakeItem("NeverUsed")
        TestStatTable := Map(
            "WeChat", {n: 3, last: "20261211120000"},     ; 刚用过 → own ≈ 3.0
            "Terminal", {n: 7, last: "20261121120000"},   ; 20 天前 → 7 × 0.25 = 1.75
            "Typora", {n: 3, last: "20261210120000"},     ; 1 天前 → 3 × 0.933 ≈ 2.80
            "NeverUsed", {n: 0, last: ""})
        TestPriorTable := Map("NeverUsed", 1.0)           ; 系统里很常用，但本程序没用过
        ranked := LauncherRankHome([a, b, c, d], 8, TestStatOf, TestPriorOf, opts)
        Yunit.Assert(ranked.Length = 4, "四项都应参与（NeverUsed 有先验），实际 " ranked.Length)
        Yunit.Assert(ranked[1].name = "WeChat", "刚用过的应排第一，实际 " ranked[1].name)
        Yunit.Assert(ranked[2].name = "Typora", "1 天前的 3 次应排第二（≈2.80），实际 " ranked[2].name)
        ; 7 次但 20 天前 → 1.75，被 1 天前的 3 次反超：这就是「半衰期」的意义（纯次数会排反）
        Yunit.Assert(ranked[3].name = "Terminal", "20 天前的 7 次应排第三（≈1.75），实际 " ranked[3].name)
        Yunit.Assert(ranked[4].name = "NeverUsed"
            , "先验再高也排在真实用过的项之后（tier 硬隔离），实际 " ranked[4].name)

        ; 先验降序：同为 tier 0 时先验高的在前
        TestStatTable := Map()
        TestPriorTable := Map("NeverUsed", 0.3, "WeChat", 0.9, "Typora", 0.0)
        priorOnly := LauncherRankHome([a, d], 8, TestStatOf, TestPriorOf, opts)
        Yunit.Assert(priorOnly.Length = 2, "有先验的两项都应参与，实际 " priorOnly.Length)
        Yunit.Assert(priorOnly[1].name = "WeChat", "先验 0.9 应排前，实际 " priorOnly[1].name)

        ; 既没用过、也没先验 → 不参与（否则首页会摊上「随机 12 个装了没碰过的应用」）
        TestPriorTable := Map()
        Yunit.Assert(LauncherRankHome([a, d], 8, TestStatOf, TestPriorOf, opts).Length = 0
            , "全部无记录且无先验时应返回空数组")

        ; 久到不算「用过」：120 天前的 50 次 → own = 50 × 2^-12 ≈ 0.012 < floor → 与先验一起判
        old := MakeFakeItem("OldApp")
        TestStatTable := Map("OldApp", {n: 50, last: "20260813120000"})
        Yunit.Assert(LauncherRankHome([old], 8, TestStatOf, TestPriorOf, opts).Length = 0
            , "≈4 个半衰期以前的记录应视同没用过（own < floor）")
        TestPriorTable := Map("OldApp", 0.5)
        Yunit.Assert(LauncherRankHome([old], 8, TestStatOf, TestPriorOf, opts).Length = 1
            , "同样久但系统里有记录时，应作为先验项参与")

        ; 次数与时刻都相同 → 索引原序（稳定，不因遍历顺序抖动）
        TestStatTable := Map(
            "WeChat", {n: 2, last: "20261211120000"},
            "Terminal", {n: 2, last: "20261211120000"},
            "Typora", {n: 2, last: "20261211120000"})
        TestPriorTable := Map()
        stable := LauncherRankHome([a, b, c], 8, TestStatOf, TestPriorOf, opts)
        Yunit.Assert(stable[1].name = "WeChat" && stable[2].name = "Terminal" && stable[3].name = "Typora"
            , "同分同时刻应保持索引原序，实际 " stable[1].name "/" stable[2].name "/" stable[3].name)

        ; limit 生效；没有 statFn → 空数组（空查询下不展示无意义的全量列表）
        Yunit.Assert(LauncherRankHome([a, b, c], 1, TestStatOf, TestPriorOf, opts).Length = 1
            , "limit=1 应只返回 1 条")
        Yunit.Assert(LauncherRankHome([a, b, c], 8, 0).Length = 0
            , "没有 statFn 时应返回空数组")
        ; LauncherRank 传空查询时也要走首页常用（不静默退化成空列表）
        Yunit.Assert(LauncherRank([a, b, c], "", 8, 0, TestStatOf).Length = 3
            , "LauncherRank 空查询应走首页常用排序，实际 "
                . LauncherRank([a, b, c], "", 8, 0, TestStatOf).Length)
        TestStatTable := Map()
        TestPriorTable := Map()
    }

    ; ---- 半衰期衰减：纯函数，参数化 now 钉死数值 ----
    test_衰减计算() {
        Yunit.Assert(LauncherUsageDecay(4, "20261211120000", "20261211120000", 10) = 4
            , "0 天应不衰减，实际 " LauncherUsageDecay(4, "20261211120000", "20261211120000", 10))
        Yunit.Assert(Abs(LauncherUsageDecay(4, "20261201120000", "20261211120000", 10) - 2) < 1e-9
            , "10 天应正好减半，实际 " LauncherUsageDecay(4, "20261201120000", "20261211120000", 10))
        Yunit.Assert(Abs(LauncherUsageDecay(8, "20261121120000", "20261211120000", 10) - 2) < 1e-9
            , "20 天应剩 1/4，实际 " LauncherUsageDecay(8, "20261121120000", "20261211120000", 10))
        Yunit.Assert(LauncherUsageDecay(0, "20261211120000", "20261211120000", 10) = 0
            , "0 次应是 0")
        ; 非法时刻**不衰减**：宁可保留用户的历史记录，也不静默清零
        Yunit.Assert(LauncherUsageDecay(3, "", "20261211120000", 10) = 3
            , "时刻非法时应原样返回次数，实际 " LauncherUsageDecay(3, "", "20261211120000", 10))
        ; 未来时刻（时钟回拨 / 时区问题）按 0 天处理，不放大
        Yunit.Assert(LauncherUsageDecay(3, "20261220120000", "20261211120000", 10) = 3
            , "未来时刻应按 0 天处理，实际 " LauncherUsageDecay(3, "20261220120000", "20261211120000", 10))
    }

    ; ---- 先验 token 归一化：注册表键与索引项各自生成 token，求交集 ----
    test_先验token归一化() {
        path := LauncherPriorTokens("D:\APP\Everything\Everything.exe")
        Yunit.Assert(path.Has("everything"), "exe 裸文件名应作为 token")
        Yunit.Assert(path.Has("everything.exe"), "带扩展名的文件名也应作为 token")
        ; 回归：紧凑名只给「包名形状」用。若路径也加紧凑名，Notepad--.exe 会退化成
        ;   notepad，把 Notepad 的次数错算到另一个应用头上（实测踩过）
        minus := LauncherPriorTokens("D:\APP\Notepad\Notepad--.exe")
        Yunit.Assert(minus.Has("notepad--"), "Notepad-- 的裸名应存在")
        Yunit.Assert(!minus.Has("notepad"), "路径形状不得退化成 notepad")
        pkg := LauncherPriorTokens("Microsoft.VisualStudioCode")
        Yunit.Assert(pkg.Has("visualstudiocode"), "包名应紧凑成 visualstudiocode")
        aumid := LauncherPriorTokens("Microsoft.WindowsTerminal_8wekyb3d8bbwe!App")
        Yunit.Assert(aumid.Has("terminal"), "去发布者词与包哈希后应剩 terminal")
        ; Windows 自带的 UWP 全是「微软前缀 + CamelCase」这种粘连形状，不切词就删不掉 windows，
        ;   紧凑名会变成 windowscalculator，永远对不上显示名 Calculator
        calc := LauncherPriorTokens("Microsoft.WindowsCalculator_8wekyb3d8bbwe!App")
        Yunit.Assert(calc.Has("calculator"), "WindowsCalculator 应紧凑成 calculator")
        Yunit.Assert(LauncherPriorCompact("com.electron.Feishu") = "feishu"
            , "紧凑名应去掉 com/electron，实际 " LauncherPriorCompact("com.electron.Feishu"))
        ; 索引项一侧：显示名 / 别名都要能生成同样的紧凑名
        item := MakeFakeItem("Visual Studio Code")
        itemToks := LauncherPriorItemTokens(item)
        Yunit.Assert(itemToks.Has("visualstudiocode"), "显示名应紧凑成 visualstudiocode")
        ; 无空格的名字也要能切词（否则对上包名侧的 calculator / terminal 全靠运气）
        glued := LauncherPriorItemTokens(MakeFakeItem("WindowsTerminal"))
        Yunit.Assert(glued.Has("terminal"), "粘连名字应切出 terminal")
        ; UWP 项的 path 是 AUMID，与注册表键同形，必须复用同一套归一化
        uwp := MakeFakeItem("计算器")
        uwp.path := "Microsoft.WindowsCalculator_8wekyb3d8bbwe!App"
        Yunit.Assert(LauncherPriorItemTokens(uwp).Has("calculator")
            , "UWP 项的 path 应按 AUMID 归一化")
    }

    ; ---- 先验建表：注入假计数，对数归一化到 0..1 ----
    test_先验建表() {
        items := [MakeFakeItem("Visual Studio Code"), MakeFakeItem("Notepad"), MakeFakeItem("Unknown")]
        counts := {counts: Map("visualstudiocode", 200.0, "notepad", 25.0), max: 200.0}
        prior := LauncherPriorBuild(items, counts)
        Yunit.Assert(prior.Count = 2, "应只有 2 项对上，实际 " prior.Count)
        Yunit.Assert(Abs(prior["visual studio code"] - 1) < 1e-9
            , "最大计数项应为 1，实际 " prior["visual studio code"])
        ; 25/200 经对数压缩 = Ln26/Ln201 ≈ 0.6144（线性归一的话是 0.125，
        ;   对数把长尾头部压平，才不至于「只有第一名有分」）
        Yunit.Assert(Abs(prior["notepad"] - 0.6144) < 1e-3
            , "Ln(1+25)/Ln(1+200) 应≈0.6144，实际 " prior["notepad"])
        Yunit.Assert(!prior.Has("unknown"), "对不上的项不应进表")
        ; 空计数（注册表读失败 / 全为 0）→ 空表，不抛错
        Yunit.Assert(LauncherPriorBuild(items, {counts: Map(), max: 0}).Count = 0
            , "没有计数时应返回空表")
    }

    ; ---- 默认清单补齐：只有「先验 + 历史」都不够格数时才用 ----
    test_默认清单补齐() {
        global LauncherUsage, LauncherPriorMap, TestStatTable
        savedUsage := LauncherUsage
        savedPrior := LauncherPriorMap
        savedStat := TestStatTable
        try {
            LauncherUsage := Map()
            LauncherPriorMap := Map()
            ; 池子里只有一个「真用过」的 + 两个命中默认清单的
            pool := [MakeFakeItem("我自己常用的"), MakeFakeItem("microsoft edge"), MakeFakeItem("记事本")]
            LauncherUsage := LauncherUsageParseSection("我自己常用的=5|" A_Now)
            picked := LauncherHomePick(pool, 5)
            Yunit.Assert(picked.Length = 3, "3 个候选应全部选出，实际 " picked.Length)
            Yunit.Assert(picked[1].name = "我自己常用的", "真实用过的应排第一，实际 " picked[1].name)
            ; 默认清单按声明顺序补位：Edge 先于记事本
            Yunit.Assert(picked[2].name = "microsoft edge", "默认清单第 1 组应是 Edge，实际 " picked[2].name)
            Yunit.Assert(picked[3].name = "记事本", "默认清单里记事本应排在 Edge 之后，实际 " picked[3].name)
            ; 一个都匹配不上时宁可少显示，也不拿「装了没碰过的应用」凑数
            odd := [MakeFakeItem("某冷门工具"), MakeFakeItem("另一个冷门工具")]
            Yunit.Assert(LauncherHomePick(odd, 12).Length = 0
                , "既没用过、也不在默认清单里时，首页应为空")
        } finally {
            LauncherUsage := savedUsage
            LauncherPriorMap := savedPrior
            TestStatTable := savedStat
        }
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
    ; 搜索结果的 boost 只吃次数：时间只在首页「常用」排序里参与（半衰期衰减 + 同分次序键，
    ; 见 LauncherRankHome / LauncherUsageDecay），两条路刻意分开，别把衰减混进搜索打分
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
        ; 首页的「常用门槛」不再是次数门槛（LAUNCHER_USAGE_MIN_COUNT 已删除），
        ; 而是衰减后得分门槛 LAUNCHER_HOME_OWN_FLOOR：任何一次真实使用都远高于它（1 次 = 1.0），
        ; 只有「久到衰减干净」的记录才会掉出去 —— 判据见 test_首页常用排序
        Yunit.Assert(LAUNCHER_HOME_HALF_LIFE_DAYS > 0 && LAUNCHER_HOME_OWN_FLOOR > 0
            , "半衰期与到达门槛都应 > 0，实际 "
                . LAUNCHER_HOME_HALF_LIFE_DAYS " / " LAUNCHER_HOME_OWN_FLOOR)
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

    ; ---- 关键字解析：空白 / > 命令 / 网址 / 普通关键词 ----
    test_Parse关键字解析() {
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
        Yunit.Assert(quotePlain["kind"] = "text", "' 前缀应是普通关键词，实际 " quotePlain["kind"])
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

    ; ---- 落位锚点（纯函数）：光标有效就用光标，否则退回后备点 ----
    ; 多屏下「鼠标在哪块屏就在哪块屏开」是落位的唯一依据；这条在真机上没法稳定复现
    ; （要两块屏 + 不同的缩放），只能靠纯函数钉住。
    test_落位锚点() {
        cur := LauncherAnchorPointPure(true, 2400, 700, 683, 384)
        Yunit.Assert(cur["x"] = 2400 && cur["y"] = 700
            , "光标有效时应取光标位置，实际 " cur["x"] "," cur["y"])
        fb := LauncherAnchorPointPure(false, 2400, 700, 683, 384)
        Yunit.Assert(fb["x"] = 683 && fb["y"] = 384
            , "光标无效时应退回后备点，实际 " fb["x"] "," fb["y"])
        ; 光标坐标即使是负值（左侧副屏）也照用，不做额外夹取
        left := LauncherAnchorPointPure(true, -1200, 540, 683, 384)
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

        ; B 分支（只有两个引擎磁贴并排一行）：271。引擎磁贴占一格 104；
        ;   2 个引擎并排仍只占 1 行，几何与只有 1 个引擎时完全一致。
        bSecs := [Map("type", "grid", "title", "网页搜索", "kind", "web", "count", 2, "empty", 0)]
        bFit := LauncherFlow(layout, bSecs, 320)
        Yunit.Assert(bFit["secs"].Length = 1
            , "上限 320 时引擎段应保留，实际 " bFit["secs"].Length)
        Yunit.Assert(bFit["secs"][1]["rows"].Length = 1
            , "两个引擎磁贴应排在同一行（只占 1 行），实际 " bFit["secs"][1]["rows"].Length " 行")
        Yunit.Assert(bFit["h"] = layout["minH"]
            , "引擎一行内容高 240 < minH，窗口高应夹到 " layout["minH"] "，实际 " bFit["h"])
        ; 最后一行不许越过上限：行底 + 底部留白 + 状态栏都在 maxH 内
        lastRow := bFit["secs"][1]["rows"][1]
        Yunit.Assert(lastRow["y"] + lastRow["h"] + layout["bottomPad"] + layout["statusH"] <= 320
            , "最后一行底 + 留白 + 状态栏应落在上限内，实际 "
                . (lastRow["y"] + lastRow["h"] + layout["bottomPad"] + layout["statusH"]))

        ; 下限仍生效：内容很短时窗口不塌成一条
        shortSecs := [Map("type", "list", "count", 1, "kind", "cmd", "title", "", "empty", 0)]
        Yunit.Assert(LauncherFlow(layout, shortSecs)["h"] = layout["minH"]
            , "内容极短时应夹到最小高度 " layout["minH"] "，实际 " LauncherFlow(layout, shortSecs)["h"])
    }

    ; ---- 首页只有一段「常用」：任务栏固定项不再单独成段（用户口径：常驻去掉，只要常用）----
    ; 夹具直接把「次数|时刻」写进用量文件、再让会话快照重读一次：
    ; 走 LauncherUsageRecord 累加的话，次数只能靠循环堆、且同次数项只能靠 A_Now（秒级）定序，
    ; 跨秒就翻转 —— 断言会偶发红。这里次数互不相同，顺序与时刻无关。
    ; ⚠️ 时刻必须**相对 A_Now** 算：首页排序现在是半衰期衰减（LauncherUsageDecay），
    ;    写死旧日期会让 own 衰减到 0 → tier 0 且无先验 → 直接不进首页，断言全红且看不出原因。
    test_首页只有常用一段() {
        global LauncherItems, LauncherUsage, LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION
        global LAUNCHER_GRID_MAX, LAUNCHER_IDLE_TEXT, LauncherPriorMap
        savedItems := LauncherItems
        savedUsage := LauncherUsage
        savedPrior := LauncherPriorMap
        try {
            LauncherPriorMap := Map()      ; 先验表留空：本用例只钉「真实用量」这条线
            if FileExist(LAUNCHER_USAGE_FILE)
                FileDelete LAUNCHER_USAGE_FILE
            recent3 := FormatTime(DateAdd(A_Now, -2, "Hours"), "yyyyMMddHHmmss")
            recent2 := FormatTime(DateAdd(A_Now, -1, "Hours"), "yyyyMMddHHmmss")
            stale1 := FormatTime(DateAdd(A_Now, -400, "Days"), "yyyyMMddHHmmss")
            IniWrite LauncherUsageFormatValue(3, recent3), LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION, LauncherUsageKey("常用样例")
            IniWrite LauncherUsageFormatValue(2, recent2), LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION, LauncherUsageKey("任务栏样例")
            IniWrite LauncherUsageFormatValue(1, stale1), LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION, LauncherUsageKey("一次样例")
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
            ; 门槛不再是「次数 ≥2」，而是衰减后得分：400 天前的 1 次 → own ≈ 0 → 不进
            ; （常驻段没了，也不许因此放宽门槛；判据细节见 test_首页常用排序）
            Yunit.Assert(blank["secs"][1]["count"] = 2
                , "衰减干净的记录（400 天前 1 次）不应进首页，应收 2 项，实际 " blank["secs"][1]["count"])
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

            ; 新口径的另一半：**近期用过 1 次就够进首页**（1 次 = own 1.0 ≫ floor），
            ; 旧口径的「≥2 次」门槛已随 LAUNCHER_USAGE_MIN_COUNT 一起删除
            if FileExist(LAUNCHER_USAGE_FILE)
                FileDelete LAUNCHER_USAGE_FILE
            IniWrite LauncherUsageFormatValue(1, recent3), LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION, LauncherUsageKey("一次样例")
            LauncherUsage := LauncherUsageLoad()
            once := LauncherBlankBuild(LAUNCHER_GRID_MAX)
            Yunit.Assert(once["secs"][1]["count"] = 1
                , "近期用过 1 次也应进首页，实际 " once["secs"][1]["count"] " 项")
            Yunit.Assert(once["items"][1][1]["name"] = "一次样例"
                , "唯一一项应是刚用过的那个，实际 [" once["items"][1][1]["name"] "]")
        } finally {
            LauncherItems := savedItems
            LauncherUsage := savedUsage
            LauncherPriorMap := savedPrior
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
    ; 抬到 250，底边 106+250=356 > 352 —— 整条状态栏会被任务栏压住。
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
        shortSecs := [Map("type", "list", "count", 1, "kind", "cmd", "title", "", "empty", 0)]
        Yunit.Assert(LauncherFlow(layout, shortSecs)["h"] = layout["minH"]
            , "maxH=0 时内容极短仍应夹到 minH " layout["minH"] "，实际 "
                . LauncherFlow(layout, shortSecs)["h"])
        Yunit.Assert(LauncherFlow(layout, shortSecs, 600)["h"] = layout["minH"]
            , "maxH 宽裕时内容极短也应夹到 minH，实际 " LauncherFlow(layout, shortSecs, 600)["h"])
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
        for kind in ["manual", "uwp", "url"]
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
        Yunit.Assert(LauncherItemType({name: "x", kind: "url"}) = "url"
            , "对象字面量（索引项）也应能派生")
        ; 空值不许抛（右键落在空白 / 单测传 0）
        Yunit.Assert(LauncherItemType(0) = "", "空项应返回空串")
    }

    ; ---- 引擎项字段契约：kind 保持 web、type 是 engine、id 指向内嵌官方 logo ----
    ;   两个引擎**各出一项**（并排显示，用户拍板的方案 3），且顺序 = 「默认引擎排最左」：
    ;   第一项恒为 LauncherEngineActive()，其余按引擎表顺序 —— Alt+1/2 的序号就是从这里来的。
    test_引擎项字段() {
        global LauncherActiveEngineId, LAUNCHER_PREFS_FILE
        savedEngine := LauncherActiveEngineId
        savedPrefs := LAUNCHER_PREFS_FILE
        tempPrefs := A_Temp "\_tmp_launcher_prefs_engine_unit.ini"
        try {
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
            ; 图标不走文件：引擎项只带 id，绘制层用它取内嵌官方 logo（EngineIcons.ahk）
            Yunit.Assert(engItem["id"] = "bing", "第一项 id 应为 bing，实际 [" engItem["id"] "]")
            Yunit.Assert(engines[2]["id"] = "google", "第二项 id 应为 google，实际 [" engines[2]["id"] "]")
            Yunit.Assert(!engItem.Has("path"), "引擎项不该再带 path（图标已内嵌，不读文件）")
            ; 键帽字段已退休：UI 上不再画 Alt+N 键帽（两个磁贴都在眼前，Alt+N 对应第 N 格）
            Yunit.Assert(engItem["alt"] = "", "引擎项不该再带键帽（alt 应为空），实际 [" engItem["alt"] "]")
            Yunit.Assert(engines[2]["alt"] = "", "第二项也不该带键帽，实际 [" engines[2]["alt"] "]")
            Yunit.Assert(!LauncherCanRunAsAdmin(engItem), "引擎项不支持「用管理员打开」")
            ; 两家的 url 必须各指向自己的搜索接口，且都带上当前关键词
            Yunit.Assert(InStr(engItem["url"], "bing.com/search?q=") > 0
                , "第一项 url 应指向 Bing 搜索接口，实际 " engItem["url"])
            Yunit.Assert(InStr(engines[2]["url"], "google.com/search?q=") > 0
                , "第二项 url 应指向 Google 搜索接口，实际 " engines[2]["url"])
            ; 通用图标管线对引擎项没有意义（没有 path），必须安全地返回 0；
            ; 真正的引擎图标走 LauncherEngineIconBitmap，两个 id 都要能解出位图
            Yunit.Assert(LauncherIconBitmap(engItem, 40) = 0
                , "引擎项没有 path，通用图标管线应返回 0（不抛错）")
            Yunit.Assert(LauncherEngineIconBitmap("bing", 40) != 0, "Bing 的内嵌 logo 应能解出位图")
            Yunit.Assert(LauncherEngineIconBitmap("google", 40) != 0, "Google 的内嵌 logo 应能解出位图")
            Yunit.Assert(LauncherEngineIconBitmap("nope", 40) = 0
                , "不认识的引擎 id 应返回 0（绘制层退回色块）")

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
        try missing := LauncherIconBitmap(Map("kind", "app", "path", "C:\__nope__\x.exe"), 50)
        catch as err {
            caught := err.Message
        }
        Yunit.Assert(caught = "", "不存在的路径不应抛异常，实际：" caught)
        Yunit.Assert(missing = 0, "不存在的路径应返回 0，实际 " missing)
        ; ⑤ cmd / 空路径：本来就没有图标
        Yunit.Assert(LauncherIconBitmap(Map("kind", "cmd", "path", ">whoami"), 50) = 0, "cmd 项不该有图标")
        Yunit.Assert(LauncherIconBitmap(Map("kind", "app", "path", ""), 50) = 0, "空路径不该有图标")
        ; ⑥ 穿过「显示项 → src」这一层（真实结构：kind 与 path 分居两层）
        dispApp := LauncherDisplayItem("记事本", "", "app", "", "记", "", "", {name: "记事本", path: A_AhkPath, kind: "app"})
        Yunit.Assert(LauncherIconBitmap(dispApp, 50) != 0, "显示项（path 在 src 里）也应取到图标")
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
    ;   网址由浏览器承接、UWP 走 AppsFolder 激活，这两类在菜单里置灰；
    ;   .lnk / exe / 手写命令走 ShellExecute runas。
    test_右键菜单_管理员启动可用性() {
        Yunit.Assert(LauncherCanRunAsAdmin(Map("kind", "app", "src", Map("path", "C:\\a.lnk"))), "应用（.lnk）应支持提权")
        Yunit.Assert(LauncherCanRunAsAdmin(Map("kind", "manual", "src", Map("path", "notepad.exe"))), "手写项应支持提权")
        Yunit.Assert(LauncherCanRunAsAdmin(Map("kind", "cmd", "src", Map("path", "ipconfig"))), "命令应支持提权")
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
            Yunit.Assert(LauncherLinkTargetOf({name: "x", path: "C:\a.lnk.txt", kind: "app"}) = ""
                , "以 .lnk.txt 结尾不应被当成快捷方式")
            Yunit.Assert(LauncherLinkTargetOf({name: "x", path: "lnk", kind: "app"}) = ""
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

    ; ==================================================================
    ; 启动器索引的第三类来源：Windows 设置页 + 控制面板项
    ;   （与原 UWP 缓存共用 Data\launcher_uwp.txt，靠 target 形状分流）
    ; 契约：target 形状 → 启动通道（LauncherShellTargetKind）；
    ;       徽章「设置」、状态栏正文「Windows 设置」/「控制面板」（绝不出现 ::{）；
    ;       不计入「常用」（LauncherKindIsApp 为假）；右键三项全置灰；
    ;       图标不做特殊处理，退回首字母色块但**不得抛错**。
    ; ==================================================================

    ; ---- 分流规则全谱系：uwp / setting / 空串 ----
    ; 判据是 target 的**形状**，不是 kind、也不是「像不像路径」—— 顺序写反
    ; （比如先判 "::" 再判 "!"）会让 AUMID 落进控制面板分支，启动直接失败。
    test_设置项_分流规则() {
        settingsCases := ["ms-settings:display", "ms-settings:network-vpn"
            , "::{21EC2020-3AEA-1069-A2DD-08002B30309D}\::{025A5937-A6BE-4686-A844-36FE4BEC8B6D}"]
        for target in settingsCases
            Yunit.Assert(LauncherShellTargetKind(target) = "setting"
                , "应分流为 setting：[" target "] → [" LauncherShellTargetKind(target) "]")
        uwpCases := ["Microsoft.WindowsCalculator_8wekyb3d8bbwe!App"
            , "Microsoft.WindowsTerminal_8wekyb3d8bbwe!App"
            , "Microsoft.AutoGenerated.{0FDD9C6B-656B-0F1F-AB08-B1CDBB7067B3}"]
        for target in uwpCases
            Yunit.Assert(LauncherShellTargetKind(target) = "uwp"
                , "应分流为 uwp：[" target "] → [" LauncherShellTargetKind(target) "]")
        ; 这些不是本清单条目：普通路径 / 网址 / 老式伪 AppID（{CLSID}\... 开头不是 ::）
        otherCases := ["", "https://x/y", "D://a//b.exe"
            , "{6D809377-6AF0-444B-8957-A3773F02200E}\Git\cmd\git-gui.exe", "notepad.exe", ">whoami"]
        for target in otherCases
            Yunit.Assert(LauncherShellTargetKind(target) = ""
                , "不该被当成本清单条目：[" target "] → [" LauncherShellTargetKind(target) "]")
    }

    ; ---- 口径钉子：LauncherUwpIsLaunchable 必须与 LauncherShellTargetKind 逐值一致 ----
    ; 两条判据刻意只留一处实现（LauncherUwpIsLaunchable 直接复用 LauncherShellTargetKind）。
    ; 将来若有人把「可启动」再写一套（例如只为 UWP 放行），这批夹具会立刻变红。
    test_设置项_可启动判据同源() {
        probes := ["ms-settings:display"
            , "ms-settings:recovery"
            , "::{21EC2020-3AEA-1069-A2DD-08002B30309D}\::{025A5937-A6BE-4686-A844-36FE4BEC8B6D}"
            , "Microsoft.WindowsCalculator_8wekyb3d8bbwe!App"
            , "Microsoft.AutoGenerated.{GUID}"
            , ""
            , "https://x/y"
            , "D://a//b.exe"
            , "{6D809377-6AF0-444B-8957-A3773F02200E}\Git\cmd\git-gui.exe"
            , "notepad.exe"]
        for probe in probes {
            kindOf := LauncherShellTargetKind(probe)
            launchable := LauncherUwpIsLaunchable(probe) ? 1 : 0
            expected := (kindOf != "") ? 1 : 0
            Yunit.Assert(launchable = expected
                , "两套口径必须逐值一致：[" probe "] kind=[" kindOf "] launchable=" launchable
                    . "，期望 " expected)
        }
        ; 反向保险：两条都退化成恒 false 时上面依然「一致」，故另钉两条真值
        Yunit.Assert(LauncherShellTargetKind("ms-settings:display") = "setting"
            , "夹具必须真的覆盖 setting 类")
        Yunit.Assert(LauncherShellTargetKind("Microsoft.WindowsCalculator_8wekyb3d8bbwe!App") = "uwp"
            , "夹具必须真的覆盖 uwp 类")
    }

    ; ---- LauncherUwpParse 端到端：一段混装三类的缓存文本（带 #时间戳 首行）----
    ; 脏数据（网址 / 路径）必须被丢弃 —— 它们既不能走 shell:AppsFolder，也不是设置项，
    ; 而且还是 .lnk 扫描已经覆盖过的普通程序（历史缓存里这类伪 AppID 占多数）。
    test_设置项_缓存解析端到端() {
        cacheText := "#20261201120000`n"
            . "计算器`tMicrosoft.WindowsCalculator_8wekyb3d8bbwe!App`n"
            . "Git Bash`tMicrosoft.AutoGenerated.{0FDD9C6B-656B-0F1F-AB08-B1CDBB7067B3}`n"
            . "显示设置`tms-settings:display`n"
            . "电源选项`t::{21EC2020-3AEA-1069-A2DD-08002B30309D}\::{025A5937-A6BE-4686-A844-36FE4BEC8B6D}`n"
            . "项目主页`thttps://example.com/home`n"
            . "zgit`tD://Tools//zgit//zgit.exe`n"
            . "计算器`tms-settings:sound`n"        ; 同名重复：应只留第一条（缓存顺序即优先级）
        parsed := LauncherUwpParse(cacheText)
        Yunit.Assert(parsed.Length = 4
            , "应解析出 4 条（2 uwp + 2 setting），实际 " parsed.Length)
        Yunit.Assert(LauncherUwpStampOf(cacheText) = "20261201120000"
            , "首行时间戳应被识别，实际 [" LauncherUwpStampOf(cacheText) "]")
        Yunit.Assert(parsed[1].name = "计算器" && parsed[1].appid = "Microsoft.WindowsCalculator_8wekyb3d8bbwe!App"
            , "第 1 条应是 UWP 计算器，实际 [" parsed[1].name "] / [" parsed[1].appid "]")
        Yunit.Assert(parsed[2].name = "Git Bash"
            && parsed[2].appid = "Microsoft.AutoGenerated.{0FDD9C6B-656B-0F1F-AB08-B1CDBB7067B3}"
            , "第 2 条应是 AutoGenerated 注册项，实际 [" parsed[2].name "] / [" parsed[2].appid "]")
        Yunit.Assert(parsed[3].name = "显示设置" && parsed[3].appid = "ms-settings:display"
            , "第 3 条应是设置页，实际 [" parsed[3].name "] / [" parsed[3].appid "]")
        Yunit.Assert(parsed[4].name = "电源选项" && InStr(parsed[4].appid, "::{") = 1
            , "第 4 条应是控制面板项，实际 [" parsed[4].name "] / [" parsed[4].appid "]")
        ; 三类条目的分流结果（解析层不丢信息，启动通道由形状决定）
        expectedKinds := ["uwp", "uwp", "setting", "setting"]
        for ai, entry in parsed
            Yunit.Assert(LauncherShellTargetKind(entry.appid) = expectedKinds[ai]
                , "第 " ai " 条分流应为 " expectedKinds[ai] "（" entry.name "）")
        ; 脏数据不残留
        for entry in parsed {
            Yunit.Assert(!InStr(entry.appid, "https://"), "网址脏数据不应混入：" entry.appid)
            Yunit.Assert(!InStr(entry.appid, "D://"), "路径脏数据不应混入：" entry.appid)
        }
    }

    ; ---- LauncherMergeShellCache：三类合并进索引（kind 由形状决定）+ seen 去重 + 拼音字段 ----
    ; 去重口径与 .lnk 一致：按小写名，**先到先得**（.lnk / 手写项已经在 seen 里，就不再加）。
    test_设置项_合并缓存() {
        global LAUNCHER_UWP_CACHE
        savedCachePath := LAUNCHER_UWP_CACHE
        qaCacheFile := A_Temp "\_tmp_launcher_shellcache_unit.txt"
        if FileExist(qaCacheFile)
            try FileDelete qaCacheFile
        try {
            cacheText := "#20261201120000`n"
                . "计算器`tMicrosoft.WindowsCalculator_8wekyb3d8bbwe!App`n"
                . "显示设置`tms-settings:display`n"
                . "电源选项`t::{21EC2020-3AEA-1069-A2DD-08002B30309D}\::{025A5937-A6BE-4686-A844-36FE4BEC8B6D}`n"
                . "已存在的应用`tms-settings:sound`n"    ; 已被 .lnk / 手写项占位 → 必须整条跳过
                . "项目主页`thttps://example.com`n"      ; 脏数据 → 必须丢弃
            FileAppend cacheText, qaCacheFile, "UTF-8-RAW"
            LAUNCHER_UWP_CACHE := qaCacheFile

            merged := []
            qaSeen := Map("已存在的应用", true)
            LauncherMergeShellCache(&merged, qaSeen)

            Yunit.Assert(merged.Length = 3
                , "应合并 3 条（占位项与脏数据都被跳过），实际 " merged.Length)
            Yunit.Assert(merged[1].kind = "uwp" && InStr(merged[1].path, "!") > 0
                , "第 1 条应是 uwp 且 path 存 AUMID，实际 [" merged[1].kind "] / [" merged[1].path "]")
            Yunit.Assert(merged[2].kind = "setting" && merged[2].path = "ms-settings:display"
                , "第 2 条应是 setting / ms-settings: URI，实际 [" merged[2].kind "] / [" merged[2].path "]")
            Yunit.Assert(merged[3].kind = "setting" && InStr(merged[3].path, "::{") = 1
                , "第 3 条应是 setting / ::{GUID} 解析名，实际 [" merged[3].kind "] / [" merged[3].path "]")
            for entry in merged
                Yunit.Assert(entry.name != "已存在的应用", "已被 seen 占用的名字不应再加入")
            Yunit.Assert(qaSeen.Has("显示设置"), "新加入的项也应登记进 seen（小写名）")
            Yunit.Assert(qaSeen.Has("计算器"), "UWP 条目同样要登记进 seen")
            ; 拼音字段：中文名必须挂上（否则「xs» 之类的拼音查询搜不到设置项）
            for entry in merged {
                Yunit.Assert(entry.pyFull != ""
                    , "中文项应挂上全拼（" entry.name "），实际 [" entry.pyFull "]")
                Yunit.Assert(entry.pyInitials != ""
                    , "中文项应挂上首字母（" entry.name "），实际 [" entry.pyInitials "]")
                Yunit.Assert(entry.key = StrLower(entry.name)
                    , "key 应为小写名（" entry.name "），实际 [" entry.key "]")
            }
            Yunit.Assert(merged[2].pyFull = "xianshishezhi"
                , "显示设置的全拼不符，实际 [" merged[2].pyFull "]")
            Yunit.Assert(merged[2].pyInitials = "xssz"
                , "显示设置的首字母不符，实际 [" merged[2].pyInitials "]")
        } finally {
            LAUNCHER_UWP_CACHE := savedCachePath
            if FileExist(qaCacheFile)
                try FileDelete qaCacheFile
        }
    }

    ; ---- 旧缓存自愈：时间戳新鲜但一条设置页都没有 → 必须判过期 ----
    ; 由来：控制面板/设置页是后加进这份缓存的来源，功能上线前生成的缓存只有 UWP 条目而时间戳是新的。
    ; 只按天数判，会让新加的整批条目最长 7 天不出现，用户只会以为功能没生效。
    ; 这条断言钉住「设置页缺席也判过期」这第二判据，防止有人为了「简化」把它删掉。
    test_设置项_旧缓存判过期() {
        global LAUNCHER_UWP_CACHE
        savedCachePath := LAUNCHER_UWP_CACHE
        staleCacheFile := A_Temp "\_tmp_launcher_staleness_unit.txt"
        if FileExist(staleCacheFile)
            try FileDelete staleCacheFile
        try {
            freshStamp := A_Now                                   ; 新鲜时间戳，模拟「刚生成过」
            oldStamp := FormatTime(DateAdd(A_Now, -10, "Days"), "yyyyMMddHHmmss")

            ; ① 新鲜 + 只有 UWP → 判过期（本次修复的核心）
            if FileExist(staleCacheFile)
                try FileDelete staleCacheFile
            FileAppend "#" freshStamp "`n"
                . "计算器`tMicrosoft.WindowsCalculator_8wekyb3d8bbwe!App`n", staleCacheFile, "UTF-8-RAW"
            LAUNCHER_UWP_CACHE := staleCacheFile
            Yunit.Assert(LauncherUwpCacheStale()
                , "只有 UWP 条目的旧缓存应判过期（否则设置项最长 7 天不出现）")

            ; ② 新鲜 + 含设置页 → 不算过期（修复不能把正常缓存也刷掉）
            FileDelete staleCacheFile
            FileAppend "#" freshStamp "`n"
                . "计算器`tMicrosoft.WindowsCalculator_8wekyb3d8bbwe!App`n"
                . "显示设置`tms-settings:display`n", staleCacheFile, "UTF-8-RAW"
            Yunit.Assert(!LauncherUwpCacheStale()
                , "含设置页的新鲜缓存不该被判过期（否则每次打开都白刷一遍）")

            ; ③ 过期 + 含设置页 → 仍判过期（天数判据不能被新判据取代）
            FileDelete staleCacheFile
            FileAppend "#" oldStamp "`n"
                . "显示设置`tms-settings:display`n", staleCacheFile, "UTF-8-RAW"
            Yunit.Assert(LauncherUwpCacheStale()
                , "10 天前的缓存应判过期（天数判据仍在）")
        } finally {
            LAUNCHER_UWP_CACHE := savedCachePath
            if FileExist(staleCacheFile)
                try FileDelete staleCacheFile
        }
    }

    ; ---- 来源徽章与「常用」口径：setting → 「设置」，且**不算应用** ----
    ; 用户明确要求设置项不计入「常用」：LauncherRun 的记录条件只看 LauncherKindIsApp（外加 uwp），
    ; 所以这里为 false 就是「不进常用」的唯一开关，别在别处另写一套判据。
    test_设置项_徽章与常用口径() {
        Yunit.Assert(LauncherSourceLabel("setting") = "设置"
            , "setting 的徽章应是「设置」，实际 [" LauncherSourceLabel("setting") "]")
        Yunit.Assert(!LauncherKindIsApp("setting"), "设置项绝不能算作应用（否则会进「常用」）")
        Yunit.Assert(!LauncherKindIsApp("uwp"), "UWP 也不走 LauncherKindIsApp（另有条件）")
        ; 展示类别仍派生为 app（画成和普通应用同款磁贴），两件事别混
        Yunit.Assert(LauncherKindToType("setting") = "app"
            , "设置项的展示类别应派生为 app，实际 [" LauncherKindToType("setting") "]")
    }

    ; ---- 状态栏正文：ms-settings: → 「Windows 设置」，::{GUID} → 「控制面板」 ----
    ; 专抓「SubStr 长度写错」这一类缺陷：阈值写成 11 时 "ms-settings:"（正好 12 字符）
    ; 会被误判成控制面板，状态栏显示「控制面板」，而底下确实是设置页。
    ; 反过来，length 写大了会让两种 target 全落「控制面板」。
    ; 另钉一条：正文里**绝不能出现 :{**（控制面板项的解析名原样显示出来非常难看）。
    test_设置项_状态栏正文() {
        global LauncherStatusLeftText, LauncherStatusRightText, LauncherView
        savedLeft := LauncherStatusLeftText
        savedRight := LauncherStatusRightText
        savedView := LauncherView
        try {
            ; ⚠️ 必须是一个**非空**的视图模型：LauncherUpdateStatus 只在 LauncherView.Count
            ;    为真时才写 badge / statusLeft（判据是「视图已建好」，空 Map 等于还没建视图）。
            ;    空的 Map() 会让 badge 一个键都不写，读它就抛 "Item has no value."。
            LauncherView := Map("secs", [], "h", 0)
            settingsDisp := LauncherDisplayItem("显示设置", "", "setting", "", "显", "", ""
                , {name: "显示设置", path: "ms-settings:display", kind: "setting"})
            LauncherUpdateStatus(settingsDisp)
            Yunit.Assert(LauncherStatusLeftText = "Windows 设置"
                , "ms-settings: 项的正文应是「Windows 设置」，实际 [" LauncherStatusLeftText "]")
            Yunit.Assert(!InStr(LauncherStatusLeftText, "::{")
                , "状态栏正文不得出现 ::{，实际 [" LauncherStatusLeftText "]")
            badgeText := LauncherView["badge"]
            Yunit.Assert(badgeText = "设置"
                , "状态栏徽章应是「设置」，实际 [" badgeText "]")

            cpDisp := LauncherDisplayItem("电源选项", "", "setting", "", "电", "", ""
                , {name: "电源选项", path: "::{21EC2020-3AEA-1069-A2DD-08002B30309D}\::{025A5937-A6BE-4686-A844-36FE4BEC8B6D}"
                    , kind: "setting"})
            LauncherUpdateStatus(cpDisp)
            Yunit.Assert(LauncherStatusLeftText = "控制面板"
                , "::{GUID} 项的正文应是「控制面板」，实际 [" LauncherStatusLeftText "]")
            Yunit.Assert(!InStr(LauncherStatusLeftText, "::{")
                , "状态栏正文不得出现 ::{，实际 [" LauncherStatusLeftText "]")
            Yunit.Assert(LauncherStatusRightText != ""
                , "设置项也应有键位提示（不是空串）")
        } finally {
            LauncherStatusLeftText := savedLeft
            LauncherStatusRightText := savedRight
            LauncherView := savedView
        }
    }

    ; ---- 图标：设置项取「一类一图」的真图标（**不是**逐项真图标）----
    ; 需求（2026-11）：设置项不能再退回「色块 + 首字」，要跟旁边应用一样有图标；
    ;   但也不做逐项真图标 —— `ms-settings:` 全部共用一张图标（SystemSettings.exe 的），
    ;   `::{GUID}` 全部共用一张图标（control.exe 的），即「一类一图」，
    ;   对标 PowerToys Run / Flow Launcher 的做法（两家都只给一类设置项配一张固定图）。
    ;   理由：ms-settings: 本来就没有自己的图标资源，逐项取图要啃 IShellFolder / PIDL，
    ;         收益为零；而设置项之间本来也没有「各有各的图标」这回事。
    ; 本用例钉三件事：
    ;   ① 两条路径都**不抛异常**（异常会打断整帧绘制）；
    ;   ② 两条路径都拿到**非 0** 位图句柄（=0 说明退回了色块，正是用户报的那个 bug）；
    ;   ③ 映射函数按前缀分两类、非 setting target 一律空串（否则会把无关项画上齿轮图）。
    ; ⚠️ 映射函数对**不存在的文件**返回 ""（降级不抛错）：故断言写成「目标 exe 存在则必须
    ;    等于该路径，否则应为空串」，缺文件的机器上不会假红。
    test_设置项_图标一类一图() {
        for target in ["ms-settings:display"
            , "::{21EC2020-3AEA-1069-A2DD-08002B30309D}\::{025A5937-A6BE-4686-A844-36FE4BEC8B6D}"] {
            caught := ""
            bmpSetting := -1
            try bmpSetting := LauncherIconBitmap(Map("kind", "setting", "name", "显示设置", "path", target), 50)
            catch as err {
                caught := err.Message
            }
            Yunit.Assert(caught = "", "设置项取图标不应抛异常（" target "），实际：" caught)
            Yunit.Assert(bmpSetting != 0
                , "设置项应取到一类一图的真图标，实际返回 0（说明退回了色块）：" bmpSetting
                    . "（" target "）")
        }
        ; 生产结构（path 在 src 里）同样要能取到图
        caughtSrc := ""
        bmpSrc := -1
        try bmpSrc := LauncherIconBitmap(LauncherDisplayItem("电源选项", "", "setting", "", "电", "", ""
            , {name: "电源选项", path: "::{21EC2020-3AEA-1069-A2DD-08002B30309D}\::{025A5937-A6BE-4686-A844-36FE4BEC8B6D}", kind: "setting"}), 50)
        catch as err {
            caughtSrc := err.Message
        }
        Yunit.Assert(caughtSrc = "", "显示项取图标不应抛异常，实际：" caughtSrc)
        Yunit.Assert(bmpSrc != 0, "显示项也应取到真图标（非 0），实际 " bmpSrc)

        ; ---- 映射函数本身：一类一图，按前缀分两类 ----
        expectedMs := A_WinDir "\ImmersiveControlPanel\SystemSettings.exe"
        msSrc := LauncherSettingIconSource("ms-settings:display")
        Yunit.Assert(FileExist(expectedMs) ? msSrc = expectedMs : msSrc = ""
            , "ms-settings: 项应映射到设置应用本体（一类一图），预期 ["
                . (FileExist(expectedMs) ? expectedMs : "<exe 不存在，应为空串>") "] 实际 [" msSrc "]")

        expectedCp := A_WinDir "\System32\control.exe"
        cpSrc := LauncherSettingIconSource("::{21EC2020-3AEA-1069-A2DD-08002B30309D}"
            . "\::{025A5937-A6BE-4686-A844-36FE4BEC8B6D}")
        Yunit.Assert(FileExist(expectedCp) ? cpSrc = expectedCp : cpSrc = ""
            , "::{GUID} 项应映射到控制面板本体（一类一图），预期 ["
                . (FileExist(expectedCp) ? expectedCp : "<exe 不存在，应为空串>") "] 实际 [" cpSrc "]")

        Yunit.Assert(LauncherSettingIconSource(A_AhkPath) = ""
            , "非 setting target（普通文件路径）必须返回空串，否则会把设置图标错画到应用上，实际 ["
                . LauncherSettingIconSource(A_AhkPath) "]")
    }

    ; ---- 右键菜单三项置灰（静态可测部分）：管理员 / 打开目录 / 打开目标 ----
    ; 菜单本身要 Show()，不能在单测里弹（模态菜单会挂住用例），
    ; 所以钉住它依赖的三个判据函数即可 —— 任一条写错就会让某一项「可点但点了没反应」。
    test_设置项_右键全部置灰() {
        msSettingsItem := Map("kind", "setting", "name", "显示设置", "src", Map("path", "ms-settings:display"))
        cpItem := Map("kind", "setting", "name", "电源选项", "src", Map("path", "::{21EC2020-3AEA-1069-A2DD-08002B30309D}\::{025A5937-A6BE-4686-A844-36FE4BEC8B6D}"))
        for item in [msSettingsItem, cpItem] {
            Yunit.Assert(!LauncherCanRunAsAdmin(item)
                , "设置项不应支持「用管理员打开」（" item["name"] "）")
            Yunit.Assert(!LauncherCanRevealTarget(item)
                , "设置项不应支持「打开目标」（" item["name"] "）")
            ; 「打开目录」在 LauncherContextMenu 里按 kind 直接判（url/web/uwp/setting 全置灰），
            ; 没有独立纯函数可调；它的口径必须与「管理员启动」一致，故这里钉住 kind，
            ; 菜单的三项置灰由 kind 走同一条分支保证（GUI 侧留给沙箱套件）。
            Yunit.Assert(LauncherItemProp(item, "kind") = "setting"
                , "夹具的 kind 必须是 setting（「打开目录」的置灰判据就是它）")
        }
        ; 对照组：普通 .lnk 应用三项都应可用（否则「全置灰」可能来自判据整体写坏）
        appItem := Map("kind", "app", "name", "记事本", "src", Map("path", A_AhkPath))
        Yunit.Assert(LauncherCanRunAsAdmin(appItem), "对照：普通应用应支持提权")
    }

    ; ==================================================================
    ; 中文搜索别名（用户反馈「开始菜单附件里的 app 没扫到」的修复）
    ;   背景：本机开始菜单里的系统工具是**英文名**（Notepad / Paint / Calculator…），
    ;   而 LauncherApplyPinyin 只给含汉字的显示名算拼音，于是这 12+ 个条目的
    ;   pyFull / pyInitials 全为空 —— 中文查询（记事本 / 画图 / 写字板）全部返回空。
    ; 契约（按设计文档验，不按代码现状验）：
    ;   ① 别名只挂 item.aliasName（展示用：标题取它、原名降为副标题，见 ⑨ 那条用例）
    ;      与 item.alias（打分辅助对象），
    ;      **绝不改索引项本体的 item.name / item.key**（改名会挤掉 UWP 同名应用并丢掉英文名真图标）；
    ;   ② 别名**不参与去重**（Calculator 与 UWP「计算器」是两条不同入口，都该留下）；
    ;   ③ 别名命中一律扣 LAUNCHER_ALIAS_PENALTY(=2) 分 → 真名命中永远压过别名命中；
    ;   ④ 未命中别名表的条目**不挂** alias，得分与改动前逐字节一致。
    ; ==================================================================

    ; ---- ⑨① 别名挂载：逐字段断言（只判非空会漏掉「拼音填错字段」这类错）----
    test_别名_挂载字段() {
        item := MakeFakeItem("Notepad")
        Yunit.Assert(!item.HasProp("alias"), "前置：MakeFakeItem 不该挂 alias（别名只由 LauncherApplyAlias 挂）")
        LauncherApplyAlias(item)
        Yunit.Assert(item.aliasName = "记事本"
            , "Notepad 的别名应是「记事本」，实际 [" item.aliasName "]")
        Yunit.Assert(item.HasProp("alias"), "命中别名表时必须挂 alias 辅助对象")
        if !item.HasProp("alias") {
            QaNote("alias 未挂载，后续逐字段断言跳过")
            return
        }
        aliasObj := item.alias
        Yunit.Assert(IsObject(aliasObj), "alias 必须是对象（Match.ahk 直接把它喂给两个打分函数）")
        if !IsObject(aliasObj)
            return
        Yunit.Assert(aliasObj.name = "记事本", "alias.name 应是中文别名，实际 [" aliasObj.name "]")
        Yunit.Assert(aliasObj.key = "记事本", "alias.key 应是别名的小写形式，实际 [" aliasObj.key "]")
        Yunit.Assert(aliasObj.pyFull = "jishiben", "alias.pyFull 应是 jishiben，实际 [" aliasObj.pyFull "]")
        Yunit.Assert(aliasObj.pyInitials = "jsb", "alias.pyInitials 应是 jsb，实际 [" aliasObj.pyInitials "]")
        Yunit.Assert(aliasObj.initials != "", "alias.initials 不该是空串（对象同形契约的一部分）")
        ; 契约钉子：别名绝不许改显示名 / key
        Yunit.Assert(item.name = "Notepad", "别名不得修改 item.name，实际 [" item.name "]")
        Yunit.Assert(item.key = "notepad", "别名不得修改 item.key，实际 [" item.key "]")
        Yunit.Assert(item.pyFull = "", "英文名条目的 pyFull 应仍为空（拼音只给别名对象算）")
    }

    ; ---- ② 未命中别名表：aliasName 空串且**不挂** alias ----
    ; 这条钉住「无别名条目行为不变」的前提：Match.ahk 正是靠 HasProp 决定要不要走第三路打分。
    test_别名_未命中不挂属性() {
        item := MakeFakeItem("Visual Studio Code")
        LauncherApplyAlias(item)
        Yunit.Assert(item.aliasName = ""
            , "未命中别名表时 aliasName 应是空串，实际 [" item.aliasName "]")
        Yunit.Assert(!item.HasProp("alias")
            , "未命中别名表时绝不能挂 alias（否则无别名条目得分不再与改动前一致）")
        ; 走过这一趟之后，既有档位仍与前面「打分档位」用例一字不差
        Yunit.Assert(LauncherScore("vsc", item) = 80, "vsc 应仍为 80，实际 " LauncherScore("vsc", item))
        Yunit.Assert(LauncherScore("studio", item) = 75, "studio 应仍为 75，实际 " LauncherScore("studio", item))
        Yunit.Assert(LauncherScore("记事本", item) = 0
            , "不相关的中文查询不应命中无别名条目，实际 " LauncherScore("记事本", item))
        ; 中文名条目同样不该被这张表误挂（表是按小写英文名精确查的）
        cnItem := MakeFakeItem("微信")
        LauncherApplyAlias(cnItem)
        Yunit.Assert(cnItem.aliasName = "" && !cnItem.HasProp("alias")
            , "中文名「微信」不该命中别名表，实际 aliasName=[" cnItem.aliasName "]")
        ; 空名不抛错（历史索引项 / 夹具可能没有名字）
        caughtEmpty := ""
        try LauncherApplyAlias({name: ""})
        catch as err {
            caughtEmpty := err.Message
        }
        Yunit.Assert(caughtEmpty = "", "空名不该抛异常，实际：" caughtEmpty)
    }

    ; ---- ③ 大小写不敏感（查表前先 StrLower），但不做模糊推断 ----
    test_别名_大小写() {
        for variant in ["notepad", "NOTEPAD", "Notepad", "NoTePad"] {
            item := MakeFakeItem(variant)
            LauncherApplyAlias(item)
            Yunit.Assert(item.aliasName = "记事本"
                , "[" variant "] 应命中「记事本」，实际 [" item.aliasName "]")
            Yunit.Assert(item.HasProp("alias"), "[" variant "] 也应挂上 alias 辅助对象")
        }
        for variant in ["note pad", "notepadd", " notepad"] {
            item := MakeFakeItem(variant)
            LauncherApplyAlias(item)
            Yunit.Assert(item.aliasName = ""
                , "[" variant "] 不该命中（表是精确查表，不做模糊推断），实际 [" item.aliasName "]")
        }
    }

    ; ---- ④ 别名表完整性：key 形态 / value 非空 / 条目数 / 抽查已知对 ----
    test_别名_表完整性() {
        table := LauncherAliasTable()
        Yunit.Assert(IsObject(table), "LauncherAliasTable() 应返回 Map")
        Yunit.Assert(table.Count >= 30, "别名表至少 30 条，实际 " table.Count)
        badKey := ""
        badValue := ""
        for keyName, aliasText in table {
            if (keyName = "" || keyName != Trim(keyName) || keyName != StrLower(keyName))
                badKey .= "[" keyName "]"
            if IsObject(aliasText)
                badValue .= "[" keyName "=非字符串]"
            else if (Trim(aliasText) = "")
                badValue .= "[" keyName "]"
        }
        Yunit.Assert(badKey = "", "key 必须全是小写且无首尾空白的字符串，异常项：" badKey)
        Yunit.Assert(badValue = "", "value 必须全是非空字符串，异常项：" badValue)
        ; 抽查已知对（期望值逐条写字面量：拿实现再算一遍等于没验）
        pairs := [["notepad", "记事本"], ["paint", "画图"], ["task manager", "任务管理器"]
            , ["control panel", "控制面板"], ["memory diagnostics tool", "Windows 内存诊断"]
            , ["wordpad", "写字板"], ["calculator", "计算器"]]
        for pair in pairs
            Yunit.Assert(table.Get(pair[1], "") = pair[2]
                , "[" pair[1] "] 的别名应是 [" pair[2] "]，实际 [" table.Get(pair[1], "") "]")
        ; 反向保险：整张表退化成「查什么都命中」时上面照样全绿，故钉一条查不到
        Yunit.Assert(table.Get("没有这个显示名", "") = ""
            , "表里没有的 key 应取不到值（Get 的缺省值是空串）")
    }

    ; ---- ⑤ 打分档位（核心）：别名三档各扣 2 分；真名档位一分不降 ----
    ; 期望值一律写字面量（在断言里用同一套公式再算一遍 = 与实现同源，恒绿抓不到错）。
    test_别名_打分档位() {
        Yunit.Assert(LAUNCHER_ALIAS_PENALTY = 2
            , "别名惩罚分应为 2，实际 " LAUNCHER_ALIAS_PENALTY)
        item := MakeAliasedItem("Notepad")
        Yunit.Assert(item.aliasName = "记事本", "前置：Notepad 应挂上别名「记事本」")
        ; 空查询固定 1 分（别名不许改变这条既有语义）
        Yunit.Assert(LauncherScore("", item) = 1, "空查询应仍为 1，实际 " LauncherScore("", item))
        ; 别名三档：100 / 90 / 87 各扣 2
        Yunit.Assert(LauncherScore("记事本", item) = 98
            , "别名精确应 100−2=98，实际 " LauncherScore("记事本", item))
        Yunit.Assert(LauncherScore("记事", item) = 88
            , "别名前缀应 90−2=88，实际 " LauncherScore("记事", item))
        Yunit.Assert(LauncherScore("jsb", item) = 85
            , "别名首字母应 87−2=85，实际 " LauncherScore("jsb", item))
        ; 别名全拼相等 = 92−2 = 90（与首字母档不同，用来钉住「扣分只扣一次」）
        Yunit.Assert(LauncherScore("jishiben", item) = 90
            , "别名全拼相等应 92−2=90，实际 " LauncherScore("jishiben", item))
        ; 真名档位不被别名压低（Max 语义）
        Yunit.Assert(LauncherScore("notepad", item) = 100
            , "真名精确应仍为 100（不许被别名扣分污染），实际 " LauncherScore("notepad", item))
        Yunit.Assert(LauncherScore("note", item) = 90
            , "真名前缀应仍为 90，实际 " LauncherScore("note", item))
        Yunit.Assert(LauncherScore("npd", item) = 30
            , "真名顺序字母档应仍为 30，实际 " LauncherScore("npd", item))
        ; 对照组：同一个 item 摘掉 alias 后，中文查询必须归零
        ;   —— 证明命中真的来自新增的别名通道，而不是别处漏进来的
        item.DeleteProp("alias")
        Yunit.Assert(!item.HasProp("alias"), "前置：DeleteProp 后不该还有 alias")
        Yunit.Assert(item.aliasName = "记事本", "前置：aliasName 仍在（只摘掉了 alias 对象）")
        Yunit.Assert(LauncherScore("记事本", item) = 0
            , "摘掉 alias 后「记事本」应为 0，实际 " LauncherScore("记事本", item))
        Yunit.Assert(LauncherScore("jsb", item) = 0
            , "摘掉 alias 后 jsb 应为 0，实际 " LauncherScore("jsb", item))
    }

    ; ---- ⑥ 真名压过别名：这是「不做改名」这个决策的安全网 ----
    ; 用户明确否掉了「把 item.name 改成中文」：那会把 UWP 的「计算器」挤出列表、还会丢图标。
    ; 现在两条入口都留着，靠 98 < 100 保证用户按得出来的真名永远排前面。
    test_别名_真名压过别名() {
        realCn := MakeAliasedItem("计算器")        ; 中文真名（表里没有「计算器」这个 key）
        aliasEn := MakeAliasedItem("Calculator")   ; 英文名 + 别名「计算器」
        Yunit.Assert(realCn.aliasName = ""
            , "前置：中文真名「计算器」不该再被挂别名，实际 [" realCn.aliasName "]")
        Yunit.Assert(aliasEn.aliasName = "计算器"
            , "前置：Calculator 应挂别名「计算器」，实际 [" aliasEn.aliasName "]")
        realScore := LauncherScore("计算器", realCn)
        aliasScore := LauncherScore("计算器", aliasEn)
        Yunit.Assert(realScore = 100, "真名精确应 100，实际 " realScore)
        Yunit.Assert(aliasScore = 98, "别名精确应 98，实际 " aliasScore)
        Yunit.Assert(realScore > aliasScore
            , "真名命中必须压过别名命中（" realScore " 应 > " aliasScore "）")
        ; 入参顺序**故意**把别名项放前面：排序必须靠分数，不许靠遍历顺序
        ranked := LauncherRank([aliasEn, realCn], "计算器", 5)
        Yunit.Assert(ranked.Length = 2
            , "两条入口都该留在结果里（别名不参与去重），实际 " ranked.Length)
        Yunit.Assert(ranked[1].name = "计算器"
            , "真名项应排第一，实际 [" ranked[1].name "]")
        Yunit.Assert(ranked[2].name = "Calculator"
            , "别名项应排第二（两条都不许消失），实际 [" ranked[2].name "]")
    }

    ; ---- ⑦ 别名不参与去重：seen 只登记真名 ----
    ; 若别名被登记成名字，UWP 的「计算器」会被同名项当成重复而整条丢掉（明确否掉的方案）。
    test_别名_不参与去重() {
        global LAUNCHER_UWP_CACHE
        savedCache := LAUNCHER_UWP_CACHE
        aliasDir := A_Temp "\_tmp_launcher_alias_dedup"
        aliasCache := A_Temp "\_tmp_launcher_alias_dedup_cache.txt"
        try DirDelete(aliasDir, true)
        if FileExist(aliasCache)
            try FileDelete aliasCache
        try {
            DirCreate(aliasDir)
            FileAppend "", aliasDir "\Calculator.lnk"
            FileAppend "", aliasDir "\Readme-not-an-app.lnk"    ; 噪声项，应被 LauncherIsNoise 丢掉
            items := []
            seenKeys := Map()
            LauncherScanShortcuts(aliasDir, &items, seenKeys, "app")
            Yunit.Assert(items.Length = 1
                , "只该扫到 Calculator 一项（Readme 是噪声），实际 " items.Length)
            Yunit.Assert(items[1].aliasName = "计算器"
                , "扫盘路径也必须挂别名（三条建项路径的唯一入口），实际 [" items[1].aliasName "]")
            Yunit.Assert(seenKeys.Has("calculator"), "真名（小写）应登记进去重集合")
            Yunit.Assert(!seenKeys.Has("计算器")
                , "别名绝不能登记进去重集合（否则 UWP 的「计算器」会被整条挤掉）")
            Yunit.Assert(seenKeys.Count = 1, "去重集合只应有 1 个键，实际 " seenKeys.Count)
            ; 端到端：真实合并路径里「Calculator(.lnk)」与「计算器(UWP 缓存)」必须共存
            FileAppend "#" A_Now "`n"
                . "计算器`tMicrosoft.WindowsCalculator_8wekyb3d8bbwe!App`n", aliasCache, "UTF-8-RAW"
            LAUNCHER_UWP_CACHE := aliasCache
            LauncherMergeShellCache(&items, seenKeys)
            Yunit.Assert(items.Length = 2
                , "Calculator 与「计算器」是两条不同入口，应共存，实际 " items.Length)
            Yunit.Assert(IsObject(QaFindByName(items, "Calculator")), "英文名 .lnk 项应仍在")
            Yunit.Assert(IsObject(QaFindByName(items, "计算器"))
                , "UWP 的中文名项应仍在（别名不许把它挤掉）")
        } finally {
            LAUNCHER_UWP_CACHE := savedCache
            try DirDelete(aliasDir, true)
            if FileExist(aliasCache)
                try FileDelete aliasCache
        }
    }

    ; ---- ⑧ 端到端（真索引）：用户报的中文查询在真实开始菜单上必须能命中 ----
    ; ⚠️ 这条依赖本机开始菜单内容：没有对应 .lnk 的机器上按「跳过」处理并留痕（不让它红）。
    ;    跨机器的稳定性由前几条纯函数断言保证，这条只做「真数据上确实通了」的冒烟。
    test_别名_端到端真索引() {
        items := LauncherBuildIndex()
        Yunit.Assert(items.Length > 0, "开始菜单应至少索引到一项，实际 " items.Length)
        cases := [["记事本", "Notepad"], ["画图", "Paint"], ["calc", "Calculator"]]
        for probeCase in cases {
            query := probeCase[1]
            expectedName := probeCase[2]
            if !IsObject(QaFindByName(items, expectedName)) {
                QaNote("本机开始菜单无 " expectedName ".lnk（Accessories 快捷方式），跳过「"
                    . query " → " expectedName "」")
                Yunit.Assert(true, "本机无 " expectedName " 快捷方式，跳过「" query "」")
                continue
            }
            hits := LauncherRank(items, query, 5)
            Yunit.Assert(hits.Length > 0
                , "「" query "」在真实索引上应有结果，实际空（别名通道没生效？）")
            Yunit.Assert(IsObject(QaFindByName(hits, expectedName))
                , "「" query "」应命中 " expectedName "，实际首位 ["
                    . (hits.Length ? hits[1].name : "<空>") "]")
        }
    }

    ; ---- ⑨ 标题 / 副标题：别名项**标题取中文别名**，英文原名降为副标题 ----
    ; 契约（2026-11 用户反馈「搜出来的设置项中文只显示英文名」）：
    ;   · 有别名 → 标题 = 中文别名（视线落点）、副标题 = 英文原名（按英文名搜索时仍能对上号）；
    ;   · 无别名 → 标题 = 原名、副标题 = 空串（本用例的第 2 项钉这一条没被改坏）；
    ;   · ⚠️ 只改这两个**展示字段**：索引项本体（name/key）不动，去重与打分都不看别名。
    test_别名_副标题() {
        apps := LauncherItemsFromApps([MakeAliasedItem("Notepad"), MakeFakeItem("Visual Studio Code")])
        Yunit.Assert(apps.Length = 2, "应产出 2 个显示项，实际 " apps.Length)
        Yunit.Assert(apps[1]["name"] = "记事本"
            , "带别名的项标题应是中文别名「记事本」，实际 [" apps[1]["name"] "]")
        Yunit.Assert(apps[1]["sub"] = "Notepad"
            , "带别名的项副标题应是英文原名「Notepad」，实际 [" apps[1]["sub"] "]")
        Yunit.Assert(apps[2]["name"] = "Visual Studio Code"
            , "没有别名的项标题仍是原名，实际 [" apps[2]["name"] "]")
        Yunit.Assert(apps[2]["sub"] = "", "没有别名的项副标题应是空串，实际 [" apps[2]["sub"] "]")
        ; 历史索引项（没有 aliasName 字段）不能抛错：HasProp 兜底必须仍在
        legacy := {name: "Notepad", path: "x", kind: "app", key: "notepad", initials: "n"
            , pyFull: "", pyInitials: ""}
        caughtLegacy := ""
        legacyApps := []
        try legacyApps := LauncherItemsFromApps([legacy])
        catch as err {
            caughtLegacy := err.Message
        }
        Yunit.Assert(caughtLegacy = ""
            , "缺 aliasName 字段的历史索引项不该抛异常，实际：" caughtLegacy)
        if (caughtLegacy = "")
            Yunit.Assert(legacyApps[1]["sub"] = ""
                , "缺字段时副标题应为空串，实际 [" legacyApps[1]["sub"] "]")
    }

    ; ---- ⑨② 设置项：标题 = 原名，副标题 = 它指向哪里（一类名）----
    ; 「::{GUID} 原样露出来非常难看」：副标题走 LauncherSettingLabel 一类名，
    ;   与状态栏正文同源（阈值 12 只写一处，见 test_设置项_状态栏正文）。
    ; ⚠️ 副标题只填 sub：**标题绝不能被它污染**（用户按原名搜到的那一项要还对得上原名）。
    ; 夹具内联构造对象字面量：设置项的 path 必须是 ms-settings: / ::{GUID}，
    ;   MakeFakeItem 造的是 "C:\fake\*.lnk"，套不上副标题分支。
    test_设置项_副标题为一类名() {
        msItem := {name: "显示设置", path: "ms-settings:display", kind: "setting"
            , key: "显示设置", initials: "", pyFull: "", pyInitials: ""}
        cpItem := {name: "电源选项", kind: "setting", key: "电源选项"
            , path: "::{21EC2020-3AEA-1069-A2DD-08002B30309D}\::{025A5937-A6BE-4686-A844-36FE4BEC8B6D}"
            , initials: "", pyFull: "", pyInitials: ""}
        apps := LauncherItemsFromApps([msItem, cpItem])
        Yunit.Assert(apps.Length = 2, "应产出 2 个显示项，实际 " apps.Length)

        Yunit.Assert(apps[1]["sub"] = "Windows 设置"
            , "ms-settings: 项副标题应是「Windows 设置」，实际 [" apps[1]["sub"] "]")
        Yunit.Assert(apps[1]["name"] = "显示设置"
            , "ms-settings: 项标题仍是原名「显示设置」，实际 [" apps[1]["name"] "]")

        Yunit.Assert(apps[2]["sub"] = "控制面板"
            , "::{GUID} 项副标题应是「控制面板」，实际 [" apps[2]["sub"] "]")
        Yunit.Assert(apps[2]["name"] = "电源选项"
            , "::{GUID} 项标题仍是原名「电源选项」，实际 [" apps[2]["name"] "]")

        ; 副标题是给人看的：不得把 ::{GUID} 原样漏到界面上
        Yunit.Assert(!InStr(apps[2]["sub"], "::{")
            , "副标题不得出现 ::{（GUID 原样露出），实际 [" apps[2]["sub"] "]")
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_launcher.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(LauncherUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

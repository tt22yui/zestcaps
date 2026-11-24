; ==================================================================
; 单元测试：Launcher 模块 —— 打分档位 / 取前 N / 最近使用加权（frecency）/ UWP 清单解析 /
;           中文拼音（查表、全拼与首字母派生、拼音打分档位）
; 覆盖纯函数：
;   Match.ahk   —— LauncherScore、LauncherScoreText、LauncherScorePinyin、LauncherRank、LauncherRankRecent
;   Pinyin.ahk  —— LauncherPinyinEnsure / PinyinOf / HasCjk / IsPinyinQuery / PinyinFields
;   Index.ahk   —— LauncherApplyPinyin / LauncherUwpParse / LauncherUwpStampOf / LauncherUwpFresh
;   Usage.ahk   —— LauncherUsageParseValue / ParseSection / BoostFor / DaysSince / Record / Load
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

; 测试用的 usage 文件：指到临时目录，绝不碰用户真实的 Data\launcher_usage.ini
LAUNCHER_USAGE_FILE := A_Temp "\_tmp_launcher_usage_unit.ini"

; 测试用的 boost 表与 boost 函数
; ⚠️ 必须是具名函数 + global：箭头函数里读模块全局会被当成未赋值的局部变量
TestBoostTable := Map()
TestBoostOf(item) {
    global TestBoostTable
    return TestBoostTable.Get(item.name, 0)
}

; 造一个假索引项（字段与 Index.ahk 真实产出保持一致：key / initials / pyFull / pyInitials）
; 拼音字段走 LauncherApplyPinyin（生产代码同一条路），避免测试自己另造一套口径
MakeFakeItem(name) {
    item := {name: name, path: "C:\fake\" name ".lnk", kind: "app"}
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

    ; ---- 空查询 = 最近使用：按 boost 降序、无记录返回空数组 ----
    test_空查询最近使用() {
        global TestBoostTable
        a := MakeFakeItem("WeChat")
        b := MakeFakeItem("Terminal")
        c := MakeFakeItem("Typora")
        TestBoostTable := Map("WeChat", 12, "Terminal", 30)
        recent := LauncherRank([a, b, c], "", 8, TestBoostOf)
        Yunit.Assert(recent.Length = 2, "只用有记录的项，实际 " recent.Length)
        Yunit.Assert(recent[1].name = "Terminal", "boost 高的应排第一，实际 " recent[1].name)
        Yunit.Assert(recent[2].name = "WeChat", "boost 低的排第二，实际 " recent[2].name)
        Yunit.Assert(LauncherRank([a, b, c], "", 8, 0).Length = 0, "没有 boostFn 时应返回空数组")
        TestBoostTable := Map()
        Yunit.Assert(LauncherRank([a, b, c], "", 8, TestBoostOf).Length = 0, "全部无记录时应返回空数组")
        ; limit 同样生效
        TestBoostTable := Map("WeChat", 12, "Terminal", 30, "Typora", 6)
        Yunit.Assert(LauncherRank([a, b, c], "", 1, TestBoostOf).Length = 1, "limit=1 应只返回 1 条")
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

    ; ---- usage 加分：近 3 天 +20 / 近 14 天 +10 / 次数 ×2，总上限 30 ----
    test_usage加分() {
        now := "20261120213000"
        Yunit.Assert(LauncherUsageBoostFor(0, now, now) = 20, "刚用过 +20")
        Yunit.Assert(LauncherUsageBoostFor(5, now, now) = 30, "5 次 (10) + 20 = 30，不应超上限")
        Yunit.Assert(LauncherUsageBoostFor(20, now, now) = 30, "次数加分封顶后仍受总上限约束")
        Yunit.Assert(LauncherUsageBoostFor(0, "20261110213000", now) = 10, "10 天前应为 +10")
        Yunit.Assert(LauncherUsageBoostFor(3, "20261110213000", now) = 16, "10 天前 + 3 次 = 10 + 6")
        Yunit.Assert(LauncherUsageBoostFor(0, "20260101000000", now) = 0, "很久以前不加新鲜度分")
        Yunit.Assert(LauncherUsageBoostFor(4, "20260101000000", now) = 8, "很久以前只算次数")
        Yunit.Assert(LauncherUsageBoostFor(0, "", now) = 0, "时刻缺失不加新鲜度分")
        Yunit.Assert(LauncherUsageDaysSince("", now) = LAUNCHER_USAGE_DAYS_UNKNOWN, "时刻缺失应按「很久以前」处理")
        Yunit.Assert(LauncherUsageDaysSince(now, now) = 0, "同刻应为 0 天")
        Yunit.Assert(LauncherUsageDaysSince("20261121213000", now) = 0, "未来时刻按 0 天（改过系统时间）")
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
        ; 四类快捷方式来源都算「应用」：图标解析、ShellExecute 运行、计入最近使用都走同一分支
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
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_launcher.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(LauncherUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

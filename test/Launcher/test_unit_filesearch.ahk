; ==================================================================
; 单元测试：启动器文件搜索 —— 文件名打分 / 目录扫描（深度·上限·排除自身）/
;           缓存写读往返 / 结果合并去重（含应用项混入的 isDir 兜底）/ 命中缩小
; 覆盖纯函数：
;   FileIndex.ahk —— LauncherFileExpandEnv / ResolveFolders / TrimDir / IsDriveRoot /
;                    IsUnder / CacheFresh / MakeItem / ScoreName / EntryBetter /
;                    CacheText / ParseCache / ScanSync / IndexReset / IndexSearch
;   FileSearch.ahk —— LauncherFilePathKey / LauncherFileMerge（含「同分混入应用项」「同分时
;                     文件夹优先」两条回归）/
;                     LauncherFileSearch（命中缩小 + 显示条数不许污染缩小集）
; 说明：LauncherFileParseQuery 已随「判定只留一处」删除，文件模式解析的断言见
;       test_unit_launcher.ahk 的 test_Parse关键字解析
; 单跑：AutoHotkey64 test\Launcher\test_unit_filesearch.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; 判定：失败数 > 0 时退出码非 0；详细结果见 junit_unit_filesearch.xml 与 stdout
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
#Include "..\..\src\Launcher\FileIndex.ahk"
#Include "..\..\src\Launcher\FileSearch.ahk"

; ---- 测试隔离：不扫真实目录、不碰真实缓存 ----
LauncherFileAutoStart := false
LAUNCHER_FILE_CACHE := A_Temp "\_tmp_launcher_files_unit.txt"

; 造一个假目录树（真实落盘，扫描逻辑走真实文件 API）
MakeFakeTree(root) {
    if DirExist(root)
        DirDelete(root, true)
    DirCreate(root)
    DirCreate(root "\l1")
    DirCreate(root "\l1\l2")
    DirCreate(root "\l1\l2\l3")
    DirCreate(root "\skipme")
    FileAppend "top", root "\top.txt"
    FileAppend "a", root "\l1\a.txt"
    FileAppend "b", root "\l1\l2\b.txt"
    FileAppend "c", root "\l1\l2\l3\c.txt"
    FileAppend "x", root "\skipme\x.txt"
}

class FileSearchUnitTest {
    ; ---- 文件名打分：100 完全相同 / 90 前缀 / 80 词首 / 60 包含（越靠前越高）/ 0 不匹配 ----
    test_文件名打分档位() {
        Yunit.Assert(LauncherFileScoreName("report", "report", "r") = 100
            , "完全相同应为 100，实际 " LauncherFileScoreName("report", "report", "r"))
        Yunit.Assert(LauncherFileScoreName("report", "report2.txt", "r") = 90
            , "前缀应为 90，实际 " LauncherFileScoreName("report", "report2.txt", "r"))
        ; 词首档 = 首字母串前缀（LauncherInitials("annual report.txt") = "art"）
        Yunit.Assert(LauncherInitials("annual report.txt") = "art"
            , "首字母串应为 art，实际 [" LauncherInitials("annual report.txt") "]")
        Yunit.Assert(LauncherFileScoreName("art", "annual report.txt", "art") = 80
            , "词首应为 80，实际 " LauncherFileScoreName("art", "annual report.txt", "art"))
        ; 包含档：位置越靠前分越高（myreport.txt 的 report 从第 3 个字符开始 → 60 - 2 = 58）
        Yunit.Assert(LauncherFileScoreName("report", "myreport.txt", "m") = 58
            , "包含档应为 58，实际 " LauncherFileScoreName("report", "myreport.txt", "m"))
        Yunit.Assert(LauncherFileScoreName("report", "xxxreport.txt", "x") = 57
            , "越靠后分越低（应为 57），实际 " LauncherFileScoreName("report", "xxxreport.txt", "x"))
        Yunit.Assert(LauncherFileScoreName("report", "xxxreport.txt", "x") < LauncherFileScoreName("report", "myreport.txt", "m")
            , "靠前的包含命中应高于靠后的")
        Yunit.Assert(LauncherFileScoreName("zzz", "report.txt", "r") = 0, "不匹配应为 0")
        Yunit.Assert(LauncherFileScoreName("", "report.txt", "r") = 0, "空查询应为 0")
        Yunit.Assert(LauncherFileScoreName("r", "", "r") = 0, "空文件名应为 0")
    }

    ; ---- 路径工具：环境变量展开 / 去尾斜杠 / 驱动根 / 前缀判定 ----
    test_路径工具() {
        global FILE_SEARCH_FOLDERS_DEFAULT
        tempDir := EnvGet("TEMP")
        Yunit.Assert(LauncherFileExpandEnv("%TEMP%\sub") = tempDir "\sub"
            , "环境变量应被展开，实际 [" LauncherFileExpandEnv("%TEMP%\sub") "]")
        Yunit.Assert(LauncherFileExpandEnv("no-var") = "no-var", "无变量时应原样返回")
        Yunit.Assert(LauncherFileTrimDir("C:\Users\") = "C:\Users", "应去掉尾部反斜杠")
        Yunit.Assert(LauncherFileTrimDir("C:\") = "C:\", "驱动根目录不应被削成 C:")
        Yunit.Assert(LauncherFileIsDriveRoot("C:\"), "C:\\ 应判为驱动根")
        Yunit.Assert(!LauncherFileIsDriveRoot("C:\Users"), "C:\Users 不是驱动根")
        Yunit.Assert(LauncherFileIsUnder("c:\a\b", "c:\a"), "子目录应命中")
        Yunit.Assert(LauncherFileIsUnder("c:\a", "c:\a"), "自身应命中")
        Yunit.Assert(!LauncherFileIsUnder("c:\ab", "c:\a"), "同前缀但不同目录不应命中")
        ; ⚠️ AHK v2 实测：字符串里「空白 + 分号」仍会被当成注释起点，分号必须用 `; 转义
        list := LauncherFileResolveFolders("%TEMP%\a`; c:\b `; %TEMP%\a")
        Yunit.Assert(list.Length = 2, "重复目录应去重（应得 2 条，实际 " list.Length "）")
        Yunit.Assert(list[1] = tempDir "\a", "第一项应展开为 " tempDir "\a，实际 [" list[1] "]")
        Yunit.Assert(list[2] = "c:\b", "第二项应为 c:\b，实际 [" list[2] "]")
        ; 内置索引默认覆盖「桌面 + 下载」：这两处是「刚拿到、还没归类」的东西，
        ; 开始菜单由应用索引负责
        Yunit.Assert(LauncherFileResolveFolders("").Length = 2
            , "空文本应回退到两个默认目录（" FILE_SEARCH_FOLDERS_DEFAULT "），实际 "
                LauncherFileResolveFolders("").Length)
        Yunit.Assert(LauncherFileResolveFolders("")[1] = LauncherFileTrimDir(LauncherFileExpandEnv("%USERPROFILE%\Desktop"))
            , "第一个默认目录应为桌面，实际 [" LauncherFileResolveFolders("")[1] "]")
        Yunit.Assert(LauncherFileResolveFolders("")[2] = LauncherFileTrimDir(LauncherFileExpandEnv("%USERPROFILE%\Downloads"))
            , "第二个默认目录应为下载，实际 [" LauncherFileResolveFolders("")[2] "]")
    }

    ; ---- 缓存时间戳新鲜度 ----
    test_缓存新鲜度() {
        Yunit.Assert(LauncherFileCacheFresh("20261120213000", "20261120223000", 60), "59 分钟内应新鲜")
        Yunit.Assert(LauncherFileCacheFresh("20261120213000", "20261120223000", 60), "恰好 60 分钟算新鲜")
        Yunit.Assert(!LauncherFileCacheFresh("20261120213000", "20261120223100", 60), "超过 60 分钟应过期")
        Yunit.Assert(!LauncherFileCacheFresh("", "20261120223000", 60), "时间戳缺失应过期")
        Yunit.Assert(!LauncherFileCacheFresh("2026", "20261120223000", 60), "时间戳非法应过期")
        Yunit.Assert(LauncherFileCacheFresh("20261120213000", "20261119000000", 60), "时间戳在未来应按新鲜处理")
    }

    ; ---- 扫描：深度 / 条目上限 / 排除自身（子目录）----
    test_扫描深度上限与排除() {
        root := A_Temp "\_tmp_filesearch_scan"
        MakeFakeTree(root)
        try {
            ; 深度 1：只收根目录的直接子项（top.txt + l1 + skipme 三个目录/文件）
            items1 := LauncherFileScanSync(root, 1, 1000, root "\nope")
            Yunit.Assert(items1.Length = 3, "深度 1 应得 3 项，实际 " items1.Length)
            ; 深度 2：多出 skipme\x.txt、l1\a.txt 与 l1\l2（共 6 项）
            items2 := LauncherFileScanSync(root, 2, 1000, root "\nope")
            Yunit.Assert(items2.Length = 6, "深度 2 应得 6 项，实际 " items2.Length)
            ; 深度 0 = 不限：5 个文件 + 4 个目录（含 l3）
            itemsAll := LauncherFileScanSync(root, 0, 1000, root "\nope")
            Yunit.Assert(itemsAll.Length = 9, "不限深度应得 9 项，实际 " itemsAll.Length)
            ; 条目上限：超过上限就提前收工
            itemsLimited := LauncherFileScanSync(root, 0, 2, root "\nope")
            Yunit.Assert(itemsLimited.Length = 2, "上限 2 应只得 2 项，实际 " itemsLimited.Length)
            ; 排除自身/子目录：skipme 及其内容都不该进索引
            itemsExcluded := LauncherFileScanSync(root, 0, 1000, root "\skipme")
            for item in itemsExcluded
                Yunit.Assert(!InStr(StrLower(item.path), StrLower(root "\skipme"))
                    , "被排除目录下的条目不应出现：" item.path)
            ; 目录标记：l1 应被标记为文件夹
            foundDir := false
            for item in items2
                if (item.name = "l1")
                    foundDir := item.isDir
            Yunit.Assert(foundDir, "子目录应带 isDir 标记")
        } finally {
            if DirExist(root)
                DirDelete(root, true)
        }
    }

    ; ---- 缓存写 → 读往返（目录靠尾部反斜杠标记，文件不带）----
    test_缓存写读往返() {
        items := []
        items.Push(LauncherFileMakeItem("C:\fake\a.txt", false))
        items.Push(LauncherFileMakeItem("C:\fake\dir", true))
        text := LauncherFileCacheText(items)
        Yunit.Assert(SubStr(text, 1, 1) = "#", "首行应是时间戳（# 开头），实际 [" SubStr(text, 1, 20) "]")
        parsed := LauncherFileParseCache(text)
        Yunit.Assert(StrLen(parsed.stamp) = 14, "时间戳应为 14 位，实际 [" parsed.stamp "]")
        Yunit.Assert(parsed.entries.Length = 2, "应解析出 2 条，实际 " parsed.entries.Length)
        Yunit.Assert(parsed.entries[1].path = "C:\fake\a.txt" && !parsed.entries[1].isDir
            , "第一条应是文件 C:\fake\a.txt")
        Yunit.Assert(parsed.entries[2].path = "C:\fake\dir" && parsed.entries[2].isDir
            , "第二条应是目录 C:\fake\dir（尾部反斜杠只用于标记，读回时去掉）")
        ; 空文本 / 无时间戳首行都不应抛
        Yunit.Assert(LauncherFileParseCache("").entries.Length = 0, "空文本应得空数组")
        noStamp := LauncherFileParseCache("C:\x\y.txt")
        Yunit.Assert(noStamp.stamp = "" && noStamp.entries.Length = 1, "无时间戳首行也应能解析出条目")
        ; 带 BOM 的缓存首行仍应识别出时间戳（否则缓存会被永久判过期）
        withBom := Chr(0xFEFF) "#20261120213000`nC:\x\y.txt`n"
        Yunit.Assert(LauncherFileParseCache(withBom).stamp = "20261120213000", "BOM 不应影响时间戳解析")
    }

    ; ---- 文件模式解析的相关断言已迁到 LauncherParse（LauncherFileParseQuery 已删除）----
    ; 关键字分流只有一处实现：Launcher.ahk 的 LauncherParse 先判文件模式、再判 blank/cmd/url/text；
    ; 见 test_unit_launcher.ahk 的 test_Parse关键字解析。

    ; ---- 回归：文件结果里混入应用索引项（没有 isDir 字段）时，排序阶段不许抛 ----
    ; 背景：FileSearch.ahk 把 LauncherAppMatches 的 app/taskbar/manual/uwp 项 Push 进 internal，
    ; 而 LauncherFileEntryBetter 在「两条同分」时会比较文件夹优先 → 直接读 isDir 必抛
    ; "no property named isDir"。关键在于它发生在**排序阶段**（早于渲染）：只修渲染层的话
    ; 用户看到的「文件模式打字后列表不动」根本不会好，异常只是换了个位置。
    test_合并时混入应用项不抛() {
        appItem := {name: "Git Bash", key: "git bash", initials: "gb"
            , path: "C:\fake\Git Bash.lnk", kind: "app", pyFull: "", pyInitials: ""}
        fileItem := LauncherFileMakeItem("C:\fake\git-notes.md", false)   ; 两者都是前缀档 90
        merged := []
        caught := ""
        try
            merged := LauncherFileMerge("git", [appItem, fileItem], 10)
        catch as err
            caught := err.Message
        Yunit.Assert(caught = "", "同分混入应用项不应抛异常，实际：" caught)
        Yunit.Assert(merged.Length = 2, "两条都应保留，实际 " merged.Length)
        ; 用路径键比对，别比 name（将来改显示名会把它搞红）
        got := Map()
        for it in merged
            got[LauncherFilePathKey(it)] := true
        Yunit.Assert(got.Has(LauncherFilePathKey(appItem))
            , "应用项应仍在结果里，key=[" LauncherFilePathKey(appItem) "]")
        Yunit.Assert(got.Has(LauncherFilePathKey(fileItem))
            , "文件项应仍在结果里，key=[" LauncherFilePathKey(fileItem) "]")
    }

    ; ---- 同分时「文件夹优先」的语义不许被兜底敷衍掉 ----
    ; 只断言「不抛」的话，把兜底写成 return false 也能全绿，但排序语义就没了
    test_同分时文件夹优先() {
        fileA := LauncherFileMakeItem("C:\fake\report-a.txt", false)
        dirA := LauncherFileMakeItem("C:\fake\report-b", true)      ; 同为前缀档 90
        merged := LauncherFileMerge("report", [fileA, dirA], 10)
        Yunit.Assert(merged.Length = 2, "两条都应保留，实际 " merged.Length)
        Yunit.Assert(merged[1].isDir
            , "同分时文件夹应排前，实际第一项 isDir=" (merged[1].HasProp("isDir") ? merged[1].isDir : "缺字段"))
    }

    ; ---- 命中缩小：多打一个字母仍要能命中更长的那个文件 ----
    ; ⚠️ 调用方必须给满额 limit（LAUNCHER_FILE_LIST_MAX）：本函数会把「本次 limit 内的结果」
    ;    写进 LauncherFileSearchLastPaths，而那份集合是下一次输入的 restrictMap。
    ;    矮屏上按「一屏能放几条」缩小 limit，就会出现「多打一个字结果反而变少」——
    ;    显示条数的截断必须发生在渲染层（LauncherBuildView），不能传进这里。
    test_命中缩小在多打一个字母后仍命中() {
        LauncherFileIndexReset(["C:\t\rep1.txt", "C:\t\rep2.txt", "C:\t\rep3.txt", "C:\t\report-zzz.md"])
        first := LauncherFileSearch("rep", 10)
        Yunit.Assert(first.Length = 4, "「rep」应命中 4 条，实际 " first.Length)
        second := LauncherFileSearch("report", 10)
        Yunit.Assert(second.Length = 1
            , "「report」应命中 report-zzz.md（命中缩小不能把更长前缀的真命中丢掉），实际 " second.Length)
        LauncherFileIndexReset([])
    }

    ; ---- 合并去重：按小写路径去重 + limit 生效 ----
    test_合并去重() {
        items := []
        items.Push(LauncherFileMakeItem("C:\a\报告.txt", false))
        items.Push(LauncherFileMakeItem("C:\a\报告2.txt", false))
        items.Push(LauncherFileMakeItem("C:\b\报告3.txt", false))
        merged := LauncherFileMerge("报告", items, 10)
        Yunit.Assert(merged.Length = 3, "应得 3 条，实际 " merged.Length)
        ; 去重键大小写无关：同一条路径换个大小写不应算两条
        dupItems := [LauncherFileMakeItem("C:\A\X.TXT", false), LauncherFileMakeItem("c:\a\x.txt", false)]
        deduped := LauncherFileMerge("x", dupItems, 10)
        Yunit.Assert(deduped.Length = 1, "大小写不同的同一路径应去重为 1 条，实际 " deduped.Length)
        ; limit 生效
        Yunit.Assert(LauncherFileMerge("报告", items, 2).Length = 2, "limit=2 应只返回 2 条")
        Yunit.Assert(LauncherFileMerge("", items, 10).Length = 0, "空查询应返回空数组")
    }

    ; ---- 内置索引检索 + 命中缩小（上次 ≥3 字符且是新查询前缀）----
    test_索引检索与命中缩小() {
        global LauncherFileItems
        ; 命中缩小的意义：结果条数很多时，只在「上次命中集」里继续打分。
        ; 这里用 limit=3 把上次命中集限成 abc1/abc2/abc3，再查「abc7」——
        ; 全量索引本来能命中它，缩小之后应当命中 0 条（这就是缩小的可观测行为）。
        LauncherFileIndexReset(["C:\t\abc1.txt", "C:\t\abc2.txt", "C:\t\abc3.txt"
            , "C:\t\abc4.txt", "C:\t\abc7.txt"])
        Yunit.Assert(LauncherFileIndexCount() = 5, "索引应有 5 项，实际 " LauncherFileIndexCount())
        Yunit.Assert(LauncherFileIndexReady(), "重置后索引应标记为就绪")
        first := LauncherFileSearch("abc", 3)
        Yunit.Assert(first.Length = 3, "「abc」限 3 条应得 3 条，实际 " first.Length)
        ; 「abc7」是「abc」的前缀延伸 → 只在上次那 3 条里打分，abc7 不在其中 → 0 条
        second := LauncherFileSearch("abc7", 10)
        Yunit.Assert(second.Length = 0, "命中缩小后不应命中上次命中集之外的条目，实际 " second.Length)
        ; 不是「上次查询的前缀延伸」→ 回到全量索引
        third := LauncherFileSearch("abc", 10)
        Yunit.Assert(third.Length = 5, "非前缀延伸时不应缩小（应为 5 条），实际 " third.Length)
        ; 这次上次命中集是全部 5 条，「abc4」在其中，缩小后仍能命中 1 条
        fourth := LauncherFileSearch("abc4", 10)
        Yunit.Assert(fourth.Length = 1, "上次命中集已覆盖时应命中 1 条，实际 " fourth.Length)
        ; 空查询会清空缩小状态并返回空
        Yunit.Assert(LauncherFileSearch("", 10).Length = 0, "空查询应返回空数组")
        Yunit.Assert(LauncherFileIndexSearch("abc4", 10).Length = 1, "内置索引检索应命中 abc4.txt")
        Yunit.Assert(LauncherFileIndexSearch("abc4", 10, Map("c:\t\abc4.txt", true)).Length = 1
            , "restrictMap 命中时应返回该项")
        Yunit.Assert(LauncherFileIndexSearch("abc4", 10, Map("c:\t\nope.txt", true)).Length = 0
            , "restrictMap 未命中时应返回空")
        LauncherFileItems := []      ; 收尾：别把假索引留给后续用例
    }

    ; ---- 文件搜索的范围必须包括「开始菜单应用」（应用项没有 isDir，Enter 走应用启动）----
    test_包含开始菜单应用() {
        global LauncherItems
        savedItems := IsSet(LauncherItems) ? LauncherItems : 0
        LauncherItems := [{name: "记事本", key: "记事本", initials: "jsb", path: "notepad.exe", kind: "app"}]
        LauncherFileIndexReset([])                 ; 内置文件索引清空，只剩开始菜单应用可命中
        results := LauncherFileSearch("记事", 5)
        Yunit.Assert(results.Length = 1, "应能搜到开始菜单应用，实际 " results.Length)
        Yunit.Assert(results.Length && results[1].kind = "app", "命中项应保持 kind=app（Enter 走应用启动）")
        LauncherFileSearchReset()
        LauncherItems := savedItems
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_filesearch.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(FileSearchUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

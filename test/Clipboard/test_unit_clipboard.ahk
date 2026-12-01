; ==================================================================
; 单元测试：Clipboard 模块 —— 纯函数层
; 覆盖纯函数：
;   Text.ahk    PlainTextClean / ClipEscape / ClipUnescape / ClipBuildRecord
;               / ClipParseRecord / ClipTruncate / ClipPreviewText
;               / ClipCharUnits / ClipPreviewByPx
;               / ClipNewItem / ClipDisplayOrder / ClipDisplayIndex / ClipApplyLimit
;               / ClipApplyKeepDays / ClipTsExpired
;               / ClipItemIndex（按对象引用定位，供编辑态实时保存的收尾用）
;   ListUI\Motion.ahk  ClipPlacement（浮窗落位纯几何：指示器位置 + 翻上 / 夹取）
; 主题（深浅色判定 / 调色板）见 Common\Theme.ahk，单测在 test\Common\test_unit_theme.ahk
; 单跑：AutoHotkey64 test\Clipboard\test_unit_clipboard.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; 判定：失败数 > 0 时退出码非 0；详细结果见 junit_unit_clipboard.xml 与 stdout
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
; 追加 #Warn All, Off：单测只 include Clipboard 链，未 include DebugLog，
; Store/History/ListUI 内引用的跨模块函数名会被误报 UseUnsetLocal（正式运行不含此问题）
#Warn All, Off

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
#Include "..\..\src\Clipboard\Clipboard.ahk"

; 供本文件多处复用的固定时间戳（14 位）
CLIP_TS_TEST := "20260928143000"

; 供浮窗落位测试复用的固定工作区（1920×1080，左上角为原点）
CLIP_WA_TEST := {l: 0, t: 0, r: 1920, b: 1080}

class ClipboardUnitTest {
    ; ================= PlainTextClean =================
    test_去首尾空白() {
        Yunit.Assert(PlainTextClean("  hello  ") = "hello", "首尾空格应被去除")
        Yunit.Assert(PlainTextClean("`thello`t") = "hello", "首尾制表符应被去除")
        Yunit.Assert(PlainTextClean("`r`n  hi  `r`n") = "hi", "首尾换行应被去除")
        Yunit.Assert(PlainTextClean(" `t`r`n hello `n`r`t ") = "hello", "混合空白应被去除")
    }

    test_保留内部空白() {
        Yunit.Assert(PlainTextClean("  a b  ") = "a b", "内部空格应保留")
        Yunit.Assert(PlainTextClean("a`r`nb") = "a`r`nb", "内部换行应保留")
        Yunit.Assert(PlainTextClean("`ta`tb`t") = "a`tb", "内部制表符应保留")
    }

    test_边界输入() {
        Yunit.Assert(PlainTextClean("") = "", "空串应仍为空串")
        Yunit.Assert(PlainTextClean("   ") = "", "全空格应被清成空串")
        Yunit.Assert(PlainTextClean("`t`r`n ") = "", "全空白应被清成空串")
        Yunit.Assert(PlainTextClean("x") = "x", "单字符应原样返回")
    }

    test_不改变非字符串内容语义() {
        ; 清洗只做首尾裁剪：数字/符号/中文内容不得被改写
        Yunit.Assert(PlainTextClean("  中文 测试 ") = "中文 测试", "中文与内部空格应保留")
        Yunit.Assert(PlainTextClean(" 123 ") = "123", "数字串应保留")
        Yunit.Assert(PlainTextClean(" a=b;c ") = "a=b;c", "符号应保留")
    }

    ; ================= 转义 / 反转义 =================
    test_转义覆盖四类特殊字符() {
        Yunit.Assert(ClipEscape("\") = "\\", "单个反斜杠应变两个")
        Yunit.Assert(ClipEscape("`r") = "\r", "回车应转义为 \\r")
        Yunit.Assert(ClipEscape("`n") = "\n", "换行应转义为 \\n")
        Yunit.Assert(ClipEscape("`t") = "\t", "制表符应转义为 \\t")
    }

    test_转义不重复处理已转义内容() {
        ; 反斜杠必须最先转，否则 "\r" 这类「原本就长得像转义」的文本会被二次转义
        Yunit.Assert(ClipEscape("\r") = "\\r", "字面 \\r 应变成反斜杠 + 字母 r，不得被当成 CR")
        Yunit.Assert(ClipEscape("C:\temp\a.txt") = "C:\\temp\\a.txt", "Windows 路径应逐个反斜杠加倍")
    }

    test_反转义还原四类特殊字符() {
        cases := [
            ["\n", "`n"], ["\r", "`r"], ["\t", "`t"], ["\\", "\"],
            ["C:\\temp\\a.txt", "C:\temp\a.txt"],
            ["第一行\n第二行\n", "第一行`n第二行`n"],
            ["a\tb\rc\nd", "a`tb`rc`nd"],
        ]
        for c in cases
            Yunit.Assert(ClipUnescape(c[1]) = c[2], "反转义应还原: [" c[1] "] -> 实际 [" ClipUnescape(c[1]) "]")
    }

    test_反转义边界() {
        Yunit.Assert(ClipUnescape("") = "", "空串应仍为空串")
        Yunit.Assert(ClipUnescape("abc") = "abc", "无反斜杠时应原样返回（快路径）")
        Yunit.Assert(ClipUnescape("a\") = "a\", "末尾孤立反斜杠应保留而不是被吞掉")
        Yunit.Assert(ClipUnescape("a\qb") = "a\qb", "未知转义 \q 应原样保留两个字符")
        Yunit.Assert(ClipUnescape("中文\q中文") = "中文\q中文", "未知转义不应破坏中文")
    }

    test_转义反转义往返一致() {
        samples := ["", "纯文本", "a`tb", "行1`n行2", "行1`r`n行2", "C:\a\b\", "\", "`n", "\q", "混合 `t 换行`n 反斜杠\"]
        for s in samples
            Yunit.Assert(ClipUnescape(ClipEscape(s)) = s, "往返应完全一致: [" s "]")
    }

    ; ================= 落盘记录 =================
    test_构建记录格式() {
        rec := ClipBuildRecord(CLIP_TS_TEST, false, "hello")
        Yunit.Assert(rec = CLIP_TS_TEST "`t0`thello", "未置顶记录的置顶位应为 0")
        rec2 := ClipBuildRecord(CLIP_TS_TEST, true, "hi")
        Yunit.Assert(rec2 = CLIP_TS_TEST "`t1`thi", "置顶记录的置顶位应为 1")
    }

    test_解析记录成功() {
        pinned := false
        outText := ""
        ok := ClipParseRecord(CLIP_TS_TEST "`t0`thello", &pinned, &outText)
        Yunit.Assert(ok, "合法记录应解析成功")
        Yunit.Assert(pinned = false, "置顶位 0 应解析为 false")
        Yunit.Assert(outText = "hello", "正文应正确取出")
        ok2 := ClipParseRecord(CLIP_TS_TEST "`t1`thi", &pinned, &outText)
        Yunit.Assert(ok2 && pinned, "置顶位 1 应解析为 true")
    }

    test_解析记录自动反转义() {
        ; 记录文本字段里的 \t 是「反斜杠 + t」两个字符，落盘转义，不是真制表符
        pinned := false
        outText := ""
        ok := ClipParseRecord(CLIP_TS_TEST "`t0`t" "a\\b\tc", &pinned, &outText)
        Yunit.Assert(ok, "含转义的记录应解析成功")
        Yunit.Assert(outText = "a\b" Chr(9) "c", "正文应反转义为单反斜杠与制表符，实际 [" outText "]")
    }

    test_解析记录拒绝坏行() {
        pinned := false
        outText := ""
        Yunit.Assert(!ClipParseRecord("", &pinned, &outText), "空行应解析失败")
        Yunit.Assert(!ClipParseRecord("没有制表符", &pinned, &outText), "缺字段应解析失败")
        Yunit.Assert(!ClipParseRecord(CLIP_TS_TEST "`thello", &pinned, &outText), "只有 2 段应解析失败")
        Yunit.Assert(!ClipParseRecord(CLIP_TS_TEST "`t0`ta`tb", &pinned, &outText), "4 段应解析失败")
        Yunit.Assert(!ClipParseRecord("2026092814300`t0`thello", &pinned, &outText), "13 位时间戳应解析失败")
        Yunit.Assert(!ClipParseRecord("202609281430000`t0`thello", &pinned, &outText), "15 位时间戳应解析失败")
        Yunit.Assert(!ClipParseRecord("20260928ABC000`t0`thello", &pinned, &outText), "非数字时间戳应解析失败")
        Yunit.Assert(!ClipParseRecord(CLIP_TS_TEST "`t2`thello", &pinned, &outText), "置顶位为 2 应解析失败")
        Yunit.Assert(!ClipParseRecord(CLIP_TS_TEST "`tx`thello", &pinned, &outText), "置顶位非数字应解析失败")
    }

    test_记录构建解析往返() {
        samples := ["", "单行", "多`n行文本", "带`t制表符", "C:\\Program Files\\x", "尾随反斜杠\\"]
        for s in samples {
            rec := ClipBuildRecord(CLIP_TS_TEST, true, s)
            pinned := false
            outText := "脏值"
            ok := ClipParseRecord(rec, &pinned, &outText)
            Yunit.Assert(ok && pinned && outText = s, "往返应一致: [" s "] 实际 [" outText "]")
        }
    }

    ; ================= 截断 / 预览 =================
    test_截断() {
        Yunit.Assert(ClipTruncate("abc", 5) = "abc", "不超长应原样返回")
        Yunit.Assert(ClipTruncate("abcdef", 5) = "abcde…", "超长应截断并补省略号")
        Yunit.Assert(ClipTruncate("abcde", 5) = "abcde", "正好等于上限不应补省略号")
        Yunit.Assert(ClipTruncate("abc", 0) = "", "上限为 0 应返回空串")
        Yunit.Assert(ClipTruncate("abc", -1) = "", "负上限应返回空串")
        ; 截断点落在 emoji 的代理对中间：必须整体丢掉半个字符，不能留孤立高位代理（会显示成「�」）
        Yunit.Assert(ClipTruncate("abcde" Chr(0x1F600) "x", 6) = "abcde…"
            , "截断点落在代理对中间时应丢掉半个字符")
        Yunit.Assert(ClipTruncate("abcde" Chr(0x1F600), 7) = "abcde" Chr(0x1F600)
            , "正好截到代理对末尾时应保留完整字符")
    }

    test_预览折叠控制字符() {
        Yunit.Assert(ClipPreviewText("a`r`nb", 100) = "a" CLIP_NEWLINE_MARK "b", "CRLF 应折成一个 ↵")
        Yunit.Assert(ClipPreviewText("a`nb", 100) = "a" CLIP_NEWLINE_MARK "b", "裸 LF 应折成 ↵")
        Yunit.Assert(ClipPreviewText("a`rb", 100) = "a" CLIP_NEWLINE_MARK "b", "裸 CR 应折成 ↵")
        Yunit.Assert(ClipPreviewText("a`tb", 100) = "a b", "制表符应折成空格")
    }

    test_预览不破坏反斜杠() {
        ; 预览不是落盘格式：反斜杠不该被转义，只做控制字符折叠与截断
        Yunit.Assert(ClipPreviewText("C:\temp\x", 100) = "C:\temp\x", "反斜杠路径应原样显示")
    }

    test_预览按宽度截断() {
        ; 语义是「先折 ↵ 再按宽度截断」，故 ↵ 位于截断范围之外时会被切掉
        Yunit.Assert(ClipPreviewText("0123456789`n0123456789", 4) = "0123…", "应折完再按宽度截断")
        Yunit.Assert(ClipPreviewText("ab`ncd", 10) = "ab" CLIP_NEWLINE_MARK "cd", "未超长时 ↵ 应保留")
    }

    test_字符宽度单位() {
        Yunit.Assert(ClipCharUnits("a") = 1, "ASCII 应记 1 个半角单位")
        Yunit.Assert(ClipCharUnits(" ") = 1, "空格应记 1 个半角单位")
        Yunit.Assert(ClipCharUnits("中") = 2, "汉字应记 2 个半角单位")
        Yunit.Assert(ClipCharUnits("，") = 2, "全角标点应记 2 个半角单位")
        Yunit.Assert(ClipCharUnits("") = 0, "空串应记 0 个单位")
    }

    test_按像素宽度预览() {
        ; 半角单位宽 CLIP_PREVIEW_UNIT_PX(6px)：48px = 8 个单位，便于按整算断言
        Yunit.Assert(ClipPreviewByPx("", 100) = "", "空串应返回空串")
        Yunit.Assert(ClipPreviewByPx("abc", 0) = "", "宽度 0 应返回空串")
        Yunit.Assert(ClipPreviewByPx("abc", -5) = "", "负宽度应返回空串")
        Yunit.Assert(ClipPreviewByPx("abc", 100) = "abc", "放得下应原样返回（不补省略号）")
        Yunit.Assert(ClipPreviewByPx("abcdefgh", 48) = "abcdefgh", "正好占满 8 个单位不应补省略号")
        Yunit.Assert(ClipPreviewByPx("abcdefghi", 48) = "abcdefgh…", "超一个半角字符应截断并补省略号")
        Yunit.Assert(ClipPreviewByPx("中文测试啊", 48) = "中文测试…", "全角字符应按 2 个单位计算")
        ; BMP 外字符（emoji）占两个 UTF-16 码元、按 4 个单位记：半个代理绝不能单独进预览
        ;   （控件里会显示成「�」）。54px = 9 个单位，正好用来卡「放得下 / 放不下」的边界。
        Yunit.Assert(ClipPreviewByPx("abcde" Chr(0x1F600), 54) = "abcde" Chr(0x1F600),
            "放得下的 emoji 应保留完整代理对")
        Yunit.Assert(ClipPreviewByPx("abcdefg" Chr(0x1F600), 54) = "abcdefg…",
            "放不下的 emoji 应整体丢弃，不留孤立代理")
        Yunit.Assert(ClipPreviewByPx("abcde" Chr(0xD83D), 54) = "abcde…",
            "尾部残缺的代理应整体截断")
    }

    test_按像素宽度预览先折叠控制字符() {
        Yunit.Assert(ClipPreviewByPx("a`r`nb", 100) = "a" CLIP_NEWLINE_MARK "b", "CRLF 应先折成一个 ↵")
        Yunit.Assert(ClipPreviewByPx("a`tb", 100) = "a b", "制表符应先折成空格")
        ; ↵(U+21B5) 也是全角字符，按 2 个单位算：12px = 2 个单位，只放得下一个 a
        Yunit.Assert(ClipPreviewByPx("a`nb", 12) = "a…", "折出的 ↵ 与汉字同权（占 2 个单位）")
    }

    ; ================= 历史项构造 =================
    test_构造历史项() {
        it := ClipNewItem(CLIP_TS_TEST, 1, "hello")
        Yunit.Assert(it.ts = CLIP_TS_TEST, "时间戳应原样保存")
        Yunit.Assert(it.pinned = true, "置顶标志应转成布尔 true")
        Yunit.Assert(it.text = "hello", "正文应原样保存")
        Yunit.Assert(it.truncated = false, "未超长不应打截断标记")
    }

    test_超长历史项被截断并打标记() {
        big := ""
        while StrLen(big) <= CLIP_MAX_ITEM_CHARS
            big .= "0123456789"
        it := ClipNewItem(CLIP_TS_TEST, false, big)
        Yunit.Assert(it.truncated = true, "超长应打截断标记")
        Yunit.Assert(StrLen(it.text) = CLIP_MAX_ITEM_CHARS, "超长应被截到上限长度")
    }

    ; ================= 排序 =================
    test_显示排序置顶在前() {
        a := ClipNewItem(CLIP_TS_TEST, false, "普通1")
        b := ClipNewItem(CLIP_TS_TEST, true, "置顶1")
        c := ClipNewItem(CLIP_TS_TEST, false, "普通2")
        d := ClipNewItem(CLIP_TS_TEST, true, "置顶2")
        out := ClipDisplayOrder([a, b, c, d])
        Yunit.Assert(out.Length = 4, "排序不应丢条目")
        Yunit.Assert(out[1].text = "置顶1" && out[2].text = "置顶2", "置顶项应聚在最前且保持原相对顺序")
        Yunit.Assert(out[3].text = "普通1" && out[4].text = "普通2", "普通项应聚在后面且保持原相对顺序")
    }

    test_显示排序不改动入参数组() {
        a := ClipNewItem(CLIP_TS_TEST, false, "普通")
        b := ClipNewItem(CLIP_TS_TEST, true, "置顶")
        src := [a, b]
        ClipDisplayOrder(src)
        Yunit.Assert(src[1].text = "普通", "排序函数不得就地重排入参数组")
    }

    test_显示排序空数组() {
        Yunit.Assert(ClipDisplayOrder([]).Length = 0, "空数组排序应仍为空")
    }

    ; ================= 显示行号 -> 新近下标 换算 =================
    test_显示下标换算() {
        ; 新近顺序（ClipItems 的真实排列）：[普通1, 置顶1, 普通2, 置顶2] → 下标 1..4
        items := []
        items.Push(ClipNewItem(CLIP_TS_TEST, false, "普通1"))
        items.Push(ClipNewItem(CLIP_TS_TEST, true, "置顶1"))
        items.Push(ClipNewItem(CLIP_TS_TEST, false, "普通2"))
        items.Push(ClipNewItem(CLIP_TS_TEST, true, "置顶2"))
        ; 显示顺序应为：置顶1(下标2) 置顶2(下标4) 普通1(下标1) 普通2(下标3)
        Yunit.Assert(ClipDisplayIndex(items, 1) = 2, "显示行 1 应映射到下标 2")
        Yunit.Assert(ClipDisplayIndex(items, 2) = 4, "显示行 2 应映射到下标 4")
        Yunit.Assert(ClipDisplayIndex(items, 3) = 1, "显示行 3 应映射到下标 1")
        Yunit.Assert(ClipDisplayIndex(items, 4) = 3, "显示行 4 应映射到下标 3")
    }

    test_显示下标与显示排序一致() {
        ; 钉住不变式：ClipDisplayOrder 的第 row 项，就是 items[ClipDisplayIndex(items, row)]
        ; 两者必须由同一套分区规则得出，否则删除/置顶会改错条目
        items := []
        items.Push(ClipNewItem(CLIP_TS_TEST, false, "a"))
        items.Push(ClipNewItem(CLIP_TS_TEST, true, "b"))
        items.Push(ClipNewItem(CLIP_TS_TEST, false, "c"))
        items.Push(ClipNewItem(CLIP_TS_TEST, true, "d"))
        items.Push(ClipNewItem(CLIP_TS_TEST, false, "e"))
        disp := ClipDisplayOrder(items)
        Yunit.Assert(disp.Length = items.Length, "显示视图不应丢条目")
        Loop disp.Length {
            idx := ClipDisplayIndex(items, A_Index)
            Yunit.Assert(idx >= 1 && idx <= items.Length, "映射出的下标应在范围内")
            ; 逐字段比对，不做对象身份比较（AHK 的 == 对对象按值比较）
            Yunit.Assert(items[idx].text = disp[A_Index].text
                && items[idx].pinned = disp[A_Index].pinned,
                "显示行 " A_Index " 的映射应指向显示顺序里的同一条")
        }
    }

    test_显示下标越界返回零() {
        items := [ClipNewItem(CLIP_TS_TEST, false, "a")]
        Yunit.Assert(ClipDisplayIndex(items, 0) = 0, "行号 0 应返回 0")
        Yunit.Assert(ClipDisplayIndex(items, -3) = 0, "负行号应返回 0")
        Yunit.Assert(ClipDisplayIndex(items, 2) = 0, "超出条数应返回 0")
        Yunit.Assert(ClipDisplayIndex([], 1) = 0, "空数组任何行号都应返回 0")
    }

    test_显示下标全置顶或全普通() {
        onlyPinned := [ClipNewItem(CLIP_TS_TEST, true, "p1"), ClipNewItem(CLIP_TS_TEST, true, "p2")]
        Yunit.Assert(ClipDisplayIndex(onlyPinned, 1) = 1 && ClipDisplayIndex(onlyPinned, 2) = 2,
            "全置顶时应保持原下标")
        onlyRest := [ClipNewItem(CLIP_TS_TEST, false, "r1"), ClipNewItem(CLIP_TS_TEST, false, "r2")]
        Yunit.Assert(ClipDisplayIndex(onlyRest, 1) = 1 && ClipDisplayIndex(onlyRest, 2) = 2,
            "全普通时应保持原下标")
    }

    ; ================= 条数上限 =================
    test_上限只裁普通项() {
        items := []
        Loop 5
            items.Push(ClipNewItem(CLIP_TS_TEST, false, "普通" A_Index))
        items.Push(ClipNewItem(CLIP_TS_TEST, true, "置顶"))
        ; 与 ClipNormalize 同一条流水线：直接在「新→旧」新近顺序上裁剪。
        ; 普通项在新近顺序里天然最新在前，故「留前 limit 条」= 留最新 limit 条
        out := ClipApplyLimit(items, 2)
        Yunit.Assert(out.Length = 3, "2 条普通 + 1 条置顶应剩 3 条")
        Yunit.Assert(out[1].text = "普通1" && out[2].text = "普通2", "普通项应保留最新的两条")
        Yunit.Assert(out[3].text = "置顶", "置顶项应始终保留")
    }

    test_上限函数自身不排序() {
        ; 不变式：ClipApplyLimit 只裁剪、不重排
        ; （ClipNormalize 直接在 ClipItems 的新近顺序上调用它，不要再叠 ClipDisplayOrder）
        items := [ClipNewItem(CLIP_TS_TEST, false, "普通"), ClipNewItem(CLIP_TS_TEST, true, "置顶")]
        out := ClipApplyLimit(items, 5)
        Yunit.Assert(out[1].text = "普通" && out[2].text = "置顶", "ClipApplyLimit 不应自行重排")
    }

    test_上限保留最新的() {
        items := []
        Loop 5
            items.Push(ClipNewItem(CLIP_TS_TEST, false, "第" A_Index "条"))
        out := ClipApplyLimit(items, 3)
        Yunit.Assert(out.Length = 3, "应只留 3 条")
        Yunit.Assert(out[1].text = "第1条" && out[2].text = "第2条" && out[3].text = "第3条",
            "数组已按新→旧排列，应保留最前面的三条")
    }

    test_上限非法值夹取到一() {
        items := [ClipNewItem(CLIP_TS_TEST, false, "a"), ClipNewItem(CLIP_TS_TEST, false, "b")]
        Yunit.Assert(ClipApplyLimit(items, 0).Length = 1, "上限 0 应夹取为 1")
        Yunit.Assert(ClipApplyLimit(items, -5).Length = 1, "负上限应夹取为 1")
    }

    test_上限不小于实际条数() {
        items := [ClipNewItem(CLIP_TS_TEST, false, "a")]
        out := ClipApplyLimit(items, 100)
        Yunit.Assert(out.Length = 1, "上限远大于条数时应原样保留")
    }

    ; ================= 保留时间（ClipApplyKeepDays / ClipTsExpired）=================
    ; 语义：超过 keepDays 天的「普通（非置顶）历史」清理，置顶项永久保留；0 = 不限
    test_保留时间不限时全保留() {
        items := [
            ClipNewItem("20200101120000", false, "旧普通"),
            ClipNewItem("20200101120000", true, "旧置顶"),
            ClipNewItem(CLIP_TS_TEST, false, "新普通"),
        ]
        out := ClipApplyKeepDays(items, 0, "20260110120000")
        Yunit.Assert(out.Length = 3, "不限（0）应保留全部，实际剩 " out.Length)
    }

    test_保留时间清除过期普通项() {
        now := "20260110120000"          ; 3 天阈值 = 20260107120000
        items := [
            ClipNewItem("20260110120000", false, "边界（正好保留期）"),
            ClipNewItem("20260109120000", false, "一天前（保留期内）"),
            ClipNewItem("20260107115959", false, "三天零一秒前（过期）"),
            ClipNewItem("20260107115959", true, "过期的置顶项"),
        ]
        out := ClipApplyKeepDays(items, 3, now)
        Yunit.Assert(out.Length = 3, "3 天应只清掉过期的普通项，实际剩 " out.Length)
        Yunit.Assert(out[1].text = "边界（正好保留期）", "正好等于阈值（保留期边界）应保留")
        Yunit.Assert(out[2].text = "一天前（保留期内）", "保留期内应保留")
        Yunit.Assert(out[3].text = "过期的置顶项", "置顶项即使超期也永久保留")
    }

    test_保留时间时间戳异常不误删() {
        now := "20260110120000"
        items := [
            ClipNewItem("坏时间戳", false, "异常"),
            ClipNewItem("20260107115959", false, "过期"),
        ]
        out := ClipApplyKeepDays(items, 3, now)
        Yunit.Assert(out.Length = 1 && out[1].text = "异常", "时间戳非法应保留（绝不误删），实际剩 " out.Length)
    }

    test_超期判定边界() {
        now := "20260110120000"          ; 阈值 = 20260107120000
        Yunit.Assert(!ClipTsExpired("20260107120000", 3, now), "正好等于阈值应判为未超期")
        Yunit.Assert(ClipTsExpired("20260107115959", 3, now), "早于阈值一秒应判为超期")
        Yunit.Assert(!ClipTsExpired("20260110120000", 0, now), "不限时任何时间戳都不超期")
        Yunit.Assert(!ClipTsExpired("abc", 3, now), "非法时间戳应判为未超期（保守，绝不误删）")
    }

    test_保留时间不改动入参数组() {
        a := ClipNewItem("20200101120000", false, "旧")
        src := [a]
        ClipApplyKeepDays(src, 1, "20260110120000")
        Yunit.Assert(src.Length = 1 && src[1].text = "旧", "裁剪函数不得就地修改入参数组")
    }

    ; ================= 按对象引用定位（实时保存的收尾路径）=================
    ; 编辑态实时保存后，收尾要改的是「当时在编辑的那一条」—— 编辑期间行号会漂移
    ; （浮窗自己写剪贴板 / 其它路径加条目），必须按对象引用定位，按行号会改到别人身上。
    test_按对象引用定位() {
        a := ClipNewItem(CLIP_TS_TEST, false, "甲")
        b := ClipNewItem(CLIP_TS_TEST, false, "乙")
        c := ClipNewItem(CLIP_TS_TEST, false, "丙")
        items := [a, b, c]
        Yunit.Assert(ClipItemIndex(items, a) = 1 && ClipItemIndex(items, c) = 3, "应按对象引用找到下标")
        ; 关键：内容相同的**另一个**对象不是同一条（比引用，不是比值）——
        ;   否则去重时会摘错条目、把用户的另一条删掉
        Yunit.Assert(ClipItemIndex(items, ClipNewItem(CLIP_TS_TEST, false, "甲")) = 0,
            "内容相同的另一个对象不应被当成同一条")
        Yunit.Assert(ClipItemIndex(items, 0) = 0, "非对象应返回 0")
        Yunit.Assert(ClipItemIndex([], a) = 0, "空数组应返回 0")
    }

    ; ================= 浮窗落位（ClipPlacement，纯几何）=================
    ; 统一用 1920×1080 工作区（CLIP_WA_TEST），偏移取 Config.ahk 的规格字面值 ——
    ; 单测只 include Clipboard 链（不含 Config.ahk），故不便引用 IND_* 常量：
    ; 浮窗落在「指示器位置」= 光标右下方的 (+16, +20) 处（指示器在浮窗期间被抑制隐藏，
    ; 由 test_clip_list_gui.ahk 用回调桩断言「开/关成对」）。

    test_落位首选指示器位置() {
        p := ClipPlacement(900, 400, 480, 260, CLIP_WA_TEST, 16, 20)
        Yunit.Assert(p.x = 916 && p.y = 420, "应落在光标右下方（指示器位置），实际 " p.x "," p.y)
    }

    test_落位下方放不下翻到上方() {
        p := ClipPlacement(1400, 900, 480, 260, CLIP_WA_TEST, 16, 20)
        Yunit.Assert(p.y = 620, "下方放不下应整块翻到光标上方（my-h-20），实际 y=" p.y)
        Yunit.Assert(p.y + 260 <= 900, "翻上后应整体在光标上方，实际 y=" p.y)
        Yunit.Assert(p.x = 1416, "水平方向不受翻上影响，实际 " p.x)
    }

    test_落位右下角夹进工作区() {
        ; 光标贴右下角：右、下都放不下，必须夹进工作区而不是跑出去
        p := ClipPlacement(1900, 1070, 480, 260, CLIP_WA_TEST, 16, 20)
        Yunit.Assert(p.x = 1424 && p.y = 790, "应夹到工作区内的极限位置，实际 " p.x "," p.y)
        Yunit.Assert(p.x + 480 <= 1904 && p.y + 260 <= 1060, "不得越出工作区右/下缘，实际 " p.x "," p.y)
    }

    test_落位左上角贴边() {
        p := ClipPlacement(5, 10, 480, 260, CLIP_WA_TEST, 16, 20)
        Yunit.Assert(p.x >= 16 && p.y >= 20, "不得越出工作区左/上缘，实际 " p.x "," p.y)
    }

    test_落位上下都放不下时夹进工作区() {
        ; 工作区很矮（300）且光标靠下：翻到上方仍越出上缘，只能夹回工作区贴住上缘
        wa := {l: 0, t: 0, r: 1920, b: 300}
        p := ClipPlacement(900, 250, 480, 260, wa, 16, 20)
        Yunit.Assert(p.y = 20, "应贴工作区上缘留缝，实际 y=" p.y)
        Yunit.Assert(p.y + 260 <= wa.b, "夹取后不得越出下缘，实际 " p.y + 260)
    }

    test_落位负坐标工作区() {
        ; 显示器在主屏左侧时工作区是负坐标，落位规则不应依赖「坐标为正」
        p := ClipPlacement(-100, 300, 480, 260, {l: -1680, t: 0, r: 0, b: 1000}, 16, 20)
        Yunit.Assert(p.y = 320, "垂直方向按指示器位置落位，实际 y=" p.y)
        Yunit.Assert(p.x = -496, "右侧放不下应夹到工作区右缘留缝，实际 " p.x)
    }

    test_落位恒在工作区内() {
        ; 硬约束：无论光标在哪，浮窗都必须整块落在工作区内（宁可压住光标 / 指示器）
        for cur in [[900, 400], [1000, 60], [1700, 1000], [5, 5], [1915, 1075], [300, 540]] {
            p := ClipPlacement(cur[1], cur[2], 480, 260, CLIP_WA_TEST, 16, 20)
            Yunit.Assert(p.x >= CLIP_WA_TEST.l && p.y >= CLIP_WA_TEST.t
                && p.x + 480 <= CLIP_WA_TEST.r && p.y + 260 <= CLIP_WA_TEST.b,
                "光标 " cur[1] "," cur[2] " 处浮窗不得越出工作区，实际 " p.x "," p.y)
        }
    }

    ; ================= 进 / 退编辑态：钉边（ClipPinnedY，纯几何）=================
    ; 浮窗两种状态高度不同（列表 = 条数行，编辑态固定 10 行），进出时若按**新高度**重算落点，
    ; ClipPlacement 的「下方放不下就翻到光标上方」就会整窗翻面（实测上跳 300px 量级）。
    ; 钉边规则：窗口在锚点下方就钉上缘（高度朝下长）、在锚点上方就钉下缘（朝上长），最后夹进工作区。

    test_钉边下方有空间时上缘不动() {
        ; 锚点 400，列表上缘 420（指示器位置），编辑态高 300 —— 下方放得下
        Yunit.Assert(ClipPinnedY(420, 90, 300, 400, 20, 760) = 420, "下方放得下应钉住上缘原地长高")
    }

    test_钉边下方放不下也不翻面() {
        ; 锚点 900（屏幕下半部）：列表高 90 放得下（上缘 920），编辑态高 300 放不下。
        ; 老实现会翻到光标上方（900-300-20 = 580）；钉边则被工作区夹取，绝不整块翻面
        y := ClipPinnedY(920, 90, 300, 900, 20, 760)
        Yunit.Assert(y = 760, "应被夹到工作区下缘，实际 " y)
        Yunit.Assert(y + 300 > 900, "长高后窗口仍应压在锚点下方，不得整块翻到上方，实际 " y)
    }

    test_钉边锚点上方的窗口钉住下缘() {
        ; 退编辑态：窗口原在锚点上方（上缘 580、高 300、下缘 880），缩回 90 行高时下缘不动
        y := ClipPinnedY(580, 300, 90, 900, 20, 970)
        Yunit.Assert(y = 790, "上方窗口应钉住下缘，实际 " y)
        Yunit.Assert(y + 90 = 880, "下缘应与原窗口一致（原地收缩），实际 " y + 90)
    }

    ; ================= 组合场景 =================
    test_多置顶项全部越过上限() {
        items := []
        Loop 4
            items.Push(ClipNewItem(CLIP_TS_TEST, true, "置顶" A_Index))
        Loop 6
            items.Push(ClipNewItem(CLIP_TS_TEST, false, "普通" A_Index))
        ; ClipNormalize 的真实流水线：直接在新近顺序上裁剪，再派生显示顺序
        out := ClipApplyLimit(items, 2)
        Yunit.Assert(out.Length = 6, "4 条置顶 + 2 条普通 应剩 6 条")
        Yunit.Assert(ClipDisplayOrder(out)[1].text = "置顶1"
            && ClipDisplayOrder(out)[4].text = "置顶4", "显示视图里置顶项应排在最前")
        Yunit.Assert(ClipDisplayOrder(out)[5].text = "普通1"
            && ClipDisplayOrder(out)[6].text = "普通2", "普通项应只留最新两条")
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_clipboard.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(ClipboardUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

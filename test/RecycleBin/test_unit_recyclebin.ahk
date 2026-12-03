; ==================================================================
; 单元测试：RecycleBin 模块 —— 清理判定与启动补跑纯函数
; 覆盖：RecycleBinShouldDelete（保留期比较 + 异常输入的安全兜底）
;       RecycleBinLastDue / RecycleBinShouldCatchUp（启动补跑判定）
;       RecycleBinRunInFlight（派发守卫：worker 可能还在跑时不再派发）
;       RecycleBinMetaPath / RecycleBinIsBinPath（$R→$I 映射与删除白名单）
;       RecycleBinNextRunText / RecycleBinTimeText / RecycleBinFormatBytes（设置页文案）
;       RecycleBinDeleteBatch（批删主路径，只在 %TEMP% 下自造自删，不碰真实回收站）
; 单跑：AutoHotkey64 test\RecycleBin\test_unit_recyclebin.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; 判定：失败数 > 0 时退出码非 0；详细结果见 junit_unit_recyclebin.xml 与 stdout
; 说明：本模块是唯一会「永久删除用户文件」的模块，故单测重点覆盖"拿不准一律保留"的安全边界：
;       keepDays<=0、时间戳缺失/格式非法、恰好等于阈值，都必须判为不清理。
;       测试只调用纯函数，不接触真实回收站（不会删任何文件）。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"

; 按 Main.ahk 的真实顺序加载依赖模块（Config → DebugLog → RecycleBin），
; 避免跨 #Include 的函数/全局被判为「未赋值」而误报 Warn。
; ⚠️ 加载 RecycleBin 前强制关闭开关：保证加载期绝不注册定时器、更不会触发真实回收站清理
;   （本单测只调用纯函数，不接触真实回收站，不会删任何文件）
#Include "..\..\src\Config\Config.ahk"
#Include "..\..\src\DebugLog\DebugLog.ahk"
RecycleBinEnabled := false
#Include "..\..\src\RecycleBin\RecycleBin.ahk"

class RecycleBinUnitTest {
    ; -------- 绝对时间戳（不依赖当前时钟，判定结果确定）--------
    test_超过保留期应清理() {
        ; now=2026-09-10 12:00:00，保留 30 天 → 阈值 2026-08-11 12:00:00
        now := "20260910120000"
        Yunit.Assert(RecycleBinShouldDelete("20260801120000", 30, now), "31 天前应清理")
        Yunit.Assert(RecycleBinShouldDelete("20260701120000", 30, now), "更早的项应清理")
        Yunit.Assert(RecycleBinShouldDelete("20260811115959", 30, now), "阈值前 1 秒应清理")
    }

    test_保留期内不清理() {
        now := "20260910120000"
        Yunit.Assert(!RecycleBinShouldDelete("20260909120000", 30, now), "1 天前不应清理")
        Yunit.Assert(!RecycleBinShouldDelete("20260811120001", 30, now), "阈值后 1 秒不应清理")
        Yunit.Assert(!RecycleBinShouldDelete("20260910120000", 30, now), "刚删除的项不应清理")
    }

    test_恰好等于阈值不清理() {
        ; 边界：删除时间正好等于「now - keepDays」（同一天同一时刻）→ 保留
        now := "20260910120000"
        cut := DateAdd(now, -30, "Days")
        Yunit.Assert(cut = "20260811120000", "阈值计算应为 20260811120000，实际: [" cut "]")
        Yunit.Assert(!RecycleBinShouldDelete(cut, 30, now), "恰好等于阈值应保留")
    }

    ; -------- 安全兜底（拿不准一律保留）--------
    test_保留天数非正数不清理() {
        now := "20260910120000"
        for days in [0, -1, -30]
            Yunit.Assert(!RecycleBinShouldDelete("20000101000000", days, now), "keepDays=" days " 不应清理任何项")
    }

    test_时间戳缺失或非法不清理() {
        now := "20260910120000"
        ; 缺失（$I 读不到）、空串、长度不对、含非数字、ISO 格式等一律保留
        for bad in ["", "   ", "20260801", "2026080112000", "202608011200001", "2026-08-01 12:00:00", "abcdefghijklmn", "2026080112000a"] {
            Yunit.Assert(!RecycleBinShouldDelete(bad, 30, now), "非法时间戳 [" bad "] 不应触发删除")
        }
    }

    ; -------- 与真实时钟一致的相对用例（覆盖 DateAdd/A_Now 路径）--------
    test_相对当前时间判定() {
        now := A_Now
        Yunit.Assert(RecycleBinShouldDelete(DateAdd(now, -31, "Days"), 30, now), "31 天前应清理")
        Yunit.Assert(!RecycleBinShouldDelete(DateAdd(now, -1, "Days"), 30, now), "1 天前不应清理")
        Yunit.Assert(!RecycleBinShouldDelete(DateAdd(now, -30, "Days"), 30, now), "恰好 30 天应保留")
        ; 保留 7 天档位（设置页可选 7/15/30）
        Yunit.Assert(RecycleBinShouldDelete(DateAdd(now, -8, "Days"), 7, now), "保留 7 天时 8 天前应清理")
        Yunit.Assert(!RecycleBinShouldDelete(DateAdd(now, -7, "Days"), 7, now), "保留 7 天时 7 天前应保留")
    }

    ; -------- 启动补跑判定（纯函数）--------
    test_最近应执行时刻() {
        ; 已过 / 正好到 / 未到今日执行时刻 三种边界
        Yunit.Assert(RecycleBinLastDue("06:00", "20260929100000") = "20260929060000", "已过点应取今天")
        Yunit.Assert(RecycleBinLastDue("06:00", "20260929060000") = "20260929060000", "正好到点应取今天")
        Yunit.Assert(RecycleBinLastDue("06:00", "20260929055959") = "20260928060000", "未到点应取昨天")
        Yunit.Assert(RecycleBinLastDue("23:59", "20260929000000") = "20260928235900", "跨零点边界应取昨天")
    }

    test_无记录视为漏跑() {
        ; 首次运行 / 升级前版本无 LastRun 字段 → 一律视为漏跑
        for bad in ["", "   ", "abc", "2026-09-29 10:00:00", "2026092910000", "202609291000001"] {
            Yunit.Assert(RecycleBinShouldCatchUp(bad, "06:00", "20260929100000"), "无记录/非法 [" bad "] 应补跑")
        }
    }

    test_漏过执行时刻应补跑() {
        ; now=09-29 10:00，执行时刻 06:00 → 最近应执行 09-29 06:00
        Yunit.Assert(RecycleBinShouldCatchUp("20260928060000", "06:00", "20260929100000"), "昨天执行过、今天没跑应补跑")
        Yunit.Assert(RecycleBinShouldCatchUp("20260901000000", "06:00", "20260929100000"), "多天前执行过应补跑")
        ; now=09-29 05:00（未到今日 06:00），最近应执行是昨天 06:00 → 若上次更早则说明漏了昨天
        Yunit.Assert(RecycleBinShouldCatchUp("20260927060000", "06:00", "20260929050000"), "漏过昨天的执行时刻应补跑")
    }

    test_未漏跑不补跑() {
        Yunit.Assert(!RecycleBinShouldCatchUp("20260929060000", "06:00", "20260929100000"), "今天已执行不应补跑")
        Yunit.Assert(!RecycleBinShouldCatchUp("20260929120000", "06:00", "20260929130000"), "本次窗口内已执行不应补跑")
        ; now=09-29 05:00 未到今日 06:00，昨天 06:00 已执行 → 无漏跑
        Yunit.Assert(!RecycleBinShouldCatchUp("20260928060000", "06:00", "20260929050000"), "未到点且昨天已执行不应补跑")
    }

    ; -------- 派发守卫：worker 可能还在跑时不要再派一次（会按单实例顶掉正在跑的进程）--------
    test_刚派发过视为在跑() {
        Yunit.Assert(RecycleBinRunInFlight("", "20260929100000", "20260929100100", 900), "刚派发过应视为在跑")
        Yunit.Assert(RecycleBinRunInFlight("20260928060000", "20260929100000", "20260929100500", 900),
            "上次成功是昨天、今天刚派发，应视为在跑")
    }

    test_非在跑状态() {
        ; 派发时刻早于上次成功执行 → 旧记录，worker 早已结束
        Yunit.Assert(!RecycleBinRunInFlight("20260929100100", "20260929100000", "20260929100200", 900),
            "早于 LastRun 的派发不算在跑")
        ; 超出守卫窗口 → 允许补清（进程死了要能重试）
        Yunit.Assert(!RecycleBinRunInFlight("20260928060000", "20260929090000", "20260929100000", 900),
            "超出窗口应允许补清")
        for bad in ["", "   ", "abc", "2026-09-29 10:00:00", "2026092910000"]
            Yunit.Assert(!RecycleBinRunInFlight("", bad, "20260929100000", 900), "非法派发记录 [" bad "] 不算在跑")
    }

    ; -------- $R → $I 元文件路径映射 --------
    test_元文件路径映射() {
        Yunit.Assert(RecycleBinMetaPath("C:\$Recycle.Bin\S-1-5-21-1\$RAB12CD.txt")
            = "C:\$Recycle.Bin\S-1-5-21-1\$IAB12CD.txt", "普通项应映射到同名 $I")
        ; 文件名里还带 $R 时只换前两位：历史上用 StrReplace 全量替换，算出的 $I 不存在 →
        ; 该项永远读不到删除时间 → 永远清不掉
        Yunit.Assert(RecycleBinMetaPath("C:\$Recycle.Bin\S-1\$Rfoo$Rbar.txt")
            = "C:\$Recycle.Bin\S-1\$Ifoo$Rbar.txt", "文件名内部的 $R 必须原样保留")
        Yunit.Assert(RecycleBinMetaPath("C:\$Recycle.Bin\S-1\$R") = "C:\$Recycle.Bin\S-1\$I",
            "没有扩展名的项也应能映射")
        Yunit.Assert(RecycleBinMetaPath("C:\Temp\notr.txt") = "", "非 $R 项返回空串")
        Yunit.Assert(RecycleBinMetaPath("") = "", "空路径返回空串")
    }

    ; -------- 删除白名单：路径必须落在回收站目录内 --------
    test_回收站路径白名单() {
        Yunit.Assert(RecycleBinIsBinPath("C:\$Recycle.Bin\S-1-5-21-1\$RAB12CD.txt"), "标准路径应放行")
        Yunit.Assert(RecycleBinIsBinPath("D:\$RECYCLE.BIN\S-1\$RAB"), "大小写不敏感")
        Yunit.Assert(!RecycleBinIsBinPath("C:\Temp\$RAB12CD.txt"), "普通目录必须拒绝")
        Yunit.Assert(!RecycleBinIsBinPath("D:\Backup\$Recycle.Bin.bak\a\$R1"), "相似目录名必须拒绝")
        Yunit.Assert(!RecycleBinIsBinPath(""), "空路径必须拒绝")
    }

    ; -------- 设置页文案 --------
    test_下次执行文案() {
        Yunit.Assert(RecycleBinNextRunText("12:00", "20260929060000") = "今天 12:00", "未到点应显示今天")
        Yunit.Assert(RecycleBinNextRunText("06:00", "20260929060000") = "明天 06:00", "正好到点应显示明天")
        Yunit.Assert(RecycleBinNextRunText("06:00", "20260929060001") = "明天 06:00", "已过点应显示明天")
    }

    test_时间与体积文案() {
        Yunit.Assert(RecycleBinTimeText("20261202120000") = "2026-12-02 12:00", "时间戳应格式化")
        Yunit.Assert(RecycleBinTimeText("abc") = "abc", "非法时间戳原样返回")
        Yunit.Assert(RecycleBinFormatBytes(0) = "0 B", "0 字节")
        Yunit.Assert(RecycleBinFormatBytes(2048) = "2 KB", "KB 档")
        Yunit.Assert(RecycleBinFormatBytes(3 * 1048576) = "3.0 MB", "MB 档")
        Yunit.Assert(RecycleBinFormatBytes(2 * 1073741824) = "2.0 GB", "GB 档")
    }

    ; -------- 批删：只操作 %TEMP% 下自造的文件，不接触真实回收站 --------
    ; 覆盖「一次 SHFileOperationW 删一批 $R/$I」这条主路径：项数、字节数、以及
    ; $I 缺失时不能把整批带崩（缺 $I 只是不传它，$R 照删）
    test_批量删除自造文件() {
        dir := A_Temp "\_tmp_rb_batch_" A_TickCount
        DirCreate dir
        n := 500
        rList := [], iList := []
        size := 0
        loop n {
            rPath := dir "\$R" Format("{:05}", A_Index) ".txt"
            iPath := dir "\$I" Format("{:05}", A_Index) ".txt"
            FileAppend "hello", rPath
            FileAppend "meta", iPath
            if (A_Index = 1)
                Yunit.Assert(FileExist(rPath), "应能造出 $R 测试文件")
            rList.Push(rPath), iList.Push(iPath)
            size += 5
        }
        ; 模拟「$I 已被别的工具先删掉」：批里缺一个元文件不应让整批失败
        try FileDelete iList[1]
        ; 混一个目录项进去：Shell 会自己递归删掉整棵树（回收站里的文件夹项就是这种形态）
        subDir := dir "\$RDIR001"
        DirCreate subDir
        FileAppend "x", subDir "\inner.txt"
        rList.Push(subDir), iList.Push("")

        deleted := 0, bytes := 0
        RecycleBinDeleteBatch(rList, iList, size, "", &deleted, &bytes)
        Yunit.Assert(deleted = n + 1, "应删除全部 " (n + 1) " 项，实际 " deleted)
        Yunit.Assert(bytes = size, "字节数应为 " size "，实际 " bytes)
        Yunit.Assert(!FileExist(rList[1]) && !FileExist(rList[n]), "$R 应已全部删除")
        Yunit.Assert(!DirExist(subDir), "目录项应被递归删除")

        try DirDelete dir, true     ; 兜底清场（正常已删空）
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_recyclebin.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(RecycleBinUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

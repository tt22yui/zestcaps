; ==================================================================
; 单元测试：TrayMenu\TrayBadge —— ICO 容器打包（PNG 内嵌图标）
; 覆盖：TrayBadgeWriteIco（把 PNG 字节包成单图 ICO 的文件头）
;
; 为什么单测这一层：托盘红点走「Gdip 画完存 PNG → 手写 ICO 头 → TraySetIcon(ico)」，
;   真实图标长什么样只能在 Windows 沙箱里用肉眼看，但**ICO 文件头**是可以断言的：
;   偏移错一位，Windows 就静默不认这个图标（表现为「红点根本没出现」，且没有任何报错）。
;
; 单跑：AutoHotkey64 test\TrayMenu\test_unit_traybadge.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
; TrayBadge 顶层只有常量与全局变量，不读配置、不建窗口，可安全单独加载；
; 函数体里对 HasPendingUpdate / TrayMenuRebuild 的引用只在真实流程中触发
#Include "..\..\src\TrayMenu\TrayBadge.ahk"

class TrayBadgeUnitTest {
    Begin() {
        this._png := A_Temp "\_tmp_unit_badge_src.png"
        this._ico := A_Temp "\_tmp_unit_badge_out.ico"
        this._png256 := A_Temp "\_tmp_unit_badge_src256.png"
        this._ico256 := A_Temp "\_tmp_unit_badge_out256.ico"
        for p in [this._png, this._ico, this._png256, this._ico256] {
            if FileExist(p)
                try FileDelete(p)
        }
    }

    End() {
        for p in [this._png, this._ico, this._png256, this._ico256] {
            if FileExist(p)
                try FileDelete(p)
        }
    }

    test_ICO头字段与数据偏移() {
        payload := "PNGDATA"          ; 7 字节假数据，内容不重要，只验证搬运与长度
        FileAppend payload, this._png, "UTF-8-RAW"
        TrayBadgeWriteIco(this._png, this._ico, 32, 32)
        Yunit.Assert(FileExist(this._ico), "应生成 ICO 文件")

        raw := FileRead(this._ico, "RAW")     ; RAW 读法返回 Buffer，可按下标 NumGet
        Yunit.Assert(raw.Size = 22 + StrLen(payload), "ICO 总长应为 22 字节目录 + 图像数据，实际: " raw.Size)
        Yunit.Assert(NumGet(raw, 0, "UShort") = 0, "reserved 应为 0")
        Yunit.Assert(NumGet(raw, 2, "UShort") = 1, "type 应为 1（图标）")
        Yunit.Assert(NumGet(raw, 4, "UShort") = 1, "图像数量应为 1")
        Yunit.Assert(NumGet(raw, 6, "UChar") = 32, "宽应为 32")
        Yunit.Assert(NumGet(raw, 7, "UChar") = 32, "高应为 32")
        Yunit.Assert(NumGet(raw, 8, "UChar") = 0, "调色板颜色数应为 0（真彩）")
        Yunit.Assert(NumGet(raw, 10, "UShort") = 1, "planes 应为 1")
        Yunit.Assert(NumGet(raw, 12, "UShort") = 32, "位深应为 32")
        Yunit.Assert(NumGet(raw, 14, "UInt") = StrLen(payload), "图像数据长度应为实际 PNG 字节数")
        Yunit.Assert(NumGet(raw, 18, "UInt") = 22, "图像数据偏移应为 22")
        ; 数据区应原样搬运（PNG 字节不能有任何改动，否则解码失败）
        Yunit.Assert(StrGet(raw.Ptr + 22, StrLen(payload), "UTF-8") = payload, "图像数据应原样写入数据区")
    }

    test_256尺寸记为0() {
        ; ICO 规范：宽高 256 在目录里记作 0（1 字节放不下 256）
        FileAppend "X", this._png256, "UTF-8-RAW"
        TrayBadgeWriteIco(this._png256, this._ico256, 256, 256)
        raw := FileRead(this._ico256, "RAW")
        Yunit.Assert(NumGet(raw, 6, "UChar") = 0, "256 宽应记为 0，实际: " NumGet(raw, 6, "UChar"))
        Yunit.Assert(NumGet(raw, 7, "UChar") = 0, "256 高应记为 0，实际: " NumGet(raw, 7, "UChar"))
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_traybadge.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(TrayBadgeUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

; ==================================================================
; 单元测试：截图选区 8 手柄命中判定 —— _AdjustHitTest
; 覆盖：四角 / 四边中点手柄命中、非手柄边框不触发缩放、选区内部平移、空白忽略、
;       小选区不启用内侧命中区（仍可平移）；含 DPI 换算（按 HudDpi 同一口径断言）
; 单跑：AutoHotkey64 test\Screenshot\test_unit_selection_handles.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; 说明：只调用纯判定函数，不创建窗口（无需看门狗）；include 链与 Main.ahk 一致
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false     ; 屏蔽日志写入，避免污染正式日志
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Screenshot\Screenshot.ahk"

class SelectionHandlesUnitTest {
    test_四角手柄命中() {
        ; 矩形 (100,100)-(500,400)
        Yunit.Assert(_AdjustHitTest(100, 100, 100, 100, 500, 400) = "resize:lt", "左上角点应命中 lt")
        Yunit.Assert(_AdjustHitTest(500, 100, 100, 100, 500, 400) = "resize:rt", "右上角点应命中 rt")
        Yunit.Assert(_AdjustHitTest(100, 400, 100, 100, 500, 400) = "resize:lb", "左下角点应命中 lb")
        Yunit.Assert(_AdjustHitTest(500, 400, 100, 100, 500, 400) = "resize:rb", "右下角点应命中 rb")
        ; 角手柄内侧也应命中（方块半内半外，抓朝内那半不能变成平移）
        g := HudDpi(SEL_HANDLE_HIT_CORNER)
        Yunit.Assert(_AdjustHitTest(100 + g - 1, 100 + g - 1, 100, 100, 500, 400) = "resize:lt", "左上内侧命中区边界应命中 lt")
        Yunit.Assert(_AdjustHitTest(100 + g + 1, 100 + g + 1, 100, 100, 500, 400) = "move", "超出角命中区应回到平移")
    }

    test_四边中点手柄命中() {
        ; 矩形 (100,100)-(500,400)：中点 (300,100)/(300,400)/(100,250)/(500,250)
        Yunit.Assert(_AdjustHitTest(300, 100, 100, 100, 500, 400) = "resize:t", "上中点应命中 t")
        Yunit.Assert(_AdjustHitTest(300, 400, 100, 100, 500, 400) = "resize:b", "下中点应命中 b")
        Yunit.Assert(_AdjustHitTest(100, 250, 100, 100, 500, 400) = "resize:l", "左中点应命中 l")
        Yunit.Assert(_AdjustHitTest(500, 250, 100, 100, 500, 400) = "resize:r", "右中点应命中 r")
        ; 命中区应沿边方向放宽（半长 SEL_HANDLE_HIT_EDGE）
        eh := HudDpi(SEL_HANDLE_HIT_EDGE)
        Yunit.Assert(_AdjustHitTest(300 + eh - 1, 100, 100, 100, 500, 400) = "resize:t", "上中点命中区边界内应命中 t")
        Yunit.Assert(_AdjustHitTest(300 + eh + 1, 100, 100, 100, 500, 400) = "move", "上中点命中区外应回到平移")
    }

    test_非手柄边框不触发缩放() {
        ; 左边框 1/4 处、上边框 1/4 处等均远离手柄 → 内部算平移、外侧算空白，绝不能 resize
        Yunit.Assert(_AdjustHitTest(100, 175, 100, 100, 500, 400) = "move", "左边框非手柄处（内侧）应平移")
        Yunit.Assert(_AdjustHitTest(95, 175, 100, 100, 500, 400) = "confirm", "左边框非手柄处（外侧）应忽略")
        h1 := _AdjustHitTest(200, 100, 100, 100, 500, 400)
        Yunit.Assert(SubStr(h1, 1, 6) != "resize", "上边框非手柄处不得触发缩放，实际=" h1)
        Yunit.Assert(_AdjustHitTest(200, 96, 100, 100, 500, 400) = "confirm", "上边框非手柄处（外侧）应忽略")
        Yunit.Assert(_AdjustHitTest(480, 250, 100, 100, 500, 400) = "move", "右边框非手柄处（内侧）应平移")
    }

    test_内部平移与外部空白() {
        Yunit.Assert(_AdjustHitTest(300, 250, 100, 100, 500, 400) = "move", "选区中心应平移")
        Yunit.Assert(_AdjustHitTest(50, 50, 100, 100, 500, 400) = "confirm", "选区外空白应忽略")
        Yunit.Assert(_AdjustHitTest(501, 350, 100, 100, 500, 400) = "confirm", "选区右侧外部（非右中点手柄）应忽略")
    }

    test_小选区仍可平移() {
        ; 16x16 小选区：角手柄不启用内侧命中区、边中点手柄不向内延伸，中心仍必须是平移
        Yunit.Assert(_AdjustHitTest(108, 108, 100, 100, 116, 116) = "move", "16x16 选区中心应平移")
        ; 外侧抓角仍然可用
        Yunit.Assert(_AdjustHitTest(100, 100, 100, 100, 116, 116) = "resize:lt", "小选区角点仍应可缩放")
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_selection_handles.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(SelectionHandlesUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

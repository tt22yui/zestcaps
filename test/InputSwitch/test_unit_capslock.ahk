; ==================================================================
; 单元测试：CapsLock 松开分支表（CapsDecide）
;
; 只测纯函数：按下/松开的时间戳、定时器、真实按键与 IME 属于系统依赖，
; 由沙箱 GUI 套件验（本文件不产生任何窗口、不注入按键）。
;
; 单跑：AutoHotkey64 test\InputSwitch\test_unit_capslock.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Indicator\IME.ahk"
; CapsLock.ahk 只在函数体内调用指示器刷新；本用例只测纯函数，给个空壳即可，
; 不加载整个 Indicator（它会建 GUI 与定时器，属 GUI 测试范围）
ShowInputIndicator() {
}
#Include "..\..\src\InputSwitch\ModifierWatch.ahk"   ; 注入探针（ModInjBegin / ModInjRelease）
#Include "..\..\src\InputSwitch\CapsLock.ahk"

class CapsLockUnitTest {
    ; 远端软件（Chrome 远程桌面等）补发的那次 CapsLock：按下到松开不足 CAPS_MIN_TAP_MS
    test_过短按下视为远端补发() {
        Yunit.Assert(CapsDecide(0, false, false) = "ignore", "0ms 应忽略")
        Yunit.Assert(CapsDecide(CAPS_MIN_TAP_MS - 1, false, false) = "ignore", (CAPS_MIN_TAP_MS - 1) "ms 应忽略")
        Yunit.Assert(CapsDecide(CAPS_MIN_TAP_MS - 1, true, false) = "ignore", "带 Shift 但过短也应忽略（远端补发优先）")
    }

    test_短按切输入法() {
        Yunit.Assert(CapsDecide(CAPS_MIN_TAP_MS, false, false) = "ime", "刚过最短时长应切输入法")
        Yunit.Assert(CapsDecide(CAPS_HOLD_MS - 1, false, false) = "ime", (CAPS_HOLD_MS - 1) "ms 仍算短按")
    }

    ; 方案A：大写已经开着时短按只解锁，不切输入法（对齐 macOS）
    test_大写已开启时短按只解锁() {
        Yunit.Assert(CapsDecide(CAPS_MIN_TAP_MS, false, true) = "unlock", "最短时长 + 大写开着应解锁")
        Yunit.Assert(CapsDecide(CAPS_HOLD_MS - 1, false, true) = "unlock", "接近长按但未到点 + 大写开着应解锁")
    }

    test_按满长按阈值切大写() {
        Yunit.Assert(CapsDecide(CAPS_HOLD_MS, false, false) = "caps", "到达阈值即算长按")
        Yunit.Assert(CapsDecide(CAPS_HOLD_MS, false, true) = "caps", "大写已开时按满也应切（关掉）")
        Yunit.Assert(CapsDecide(2000, false, false) = "caps", "远超阈值仍算长按")
    }

    ; Shift+CapsLock 保持老行为：不看时长，直接切大写
    test_Shift按下切大写() {
        Yunit.Assert(CapsDecide(CAPS_MIN_TAP_MS, true, false) = "caps", "Shift + 刚过最短时长应切大写")
        Yunit.Assert(CapsDecide(CAPS_MIN_TAP_MS, true, true) = "caps", "Shift + 大写开着应切大写（关掉）")
    }
}

YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_capslock.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(CapsLockUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，必须显式落盘
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

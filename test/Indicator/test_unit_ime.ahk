; ==================================================================
; 单元测试：IME 纯逻辑 —— 中文布局判定（IsChineseLayout）
; 单跑：AutoHotkey64 test\Indicator\test_unit_ime.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
#Include "..\..\src\Indicator\IME.ahk"

class IMEUnitTest {
    test_中文布局判定为真() {
        Yunit.Assert(IsChineseLayout(0x0804), "zh-CN(0x0804) 应判为中文")
        Yunit.Assert(IsChineseLayout(0x0404), "zh-TW(0x0404) 应判为中文")
        Yunit.Assert(IsChineseLayout(0x0C04), "zh-HK(0x0C04) 应判为中文")
        Yunit.Assert(IsChineseLayout(0x1004), "zh-SG(0x1004) 应判为中文")
    }

    test_非中文布局判定为假() {
        Yunit.Assert(!IsChineseLayout(0x0409), "en-US(0x0409) 非中文")
        Yunit.Assert(!IsChineseLayout(0x0411), "ja-JP(0x0411) 非中文")
        Yunit.Assert(!IsChineseLayout(0x0412), "ko-KR(0x0412) 非中文")
        Yunit.Assert(!IsChineseLayout(0), "0 非中文")
    }

    test_跟踪Map超限淘汰最早记录() {
        global IME_WindowStates, IME_SawChinese
        IME_WindowStates := Map()
        IME_SawChinese := Map()
        loop 5 {
            IME_WindowStates["p" A_Index] := true
            if (A_Index = 1)
                IME_SawChinese["p1"] := true   ; 仅 p1 有锁存，验证同步裁剪
        }
        IMETrimWindowStates(3)
        Yunit.Assert(IME_WindowStates.Count = 4, "每调用一次只淘汰一条（5→4），实际 " IME_WindowStates.Count)
        while (IME_WindowStates.Count > 3)
            IMETrimWindowStates(3)
        Yunit.Assert(!IME_WindowStates.Has("p1") && !IME_WindowStates.Has("p2"), "最早插入的 p1/p2 应被淘汰")
        Yunit.Assert(IME_WindowStates.Has("p5"), "最新的 p5 应保留")
        Yunit.Assert(!IME_SawChinese.Has("p1"), "SawChinese 应同步裁剪 p1")
    }

    ; 中/英判据：必须「已打开」且「含 IME_CMODE_NATIVE(1)」两个条件同时成立
    test_中英判据两个条件同时成立() {
        Yunit.Assert(IMEIsChinese(1, 0x01), "open=1 且含 native 位 = 中文")
        Yunit.Assert(IMEIsChinese(1, 0x09), "含其他模式位不影响 native 判定")
        Yunit.Assert(!IMEIsChinese(1, 0x00), "open=1 但无 native 位 = 英文（微软拼音 Shift 后的状态）")
        Yunit.Assert(!IMEIsChinese(0, 0x01), "未打开一律视为英文")
        Yunit.Assert(!IMEIsChinese(0, 0x00), "未打开且无 native 位 = 英文")
    }

    test_目标状态写入值() {
        ; 切到中文：打开 + 置 native 位，其余模式位保留
        t := IMETargetState(0, 0x00, true)
        Yunit.Assert(t.Open = 1 && (t.Conv & 0x01), "切中文应 open=1 且置 native 位，实际 open=" t.Open " conv=" t.Conv)
        t := IMETargetState(1, 0x08, true)
        Yunit.Assert(t.Open = 1 && (t.Conv & 0x01) && (t.Conv & 0x08), "切中文要保留已有模式位，实际 conv=" t.Conv)
        ; 切到英文：去掉 native 位 + 关闭，其余模式位保留
        t := IMETargetState(1, 0x09, false)
        Yunit.Assert(t.Open = 0 && !(t.Conv & 0x01) && (t.Conv & 0x08), "切英文应去掉 native 位并保留其他位，实际 conv=" t.Conv)
    }

    ; 顺序有讲究：开时先开再设模式（有的 IME 打开会重置模式），关时先设模式再关
    test_写入顺序() {
        steps := IMEWriteSteps({Open: 1, Conv: 1})
        Yunit.Assert(steps.Length = 2, "应为两步，实际 " steps.Length)
        Yunit.Assert(steps[1][1] = 6 && steps[1][2] = 1, "开启时第一步应为 IMC_SETOPENSTATUS(1)，实际命令 " steps[1][1])
        Yunit.Assert(steps[2][1] = 2 && steps[2][2] = 1, "开启时第二步应为 IMC_SETCONVERSIONMODE(1)，实际命令 " steps[2][1])

        steps := IMEWriteSteps({Open: 0, Conv: 0})
        Yunit.Assert(steps[1][1] = 2 && steps[1][2] = 0, "关闭时第一步应为 IMC_SETCONVERSIONMODE(0)，实际命令 " steps[1][1])
        Yunit.Assert(steps[2][1] = 6 && steps[2][2] = 0, "关闭时第二步应为 IMC_SETOPENSTATUS(0)，实际命令 " steps[2][1])
    }
}

YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_ime.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(IMEUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，必须显式落盘
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

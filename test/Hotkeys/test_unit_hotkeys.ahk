; ==================================================================
; 单元测试：Hotkeys 模块 —— 快捷键校验 / 冲突校验
; 覆盖纯函数：IsValidHotkey、ValidateHotkeyPair、ValidateHotkeySet
; 单跑：AutoHotkey64 test\Hotkeys\test_unit_hotkeys.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; 判定：失败数 > 0 时退出码非 0；详细结果见 junit_unit_hotkeys.xml 与 stdout
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
; 追加 #Warn All, Off：单测进程未 include Clipboard/Screenshot/DebugLog，
; RegisterCustomHotkeys 引用的函数名被误报 UseUnsetLocal（跨模块误报，正式模块未屏蔽）
#Warn All, Off

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
#Include "..\..\src\Config\Config.ahk"
#Include "..\..\src\Hotkeys\Hotkeys.ahk"

class HotkeysUnitTest {
    test_当前配置热键有效() {
        Yunit.Assert(ClipListKey != "" && ScreenshotKey != "" && LauncherKey != "", "当前热键不应为空")
        Yunit.Assert(IsValidHotkey(ClipListKey), "ClipListKey 应合法，实际: [" ClipListKey "]")
        Yunit.Assert(IsValidHotkey(ScreenshotKey), "ScreenshotKey 应合法，实际: [" ScreenshotKey "]")
        Yunit.Assert(IsValidHotkey(LauncherKey), "LauncherKey 应合法，实际: [" LauncherKey "]")
        Yunit.Assert(ClipListKey != ScreenshotKey, "三功能热键不应相同（剪贴板/截图）")
        Yunit.Assert(LauncherKey != ClipListKey, "三功能热键不应相同（启动器/剪贴板）")
        Yunit.Assert(LauncherKey != ScreenshotKey, "三功能热键不应相同（启动器/截图）")
    }

    test_IsValidHotkey合法键() {
        ; ^CapsLock 带修饰键，与裸 CapsLock 固定热键不冲突，属合法；
        ; < > 为左右侧修饰前缀（如 <^v 左Ctrl、>!a 右Alt、<^>! 即 AltGr），亦属合法
        for k in ["^v", "^+v", "F1", "F2", "^+F9", "!^+k", "~^v", "Space", "Enter", "#a", "vk56", "^CapsLock", "<^v", ">!a", "<^>!m"]
            Yunit.Assert(IsValidHotkey(k), "应为合法热键: [" k "]")
    }

    test_IsValidHotkey非法键() {
        ; 仅裸 CapsLock 被拒（保护固定热键）；带修饰的 ^CapsLock 合法；
        ; < > 必须位于修饰符之前（^<v 位置非法），单独 < / > 也不是可识别键
        for k in ["", "zzzz", "^zzzz", "^+", "CapsLock", "abc", "^<v", "<", ">"]
            Yunit.Assert(!IsValidHotkey(k), "应判为非法热键: [" k "]")
    }

    test_ValidateHotkeyPair通过() {
        Yunit.Assert(ValidateHotkeyPair("^v", "F1", "A", "B") = "", "合法且不冲突应通过")
    }

    test_ValidateHotkeyPair冲突() {
        Yunit.Assert(ValidateHotkeyPair("^v", "^v", "A", "B") != "", "相同热键应冲突")
        Yunit.Assert(ValidateHotkeyPair("CapsLock", "F1", "A", "B") != "", "CapsLock 应被拒绝")
        Yunit.Assert(ValidateHotkeyPair("F1", "CapsLock", "A", "B") != "", "CapsLock 应被拒绝")
        Yunit.Assert(ValidateHotkeyPair("zzzz", "F1", "A", "B") != "", "非法热键应被拒绝")
        Yunit.Assert(ValidateHotkeyPair("^v", "zzzz", "A", "B") != "", "非法热键应被拒绝")
    }

    ; 三个热键的校验（设置页现在是 剪贴板 / 截图 / 启动器 三选一保存）
    test_ValidateHotkeySet通过() {
        Yunit.Assert(ValidateHotkeySet(["^+v", "F1", "^+Space"]
            , ["剪贴板列表", "区域截图", "应用启动器"]) = "", "三个合法且互不冲突应通过")
    }

    test_ValidateHotkeySet冲突() {
        ; 第 3 个撞第 1 个：这条是「两两校验」改成集合校验的主要动机，必须钉住
        msg := ValidateHotkeySet(["^+v", "F1", "^+v"], ["剪贴板列表", "区域截图", "应用启动器"])
        Yunit.Assert(msg != "" && InStr(msg, "应用启动器") && InStr(msg, "剪贴板列表")
            , "应报出第 1/3 个冲突，实际: [" msg "]")
        Yunit.Assert(ValidateHotkeySet(["^+v", "F1", "^+v"], ["A", "B", "C"]) != "", "首尾重复应冲突")
        Yunit.Assert(ValidateHotkeySet(["^+v", "F1", "zzzz"], ["A", "B", "C"]) != "", "非法热键应被拒绝")
        Yunit.Assert(ValidateHotkeySet(["^+v", "F1", "CapsLock"], ["A", "B", "C"]) != "", "CapsLock 应被拒绝")
    }

    test_ValidateHotkeySet参数不匹配() {
        Yunit.Assert(ValidateHotkeySet(["^v"], ["A"]) != "", "少于两个热键应判为参数不匹配")
        Yunit.Assert(ValidateHotkeySet(["^v", "F1"], ["A"]) != "", "keys/labels 长度不一致应拒绝")
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_hotkeys.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(HotkeysUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

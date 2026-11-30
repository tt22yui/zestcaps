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

    test_默认启动器热键为Alt空格() {
        ; 0.6.0 起启动器默认改为 Alt+空格（AHK 原生串 !Space）
        Yunit.Assert(LAUNCHER_KEY_DEFAULT = "!Space", "默认值应为 !Space，实际: [" LAUNCHER_KEY_DEFAULT "]")
        Yunit.Assert(IsValidHotkey(LAUNCHER_KEY_DEFAULT), "新的默认值应通过热键语法校验")
        ; 旧默认值用于迁移判定，必须与历史值一致，否则老用户的 ^+Space 不会被改写
        Yunit.Assert(LAUNCHER_KEY_DEFAULT_LEGACY = "^+Space", "旧默认值应为 ^+Space，实际: [" LAUNCHER_KEY_DEFAULT_LEGACY "]")
        Yunit.Assert(HotkeyLabel("!Space") = "Alt + Space", "Alt+空格的可读写法应为 Alt + Space，实际: [" HotkeyLabel("!Space") "]")
        ; 录制规则：带 Ctrl/Alt/Win 的组合允许作为全局热键
        Yunit.Assert(HotkeyCaptureAllowed("!Space"), "Alt+空格应允许被录制为全局热键")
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

    ; ---- 设置页「快捷键」用的显示名转换（存原生串、显示可读写法）----
    test_HotkeyLabel常用组合() {
        Yunit.Assert(HotkeyLabel("^+v") = "Ctrl + Shift + V", "实际: [" HotkeyLabel("^+v") "]")
        Yunit.Assert(HotkeyLabel("!Space") = "Alt + Space", "实际: [" HotkeyLabel("!Space") "]")
        Yunit.Assert(HotkeyLabel("^+Space") = "Ctrl + Shift + Space", "实际: [" HotkeyLabel("^+Space") "]")
        Yunit.Assert(HotkeyLabel("F1") = "F1", "实际: [" HotkeyLabel("F1") "]")
        Yunit.Assert(HotkeyLabel("") = "", "空值应显示空串")
    }

    test_HotkeyLabel前缀与排序() {
        ; ~ $ * 前缀只影响热键行为，展示时忽略
        Yunit.Assert(HotkeyLabel("~^v") = "Ctrl + V", "通配前缀应忽略，实际: [" HotkeyLabel("~^v") "]")
        ; 固定 Ctrl → Alt → Shift → Win 顺序，与录制端拼接一致（!^+ 也应排成 Ctrl + Alt + Shift）
        Yunit.Assert(HotkeyLabel("!^+k") = "Ctrl + Alt + Shift + K", "修饰键应重排，实际: [" HotkeyLabel("!^+k") "]")
        ; 侧别前缀显示成 左/右
        Yunit.Assert(HotkeyLabel("<^v") = "左Ctrl + V", "实际: [" HotkeyLabel("<^v") "]")
        Yunit.Assert(HotkeyLabel(">!a") = "右Alt + A", "实际: [" HotkeyLabel(">!a") "]")
    }

    test_HotkeyCompose() {
        ; 单字符键写小写（AHK 热键串惯例），其余保持注册表名
        Yunit.Assert(HotkeyCompose("^!", "c") = "^!c", "实际: [" HotkeyCompose("^!", "c") "]")
        Yunit.Assert(HotkeyCompose("^", "Space") = "^Space", "实际: [" HotkeyCompose("^", "Space") "]")
        Yunit.Assert(HotkeyCompose("", "F1") = "F1", "实际: [" HotkeyCompose("", "F1") "]")
    }

    test_HotkeyIsModifierKey() {
        for k in ["Control", "LControl", "RCtrl", "Ctrl", "Shift", "LShift", "Alt", "RAlt", "Win", "LWin"]
            Yunit.Assert(HotkeyIsModifierKey(k), "应判为修饰键: [" k "]")
        for k in ["Space", "F1", "a", "CapsLock"]
            Yunit.Assert(!HotkeyIsModifierKey(k), "不应判为修饰键: [" k "]")
    }

    test_HotkeyCaptureAllowed() {
        ; 裸字母/数字/空格/回车这类会干扰打字的键必须配 Ctrl/Alt/Win；Shift 不算
        for k in ["v", "1", "Space", "Enter", "Tab", "Backspace", "Delete", "Escape", "+v", "Numpad1"]
            Yunit.Assert(!HotkeyCaptureAllowed(k), "应判为不可录制: [" k "]")
        ; 功能键可单用；带 Ctrl/Alt/Win 的组合都允许
        for k in ["F1", "F12", "Home", "^v", "!Space", "#a", "^+F1", "<^>!m"]
            Yunit.Assert(HotkeyCaptureAllowed(k), "应判为可录制: [" k "]")
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_hotkeys.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(HotkeysUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

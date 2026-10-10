; ==================================================================
; 单元测试：Common\Theme.ahk —— 深浅色判定与调色板
; 覆盖：
;   ThemePickLight  主题策略（模式 + 系统值 → 浅/深；系统值读不到时回退浅色）
;   Theme*Pal       剪贴板/工具栏/提示条三套板的浅/深键一致 + WCAG AA 对比度
; 单跑：AutoHotkey64 test\Common\test_unit_theme.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; 判定：失败数 > 0 时退出码非 0；详细结果见 junit_unit_theme.xml 与 stdout
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
#Include "..\..\src\Common\Theme.ahk"

; ---- WCAG 2.x 相对亮度 / 对比度（测试辅助；入参为 6 位十六进制 RGB）----
HexLinear(v) {
    return (v <= 0.03928) ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4
}
HexLuminance(hex) {
    return 0.2126 * HexLinear(Integer("0x" SubStr(hex, 1, 2)) / 255)
         + 0.7152 * HexLinear(Integer("0x" SubStr(hex, 3, 2)) / 255)
         + 0.0722 * HexLinear(Integer("0x" SubStr(hex, 5, 2)) / 255)
}
HexContrast(a, b) {
    la := HexLuminance(a), lb := HexLuminance(b)
    if (la < lb) {
        t := la
        la := lb
        lb := t
    }
    return (la + 0.05) / (lb + 0.05)
}

; 两套板键集合必须一致：取色时缺键会兜底成洋红（见各 UI 的取色器）
AssertSameKeys(a, b, name) {
    missing := ""
    for k, v in a
        if !b.Has(k)
            missing .= k " "
    Yunit.Assert(missing = "", name "深色板缺少键：" missing)
    Yunit.Assert(a.Count = b.Count, name "浅/深键数不一致")
}

class ThemeUnitTest {
    test_主题强制模式忽略系统值() {
        Yunit.Assert(ThemePickLight("light", 1) = 1, "强制浅色：系统浅色")
        Yunit.Assert(ThemePickLight("light", 0) = 1, "强制浅色：系统深色也应忽略")
        Yunit.Assert(ThemePickLight("light", "") = 1, "强制浅色：读不到也应忽略")
        Yunit.Assert(ThemePickLight("dark", 1) = 0, "强制深色：系统浅色也应忽略")
        Yunit.Assert(ThemePickLight("dark", 0) = 0, "强制深色：系统深色")
        Yunit.Assert(ThemePickLight("dark", "") = 0, "强制深色：读不到也应忽略")
    }

    test_主题跟随系统() {
        Yunit.Assert(ThemePickLight("auto", 1) = 1, "auto + 系统浅色 → 浅色")
        Yunit.Assert(ThemePickLight("auto", 0) = 0, "auto + 系统深色 → 深色")
    }

    test_主题读不到时回退浅色() {
        Yunit.Assert(ThemePickLight("auto", "") = 1, "auto + 读不到 → 回退浅色（决策，不是深色）")
    }

    test_调色板浅深键一致() {
        global ThemeMode
        ; 用 ThemeMode 走真实路径取两套板（而不是给取色函数加参数）
        ThemeMode := "light"
        cL := ThemeClipPal(), tL := ThemeToolbarPal(), pL := ThemeTipPal()
        ThemeMode := "dark"
        cD := ThemeClipPal(), tD := ThemeToolbarPal(), pD := ThemeTipPal()
        ThemeMode := "auto"
        AssertSameKeys(cL, cD, "剪贴板")
        AssertSameKeys(tL, tD, "工具栏")
        AssertSameKeys(pL, pD, "提示条")
    }

    test_工具栏关键对比度达标() {
        global ThemeMode
        ThemeMode := "light"
        tbL := ThemeToolbarPal()
        ThemeMode := "dark"
        tbD := ThemeToolbarPal()
        ThemeMode := "auto"
        for tag, tb in Map("浅色", tbL, "深色", tbD) {
            ; 正文/选中文字:≥4.5:1；选中色块外框（UI 图形）:≥3:1
            Yunit.Assert(HexContrast(tb["btn_text"], tb["btn_bg"]) >= 4.5, tag "工具栏按钮文字对比不足")
            Yunit.Assert(HexContrast(tb["btn_text"], tb["bg"]) >= 4.5, tag "工具栏面板文字对比不足")
            Yunit.Assert(HexContrast(tb["btn_sel_text"], tb["btn_sel"]) >= 4.5, tag "工具栏选中文字对比不足")
            Yunit.Assert(HexContrast(tb["ring_sel"], tb["bg"]) >= 3.0, tag "工具栏选中外框对比不足")
        }
    }

    test_剪贴板关键对比度达标() {
        global ThemeMode
        ThemeMode := "light"
        cL := ThemeClipPal()
        ThemeMode := "dark"
        cD := ThemeClipPal()
        ThemeMode := "auto"
        for tag, c in Map("浅色", cL, "深色", cD) {
            Yunit.Assert(HexContrast(c["text"], c["surface"]) >= 4.5, tag "剪贴板正文对比不足")
            Yunit.Assert(HexContrast(c["text_dim"], c["surface"]) >= 4.5, tag "剪贴板次要文字对比不足")
            Yunit.Assert(HexContrast(c["accent_text"], c["accent_wash"]) >= 4.5, tag "剪贴板选中文字对比不足")
        }
    }
}

; ---- 运行入口（单跑或被 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_theme.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(ThemeUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

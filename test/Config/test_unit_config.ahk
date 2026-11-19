; ==================================================================
; 单元测试：Config 模块 —— 常量存在性、取值合理性、派生逻辑
; 单跑：AutoHotkey64 test\test_unit_config.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; 判定：失败数 > 0 时退出码非 0；详细结果见 junit_unit_config.xml 与 stdout
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
#Include "..\..\src\Config\Config.ahk"
; Config.ahk 创建 config.ini 的兜底分支会调用 DebugLog；不加载 DebugLog.ahk 的话
; 该名字会被静态分析当成「从未赋值的全局变量」并告警（跨模块误报，正式运行经 Main.ahk 加载无此问题）
DEBUG_LOG_ENABLED := false
#Include "..\..\src\DebugLog\DebugLog.ahk"

class ConfigUnitTest {
    test_版本号格式() {
        Yunit.Assert(APP_VERSION != "", "APP_VERSION 不应为空")
        Yunit.Assert(RegExMatch(APP_VERSION, "^\d+(\.\d+)+$") > 0, "APP_VERSION 应为 x.y 格式，实际: [" APP_VERSION "]")
    }

    test_CapsLock参数合理() {
        Yunit.Assert(CAPS_HOLD_MS > 0 && CAPS_HOLD_MS <= 1000, "长按阈值应在 (0, 1000] 毫秒，实际: " CAPS_HOLD_MS)
        Yunit.Assert(CAPS_MIN_TAP_MS > 0 && CAPS_MIN_TAP_MS < CAPS_HOLD_MS, "远端补发阈值应为正且小于长按阈值，实际: " CAPS_MIN_TAP_MS)
        Yunit.Assert(CAPS_REPEAT_GAP_MS > CAPS_HOLD_MS, "自动重复判定间隔应大于长按阈值，实际: " CAPS_REPEAT_GAP_MS)
    }

    test_闪屏派生时长计算() {
        Yunit.Assert(SPLASH_FADE_MS = Max(50, Ceil(SPLASH_DURATION_MS / 8)), "SPLASH_FADE_MS 派生错误: " SPLASH_FADE_MS)
        Yunit.Assert(SPLASH_SEG_MS = Ceil(SPLASH_CYCLE_MS / 4), "SPLASH_SEG_MS 派生错误: " SPLASH_SEG_MS)
    }

    test_截图参数合理() {
        Yunit.Assert(MIN_SEL_SIZE > 0, "MIN_SEL_SIZE 应 > 0")
        Yunit.Assert(SCREENSHOT_TIMEOUT_MS >= 1000, "截图超时应 >= 1000ms")
        Yunit.Assert(EDIT_LINE_WIDTHS.Length > 0, "线宽档位数组不应为空")
    }

    test_截图冻结为内置配置() {
        Yunit.Assert(SCREENSHOT_FREEZE = true, "冻结画面内置开关应默认开启")
        if FileExist(CONFIG_FILE)
            Yunit.Assert(IniReadText(CONFIG_FILE, "Screenshot", "FreezeScreen", "") = "", "config.ini 不应再包含 FreezeScreen")
    }

    test_功能开关为0或1() {
        Yunit.Assert(IndicatorEnabled = 0 || IndicatorEnabled = 1, "IndicatorEnabled 应为 0/1")
        Yunit.Assert(ClipboardListEnabled = 0 || ClipboardListEnabled = 1, "ClipboardListEnabled 应为 0/1")
        Yunit.Assert(StartupEnabled = 0 || StartupEnabled = 1, "StartupEnabled 应为 0/1")
    }

    test_数字文本归一化() {
        ; 中文输入法下很容易把全角数字打进设置窗口：全角既不是数字类型、正则 \d 也不匹配，
        ; 不归一化会误报「清空时刻格式错误」（用户实测反馈）
        Yunit.Assert(!IsIntText("０９"), "前提：全角数字不是合法整数文本（误报根源之一）")
        Yunit.Assert(NormalizeDigits("０９：００") = "09:00", "全角数字与全角冒号应转半角")
        Yunit.Assert(NormalizeDigits("０９") = "09", "全角数字应转半角")
        Yunit.Assert(NormalizeDigits(" 9 ") = "9", "应去首尾空白")
        Yunit.Assert(NormalizeDigits("12:00") = "12:00", "半角内容应原样返回")
        Yunit.Assert(NormalizeDigits("") = "", "空串仍为空串")
        Yunit.Assert(NormalizeDigits("abc") = "abc", "非数字内容原样返回")
    }

    test_整数文本判定() {
        ; 统一用 IsIntText（只认十进制整数）而非内置 IsNumber（会接受 "1.5"/"1e3" 等）
        Yunit.Assert(IsIntText("09"), "数字字符串应判为整数文本")
        Yunit.Assert(IsIntText(" 30 "), "含空白应判为整数文本")
        Yunit.Assert(IsIntText("-1"), "负号应被接受")
        Yunit.Assert(!IsIntText(""), "空串不是整数文本")
        Yunit.Assert(!IsIntText("abc"), "非数字不是整数文本")
        Yunit.Assert(!IsIntText("1.5"), "小数不是整数文本")
        Yunit.Assert(!IsIntText("０９"), "全角数字不是整数文本（需先归一化）")
    }

    test_剪贴板保留时间档位() {
        ; 只接受 4 个固定档位（0 = 不限），手改 ini 写入档位之外的数须回退默认
        for d in [1, 3, 7, 0]
            Yunit.Assert(ClipKeepDaysNormalize(d) = d, "合法档位 " d " 应原样返回")
        Yunit.Assert(ClipKeepDaysNormalize(5) = CLIP_KEEP_DAYS_DEFAULT, "档位之外的数应回退默认 " CLIP_KEEP_DAYS_DEFAULT)
        Yunit.Assert(ClipKeepDaysNormalize(-1) = CLIP_KEEP_DAYS_DEFAULT, "负值应回退默认")
        Yunit.Assert(CLIP_KEEP_DAYS_LABELS.Length = CLIP_KEEP_DAYS_OPTIONS.Length, "标签与取值应一一对应")
        ; 下拉索引与 OPTIONS 同序（1 起）
        Yunit.Assert(ClipKeepDaysIndex(1) = 1, "第 1 档索引应为 1")
        last := CLIP_KEEP_DAYS_OPTIONS.Length
        Yunit.Assert(ClipKeepDaysIndex(CLIP_KEEP_DAYS_OPTIONS[last]) = last, "末档索引应为档位数")
        Yunit.Assert(ClipKeepDaysIndex(-99) = 1, "未知取值应回退第 1 档")
        Yunit.Assert(ClipKeepDays >= 0, "读到的保留时间不应为负")
    }

    test_自动复位空闲档位() {
        ; 自动复位空闲时间只接受 10/30/60 分钟三个固定档位（600/1800/3600 秒）
        for s in [600, 1800, 3600]
            Yunit.Assert(AutoResetSecondsNormalize(s) = s, "合法档位 " s " 秒应原样返回")
        ; 档位外的取值（旧版任意秒数 / 手改 ini）就近归一到最接近的档位（平局取更小档）
        Yunit.Assert(AutoResetSecondsNormalize(60) = 600, "旧版 1 分钟最接近 10 分钟档")
        Yunit.Assert(AutoResetSecondsNormalize(900) = 600, "900 秒最接近 600 秒档")
        Yunit.Assert(AutoResetSecondsNormalize(1200) = 600, "1200 秒为 600/1800 平局，取较小的 600 秒档")
        Yunit.Assert(AutoResetSecondsNormalize(1500) = 1800, "1500 秒最接近 1800 秒档")
        Yunit.Assert(AutoResetSecondsNormalize(0) = 600, "0 应落到最小档 600 秒")
        Yunit.Assert(AutoResetSecondsNormalize(99999) = 3600, "越界大值应落到最大档 3600 秒")
        Yunit.Assert(AUTO_RESET_SECONDS_LABELS.Length = AUTO_RESET_SECONDS_OPTIONS.Length, "标签与取值应一一对应")
        ; 下拉索引与 OPTIONS 同序（1 起）
        Yunit.Assert(AutoResetSecondsIndex(600) = 1, "第 1 档索引应为 1")
        last := AUTO_RESET_SECONDS_OPTIONS.Length
        Yunit.Assert(AutoResetSecondsIndex(AUTO_RESET_SECONDS_OPTIONS[last]) = last, "末档索引应为档位数")
        Yunit.Assert(AutoResetSecondsIndex(99999) = 1, "未知取值应回退第 1 档")
    }

    test_时刻规范化() {
        Yunit.Assert(NormalizeClockTime("9:05", "12:00") = "09:05", "未补零应补零")
        Yunit.Assert(NormalizeClockTime("０９：００", "12:00") = "09:00", "全角应归一化后再解析")
        Yunit.Assert(NormalizeClockTime("23:59", "12:00") = "23:59", "范围内应保留")
        Yunit.Assert(NormalizeClockTime("24:00", "12:00") = "12:00", "超范围应回退默认")
        Yunit.Assert(NormalizeClockTime("99:99", "12:00") = "12:00", "非法应回退默认")
        Yunit.Assert(NormalizeClockTime("abc", "12:00") = "12:00", "非数字应回退默认")
        Yunit.Assert(NormalizeClockTime("", "12:00") = "12:00", "空值应回退默认")
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_config.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(ConfigUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

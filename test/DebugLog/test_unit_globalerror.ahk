; ==================================================================
; 单元测试：GlobalError 全局错误处理 —— 记录策略（不弹框 / 限流 / 计数）
; 覆盖：关闭调试日志仍留痕、同位置前 N 次全写、超限只计数并在汇总时落地、
;       不同位置分别计数、描述与位置解析的健壮性、始终返回 1 抑制模态框
; 单跑：AutoHotkey64 test\DebugLog\test_unit_globalerror.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; 说明：必须在 include GlobalError 之前设 GLOBAL_ERROR_AUTOINSTALL := false，
;       否则本文件的断言异常会被 GlobalErrorHandler 吞掉，测试会「假通过」。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, Off

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"

GLOBAL_ERROR_AUTOINSTALL := false
#Include "..\..\src\Config\Config.ahk"
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\DebugLog\GlobalError.ahk"

GLOBAL_ERROR_NOTIFY := false        ; 测试不打系统气泡

; 在固定行 throw 再取回，保证同一辅助函数每次得到相同的「位置」（文件:行）
GlobalErrorTestMakeValueError(msg) {
    try
        throw ValueError(msg)
    catch as e
        return e
}

; 第二个不同位置的错误，用于验证「不同位置分别计数」
GlobalErrorTestMakeTypeError(msg) {
    try
        throw TypeError(msg)
    catch as e
        return e
}

GlobalErrorTestReadLog(path) {
    return FileExist(path) ? FileRead(path, "UTF-8") : ""
}

GlobalErrorTestCount(text, needle) {
    count := 0, pos := 1
    while (pos := InStr(text, needle, , pos)) {
        count += 1
        pos += StrLen(needle)
    }
    return count
}

class GlobalErrorUnitTest {
    Begin() {
        global GlobalErrorPlaces, GlobalErrorLastNotice, GlobalErrorCountsArmed
        global DEBUG_LOG_ENABLED, DEBUG_LOG_FILE
        this._origEnabled := DEBUG_LOG_ENABLED
        this._origFile := DEBUG_LOG_FILE
        this._tmpLog := A_Temp "\_tmp_unit_globalerror.log"
        GlobalErrorPlaces := Map()
        GlobalErrorLastNotice := 0
        GlobalErrorCountsArmed := false
        DEBUG_LOG_ENABLED := false          ; 关键前置：验证「关掉日志也要留痕」
        DEBUG_LOG_FILE := this._tmpLog
        if FileExist(this._tmpLog)
            try FileDelete(this._tmpLog)
    }

    End() {
        global DEBUG_LOG_ENABLED, DEBUG_LOG_FILE
        try SetTimer(GlobalErrorWriteCounts, 0)
        DEBUG_LOG_ENABLED := this._origEnabled
        DEBUG_LOG_FILE := this._origFile
        if FileExist(this._tmpLog)
            try FileDelete(this._tmpLog)
    }

    test_关闭调试日志时仍强制留痕() {
        GlobalErrorHandler(GlobalErrorTestMakeValueError("forced-trace"), "Exit")
        text := GlobalErrorTestReadLog(this._tmpLog)
        Yunit.Assert(InStr(text, "forced-trace") > 0, "关闭 DEBUG_LOG_ENABLED 时未捕获异常仍应写入日志，实际: [" text "]")
        Yunit.Assert(InStr(text, "全局异常[Exit]") > 0, "日志应带 Mode 标记，实际: [" text "]")
    }

    test_始终返回1抑制模态框() {
        result := GlobalErrorHandler(GlobalErrorTestMakeValueError("suppress"), "Exit")
        Yunit.Assert(result = 1, "必须返回 1 抑制 AHK 模态框，实际: " result)
    }

    test_前五次全写超限只计数() {
        loop 7 {
            GlobalErrorHandler(GlobalErrorTestMakeValueError("burst"), "Exit")
        }
        text := GlobalErrorTestReadLog(this._tmpLog)
        written := GlobalErrorTestCount(text, "burst")
        Yunit.Assert(written = 5, "同一位置应只写 5 次全量，实际: " written)
        Yunit.Assert(InStr(text, "另有") = 0, "未到汇总时刻（1 小时）不应写计数行，实际: [" text "]")
        GlobalErrorWriteCounts()
        Yunit.Assert(InStr(GlobalErrorTestReadLog(this._tmpLog), "另有 2 次") > 0, "汇总应落地第 6、7 次，实际: [" GlobalErrorTestReadLog(this._tmpLog) "]")
    }

    test_汇总幂等且不重复写() {
        loop 6 {
            GlobalErrorHandler(GlobalErrorTestMakeValueError("idem"), "Exit")
        }
        GlobalErrorWriteCounts()
        GlobalErrorWriteCounts()
        Yunit.Assert(GlobalErrorTestCount(GlobalErrorTestReadLog(this._tmpLog), "另有 1 次") = 1, "重复汇总不应重复写，实际: " GlobalErrorTestCount(GlobalErrorTestReadLog(this._tmpLog), "另有 1 次"))
    }

    test_不同位置分别计数() {
        loop 6 {
            GlobalErrorHandler(GlobalErrorTestMakeValueError("multi"), "Exit")
        }
        loop 6 {
            GlobalErrorHandler(GlobalErrorTestMakeTypeError("multi"), "Exit")
        }
        GlobalErrorWriteCounts()
        Yunit.Assert(GlobalErrorTestCount(GlobalErrorTestReadLog(this._tmpLog), "另有 1 次") = 2, "两个位置各应汇总一行，实际: " GlobalErrorTestCount(GlobalErrorTestReadLog(this._tmpLog), "另有 1 次"))
    }

    test_描述含类型位置与调用栈() {
        text := GlobalErrorDescribe(GlobalErrorTestMakeValueError("desc-check"))
        Yunit.Assert(InStr(text, "ValueError") > 0, "描述应含错误类型，实际: [" text "]")
        Yunit.Assert(InStr(text, "desc-check") > 0, "描述应含消息，实际: [" text "]")
        Yunit.Assert(InStr(text, "位置:") > 0, "描述应含位置，实际: [" text "]")
        ; 调用栈在「抛错后随即被 catch」时可能为空，故只要求有栈时不缺标题
        if InStr(text, "调用栈:")
            Yunit.Assert(InStr(text, "  ") > 0, "有调用栈时应带帧信息，实际: [" text "]")
    }

    test_非Error抛出值不抛错() {
        Yunit.Assert(GlobalErrorPlace("纯字符串") = "", "非 Error 的位置应为空串")
        Yunit.Assert(InStr(GlobalErrorDescribe("纯字符串"), "纯字符串") > 0, "非 Error 应转成文本记录")
        result := GlobalErrorHandler("纯字符串", "Exit")
        Yunit.Assert(result = 1, "非 Error 抛出值也应返回 1")
        Yunit.Assert(InStr(GlobalErrorTestReadLog(this._tmpLog), "纯字符串") > 0, "非 Error 抛出值应写入日志")
    }
}

; ---- 运行入口 ----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_globalerror.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(GlobalErrorUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

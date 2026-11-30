; ==================================================================
; 单元测试：启动器网页搜索 / 网址直达（纯函数）
;   WebSearch.ahk —— LauncherIsUrl / LauncherNormalizeUrl / LauncherUrlHost /
;                    LauncherUriEncode / LauncherWebSearchUrl
; 单跑：AutoHotkey64 test\Launcher\test_unit_websearch.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
#Include "..\..\src\Launcher\WebSearch.ahk"

class WebSearchUnitTest {
    ; ---- 网址判定 ----
    test_显式协议与常见域名() {
        Yunit.Assert(LauncherIsUrl("https://github.com/zestcaps"), "https 应判为网址")
        Yunit.Assert(LauncherIsUrl("http://example.com"), "http 应判为网址")
        Yunit.Assert(LauncherIsUrl("github.com"), "裸域名应判为网址")
        Yunit.Assert(LauncherIsUrl("github.com/zestcaps"), "域名+路径应判为网址")
        Yunit.Assert(LauncherIsUrl("www.baidu.com"), "www 开头应判为网址")
        Yunit.Assert(LauncherIsUrl("sub.domain.co"), "二级域名 + 后缀应判为网址")
    }

    test_本机与路径() {
        Yunit.Assert(LauncherIsUrl("localhost:3000"), "localhost 应判为网址")
        Yunit.Assert(LauncherIsUrl("127.0.0.1:8080/api"), "IP:端口 应判为网址")
        Yunit.Assert(LauncherIsUrl("C:\Windows\System32"), "盘符路径应判为网址类")
        Yunit.Assert(LauncherIsUrl("\\server\share\a.txt"), "UNC 路径应判为网址类")
        Yunit.Assert(LauncherNormalizeUrl("C:\Windows") = "file:///C:/Windows", "本地路径应转 file:///")
    }

    test_关键词不能误判成网址() {
        Yunit.Assert(!LauncherIsUrl("vs code"), "带空格不应判为网址")
        Yunit.Assert(!LauncherIsUrl("报告.docx"), "未知扩展名不应判为网址")
        Yunit.Assert(!LauncherIsUrl("main.cpp"), "代码文件名不应判为网址")
        Yunit.Assert(!LauncherIsUrl("zzqq"), "普通词不应判为网址")
        Yunit.Assert(!LauncherIsUrl(""), "空串不应判为网址")
        Yunit.Assert(!LauncherIsUrl("微"), "单个汉字不应判为网址")
    }

    ; ---- 归一化 ----
    test_归一化补协议() {
        Yunit.Assert(LauncherNormalizeUrl("github.com") = "https://github.com", "裸域名补 https")
        Yunit.Assert(LauncherNormalizeUrl("localhost:3000") = "http://localhost:3000", "localhost 补 http")
        Yunit.Assert(LauncherNormalizeUrl("https://a.b/c") = "https://a.b/c", "已有协议原样返回")
        Yunit.Assert(LauncherNormalizeUrl("  github.com  ") = "https://github.com", "两侧空白应去掉")
    }

    test_取主机名() {
        Yunit.Assert(LauncherUrlHost("https://github.com/zestcaps?x=1") = "github.com", "取主机名失败")
        Yunit.Assert(LauncherUrlHost("http://localhost:3000/api") = "localhost:3000", "localhost 应带端口")
        Yunit.Assert(LauncherUrlHost("github.com") = "github.com", "裸域名原样")
    }

    ; ---- 百分号编码 ----
    test_编码保留安全字符() {
        Yunit.Assert(LauncherUriEncode("abcXYZ019") = "abcXYZ019", "字母数字应原样")
        Yunit.Assert(LauncherUriEncode("a-b_c.d~e") = "a-b_c.d~e", "- _ . ~ 应原样")
        Yunit.Assert(LauncherUriEncode("a b") = "a%20b", "空格应编码为 %20")
        Yunit.Assert(LauncherUriEncode("a&b=c") = "a%26b%3Dc", "& 与 = 应编码")
        Yunit.Assert(LauncherUriEncode("") = "", "空串应得空串")
    }

    test_编码中文为UTF8三字节() {
        ; 「微」= E5 BE AE，「信」= E4 BF A1
        Yunit.Assert(LauncherUriEncode("微信") = "%E5%BE%AE%E4%BF%A1"
            , "中文应按 UTF-8 编码，实际 " LauncherUriEncode("微信"))
        Yunit.Assert(LauncherUriEncode("微") = "%E5%BE%AE", "单字编码失败")
    }

    ; ---- 引擎 URL ----
    test_引擎URL拼接() {
        engines := LauncherWebEngines()
        Yunit.Assert(engines.Length = 2, "应有两个引擎")
        Yunit.Assert(engines[1]["id"] = "bing", "第一个应为 bing")
        Yunit.Assert(engines[2]["id"] = "google", "第二个应为 google")
        ; icon 只是个数据字段（本文件是纯函数，不联网）：WebIcon.ahk 拿它拼 -Targets 交给 PowerShell
        Yunit.Assert(engines[1]["icon"] = "https://www.bing.com/favicon.ico"
            , "Bing 应带官网 favicon 地址，实际 [" engines[1].Get("icon", "<缺字段>") "]")
        Yunit.Assert(engines[2]["icon"] = "https://www.google.com/favicon.ico"
            , "Google 应带官网 favicon 地址，实际 [" engines[2].Get("icon", "<缺字段>") "]")
        Yunit.Assert(LauncherWebSearchUrl(engines[1], "微") = "https://www.bing.com/search?q=%E5%BE%AE"
            , "Bing URL 拼接失败：" LauncherWebSearchUrl(engines[1], "微"))
        Yunit.Assert(LauncherWebSearchUrl(engines[2], "a b") = "https://www.google.com/search?q=a%20b"
            , "Google URL 拼接失败：" LauncherWebSearchUrl(engines[2], "a b"))
    }

    ; ---- 上次使用的引擎：读写 / 回退 / 只认认识的 id ----
    ; 设计前提：默认引擎**排在最左**（顺序见 Launcher.ahk 的 LauncherEnginesOrdered），
    ; 所以「记住上次选择」必须可靠，否则用户每次都被重置回 Bing；本文件只钉偏好读写，
    ; 排序与 Alt+N 的对应关系由 test_unit_launcher.ahk / test_launcher_gui.ahk 负责。
    test_引擎偏好读写() {
        global LAUNCHER_PREFS_FILE
        savedFile := LAUNCHER_PREFS_FILE
        tempIni := A_Temp "\_tmp_launcher_prefs_unit.ini"
        if FileExist(tempIni)
            try FileDelete(tempIni)
        try {
            LAUNCHER_PREFS_FILE := tempIni
            Yunit.Assert(LauncherWebEngineLoad(tempIni) = "", "文件不存在时应返回空串")
            LauncherWebEngineSave("google", tempIni)
            Yunit.Assert(LauncherWebEngineLoad(tempIni) = "google"
                , "应读回 google，实际 [" LauncherWebEngineLoad(tempIni) "]")
            ; 手改坏了/版本删了引擎：不认得的 id 一律当没存过
            IniWrite "baidu", tempIni, "Web", "Engine"
            Yunit.Assert(LauncherWebEngineLoad(tempIni) = "", "不认识的引擎应回退空串")
        } finally {
            LAUNCHER_PREFS_FILE := savedFile
            if FileExist(tempIni)
                try FileDelete(tempIni)
        }
    }

    ; 按 id 查引擎（Alt+N ↔ 第 N 格的映射已由 Launcher.ahk 的 LauncherEnginesOrdered 接管，
    ; WebSearch.ahk 里的键名换算函数已删，故这里只钉查找）
    test_引擎查找() {
        Yunit.Assert(LauncherWebEngineById("bing")["name"] = "Bing", "按 id 应能取到 Bing")
        Yunit.Assert(LauncherWebEngineById("google")["name"] = "Google", "按 id 应能取到 Google")
        Yunit.Assert(LauncherWebEngineById("baidu") = "", "不存在的 id 应返回空串")
        Yunit.Assert(LauncherWebEngineById("") = "", "空 id 应返回空串")
    }
}

YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_websearch.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(WebSearchUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，必须显式落盘
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

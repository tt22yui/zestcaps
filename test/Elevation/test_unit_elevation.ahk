; ==================================================================
; 单元测试：管理员权限（Elevation）
;
; 只测纯逻辑：启动命令的引号包装、schtasks 命令行拼装（尤其 /TR 的双层引号，
; 这层是手写转义最容易错的地方）、非管理员时的守卫话术。
;
; 不产生任何窗口，也不真的调用 schtasks 建/删任务——
; 真正「提权重启」与「计划任务生效」走沙箱手工验证（会弹 UAC，不适合自动化）。
;
; 单跑：AutoHotkey64 test\Elevation\test_unit_elevation.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"

; Elevation.ahk 只在失败分支写日志；本用例断言的是「失败分支返回的话术」，
; 所以用空壳替掉真实 DebugLog，避免测试往真实日志文件里写脏数据
DebugLog(msg, level := "") {
}

#Include "..\..\src\Elevation\Elevation.ahk"

class ElevationUnitTest {
    test_启动命令带引号且可被RunAs直接拼接() {
        cmd := ElevationSelfCommand()
        Yunit.Assert(SubStr(cmd, 1, 1) = '"', "命令必须以引号开头：" cmd)
        Yunit.Assert(SubStr(cmd, -1) = '"', "命令必须以引号结尾：" cmd)
        ; 脚本版是 `"AHK" "脚本"`（两段），编译版只有一段——两种都必须能整体塞进
        ; `Run("*RunAs " cmd)` 而不被空格截断
        if A_IsCompiled
            Yunit.Assert(cmd = '"' A_ScriptFullPath '"', "编译版应只含 exe 路径")
        else
            Yunit.Assert(InStr(cmd, '"' A_AhkPath '"') = 1, "脚本版应以解释器路径开头：" cmd)
        Yunit.Assert(InStr(cmd, A_ScriptFullPath), "命令里必须包含脚本/自身路径")
    }

    test_创建参数带最高权限与登录触发() {
        args := AdminTaskCreateArgs()
        tn := '/TN "' ADMIN_TASK_NAME '"'      ; 单引号串里的 " 是字面量，不必转义
        Yunit.Assert(InStr(args, "schtasks /Create") = 1, "必须以 create 开头：" args)
        Yunit.Assert(InStr(args, "/RL HIGHEST"), "缺最高权限开关")
        Yunit.Assert(InStr(args, "/SC ONLOGON"), "缺登录触发")
        Yunit.Assert(InStr(args, tn), "任务名段应为 " tn "，实际：" args)
        Yunit.Assert(InStr(args, "/F"), "缺 /F：重复创建会失败")
    }

    ; /TR 的值本身要带引号，外层再包一层转义引号：/TR "\"C:\...\app.exe\""
    test_创建参数的TR双层引号() {
        args := AdminTaskCreateArgs()
        Yunit.Assert(InStr(args, '/TR "\'), "TR 段应以斜杠T R 反斜杠加引号开头：" args)
        Yunit.Assert(SubStr(args, -3) = '\""', "命令行应以反斜杠加两个引号收尾：" args)
        ; 中间必须原样夹着启动命令（含它自己的引号），否则路径带空格会被截断
        Yunit.Assert(InStr(args, ElevationSelfCommand()), "TR 里缺启动命令：" args)
        ; 单层引号（/TR ""）会让 schtasks 把 C:\Program Files 之类按空格截断
        Yunit.Assert(InStr(args, '/TR ""') = 0, "不应出现裸的双引号对：" args)
    }

    test_查询与删除参数() {
        tn := '/TN "' ADMIN_TASK_NAME '"'
        Yunit.Assert(InStr(AdminTaskQueryArgs(), "/Query"), "缺 /Query")
        Yunit.Assert(InStr(AdminTaskQueryArgs(), tn), "查询任务名段应为 " tn)
        Yunit.Assert(InStr(AdminTaskDeleteArgs(), "/Delete"), "缺 /Delete")
        Yunit.Assert(InStr(AdminTaskDeleteArgs(), "/F"), "缺 /F：删除会卡在确认")
        Yunit.Assert(InStr(AdminTaskDeleteArgs(), tn), "删除任务名段应为 " tn)
    }

    ; 普通权限下必须先拒、不能真去跑 schtasks（否则只会得到一句看不懂的报错码）
    test_非管理员时建删任务只返回提示() {
        if A_IsAdmin
            return          ; 管理员身份跑测试时不碰这条（真调用会改系统计划任务）
        msgCreate := AdminStartupTaskCreate()
        Yunit.Assert(InStr(msgCreate, "需要管理员权限"), "创建应提示先提权：" msgCreate)
        msgDelete := AdminStartupTaskDelete()
        Yunit.Assert(InStr(msgDelete, "需要管理员权限"), "删除应提示先提权：" msgDelete)
    }
}

YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_elevation.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(ElevationUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，必须显式落盘
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

; ==================================================================
; 单元测试聚合运行器 —— 依次运行所有 test_unit_*.ahk，汇总结果
; 运行：AutoHotkey64 test\run_all_tests.ahk
; 判定：任一模块失败 → 整体退出码非 0
; 输出：stdout 逐模块结果 + 各模块独立 junit_unit_*.xml（在各模块子目录下）
; 新增单测：往本文件 tests 列表追加相对路径即可
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

; 注册的全部单测脚本（按依赖顺序排列；路径相对本文件所在目录）
tests := [
    "Common\test_unit_theme.ahk",
    "Common\test_unit_anim.ahk",
    "Config\test_unit_config.ahk",
    "DebugLog\test_unit_debuglog.ahk",
    "DebugLog\test_unit_globalerror.ahk",   ; 全局错误处理：强制留痕 / 同位置限流 / 计数汇总（不注册 OnError）
    "Hotkeys\test_unit_hotkeys.ahk",
    "Launcher\test_unit_launcher.ahk",   ; 启动器：打分档位 / 取前 N / frecency / UWP 清单解析（纯函数）
    "Launcher\test_unit_websearch.ahk",   ; 启动器网页搜索：网址判定 / 归一化 / UTF-8 百分号编码 / 引擎 URL
    "Clipboard\test_unit_clipboard.ahk",
    "Updater\test_unit_updater.ahk",
    "TrayMenu\test_unit_traybadge.ahk",   ; 托盘红点：ICO 容器打包（PNG 内嵌图标）
    "TrayMenu\test_traymenu_actions.ahk",   ; 托盘菜单：截图/剪贴板入口构建、灰显与路由
    "RecycleBin\test_unit_recyclebin.ahk",
    "Settings\test_unit_settings.ahk",
    "Screenshot\test_unit_dblclick.ahk",
    "Screenshot\test_unit_selection_handles.ahk",   ; 选区 8 手柄命中判定：仅手柄可缩放、非手柄边框不触发
    "Screenshot\test_unit_scroll.ahk",
    "Screenshot\test_unit_scrollstrip.ahk",   ; 缩略进度条几何：等比整图入条 / 底部对齐 / 蓝框同一比例尺（纯函数）
    "Ocr\test_ocr.ahk",            ; 文字识别（双引擎：系统 OCR 打底 + 内置模块可选；无窗口）
    "Screenshot\test_unit_overlay.ahk",
    "Indicator\test_unit_ime.ahk",
    "Indicator\test_unit_indicator.ahk",
    "InputSwitch\test_unit_capslock.ahk",   ; CapsLock 松开分支表（纯函数，无窗口）
    "Elevation\test_unit_elevation.ahk",    ; 管理员权限：启动命令引号包装 / schtasks 命令行拼装（不真建任务）
    "Splash\test_unit_splash.ahk",
]

; 向 stdout 写入（与 YunitStdOut 同策略：无 stdout 管道/重定向时静默跳过）
; AHK 是 GUI 程序：无重定向时 "*" 句柄无效，裸 FileAppend 抛 (6) 句柄无效并弹框，
; try/catch 静默后，有管道时正常回显、无管道时不弹框
StdOut(text) {
    try FileAppend text, "*"
}

total := 0
failTotal := 0
for t in tests {
    total++
    script := A_ScriptDir "\" t
    logFile := A_Temp "\_tmp_unit_run_" A_Index ".log"
    ; 经 cmd(A_ComSpec) 重定向 stdout+stderr 合并写入临时日志，/ErrorStdOut 双保险。
    ; 注意：AHK Run/RunWait 不经 shell，直接写 `> log 2>&1` 不会生效、logFile 不生成。
    code := RunWait(Format('{1} /c ""{2}" /ErrorStdOut "{3}" > "{4}" 2>&1"'
        , A_ComSpec, A_AhkPath, script, logFile), , "Hide")
    StdOut("==== " t " (exit=" code ") ====`n")
    if FileExist(logFile) {
        content := FileRead(logFile)
        if content != ""
            StdOut(content)
        if FileExist(logFile)
            try FileDelete(logFile)
    }
    if code != 0 {
        failTotal++
        StdOut(">>> FAIL: " t "`n")
    }
}
StdOut(Format("==== 汇总: {1}/{2} 通过, {3} 失败 ====`n", total - failTotal, total, failTotal))
ExitApp failTotal ? 1 : 0

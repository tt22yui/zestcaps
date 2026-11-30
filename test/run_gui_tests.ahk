; ==================================================================
; GUI 回归测试聚合运行器 —— 依次运行所有「窗口类」集成测试，汇总结果
; 运行：AutoHotkey64 test\run_gui_tests.ahk
; 判定：任一模块失败（退出码非 0）→ 整体退出码非 0
;
; 与 run_all_tests.ahk 的分工：
;   - run_all_tests.ahk：Yunit 纯逻辑单测（无窗口、CI 里跑）；
;   - 本文件：会创建真实窗口的 GUI/交互回归测试（需要可交互桌面，本地跑，CI 默认不跑）。
;
; 前置要求：每个 GUI 测试必须自带看门狗（超时自杀），否则本运行器会一起挂住。
; 看门狗 / OnError 除写结果文件外，须同步 `FileAppend ..., "*"` 回显 TIMEOUT/ERROR，
; 否则用例被杀时越过了末尾回显，本运行器只能看到退出码、看不到失败原因。
; 提示：运行期间屏幕上会短暂出现工具栏/蒙版/编辑窗/钉屏等窗口（每个用例约 1~3 秒）。
;
; 未纳入本套件（原因）：
;   - test\Startup、test\DesktopShortcut：会真实创建/删除开始菜单与桌面快捷方式，副作用落到用户系统；
;   - test\Clipboard\test_clip_menu(_send)：两进程配合 + 模态菜单，属手动验证，不适合自动化聚合；
;   - test\Diagnostics\test_input_freeze_probe：诊断探针，非回归用例。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

tests := [
    ; 工具栏 / 覆盖层
    "Screenshot\test_toolbar_dpi.ahk",
    "Screenshot\test_toolbar_promote.ahk",
    "Screenshot\test_toolbar_hover.ahk",
    "Screenshot\test_toolbar_vector_icon.ahk",     ; 自绘矢量图标真的画出来了（像素回读）
    "Screenshot\test_editor_toolbar_zorder.ahk",   ; 编辑阶段两行工具栏不被编辑窗盖住
    "Screenshot\test_scroll_toolbar.ahk",
    "Screenshot\test_scroll_flow.ahk",
    "Screenshot\test_dblclick_copy.ahk",
    "Screenshot\test_window_visible_rect.ahk",
    "Screenshot\test_window_list.ahk",             ; 窗口列表缓存 / 过滤 / 候选链（悬停拾取）
    "Screenshot\test_freeze_frame.ahk",
    ; 选区 → 编辑 → 钉屏 全流程
    "Screenshot\test_selection_cancel.ahk",
    "Screenshot\test_editor_lifecycle.ahk",
    "Screenshot\test_pin_borders.ahk",
    "Screenshot\test_pin_resize.ahk",
    ; 设置窗口
    "Settings\test_settings_gui.ahk",
    "Settings\test_settings_recording.ahk",        ; 录制快捷键不触发已注册热键（含录完那一刻）
    ; 应用启动器浮窗（图标 / 主题底色 / 状态行 / Esc）
    "Launcher\test_launcher_gui.ahk",
    ; 启动器引擎磁贴（右键可达性 / 引擎图标降级与生效 / C 分支几何 / 回归面）
    "Launcher\test_launcher_engine_tile.ahk",
    ; 剪贴板历史列表浮窗
    "Clipboard\test_clip_list_gui.ahk",
    ; 加载 / 冒烟（执行各模块顶层代码，补上此前无人聚合的孤儿用例）
    "Load\test_main_load.ahk",
    "Load\test_updater_load.ahk",
    "Load\test_compile_load.ahk",
    "Splash\test_splash_skip.ahk",
    "Splash\test_splash_on.ahk",
    "TrayMenu\test_traymenu_load.ahk",
    "TrayMenu\test_tray_click.ahk",     ; 托盘单击 → 启动器（含双击防抖 / 功能关闭时退回设置）
]

; 向 stdout 写入（无重定向时 "*" 句柄无效，try 静默：与 run_all_tests.ahk 同策略）
StdOut(text) {
    try FileAppend text, "*"
}

total := 0
failTotal := 0
for t in tests {
    total++
    script := A_ScriptDir "\" t
    logFile := A_Temp "\_tmp_gui_run_" A_Index ".log"
    ; 经 cmd(A_ComSpec) 重定向 stdout+stderr 合并写入临时日志。
    ; 注意：AHK 的 Run/RunWait **不**经 shell 解释 `>`，直接写 `> log 2>&1` 会被当作脚本参数
    ; 丢弃、logFile 根本不会生成（历史 bug：子进程输出从未被捕获）；必须显式套 cmd /c。
    code := RunWait(Format('{1} /c ""{2}" /ErrorStdOut "{3}" > "{4}" 2>&1"'
        , A_ComSpec, A_AhkPath, script, logFile), , "Hide")
    StdOut("==== " t " (exit=" code ") ====`n")
    logDetail := false
    if FileExist(logFile) {
        ; 只回显失败/错误/汇总行，避免每个用例的 PASS 明细刷屏（需要明细时单跑该用例）
        content := FileRead(logFile)
        for line in StrSplit(content, "`n") {
            if (line ~= "^(FAIL|ERROR|TIMEOUT|DONE)") {
                StdOut("  " line "`n")
                logDetail := true
            }
        }
        try FileDelete(logFile)
    }
    if code != 0 {
        failTotal++
        StdOut(">>> FAIL: " t "`n")
        ; 兜底：未来若有用例忘记回显，也提示超时/异常可能，并指向结果文件
        if !logDetail
            StdOut("    无明细行：可能被看门狗超时杀死，或未回显结果（详见 %TEMP%\_tmp_*.txt）`n")
    }
}
StdOut(Format("==== 汇总: {1}/{2} 通过, {3} 失败 ====`n", total - failTotal, total, failTotal))
ExitApp failTotal ? 1 : 0

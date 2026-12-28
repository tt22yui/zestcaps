; ==================================================================
; GUI 回归测试聚合运行器 —— 依次运行所有「窗口类」集成测试，汇总结果
; 运行：AutoHotkey64 test\run_gui_tests.ahk
; 判定：任一模块失败（退出码非 0）→ 整体退出码非 0
;
; 与 run_all_tests.ahk 的分工：
;   - run_all_tests.ahk：Yunit 纯逻辑单测（无窗口，可脚本化跑）；
;   - 本文件：会创建真实窗口的 GUI/交互回归测试（需要可交互桌面，本地/沙箱跑；CI 只打包发布，不跑测试）。
;
; 前置要求：每个 GUI 测试必须自带看门狗（超时自杀），否则本运行器会一起挂住。
; 看门狗 / OnError 除写结果文件外，须同步 `FileAppend ..., "*"` 回显 TIMEOUT/ERROR，
; 否则用例被杀时越过了末尾回显，本运行器只能看到退出码、看不到失败原因。
;
; 运行器自带两道兜底（用例看门狗会失效，靠不住）：
;   - 单用例硬上限 PER_TEST_TIMEOUT_MS：到点 taskkill /T 杀掉整个进程树并判该用例失败；
;   - 整轮预算 TOTAL_BUDGET_MS：到点不再启动新用例，剩余的直接记 SKIP 并以失败退出。
; 为什么必须有：AHK 单线程，用例一旦被模态窗口（MsgBox / Menu.Show / 运行时错误框）卡住，
; 它自己的 SetTimer 看门狗也不再执行，RunWait 便永远不返回。CI 上这会把 job 的 20 分钟预算
; 吃干净（v0.5.8 就因此被整体取消、编译与发布四步全 skipped），runner 又是无交互桌面的 session 0，
; 没人会去点掉那个框。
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
    "Screenshot\test_scrollstrip_alpha.ahk",       ; 缩略进度条空白处真透明（抓屏读像素，防「白底」回归）
    "Screenshot\test_dblclick_copy.ahk",
    "Screenshot\test_window_visible_rect.ahk",
    "Screenshot\test_window_list.ahk",             ; 窗口列表缓存 / 过滤 / 候选链（悬停拾取）
    "Screenshot\test_freeze_frame.ahk",
    ; 选区 → 编辑 → 钉屏 全流程
    "Screenshot\test_selection_cancel.ahk",
    "Screenshot\test_editor_lifecycle.ahk",
    "Screenshot\test_pin_borders.ahk",
    "Screenshot\test_pin_resize.ahk",
    "Screenshot\test_pin_handle.ahk",              ; 缩放手柄：光标一致性 / 命中区 / 放大封顶（GetCursorInfo 比对，不靠肉眼）
    "Screenshot\test_pin_badge_alpha.ahk",         ; 图钉圆徽 per-pixel alpha：圆外真透明（防「白底方块」回归，抓屏读像素）
    "Screenshot\test_pin_esc_one.ahk",             ; Esc 逐个关闭钉屏：每次只关最顶层（按 Z 序，非创建顺序）
    "Screenshot\test_pin_drag.ahk",                ; 拖动跟手：WM_MOUSEMOVE 当帧落位（不依赖 10ms 定时器）
    ; 设置窗口
    "Settings\test_settings_gui.ahk",
    "Settings\test_settings_recording.ahk",        ; 录制快捷键不触发已注册热键（含录完那一刻）
    "Settings\test_settings_apply.ahk",            ; 即时生效：开关/数值/快捷键冲突（备份并还原 config.ini）
    ; 应用启动器浮窗（图标 / 主题底色 / 状态行 / Esc）
    "Launcher\test_launcher_gui.ahk",
    ; 启动器引擎磁贴（右键可达性 / 引擎图标降级与生效 / C 分支几何 / 回归面）
    "Launcher\test_launcher_engine_tile.ahk",
    ; 剪贴板历史列表浮窗
    "Clipboard\test_clip_list_gui.ahk",
    ; 文字识别结果窗 / 提示窗（-DPIScale 下几何按锚点缩放；「复制并关闭」文字不得被裁切）
    "Ocr\test_ocr_result_layout.ahk",
    ; 结果窗 / 提示窗的 Esc 关闭（编辑会话里 Esc 被全局热键吞掉；Esc 只关 OCR 窗、不动编辑会话）
    "Ocr\test_ocr_esc_close.ahk",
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

; ==================================================================
; 兜底时限（用例自带看门狗 8~15s，这里只兜「看门狗也失效」的情况）
; 单用例 90s 已远高于正常耗时（整套约 1 分钟）；整轮 240s 比 CI 侧硬超时（300s）早收手，
; 让运行器自己打印汇总后退出，而不是被外部 kill 掉、连汇总都没有。
; ==================================================================
PER_TEST_TIMEOUT_MS := 90000
TOTAL_BUDGET_MS := 240000

; ------------------------------------------------------------------
; RunOne —— 带硬超时跑单个用例
; script: 用例脚本完整路径；logFile: 子进程 stdout+stderr 合并落盘文件；budgetMs: 本用例预算
; 返回：{code: 退出码字符串（未取到为 ""）, hung: 是否超时被强杀}
;
; 三个实测定论（都踩过）：
;   ① AHK v2 的 Run **返回值不是 PID**（实测返回空串），必须用第 4 个引用参数 &pid 取，
;      否则拿到空 PID → ProcessExist("") 恒为 0 → 轮询立刻「退出」，超时判定彻底失效。
;   ② cmd 的 `%ERRORLEVEL%` 在整行解析时就展开，`& echo %ERRORLEVEL%` 拿到的是上一条命令的值；
;      必须 `/v:on` + `!ERRORLEVEL!` 延迟展开，才能回读 AHK 的真实退出码（实测 exit 3 回读为 3）。
;   ③ 强杀必须 `taskkill /T`：只杀 cmd 会留下卡住的 AHK 孤儿进程继续占着 runner。
; ------------------------------------------------------------------
RunOne(script, logFile, budgetMs) {
    if FileExist(logFile)
        try FileDelete logFile
    cmd := Format('{1} /v:on /c ""{2}" /ErrorStdOut "{3}" > "{4}" 2>&1 & echo __EXIT__=!ERRORLEVEL! >> "{4}"'
        , A_ComSpec, A_AhkPath, script, logFile)
    pid := ""
    try {
        Run(cmd, , "Hide", &pid)
    } catch as e {
        return {code: "", hung: false, err: e.Message}
    }
    if (pid = "")
        return {code: "", hung: false, err: "Run 未返回进程号"}
    start := A_TickCount
    hung := false
    ; 轮询用 Sleep（可被定时器/SendMessage 打断），不用 RunWait/ProcessWaitClose 这类阻塞调用
    while ProcessExist(pid) {
        if (A_TickCount - start > budgetMs) {
            hung := true
            try RunWait(Format('{1} /c taskkill /PID {2} /T /F > nul 2>&1', A_ComSpec, pid), , "Hide")
            break
        }
        Sleep 100
    }
    if (hung) {
        ; 给进程树一点收尸时间，避免刚杀完就判「还活着」
        Sleep 1000
        if ProcessExist(pid)
            try RunWait(Format('{1} /c taskkill /PID {2} /T /F > nul 2>&1', A_ComSpec, pid), , "Hide")
    }
    code := ""
    if FileExist(logFile) {
        try {
            logText := FileRead(logFile, "UTF-8")
            if RegExMatch(logText, "__EXIT__=(-?\d+)", &m)
                code := m[1]
        }
    }
    return {code: code, hung: hung}
}

total := 0
failTotal := 0
skipTotal := 0
deadline := A_TickCount + TOTAL_BUDGET_MS
for t in tests {
    total++
    script := A_ScriptDir "\" t
    logFile := A_Temp "\_tmp_gui_run_" A_Index ".log"
    ; 剩余预算不足 10s 就不再启动新用例：给个几十毫秒的预算，等于把用例硬判失败
    remaining := deadline - A_TickCount
    if (remaining < 10000) {
        skipTotal++
        StdOut(">>> SKIP: " t "（整轮预算 " TOTAL_BUDGET_MS "ms 已用尽，不再启动新用例）`n")
        continue
    }
    ; 先打「开始」再跑：万一本用例被强杀且没有任何回显，日志里也能看出卡在哪一个
    StdOut("---- 开始: " t "`n")
    budget := Min(PER_TEST_TIMEOUT_MS, remaining)
    ; 经 cmd(A_ComSpec) 重定向 stdout+stderr 合并写入临时日志。
    ; 注意：AHK 的 Run/RunWait **不**经 shell 解释 `>`，直接写 `> log 2>&1` 会被当作脚本参数
    ; 丢弃、logFile 根本不会生成（历史 bug：子进程输出从未被捕获）；必须显式套 cmd /c（见 RunOne）。
    r := RunOne(script, logFile, budget)
    exitText := r.hung ? "TIMEOUT" : r.code
    StdOut(Format("==== {1} (exit={2}) ====`n", t, exitText))
    if r.HasOwnProp("err")
        StdOut("  启动失败: " r.err "`n")
    logDetail := false
    if FileExist(logFile) {
        ; 只回显失败/错误/汇总行，避免每个用例的 PASS 明细刷屏（需要明细时单跑该用例）
        ; 读文件必须包 try：被强杀的进程可能还没释放日志句柄，这里抛错就会弹框、反而把运行器挂住
        try {
            content := FileRead(logFile)
            for line in StrSplit(content, "`n") {
                if (line ~= "^(FAIL|ERROR|TIMEOUT|DONE)") {
                    StdOut("  " line "`n")
                    logDetail := true
                }
            }
        }
        try FileDelete(logFile)
    }
    if (r.hung) {
        failTotal++
        StdOut(Format(">>> FAIL: {1}（超过 {2}ms 未退出，已强杀进程树）`n", t, budget))
    }
    else if (r.code != "0") {
        failTotal++
        StdOut(">>> FAIL: " t "`n")
        ; 兜底：未来若有用例忘记回显，也提示超时/异常可能，并指向结果文件
        if !logDetail
            StdOut("    无明细行：可能被看门狗超时杀死，或未回显结果（详见 %TEMP%\_tmp_*.txt）`n")
    }
}
summary := Format("==== 汇总: {1} 个用例, {2} 通过, {3} 失败, {4} 跳过 ====`n"
    , total, total - failTotal - skipTotal, failTotal, skipTotal)
StdOut(summary)
if (failTotal || skipTotal)
    ExitApp 1
ExitApp 0

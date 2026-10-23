; ==================================================================
; 沙箱探针：截图 HUD「起手不闪字」端到端回归
;
; 背景：按 F1 起手（悬停预览阶段）时，尺寸徽标与首次提示条原本会随光标下的窗口反复显隐/跳位，
;       用户看到的是「屏幕角落闪一串字符」。修复后两者只在**按下鼠标拖框之后**才出现。
;       这条时序没法用普通单测覆盖（要真开窗口、真按热键、真看有没有文字窗），故放沙箱跑。
;
; 运行（guest 内，由 guest_run_once.cmd 最后一步调用）：
;   AutoHotkey64.exe probe_hud_flash.ahk <repoRoot>
; 前置：<repoRoot>（C:\work，仓库的可写副本）下会写 config.ini 并启动 Main.ahk，跑完杀掉。
; 结果：C:\out\hud_probe.txt（outbox 根目录，宿主可读）；无 C:\out 时退到 %TEMP%。
;
; 判定（任一不过 → 退出码 1）：
;   A 起手阶段（按 F1 后、鼠标未按下）：该进程**没有任何带文字的可见窗口** → 期望通过
;   B 拖框之后：徽标（子控件含 "×"）与提示条（子控件含 "双击复制"）都出现 → 期望通过
;   C 点「复制」之后：该进程不再有可见窗口 → 期望通过
;
; ⚠️ 本脚本会驱动全屏截图覆盖层，**必须带看门狗**：60s 兜底发 Esc + 杀 app 再退出，
;    否则一旦卡住会把 guest 桌面蒙住（见 .trae/rules/debug-workflow.md 的 GUI 看门狗要求）。
; ==================================================================

#Requires AutoHotkey v2.0
#SingleInstance Force
#Warn All, StdOut

global APP_PID := 0
global OUT_FILE := ""
global FAILS := 0

; ---- 输出：既写结果文件（宿主可读），也回显 stdout（落进 hud_probe.log） ----
Say(text) {
    global OUT_FILE
    try FileAppend(text "`n", OUT_FILE, "UTF-8")
    try FileAppend(text "`n", "*")
}

Fail(text) {
    global FAILS
    FAILS += 1
    Say("FAIL: " text)
}

Pass(text) => Say("PASS: " text)

; ---- 看门狗：兜底收屏 + 退出（GUI 脚本强制要求）----
Watchdog(*) {
    global APP_PID
    try Send "{Esc}"
    if APP_PID {
        try ProcessClose(APP_PID)
    }
    Say("TIMEOUT: watchdog fired, screen released")
    ExitApp 2
}

; ---- 清场：杀掉上一轮/上一套件残留的 AHK 进程（park_cursor / 上一次的 Main.ahk）----
KillLeftovers() {
    my := ProcessExist()
    for hwnd in WinGetList("ahk_class AutoHotkey") {
        p := WinGetPID("ahk_id " hwnd)
        if (p = my) {
            continue
        }
        try ProcessClose(p)
    }
    Sleep 300
}

; ---- 快照：该 PID 当前所有**可见**顶层窗口 + 子控件文字 ----
Snapshot(pid) {
    rows := []
    for hwnd in WinGetList("ahk_pid " pid) {
        if !DllCall("IsWindowVisible", "Ptr", hwnd) {
            continue
        }
        WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
        texts := ""
        try {
            for c in WinGetControls("ahk_id " hwnd)
                texts .= ControlGetText(c, "ahk_id " hwnd) "|"
        }
        rows.Push({hwnd: hwnd, cls: WinGetClass("ahk_id " hwnd), x: x, y: y, w: w, h: h, texts: texts})
    }
    return rows
}

Dump(tag, rows) {
    Say("-- " tag ": " rows.Length " 个可见窗口")
    for r in rows
        Say("   " r.cls " (" r.x "," r.y ") " r.w "x" r.h "  text=[" r.texts "]")
}

; 有文字的可见窗口数（徽标/提示条/工具栏都算）
TextWinCount(rows) {
    n := 0
    for r in rows {
        if (r.texts != "") {
            n += 1
        }
    }
    return n
}

HasBadge(rows) {
    for r in rows {
        if InStr(r.texts, "×")
            return true
    }
    return false
}

HasHint(rows) {
    for r in rows {
        if InStr(r.texts, "双击复制")
            return true
    }
    return false
}

; ---- 在工具栏里找「复制」图标按钮（Segoe MDL2 Assets E8C8），返回其屏幕坐标 ----
FindCopyButton(rows) {
    for r in rows {
        cnt := 0
        try cnt := WinGetControls("ahk_id " r.hwnd).Length
        if (cnt < 6 || r.h > 120) {
            continue
        }
        for c in WinGetControls("ahk_id " r.hwnd) {
            if (ControlGetText(c, "ahk_id " r.hwnd) != Chr(0xE8C8)) {
                continue
            }
            ControlGetPos(&cx, &cy, &cw, &ch, c, "ahk_id " r.hwnd)
            pt := Buffer(8)
            NumPut("int", cx + cw // 2, pt, 0)
            NumPut("int", cy + ch // 2, pt, 4)
            DllCall("ClientToScreen", "Ptr", r.hwnd, "Ptr", pt)
            return {x: NumGet(pt, 0, "int"), y: NumGet(pt, 4, "int")}
        }
    }
    return 0
}

; ---- 启动 app 并回查 PID（Run 的返回值在脚本宿主下不可靠）----
LaunchApp(repo) {
    my := ProcessExist()
    Run(Format('"{1}" "{2}"', A_AhkPath, repo "\Main.ahk"))
    Loop 60 {                     ; 最多等 6s：启动 + 注册热键
        Sleep 100
        for hwnd in WinGetList("ahk_class AutoHotkey") {
            p := WinGetPID("ahk_id " hwnd)
            if (p = my) {
                continue
            }
            if InStr(WinGetTitle("ahk_id " hwnd), "Main.ahk") {
                return p
            }
        }
    }
    return 0
}

; ---- 起不来时把 app 自己的日志尾巴贴进结果，省得再开一轮沙箱找原因 ----
SayAppLog(repo) {
    logf := repo "\Log\capslock_debug.log"
    Say("--- app log: " logf)
    if !FileExist(logf) {
        Say("(不存在)")
        return
    }
    try {
        txt := FileRead(logf, "UTF-8")
        Say(SubStr(txt, Max(1, StrLen(txt) - 1200)))
    } catch as e {
        Say("(读取失败: " e.Message ")")
    }
}

; ==================================================================
; 主流程
; ==================================================================
SetTimer Watchdog, -60000
repo := A_Args.Length >= 1 ? A_Args[1] : "C:\work"
OUT_FILE := DirExist("C:\out") ? "C:\out\hud_probe.txt" : A_Temp "\hud_probe.txt"
try FileDelete OUT_FILE

CoordMode "Mouse", "Screen"
; ⚠️ app 的主窗口是**隐藏**的（类 AutoHotkey，标题 = 脚本路径）：AHK 默认不匹配隐藏窗口，
;    不开这个开关 WinGetList/WinExist 就永远找不到它（表现为 Run 之后 PID 一直查不到）。
DetectHiddenWindows true
Say("=== hud flash probe ===")
Say("repo=" repo "  ahk=" A_AhkPath "  out=" OUT_FILE)

if !FileExist(repo "\Main.ahk") {
    Say("ERROR: Main.ahk not found under " repo)
    ExitApp 3
}

; 1) 写一份可控配置：开截图、F1 热键、HintShown=0（这样「提示条会不会在起手就冒出来」才测得出来）
;    其余功能全关，避免更新检查/托盘/指示器干扰画面。
cfg := repo "\config.ini"
for item in [["Features", "ScreenshotEnabled", "1"], ["Hotkeys", "Screenshot", "F1"]
    , ["Screenshot", "HintShown", "0"], ["Features", "SplashEnabled", "0"]
    , ["Features", "AutoUpdateEnabled", "0"], ["Features", "StartupEnabled", "0"]
    , ["Features", "DesktopShortcutEnabled", "0"], ["Features", "RecycleBinEnabled", "0"]
    , ["Features", "AutoResetEnglishEnabled", "0"], ["Features", "ClipboardListEnabled", "0"]
    , ["Indicator", "IndicatorEnabled", "0"]]
    IniWrite(item[3], cfg, item[1], item[2])

; 2) 起 app（脚本模式，不需要在 guest 里编译）
; ⚠️ 不能拿 Run 的返回值当 PID：AHK v2 用 Run 启动「AutoHotkey64.exe + 脚本」时返回**空串**
;    （实测 Type=String，值为 ""），所以只能按「主窗口标题 == <repo>\Main.ahk」回查 PID。
KillLeftovers()
APP_PID := LaunchApp(repo)
Say("app pid=" (APP_PID ? APP_PID : "(未发现)"))
if !APP_PID {
    SayAppLog(repo)
    Say("ERROR: app 未启动")
    ExitApp 3
}
Sleep 1200

; 3) 场景 A：按 F1 起手，鼠标不动 —— 屏幕上不应出现任何文字
Send "{F1}"
Sleep 500
snapA := Snapshot(APP_PID)
Dump("A 起手阶段", snapA)
if (TextWinCount(snapA) = 0)
    Pass("A 起手阶段无任何文字窗口")
else
    Fail("A 起手阶段出现 " TextWinCount(snapA) " 个文字窗口（徽标/提示条不该在这个阶段出现）")

; 4) 场景 B：拖框 —— 徽标与（HintShown=0 时的）提示条应当出现
MouseMove 500, 400, 0
Sleep 120
Send "{LButton down}"
Sleep 80
Loop 12 {
    MouseMove 500 + A_Index * 40, 400 + A_Index * 22, 0
    Sleep 25
}
Sleep 80
Send "{LButton up}"
Sleep 500
snapB := Snapshot(APP_PID)
Dump("B 拖框之后", snapB)
if HasBadge(snapB)
    Pass("B 徽标出现")
else
    Fail("B 拖框后没有尺寸徽标")
if HasHint(snapB)
    Pass("B 提示条出现")
else
    Fail("B 拖框后没有首次提示条")

; 5) 场景 C：点工具栏「复制」—— 覆盖层应整体消失
btn := FindCopyButton(snapB)
if !btn {
    Fail("C 没找到工具栏的复制按钮")
} else {
    Say("click copy at (" btn.x "," btn.y ")")
    MouseMove btn.x, btn.y, 0
    Sleep 300
    Click
    Sleep 1000
    snapC := Snapshot(APP_PID)
    Dump("C 复制之后", snapC)
    if (snapC.Length = 0)
        Pass("C 复制后覆盖层全部销毁")
    else
        Fail("C 复制后仍残留 " snapC.Length " 个可见窗口")
}

; 6) 收尾
try Send "{Esc}"
Sleep 200
if APP_PID {
    try ProcessClose(APP_PID)
}
Say("=== done, failCount=" FAILS " ===")
ExitApp FAILS ? 1 : 0

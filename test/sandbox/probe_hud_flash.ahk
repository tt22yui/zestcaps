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
#ErrorStdOut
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

; ---- 运行时异常兜底：写结果文件后退出，绝不弹模态框 ----
;   加载期错误（#Include 缺失 / 语法错）由文件头的 #ErrorStdOut 兜住（写 stderr）；
;   本函数负责运行期异常 —— 两者缺一，桌面上就会出现 AHK 模态错误框。
Unexpected(err, mode) {
    Say("ERROR: " err.Message " @ " err.What " (line " err.Line ")")
    ExitApp 1
}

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
    } catch as readErr {
        Say("(读取失败: " readErr.Message ")")
    }
}

; ---- 抓屏：GDI BitBlt（CAPTUREBLT 含分层窗口）到 BGRA Buffer，自顶向下 ----
CaptureRect(x, y, w, h) {
    bmi := Buffer(40, 0)
    NumPut("uint", 40, bmi, 0), NumPut("int", w, bmi, 4), NumPut("int", -h, bmi, 8)
    NumPut("ushort", 1, bmi, 12), NumPut("ushort", 32, bmi, 14)
    buf := Buffer(w * h * 4, 0)
    hdc := DllCall("GetDC", "ptr", 0, "ptr")
    mdc := DllCall("CreateCompatibleDC", "ptr", hdc, "ptr")
    hbm := DllCall("CreateCompatibleBitmap", "ptr", hdc, "int", w, "int", h, "ptr")
    old := DllCall("SelectObject", "ptr", mdc, "ptr", hbm, "ptr")
    DllCall("BitBlt", "ptr", mdc, "int", 0, "int", 0, "int", w, "int", h
        , "ptr", hdc, "int", x, "int", y, "uint", 0x40000000 | 0x00CC0020)
    DllCall("GetDIBits", "ptr", mdc, "ptr", hbm, "uint", 0, "uint", h, "ptr", buf, "ptr", bmi, "uint", 0)
    DllCall("SelectObject", "ptr", mdc, "ptr", old)
    DllCall("DeleteObject", "ptr", hbm)
    DllCall("DeleteDC", "ptr", mdc)
    DllCall("ReleaseDC", "ptr", 0, "ptr", hdc)
    return { buf: buf, w: w, h: h }
}

; ---- 统计区域内接近洋红（FF00FF）的采样点数；每 step 像素取一点 ----
CountMagenta(x, y, w, h, step := 6) {
    if (w < step || h < step)
        return 0
    img := CaptureRect(x, y, w, h)
    n := 0
    yy := 0
    while (yy < h) {
        rowOff := yy * w * 4
        xx := 0
        while (xx < w) {
            off := rowOff + xx * 4
            b := NumGet(img.buf, off, "UChar")
            g := NumGet(img.buf, off + 1, "UChar")
            r := NumGet(img.buf, off + 2, "UChar")
            if (r > 200 && b > 200 && g < 80) {
                n += 1
            }
            xx += step
        }
        yy += step
    }
    return n
}

; ------------------------------------------------------------------
; 场景 D：任务栏遮挡的窗口在按 F1 时会不会短暂露出来
;
; 现象（用户描述）：一个**不在前台、底部被任务栏遮住**的窗口，按 F1 的一瞬间会短暂露出
; 被遮住的那部分，然后消失。与「应用画了文字」无关，怀疑是覆盖层出现/消失时任务栏让位
; 或重排导致底层窗口被重绘。
;
; 做法：造一个洋红标记窗口，让它底部 80px 落在任务栏后面；F1 前后逐帧采样任务栏条带里
; 的洋红像素数。>0 说明任务栏那一刻确实让开了（露出标记窗）。
; ⚠️ 这是**诊断项**，不是门禁：沙箱桌面/任务栏行为与真实机不同，没复现不代表没问题。
; ------------------------------------------------------------------
TestTaskbarReveal() {
    MonitorGet(1, &ml, &mt, &mr, &mb)
    MonitorGetWorkArea(1, &wl, &wt, &wr, &wb)
    tbH := mb - wb
    Say("D 显示器=" ml "," mt "-" mr "," mb "  工作区=" wl "," wt "-" wr "," wb "  任务栏高度=" tbH)
    if (tbH < 8) {
        Say("D SKIP：guest 没有可见任务栏，测不了")
        return
    }
    ; 标记窗：普通（非置顶）窗口，底部 80px 会被任务栏盖住
    mkw := 420, mkh := 260
    mkx := Max(40, (mr - mkw) // 2)
    mky := mb - (mkh - 80)
    mk := Gui("-Caption +ToolWindow")
    mk.BackColor := "FF00FF"
    mk.Show(Format("NA x{} y{} w{} h{}", mkx, mky, mkw, mkh))
    Sleep 400
    base := CountMagenta(wl, wb, wr - wl, tbH)
    Say("D 基线洋红采样=" base "（期望 0：任务栏正常盖住标记窗）")

    t0 := A_TickCount
    Send "{F1}"
    worst := 0, worstAt := 0
    Loop 40 {
        c := CountMagenta(wl, wb, wr - wl, tbH)
        if (c > worst) {
            worst := c
            worstAt := A_TickCount - t0
        }
    }
    Say("D F1 期间洋红峰值=" worst " @" worstAt "ms（>0 表示任务栏让开、标记窗露出）")
    ; 起手阶段之后（选区已完全铺好）再看一眼：此时若仍有洋红，说明任务栏一直让着
    c2 := CountMagenta(wl, wb, wr - wl, tbH)
    Say("D 选区稳定后洋红采样=" c2)

    Send "{Esc}"
    t1 := A_TickCount
    after := 0
    Loop 15 {
        c := CountMagenta(wl, wb, wr - wl, tbH)
        if (c > after)
            after := c
    }
    Say("D 退出截图后洋红峰值=" after "（" (A_TickCount - t1) "ms 内）")
    mk.Destroy()
    Sleep 200
}

; ==================================================================
; 主流程
; ==================================================================
SetTimer Watchdog, -60000
repo := A_Args.Length >= 1 ? A_Args[1] : "C:\work"
OUT_FILE := DirExist("C:\out") ? "C:\out\hud_probe.txt" : A_Temp "\hud_probe.txt"
try FileDelete OUT_FILE
OnError Unexpected            ; 顶层裸调用（不能放进 try）：运行期异常也不弹框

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

; 6) 场景 D：任务栏遮挡窗口的「短暂露出」诊断（只报告，不作门禁）
try {
    TestTaskbarReveal()
} catch as dErr {
    Say("D ERROR: " dErr.Message)
}

; 7) 收尾
try Send "{Esc}"
Sleep 200
if APP_PID {
    try ProcessClose(APP_PID)
}
Say("=== done, failCount=" FAILS " ===")
ExitApp FAILS ? 1 : 0

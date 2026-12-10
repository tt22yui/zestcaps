; ==================================================================
; CapsLock 键行为 —— 短按切输入法 / 长按切大写（非阻塞状态机）
; 热键定义在 Main.ahk：*$CapsLock::HandleCapsLock() / *$CapsLock up::HandleCapsLockUp()
;
; 判定模型：
;   按下 → 挂一个 -CAPS_HOLD_MS 的单次定时器，立刻返回（不 KeyWait、不阻塞）；
;   按满 CAPS_HOLD_MS（手还按着）→ 切大写并闪指示器；
;   松开 → 走 CapsDecide() 的分支表：
;          过短（远端补发）= 忽略 / 按满 或 带 Shift = 切大写（兜底）/
;          大写已开着 = 只解锁（对齐 macOS）/ 其余 = 切输入法。
;
; 为什么不再用 KeyWait 阻塞：
;   ① 切输入法（或某些 IME）会刷新按键状态，KeyWait 会误判「已松开」，按住时的每个
;      自动重复都会再切一次；② 阻塞等待期间热键可重入，于是不得不加 capsBusy 防重入、
;      看门狗兜底、强制释放修饰键这一串补丁。换成定时器后这些补丁全部消失。
;
; 切换通道（2026-12-07 起分两条路）：
;   经典窗口（有 IMM 上下文）→ 下发 WM_IME_CONTROL，不产生按键；
;   TSF-only 窗口（WebView2 / Tauri / Chromium，ImmGetContext=0）→ 写「焦点子窗口」IME 窗口的
;   Open 位（SetTSFOpen，同样是消息、不产生按键）；写不进去才退回发真按键。
;   ⚠️ 真按键（Ctrl+Space）必须按住 80ms 以上，整个过程约 130~150ms 里 Ctrl 一直按着，
;      用户松手后紧接着敲的第一个字符会落进去变成 Ctrl+X —— 这就是「卡第一个字 /
;      莫名其妙触发快捷键」的根因，所以它现在只是兜底，不再是默认路径。
;
; 依赖：Config.ahk（CAPS_HOLD_MS / CAPS_MIN_TAP_MS / CAPS_REPEAT_GAP_MS
;                  / IME_TSF_TOGGLE_KEY / IME_TSF_KEY_HOLD_MS）
;       Indicator\IME.ahk（ReadIMEState / IMEIsChinese / SetIMEMode / DetectIMCValid / 跟踪状态）
;       Indicator\Indicator.ahk（ShowInputIndicator）
;       InputSwitch\ModifierWatch.ahk（ModInjBegin / ModInjRelease：注入探针 + 残留兜底）
; ==================================================================

global CapsDown := false      ; 是否处于「已按下、尚未松开」
global CapsHeld := false      ; 本次按下是否已经切过大写（长按定时器跑过）
global CapsShift := false     ; 按下瞬间 Shift 是否按着
global CapsDownAt := 0        ; 按下时刻（毫秒，QPC）
global CapsLastDown := 0      ; 最近一次按下 / 自动重复的时刻

; ==================================================================
; 按下：只记状态 + 挂单次定时器，立刻返回
; ==================================================================
HandleCapsLock() {
    global CapsDown, CapsHeld, CapsShift, CapsDownAt, CapsLastDown
    now := CapsNowMs()
    ; 按住不放的自动重复：上一次按下后一直没等到松开事件，视为同一次按下
    if (CapsDown && now - CapsLastDown < CAPS_REPEAT_GAP_MS) {
        CapsLastDown := now
        return
    }
    CapsDown := true
    CapsHeld := false
    CapsShift := GetKeyState("Shift")
    CapsDownAt := now
    CapsLastDown := now
    SetTimer CapsHoldTimer, -CAPS_HOLD_MS   ; 负值 = 只触发一次
    DebugLog("CapsLock: 按下，挂 " CAPS_HOLD_MS "ms 长按定时器")
}

; ==================================================================
; 长按定时器：到点时仍按着 → 切大写（每次按下只切一次）
; ==================================================================
CapsHoldTimer() {
    global CapsDown, CapsHeld
    if (!CapsDown || CapsHeld)
        return
    CapsHeld := true
    CAPS_Switch()
    DebugLog("CapsLock: 按满 " CAPS_HOLD_MS "ms -> 切大写")
}

; ==================================================================
; 松开：按分支表决定做什么
; ==================================================================
HandleCapsLockUp() {
    global CapsDown, CapsHeld, CapsShift, CapsDownAt
    if !CapsDown
        return                              ; 脚本启动前就按着、或本次已处理过
    CapsDown := false
    SetTimer CapsHoldTimer, 0               ; 取消尚未触发的长按定时器
    if CapsHeld
        return                              ; 长按已切过，松开不再做事

    pressed := CapsNowMs() - CapsDownAt
    action := CapsDecide(pressed, CapsShift, GetKeyState("CapsLock", "T"))
    switch action {
        case "ignore":
            DebugLog("CapsLock: 按下 " Round(pressed) "ms < " CAPS_MIN_TAP_MS "ms，视为远端软件补发，忽略")
        case "caps":
            ; 定时器没来得及跑（主线程忙）或按着 Shift：按长按处理
            CAPS_Switch()
            DebugLog("CapsLock: 按满 " Round(pressed) "ms 或带 Shift -> 切大写")
        case "unlock":
            SetCapsLockState false
            ShowInputIndicator()
            DebugLog("CapsLock: 大写状态下短按 -> 只解锁，不切输入法")
        default:
            DebugLog("CapsLock: 短按 " Round(pressed) "ms -> IME_Switch")
            IME_Switch()
    }
}

; ==================================================================
; 纯函数（便于单测，见 test\InputSwitch\test_unit_capslock.ahk）
;   pressed 按下到松开的毫秒数；shift 按下瞬间是否按着 Shift；nativeOn 松手时大写是否开着
;   返回 "ignore" / "caps" / "unlock" / "ime"
; ==================================================================
CapsDecide(pressed, shift, nativeOn) {
    global CAPS_MIN_TAP_MS, CAPS_HOLD_MS
    if (pressed < CAPS_MIN_TAP_MS)
        return "ignore"                     ; 远端软件补发的那一次极短 CapsLock
    if (shift || pressed >= CAPS_HOLD_MS)
        return "caps"                       ; Shift+CapsLock 老行为，或定时器没来得及跑
    if nativeOn
        return "unlock"                     ; 方案A：大写开着时短按只解锁
    return "ime"
}

; ==================================================================
; 切大写：翻转 + 指示器反馈
; ==================================================================
CAPS_Switch() {
    on := !GetKeyState("CapsLock", "T")
    SetCapsLockState on
    ShowInputIndicator()
    DebugLog("CAPS_Switch: 大写 " (on ? "开" : "关"))
}

; ==================================================================
; 切中英：经典窗口下发 WM_IME_CONTROL；TSF-only 窗口改发真按键
;
; 为什么分两条路（2026-11-24 实测）：
;   WebView2 / Tauri / Chromium 这类窗口没有经典 IMM 上下文（ImmGetContext 返回 0），
;   它们用 TSF 管理输入法。此时 WM_IME_CONTROL 读到/写到的都是 IMM32 的影子状态：
;   写 IMC_SETOPENSTATUS 后「读回」确实变了，但真实输入法纹丝不动
;   （现象：指示器切了、输入框还是原来那个中英状态，如 zgit 的搜索框）。
;   这类窗口只有真按键（Shift / Ctrl+Space）能真正切，且必须带按压时长，见 TSF_ToggleIMEByKey。
; ==================================================================
IME_Switch() {
    hwnd := WinExist("A")
    activeKey := GetActiveProcKey()

    if (hwnd && !DetectIMCValid(hwnd)) {
        ; TSF-only：先「写焦点子窗口的 Open 位」（同步、不产生任何按键，见 SetTSFOpen）。
        ; 为什么不再默认发真按键：发 Ctrl+Space 要把 Ctrl 按住 80ms 以上，总计约 130~150ms
        ; 里 Ctrl 都是按下的 —— 用户松手后紧接着敲的第一个字符会落进这个窗口被吃成 Ctrl+X
        ; （有绑定的就变成「莫名其妙的快捷键」）。2026-12-07 实测为「卡第一个字」的直接原因。
        ; 写不进去（拿不到 IME 窗口 / 目标卡死）才退回真按键。
        cur := (ReadTSFOpen(hwnd) = 1)         ; 读到 1 才认中文；读不到按「不是中文」起步
        target := !cur
        via := "写入"
        if !(IME_TSF_USE_WRITE && SetTSFOpen(target, hwnd)) {
            TSF_ToggleIMEByKey()
            via := "按键"
        }
        SetIMEWindowState(activeKey, target)
        SetIMEChinese(target)
        SetTimer ShowInputIndicator, -100       ; 等 IME 完成切换后再刷新指示器
        DebugLog("IME(TSF): " via "切到" (target ? "中文" : "英文") " (" activeKey ")")
        return
    }

    state := ReadIMEState(hwnd)                 ; 读数优先（真实状态）
    cur := state ? IMEIsChinese(state.Open, state.Conv) : GetIMEWindowState(activeKey)
    target := !cur
    SetIMEMode(target, hwnd)
    SetIMEChinese(target)
    SetIMEWindowState(activeKey, target)
    SetTimer ShowInputIndicator, -100       ; 等 IME 完成切换后再刷新指示器
    DebugLog("IME: 切到" (target ? "中文" : "英文") " (" activeKey ")")
}

; ==================================================================
; 给 TSF-only 窗口发一次「中英切换」真按键
;   ⚠️ 必须带按压时长（IME_TSF_KEY_HOLD_MS）：SendInput 瞬时 down/up 会被输入法当成
;      按键抖动直接忽略 —— 实测同一脚本 0ms 无任何效果、90ms 正常出候选窗，排查时极易误判
;      为「按键通道也不通」。
;   ⚠️ 不要在发键前「清理修饰键」（例如无脑发 {Shift up}）：微信输入法会把这个孤立的
;      Shift up 当成一次中英切换，等于先切一次再切一次，净效果为零（实测）。
;      进入本函数时按下的 CapsLock 已被 $(CapsLock) 热键拦下，不会残留修饰键。
;   ⚠️ 整段必须包在 try/finally 里（ModInjBegin / ModInjRelease）：down 与 up 是分开的
;      四次 SendInput，中间任何异常或中断都会把 Ctrl 永久留在按下状态 —— 这就是
;      「Shift / Ctrl 莫名被按住」在本程序里唯一的可能来源。finally 里的 ModInjRelease
;      会在发现「逻辑按下但物理已抬」的残留时补发 up，并留下一条日志。
; ==================================================================
TSF_ToggleIMEByKey() {
    global IME_TSF_TOGGLE_KEY, IME_TSF_KEY_HOLD_MS
    ModInjBegin("TSF 切中英(" IME_TSF_TOGGLE_KEY ")")
    try {
        if (IME_TSF_TOGGLE_KEY = "Ctrl+Space") {
            SendInput "{LControl down}"
            Sleep IME_TSF_KEY_HOLD_MS
            SendInput "{Space down}"
            Sleep 30
            SendInput "{Space up}"
            Sleep 20
            SendInput "{LControl up}"
        } else {
            SendInput "{LShift down}"
            Sleep IME_TSF_KEY_HOLD_MS
            SendInput "{LShift up}"
        }
    } finally {
        ModInjRelease()
    }
}

; ==================================================================
; 定向把当前窗口输入法复位为英文（自动复位功能用，见 InputSwitch\AutoResetEnglish.ahk）
; 与 IME_Switch 的「翻转」不同：只在检测为中文时写一次英文，绝不把英文误切中文
; ==================================================================
ResetIMEToEnglish() {
    hwnd := WinExist("A")
    activeKey := GetActiveProcKey()

    ; TSF-only 窗口：优先写焦点子窗口的 Open 位；只有真读到 Open=1 才动手，
    ; 读不到就不猜（宁可不复位，也不能把英文误切成中文）
    if (hwnd && !DetectIMCValid(hwnd)) {
        if (ReadTSFOpen(hwnd) != 1)
            return false
        if !(IME_TSF_USE_WRITE && SetTSFOpen(false, hwnd))
            TSF_ToggleIMEByKey()
        SetIMEChinese(false)
        SetIMEWindowState(activeKey, false)
        DebugLog("自动复位(TSF): 中文 -> 英文 (" activeKey ")")
        return true
    }

    if !GetIMEChinese()
        return false
    SetIMEMode(false, hwnd)
    SetIMEChinese(false)
    SetIMEWindowState(activeKey, false)
    DebugLog("自动复位: 中文 -> 英文 (" activeKey ")")
    return true
}

; ==================================================================
; 高分辨率毫秒数：A_TickCount 精度只有 10~16ms，分辨不出 CAPS_MIN_TAP_MS 这种量级
; ==================================================================
CapsNowMs() {
    static freq := 0
    if !freq
        DllCall("QueryPerformanceFrequency", "int64*", &freq)
    counter := 0
    DllCall("QueryPerformanceCounter", "int64*", &counter)
    return counter * 1000 / freq
}

; ==================================================================
; 退出时释放可能残留的修饰键（Main.ahk 顶层 OnExit 注册）
; 说明：改造后不再注入 Ctrl+Space，正常路径不会残留修饰键；此处仅作退出兜底。
; ⚠️ 不能无脑发 {Shift up}：微信输入法会把孤立的 Shift up 当成一次中英切换，
;    于是每次退出（含提权重启）都可能莫名切一次中英（2026-12-07 实测）。
;    改为只释放「逻辑按下」的键，并先把当时的状态写进日志，事后可追。
; ==================================================================
ForceReleaseModifiers() {
    down := ""
    for name in ["Ctrl", "Alt", "Shift", "LWin", "RWin"] {
        if GetKeyState(name)
            down .= name " "
    }
    if (down != "") {
        DebugLog("OnExit: 释放残留修饰键 " Trim(down))
        SendInput "{Ctrl up}{Alt up}{Shift up}{LWin up}{RWin up}"
    } else {
        DebugLog("OnExit: 无残留修饰键，跳过释放")
    }
    SetCapsLockState false
}

ReleaseAllModifiers(ExitReason, ExitCode) {
    DebugLog("OnExit: 释放所有修饰键 (reason=" ExitReason ", code=" ExitCode ")")
    ForceReleaseModifiers()
}

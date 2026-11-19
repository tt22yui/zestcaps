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
; 依赖：Config.ahk（CAPS_HOLD_MS / CAPS_MIN_TAP_MS / CAPS_REPEAT_GAP_MS）
;       Indicator\IME.ahk（ReadIMEState / IMEIsChinese / SetIMEMode / 跟踪状态）
;       Indicator\Indicator.ahk（ShowInputIndicator）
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
; 切中英：直接下发 WM_IME_CONTROL，不再伪造 Ctrl+Space
; ==================================================================
IME_Switch() {
    activeKey := GetActiveProcKey()
    state := ReadIMEState()                 ; 读数优先（真实状态）
    cur := state ? IMEIsChinese(state.Open, state.Conv) : GetIMEWindowState(activeKey)
    target := !cur
    SetIMEMode(target)
    SetIMEChinese(target)
    SetIMEWindowState(activeKey, target)
    SetTimer ShowInputIndicator, -100       ; 等 IME 完成切换后再刷新指示器
    DebugLog("IME: 切到" (target ? "中文" : "英文") " (" activeKey ")")
}

; ==================================================================
; 定向把当前窗口输入法复位为英文（自动复位功能用，见 InputSwitch\AutoResetEnglish.ahk）
; 与 IME_Switch 的「翻转」不同：只在检测为中文时写一次英文，绝不把英文误切中文
; ==================================================================
ResetIMEToEnglish() {
    if !GetIMEChinese()
        return false
    activeKey := GetActiveProcKey()
    SetIMEMode(false)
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
; ==================================================================
ForceReleaseModifiers() {
    SendInput "{Ctrl up}{Alt up}{Shift up}{LWin up}{RWin up}"
    SetCapsLockState false
}

ReleaseAllModifiers(ExitReason, ExitCode) {
    DebugLog("OnExit: 释放所有修饰键 (reason=" ExitReason ", code=" ExitCode ")")
    ForceReleaseModifiers()
}

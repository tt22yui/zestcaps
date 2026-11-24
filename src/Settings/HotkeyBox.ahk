; ==================================================================
; 热键录制框 —— 设置页「快捷键」用：点一下键位，按下组合键即记录
; 交互参考 ALTRun 的 HotkeyBox（只借鉴思路，代码自写）：框里显示 Ctrl + Shift + V 这类
; 可读写法，落盘仍是 AHK 原生串（^+v），config.ini 格式不变。
;
; 为什么录制期间要 Suspend：本进程已经注册了这些热键，不挂起的话按下 Ctrl+Shift+V 会直接
; 弹出剪贴板列表，录制框永远收不到这次按键。Suspend 是进程内的，不影响其他程序。
;
; 用法：
;   ctrl := HotkeyBoxAdd(gui, "x162 y62 w126", ClipListKey, 回调, 状态文本控件)
;   HotkeyBoxValue(ctrl)        ; → AHK 原生串（"" = 未设置）
;   HotkeyBoxSet(ctrl, "^+v")
;   HotkeyBoxCancelAll()        ; 关闭窗口前调用：结束录制并恢复自身热键
;   HotkeyBoxRecording()        ; 当前是否在录制
;   HotkeyBoxTakeEsc()          ; 窗口 Esc 事件里先问一句，避免「按 Esc 取消录制」顺手关掉窗口
;
; 交互：Esc 取消（保留原键）/ Backspace、Delete 清除 / 焦点移走即取消
; 裸字母数字、空格、回车这类会干扰打字的键必须配 Ctrl/Alt/Win（策略见 Hotkeys.ahk）
; ==================================================================

global HOTKEY_BOX_STATES := Map()   ; Edit 控件 Hwnd → {Ctrl, Value, OnChange, Status}
global HOTKEY_BOX_ACTIVE := ""      ; 正在录制的状态对象（"" = 空闲）
global HOTKEY_BOX_HOOK := ""        ; InputHook
global HOTKEY_BOX_HELD := Map()     ; 录制期间按下的修饰键
global HOTKEY_BOX_SUSPENDED := false
global HOTKEY_BOX_ESC_TICK := 0     ; 最近一次「用 Esc 取消录制」的时刻
global HOTKEY_BOX_LASTKEY := ""     ; 刚录到的那个键名（延后恢复前要等它抬起来，防连发再次触发）
global HOTKEY_BOX_RELEASE_TICK := 0 ; 录到按键的时刻（超时兜底用）

; 新建一个录制框。gui 可以是 SettingsPage 包装对象（Add 签名相同）
HotkeyBoxAdd(gui, options, value, onChange := "", statusCtl := "") {
    global HOTKEY_BOX_STATES
    ; ReadOnly：键盘输入不落进框里，只由录制逻辑改写；-TabStop：Tab 扫过不触发录制
    ctrl := gui.Add("Edit", options " ReadOnly -TabStop Center", "")
    state := {Ctrl: ctrl, Hwnd: ctrl.Hwnd, Value: value, OnChange: onChange, Status: statusCtl}
    HOTKEY_BOX_STATES[ctrl.Hwnd] := state
    HotkeyBoxShow(state)
    ctrl.OnEvent("Focus", (*) => HotkeyBoxStart(state))
    ctrl.OnEvent("LoseFocus", (*) => HotkeyBoxStop(state))
    return ctrl
}

; 读 / 写热键（AHK 原生串）；控件已销毁时退回框内文本，避免异常
HotkeyBoxValue(ctrl) {
    global HOTKEY_BOX_STATES
    if (IsObject(ctrl) && HOTKEY_BOX_STATES.Has(ctrl.Hwnd))
        return HOTKEY_BOX_STATES[ctrl.Hwnd].Value
    return ""
}

HotkeyBoxSet(ctrl, value) {
    global HOTKEY_BOX_STATES
    if !(IsObject(ctrl) && HOTKEY_BOX_STATES.Has(ctrl.Hwnd))
        return
    state := HOTKEY_BOX_STATES[ctrl.Hwnd]
    state.Value := value
    HotkeyBoxShow(state)
}

; 把 AHK 原生串换成可读写法显示在框里（空值显示「未设置」）
HotkeyBoxShow(state) {
    global HOTKEY_BOX_STATES
    if !HOTKEY_BOX_STATES.Has(state.Hwnd)
        return
    state.Ctrl.Value := (state.Value = "") ? "未设置" : HotkeyLabel(state.Value)
}

; 状态行文字（红色 = 错误提示，灰色 = 中性提示，空串 = 清空）
HotkeyBoxStatus(state, text, isError := false) {
    if !IsObject(state.Status)
        return
    if (state.Status.Value = text)
        return
    state.Status.Value := text
    try state.Status.SetFont(isError ? "cC42B1C" : "c60646C")
}

; 开始录制（点击 / 取得焦点时）
HotkeyBoxStart(state) {
    global HOTKEY_BOX_ACTIVE, HOTKEY_BOX_HELD, HOTKEY_BOX_HOOK, HOTKEY_BOX_SUSPENDED
    if (IsObject(HOTKEY_BOX_ACTIVE) && HOTKEY_BOX_ACTIVE.Hwnd = state.Hwnd)
        return
    HotkeyBoxEnd()
    HOTKEY_BOX_ACTIVE := state
    state.Ctrl.Value := ""
    HotkeyBoxStatus(state, "按下组合键（Esc 取消，退格清除）")
    ; 挂起本进程自身的热键，否则按下的组合会先被自己的热键抢走
    if !A_IsSuspended {
        HOTKEY_BOX_SUSPENDED := true
        Suspend(true)
    }
    HOTKEY_BOX_HELD := Map()
    hook := InputHook("L0")
    hook.KeyOpt("{All}", "N")     ; 只通知不拦截：Esc / 焦点切换仍按窗口默认行为走
    hook.OnKeyDown := HotkeyBoxKeyDown
    hook.OnKeyUp := HotkeyBoxKeyUp
    hook.Start()
    HOTKEY_BOX_HOOK := hook
    ; 兜底：焦点被别处抢走、窗口被关掉时不一定触发 LoseFocus，定时自查
    SetTimer(HotkeyBoxWatch, 200)
}

; 结束录制并恢复自身热键（可重复调用）
; deferRestore：把「恢复挂起」推到 120ms 之后。
;   为什么必须延后：录到的那个按键此刻还没走完——
;   回调里立刻 Suspend(false)，同一按键的 keydown/keyup 仍会被热键系统看到，
;   用户刚按下去的组合会当场触发一次功能（按 F1 录完立刻截屏、按 Ctrl+Shift+V 立刻弹列表）。
;   等这一下按键处理完再恢复，就只在「下一次」按键时生效。
HotkeyBoxEnd(deferRestore := false) {
    global HOTKEY_BOX_ACTIVE, HOTKEY_BOX_HOOK, HOTKEY_BOX_SUSPENDED, HOTKEY_BOX_HELD
    if IsObject(HOTKEY_BOX_HOOK) {
        hook := HOTKEY_BOX_HOOK
        HOTKEY_BOX_HOOK := ""
        try hook.Stop()
    }
    HOTKEY_BOX_ACTIVE := ""
    HOTKEY_BOX_HELD := Map()
    SetTimer(HotkeyBoxWatch, 0)
    if !HOTKEY_BOX_SUSPENDED
        return
    if deferRestore {
        SetTimer(HotkeyBoxRestore, -120)
        return
    }
    HOTKEY_BOX_SUSPENDED := false
    try Suspend(false)
}

; 延后恢复自身热键；期间又开了新录制就别动它
; 还能防「按住不放」：键没抬起来前持续延后（最长 3 秒兜底），
; 否则恢复后按键自动连发会把功能触发一串
HotkeyBoxRestore() {
    global HOTKEY_BOX_SUSPENDED, HOTKEY_BOX_ACTIVE, HOTKEY_BOX_LASTKEY, HOTKEY_BOX_RELEASE_TICK
    if !HOTKEY_BOX_SUSPENDED || IsObject(HOTKEY_BOX_ACTIVE)
        return
    if (HOTKEY_BOX_LASTKEY != "") {
        stillDown := false
        try stillDown := GetKeyState(HOTKEY_BOX_LASTKEY, "P")
        if stillDown && (A_TickCount - HOTKEY_BOX_RELEASE_TICK < 3000) {
            SetTimer(HotkeyBoxRestore, -80)
            return
        }
    }
    HOTKEY_BOX_LASTKEY := ""
    HOTKEY_BOX_SUSPENDED := false
    try Suspend(false)
}

; 放弃本次录制，保留原热键
HotkeyBoxCancel() {
    global HOTKEY_BOX_ACTIVE
    state := IsObject(HOTKEY_BOX_ACTIVE) ? HOTKEY_BOX_ACTIVE : ""
    HotkeyBoxEnd()
    if IsObject(state) {
        HotkeyBoxShow(state)
        HotkeyBoxStatus(state, "")
    }
}

; 窗口关闭 / 销毁前调用
HotkeyBoxCancelAll() {
    HotkeyBoxCancel()
}

HotkeyBoxRecording() {
    global HOTKEY_BOX_ACTIVE
    return IsObject(HOTKEY_BOX_ACTIVE)
}

; 窗口 Esc 事件里先问一句：刚刚是「按 Esc 取消录制」吗？是就不再关窗口
HotkeyBoxTakeEsc() {
    global HOTKEY_BOX_ESC_TICK
    if (HOTKEY_BOX_ESC_TICK = 0)
        return false
    ; 只认 400ms 内的那次 Esc，避免旧标记把后面的正常 Esc 一并吞掉
    fresh := (A_TickCount - HOTKEY_BOX_ESC_TICK) < 400
    HOTKEY_BOX_ESC_TICK := 0
    return fresh
}

; 焦点丢失：取消录制（点别处 = 放弃这次修改）
HotkeyBoxStop(state) {
    global HOTKEY_BOX_ACTIVE
    if !IsObject(HOTKEY_BOX_ACTIVE)
        return
    if (HOTKEY_BOX_ACTIVE.Hwnd != state.Hwnd)
        return
    HotkeyBoxCancel()
}

; 录制期间的按键回调（InputHook 线程）
HotkeyBoxKeyDown(hook, vk, sc) {
    global HOTKEY_BOX_ACTIVE, HOTKEY_BOX_HELD, HOTKEY_BOX_ESC_TICK
    global HOTKEY_BOX_LASTKEY, HOTKEY_BOX_RELEASE_TICK
    state := HOTKEY_BOX_ACTIVE
    if !IsObject(state)
        return
    if !DllCall("IsWindow", "Ptr", state.Hwnd)
        return HotkeyBoxCancelAll()
    name := GetKeyName(Format("vk{:x}sc{:x}", vk, sc))
    if (name = "")
        return
    ; 修饰键单独按下：只更新预览，等真正的键落下再收
    if HotkeyIsModifierKey(name) {
        HOTKEY_BOX_HELD[name] := true
        HotkeyBoxPreview(state)
        return
    }
    mods := HotkeyBoxMods()
    if (mods = "") {
        if (name = "Escape") {
            HOTKEY_BOX_ESC_TICK := A_TickCount
            HotkeyBoxCancel()
            return
        }
        if (name = "Backspace" || name = "Delete") {
            HotkeyBoxClear(state)
            return
        }
    }
    ; Tab 一律当作放弃：否则焦点被我们自己的框吃掉
    if (name = "Tab")
        return HotkeyBoxCancel()
    if (name = "CapsLock") {
        HotkeyBoxStatus(state, "CapsLock 是固定热键，不能用于其他功能", true)
        return
    }
    hk := HotkeyCompose(mods, name)
    if !IsValidHotkey(hk) {
        HotkeyBoxStatus(state, "「" HotkeyLabel(hk) "」不是可用的快捷键", true)
        return
    }
    if !HotkeyCaptureAllowed(hk) {
        HotkeyBoxStatus(state, "「" HotkeyLabel(hk) "」会影响正常打字，请配合 Ctrl / Alt / Win", true)
        return
    }
    ; 记下这次按的键：恢复挂起要等它抬起来（防按住连发把功能触发一串）
    HOTKEY_BOX_LASTKEY := name
    HOTKEY_BOX_RELEASE_TICK := A_TickCount
    HotkeyBoxFinish(state, hk)
}

HotkeyBoxKeyUp(hook, vk, sc) {
    global HOTKEY_BOX_ACTIVE, HOTKEY_BOX_HELD
    state := HOTKEY_BOX_ACTIVE
    if !IsObject(state)
        return
    name := GetKeyName(Format("vk{:x}sc{:x}", vk, sc))
    if (name = "" || !HotkeyIsModifierKey(name))
        return
    if HOTKEY_BOX_HELD.Has(name)
        HOTKEY_BOX_HELD.Delete(name)
    HotkeyBoxPreview(state)
}

; 按住修饰键时的实时预览：Ctrl + Alt +
HotkeyBoxPreview(state) {
    mods := HotkeyBoxMods()
    if (mods = "") {
        state.Ctrl.Value := ""
        return
    }
    label := HotkeyLabel(mods "x")   ; 借一个占位键名拿到「Ctrl + Alt + X」，再去掉尾部占位
    state.Ctrl.Value := SubStr(label, 1, -1)
}

; 当前按住的修饰键 → "^!+#" 组合（固定 Ctrl Alt Shift Win 顺序）
; 先看录制期间收到的 keydown/keyup，再用 GetKeyState 兜底（远程桌面/程序模拟的按键不一定产生通知）
HotkeyBoxMods() {
    global HOTKEY_BOX_HELD
    mods := ""
    for pair in [["Control", "^"], ["Alt", "!"], ["Shift", "+"], ["Win", "#"]] {
        down := false
        if HOTKEY_BOX_HELD.Has(pair[1])
            down := true
        for side in ["L", "R"] {
            if HOTKEY_BOX_HELD.Has(side pair[1])
                down := true
            try {
                if GetKeyState(side pair[1])
                    down := true
            }
        }
        if down
            mods .= pair[2]
    }
    return mods
}

; 录制成功：写回值并通知调用方（仅值变化时）
HotkeyBoxFinish(state, hk) {
    HotkeyBoxEnd(true)      ; 延后恢复：别让刚录的这一个按键当场触发功能
    changed := (hk != state.Value)
    state.Value := hk
    HotkeyBoxShow(state)
    HotkeyBoxStatus(state, "")
    if (changed && IsObject(state.OnChange))
        state.OnChange.Call()
}

; 清除当前键位（退格 / Delete）
HotkeyBoxClear(state) {
    HotkeyBoxEnd()
    changed := (state.Value != "")
    state.Value := ""
    HotkeyBoxShow(state)
    HotkeyBoxStatus(state, "已清除，再次点击可重新录制")
    if (changed && IsObject(state.OnChange))
        state.OnChange.Call()
}

; 看门狗：焦点跑掉 / 窗口被销毁时收尾，避免热键一直处于挂起状态
HotkeyBoxWatch() {
    global HOTKEY_BOX_ACTIVE
    if !IsObject(HOTKEY_BOX_ACTIVE) {
        SetTimer(HotkeyBoxWatch, 0)
        return
    }
    hwnd := HOTKEY_BOX_ACTIVE.Hwnd
    if !DllCall("IsWindow", "Ptr", hwnd) {
        HotkeyBoxCancelAll()
        return
    }
    if (DllCall("GetFocus", "Ptr") != hwnd)
        HotkeyBoxCancelAll()
}

; ==================================================================
; 输入法状态检测
; ==================================================================

; 当前活动窗口的输入法中/英模式（由 _UpdateIndicator 实时检测更新）
IME_isChinese := false
; 各窗口上次检测到的状态（检测失败时的兜底）
IME_WindowStates := Map()
; 各窗口「转换读法曾真实读到中文」锁存：为 true 表示该窗口 WM_IME 有效（如 Trae/Electron），
; 此时 conv=0 是真实英文；为 false(且无 IMM 上下文)表示 TSF-only 窗口(WebView2/Tauri)，须用跟踪状态。
IME_SawChinese := Map()

; ------------------------------------------------------------------
; IME 状态访问入口（P1-1）：InputSwitch / Indicator 不再直接读写上述全局，
; 统一经本组函数，便于集中维护与检索耦合点。
; ------------------------------------------------------------------
; 当前活动窗口中/英
GetIMEChinese() {
    global IME_isChinese
    return IME_isChinese
}
SetIMEChinese(v) {
    global IME_isChinese
    IME_isChinese := v
}

; 某窗口的跟踪状态（无记录返回 false，等价旧 `Has ? val : false`）
GetIMEWindowState(key) {
    global IME_WindowStates
    return IME_WindowStates.Has(key) ? IME_WindowStates[key] : false
}
SetIMEWindowState(key, v) {
    global IME_WindowStates
    IME_WindowStates[key] := v
}

; 某窗口「曾读到中文」锁存（无记录返回 false）
GetIMESawChinese(key) {
    global IME_SawChinese
    return IME_SawChinese.Has(key) ? IME_SawChinese[key] : false
}
SetIMESawChinese(key, v := true) {
    global IME_SawChinese
    IME_SawChinese[key] := v
}

; 防止跟踪 Map 无限增长：超过 limit 条时淘汰最早记录的一条（跟踪状态与锁存同步裁剪）
IMETrimWindowStates(limit) {
    global IME_WindowStates, IME_SawChinese
    if (IME_WindowStates.Count <= limit)
        return
    enum := IME_WindowStates.__Enum()
    enum(&oldest)
    IME_WindowStates.Delete(oldest)
    if IME_SawChinese.Has(oldest)   ; 缺失键 Delete 会抛错，先 Has
        IME_SawChinese.Delete(oldest)
}

; 纯函数（便于单测）：语言 ID 是否为中文布局
; 0x0804=zh-CN  0x0404=zh-TW  0x0C04=zh-HK  0x1004=zh-SG
IsChineseLayout(langId) {
    return (langId = 0x0804 || langId = 0x0404 || langId = 0x0C04 || langId = 0x1004)
}

; 对新窗口做最佳推测：布局不是中文 → 肯定是英文
; 布局是中文（微信输入法等）→ 无法确定，返回当前值
DetectIMEByLayout(hwnd) {
    threadId := DllCall("user32\GetWindowThreadProcessId", "ptr", hwnd, "ptr", 0, "uint")
    hkl := DllCall("user32\GetKeyboardLayout", "uint", threadId, "ptr")
    langId := hkl & 0xFFFF
    ; 非中文布局 → 英文；中文布局 → 不确定
    return IsChineseLayout(langId) ? "unknown" : false
}

; 顶层窗口是否持有有效 IMM 输入上下文（ImmGetContext 非空）
; TSF-only 应用(WebView2/Tauri)通常为 0 —— 这类窗口经典 IMM 读法(Wm_IME_CONTROL/ImmGetConversionStatus)拿不到真实转换模式，
; 检测时必须走「跟踪状态」分支；经典 Win32 窗口则返回 true，继续信任转换读法。
DetectIMCValid(hwnd) {
    if !hwnd
        return false
    hIMC := DllCall("imm32\ImmGetContext", "ptr", hwnd, "ptr")
    if hIMC
        DllCall("imm32\ImmReleaseContext", "ptr", hwnd, "ptr", hIMC)
    return hIMC ? true : false
}

; 当前活动窗口的稳定跟踪键：用进程名而非窗口 hwnd。
; WebView2/Tauri 等场景下，切换线程与指示器定时器的 WinExist("A") 会取到不同 hwnd，
; 若按键按 hwnd 存、定时器按 hwnd 读就会错位导致跟踪状态读不到；进程名在两者间始终一致。
; 注：函数名须与局部变量 activeKey 等区分（AHK 标识符大小写不敏感，撞名会被当未赋值变量）。
GetActiveProcKey() {
    try return WinGetProcessName("A")
    return ""
}

; 通过 WM_IME_CONTROL 消息查询 IME 中/英模式（微信输入法等 TSF IME 支持）
; 返回 1=中文  0=英文  -1=无法获取（无 IME 窗口或超时）
DetectIMEByConversion(hwnd) {
    if !hwnd
        return -1
    hImcWnd := DllCall("imm32\ImmGetDefaultIMEWnd", "ptr", hwnd, "ptr")
    if !hImcWnd
        return -1
    ; WM_IME_CONTROL=0x0283  IMC_GETCONVERSIONMODE=0x0005
    ; SMTO_ABORTIFHUNG=2：目标窗口卡死时立即返回；超时 100ms 防止脚本冻结
    out := 0
    success := DllCall("user32\SendMessageTimeout", "ptr", hImcWnd, "uint", 0x0283, "ptr", 0x0005, "ptr", 0, "uint", 2, "uint", 100, "ptr*", &out, "ptr")
    if !success
        return -1
    return out & 0x01
}

; ------------------------------------------------------------------
; 写侧：直接设置当前窗口的中/英模式（替代伪造 Ctrl+Space）
; ------------------------------------------------------------------
; 为什么不再伪造 Ctrl+Space：
;   ① 依赖用户把切换热键配成 Ctrl+Space；② ^{Space} 发到一半被打断会留下没有对应 up 的
;   Ctrl（表现为 Ctrl 卡住）；③ 按键发往远程桌面窗口时切的是本机。直接下发 WM_IME_CONTROL
;   没有这三类问题，也不依赖任何热键配置。
;
; 常量（imm.h）：IMC_GETCONVERSIONMODE=1  IMC_SETCONVERSIONMODE=2
;                IMC_GETOPENSTATUS=5      IMC_SETOPENSTATUS=6
; 中/英判据：中文 = 已打开 且 转换模式含 IME_CMODE_NATIVE(1)。
; 两个都要写：微信输入法这类只认 open/close，只改转换模式它的中/英指示器不动。
; 顺序：开时先开再设模式（有的 IME 打开时会重置模式）；关时先设模式再关。

; 读指定窗口（默认前台）的 {Open, Conv}；拿不到 IME 窗口或超时返回 ""
ReadIMEState(hwnd := 0) {
    if !hwnd
        hwnd := WinExist("A")
    if !hwnd
        return ""
    imeWnd := DllCall("imm32\ImmGetDefaultIMEWnd", "ptr", hwnd, "ptr")
    if !imeWnd
        return ""
    open := IMEControlSend(imeWnd, 5)          ; IMC_GETOPENSTATUS
    conv := IMEControlSend(imeWnd, 1)          ; IMC_GETCONVERSIONMODE
    if (open < 0 || conv < 0)
        return ""
    return {Open: open, Conv: conv}
}

; 纯函数（便于单测）：某读数是否处于中文
IMEIsChinese(open, conv) {
    return (open = 1 && (conv & 0x01)) ? true : false
}

; 纯函数（便于单测）：切到 chinese 时应写回的 {Open, Conv}
IMETargetState(open, conv, chinese) {
    if chinese
        return {Open: 1, Conv: conv | 0x01}
    return {Open: 0, Conv: conv & ~0x01}
}

; 纯函数（便于单测）：写回的 [命令, 值] 顺序
IMEWriteSteps(target) {
    if target.Open
        return [[6, 1], [2, target.Conv]]      ; 先 IMC_SETOPENSTATUS(1)，再设转换模式
    return [[2, target.Conv], [6, 0]]          ; 先设转换模式，再 IMC_SETOPENSTATUS(0)
}

; 把指定窗口（默认前台）切到 chinese；成功下发返回 true
SetIMEMode(chinese, hwnd := 0) {
    if !hwnd
        hwnd := WinExist("A")
    if !hwnd
        return false
    imeWnd := DllCall("imm32\ImmGetDefaultIMEWnd", "ptr", hwnd, "ptr")
    if !imeWnd
        return false
    before := ReadIMEState(hwnd)               ; 读不到（TSF-only）时按「未打开、无模式位」起步
    target := IMETargetState(before ? before.Open : 0, before ? before.Conv : 0, chinese)
    ok := false
    for step in IMEWriteSteps(target) {
        if (IMEControlSend(imeWnd, step[1], step[2]) != -1)
            ok := true
    }
    return ok
}

; 发送一次 WM_IME_CONTROL；失败（目标卡死/超时）返回 -1
IMEControlSend(imeWnd, cmd, value := 0) {
    out := 0
    ; SMTO_ABORTIFHUNG=2：目标窗口卡死时立即返回；超时 100ms 防止脚本冻结
    ok := DllCall("user32\SendMessageTimeout", "ptr", imeWnd, "uint", 0x0283, "ptr", cmd, "ptr", value
        , "uint", 2, "uint", 100, "ptr*", &out, "ptr")
    return ok ? out : -1
}

; ------------------------------------------------------------------
; TSF-only 窗口（WebView2 / Tauri / Chromium）的中/英读取
;
; 这类窗口 ImmGetContext 返回 0，顶层窗口的默认 IME 窗口只是 IMM32 影子：
;   既不会跟随真实按键变化，写它也改不了真实输入法。
; 但「焦点子窗口」自己的默认 IME 窗口是活的 —— 实测（zgit + 微信输入法）：
;   Open=1 时打 nihao 出拼音候选（中文），Open=0 时上屏明文字母（英文），三轮翻转均一一对应。
; 注意同一窗口的 Conv 位在 TSF 下恒为 1，不能用（会把英文也判成中文）。
; ------------------------------------------------------------------

; 焦点所在的子窗口（没有焦点则退回传入窗口）—— Chrome/WebView2 的输入落在子窗口上，
; 顶层窗口的 IME 窗口与它不是同一个，取错就永远读不到真实状态
ImeFocusHwnd(hwnd) {
    if !hwnd
        return 0
    tid := DllCall("user32\GetWindowThreadProcessId", "ptr", hwnd, "ptr", 0, "uint")
    buf := Buffer(72, 0)                       ; GUITHREADINFO（x64）
    NumPut("uint", 72, buf, 0)                 ; cbSize
    if !DllCall("user32\GetGUIThreadInfo", "uint", tid, "ptr", buf, "int")
        return hwnd
    focus := NumGet(buf, 16, "ptr")            ; hwndFocus
    return focus ? focus : hwnd
}

; 读 TSF-only 窗口的真实中/英：焦点子窗口 IME 窗口的 Open 位
; 返回 1=中文 0=英文 -1=读不到
ReadTSFOpen(hwnd) {
    target := ImeFocusHwnd(hwnd)
    if !target
        return -1
    imeWnd := DllCall("imm32\ImmGetDefaultIMEWnd", "ptr", target, "ptr")
    if !imeWnd
        return -1
    return IMEControlSend(imeWnd, 5)           ; IMC_GETOPENSTATUS
}

; 写 TSF-only 窗口的真实中/英：改「焦点子窗口」IME 窗口的 Open 位
;   顶层窗口的 IME 窗口是影子（写它读回会变、真实输入法纹丝不动），焦点子窗口的写才是真的：
;   2026-12-07 实测（zgit/Tauri + 微信输入法）Open 0→1 真实变中文、1→0 真实变英文，与
;   ReadTSFOpen 的读法同一个窗口，因此「切换」和「指示器」天然同源。
;   返回 true=消息送达（机制上成功）；false=拿不到 IME 窗口或目标卡死超时，
;   调用方应退回报真按键（TSF_ToggleIMEByKey）。
;   ⚠️ 回读不能当校验：影子窗口写什么就读回什么，必须靠真机行为判断（见 lessons-learned）。
SetTSFOpen(chinese, hwnd := 0) {
    if !hwnd
        hwnd := WinExist("A")
    if !hwnd
        return false
    imeWnd := DllCall("imm32\ImmGetDefaultIMEWnd", "ptr", ImeFocusHwnd(hwnd), "ptr")
    if !imeWnd
        return false
    return (IMEControlSend(imeWnd, 6, chinese ? 1 : 0) != -1)   ; IMC_SETOPENSTATUS
}

; TSF-only 窗口的中/英判定（供 IME_Switch 与指示器共用，保证两边永远一致）
;   读到 1 → 确定中文（1 不会被误报，可信）
;   读到 0 → 无法区分「真英文」与「该窗口不维护 Open」，退回「上次切换」的跟踪状态
TSFChineseState(hwnd, key) {
    global IME_WindowStates
    if (ReadTSFOpen(hwnd) = 1)
        return true
    return IME_WindowStates.Has(key) ? IME_WindowStates[key] : false
}

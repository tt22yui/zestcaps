; ==================================================================
; 修饰键看门狗 —— 「Shift / Ctrl 莫名被按住」的现场记录
;
; 为什么要有它：这类现象至少有四种根因，判据完全不同，事后再回想「当时什么情况」基本无解，
;   所以让程序自己记：
;     ① 本程序注入的修饰键没配对抬起（TSF 切中英的兜底路径，见 CapsLock.ahk）；
;     ② 别的程序发了 down 没发 up；
;     ③ 物理键 / 远程软件真的按着；
;     ④ 假象 —— 其实是 CapsLock 大写开着（打出来全是英文大写，观感极像 Shift 卡住）。
;
; 判据：AHK 能把「OS 认为」和「真实物理」分开读
;   GetKeyState(k)      逻辑态：OS 认为按着（包含注入的 down 与别的程序注入的 down）
;   GetKeyState(k, "P") 物理态：真实键是否按着（注入的不算，需键盘钩子，*$CapsLock 已常驻）
;   → 逻辑=1 且 物理=0 持续 MODWATCH_STUCK_MS 以上 = 「有人发了 down 没发 up」，
;     这就是「卡住」的直接证据，且能顺手区分是不是本程序干的（对照「最近注入」字段）。
;
; 两级上报，避免刷屏：
;   残留按住（等级 2）：逻辑按下但物理已抬，每键只报一次，恢复时补一条时长；
;   长时间按住（等级 1）：物理也按着超过 MODWATCH_HOLD_MS（人手按住 Ctrl 拖选、硬件卡键、
;                          远程桌面补发），每键只报一次。
;   两者都远高于正常单次击键（普通人按一下 60~150ms），不会把正常打字记进来。
;   可选的第三档「自愈」：MODWATCH_HEAL := true 时，残留超过 MODWATCH_HEAL_MS 就补发 up
;   （默认关，原因见 Config.ahk 该配置项旁的说明）。
;
; 依赖：Config.ahk（DiagnosticLogEnabled / MODWATCH_*）、DebugLog.ahk（DiagLog）
; 启动：App\Boot.ahk 的 AppStart() 调 ModifierWatchStart()
; 启停：设置页「诊断」页的「诊断日志」→ Settings\Apply.ahk 调 ModifierWatchSetEnabled
; 注入探针：ModInjBegin / ModInjRelease，由 InputSwitch\CapsLock.ahk 的 TSF_ToggleIMEByKey 成对调用
; ==================================================================

global MODWATCH_KEYS := ["LCtrl", "RCtrl", "LShift", "RShift", "LAlt", "RAlt", "LWin", "RWin"]
global MODWATCH_DOWN_SINCE := Map()   ; 键名 → 连续按下的起点（A_TickCount）
global MODWATCH_REPORTED := Map()     ; 键名 → 已上报等级（0 未报 / 1 长按 / 2 残留）
global MODWATCH_INJ_TAG := ""         ; 最近一次注入的描述（结束后保留，供事后对照）
global MODWATCH_INJ_AT := 0           ; 最近一次注入的开始时刻
global MODWATCH_INJ_ACTIVE := false   ; 是否有注入正在进行（true 时的「残留」属预期，见下）

; ==================================================================
; 启动与启停
;   总开关是设置页「诊断」里的「诊断日志」（DiagnosticLogEnabled）：关掉后不采样、不写日志。
;   设置页改开关会即时调 ModifierWatchSetEnabled，不必重启。
; ==================================================================
ModifierWatchStart() {
    global DiagnosticLogEnabled
    ModifierWatchSetEnabled(DiagnosticLogEnabled)
}

ModifierWatchSetEnabled(on) {
    global DiagnosticLogEnabled, MODWATCH_POLL_MS
    global MODWATCH_DOWN_SINCE, MODWATCH_REPORTED
    if on {
        DiagnosticLogEnabled := true
        InstallKeybdHook   ; GetKeyState(k, "P") 依赖键盘钩子；显式声明依赖，不靠 *$CapsLock 顺带装上
        SetTimer ModifierWatchTick, MODWATCH_POLL_MS
        DiagLog("修饰键看门狗: 已启动（每 " MODWATCH_POLL_MS "ms 采样 8 个修饰键）")
        return
    }
    ; 先写这一行再清开关，否则日志开关一关、这条说明也写不进去
    DiagLog("修饰键看门狗: 已关闭（诊断日志开关）")
    DiagnosticLogEnabled := false
    SetTimer ModifierWatchTick, 0
    MODWATCH_DOWN_SINCE := Map()   ; 重新打开时不要拿旧时间戳算出个巨大的「持续」时长
    MODWATCH_REPORTED := Map()
}

; ==================================================================
; 采样：只在上报条件命中时才写日志
; ==================================================================
ModifierWatchTick() {
    global MODWATCH_KEYS, MODWATCH_DOWN_SINCE, MODWATCH_REPORTED
    global MODWATCH_STUCK_MS, MODWATCH_HOLD_MS, MODWATCH_HEAL, MODWATCH_HEAL_MS
    now := A_TickCount
    for name in MODWATCH_KEYS {
        if GetKeyState(name) {
            if !MODWATCH_DOWN_SINCE.Has(name) {
                MODWATCH_DOWN_SINCE[name] := now
                MODWATCH_REPORTED[name] := 0
                continue
            }
            held := now - MODWATCH_DOWN_SINCE[name]
            level := MODWATCH_REPORTED.Has(name) ? MODWATCH_REPORTED[name] : 0
            phys := GetKeyState(name, "P")
            if (!phys && held >= MODWATCH_STUCK_MS && level < 2) {
                MODWATCH_REPORTED[name] := 2
                ModWatchReport("残留按住（OS 认为按着，物理已抬）", name, held)
            } else if (phys && held >= MODWATCH_HOLD_MS && level < 1) {
                MODWATCH_REPORTED[name] := 1
                ModWatchReport("长时间按住（物理也按着）", name, held)
            }
            ; 可选自愈（MODWATCH_HEAL）：残留得够久基本不可能是人按着，替他抬起来
            if (MODWATCH_HEAL && !phys && held >= MODWATCH_HEAL_MS && level < 3) {
                MODWATCH_REPORTED[name] := 3
                SendInput "{" name " up}"
                DiagLog("修饰键: 已自愈，补发 " name " up（逻辑残留 " held "ms）")
            }
            continue
        }
        ; 逻辑态已抬：结束本段并按需补一条恢复记录
        if !MODWATCH_DOWN_SINCE.Has(name)
            continue
        held := now - MODWATCH_DOWN_SINCE[name]
        level := MODWATCH_REPORTED.Has(name) ? MODWATCH_REPORTED[name] : 0
        MODWATCH_DOWN_SINCE.Delete(name)
        MODWATCH_REPORTED.Delete(name)
        if (level > 0)
            DiagLog("修饰键: " name " 已恢复（共 " held "ms，等级 " level "）")
    }
}

; 上报一行：把「当时是什么环境」一并写进去，事后才追得动
;   · 前台进程：卡住的瞬间用户在哪个程序里
;   · 最近注入：本程序上一次主动按修饰键是什么、多久之前（判 ①）
ModWatchReport(kind, name, held) {
    global MODWATCH_INJ_TAG, MODWATCH_INJ_AT, MODWATCH_INJ_ACTIVE
    proc := "?"
    try proc := WinGetProcessName("A")
    inj := "无注入记录"
    if MODWATCH_INJ_ACTIVE
        inj := "注入进行中 " (A_TickCount - MODWATCH_INJ_AT) "ms：" MODWATCH_INJ_TAG
    else if (MODWATCH_INJ_TAG != "")
        inj := "最近注入 " (A_TickCount - MODWATCH_INJ_AT) "ms 前：" MODWATCH_INJ_TAG
    DiagLog("修饰键: 【" kind "】键=" name "｜持续=" held "ms｜前台=" proc "｜" inj)
}

; ==================================================================
; 注入探针（成对使用，中间一定要用 try/finally 包住）
;   ModInjBegin 记「从这一刻起我在按修饰键」，ModInjRelease 在 finally 里收尾：
;   正常结束只记耗时；若确有「逻辑按下但物理已抬」的残留，先记一条异常再补发 up ——
;   这正是 ① 类卡住的唯一来源，所以这里既是日志也是兜底。
; ==================================================================
ModInjBegin(tag) {
    global MODWATCH_INJ_TAG, MODWATCH_INJ_AT, MODWATCH_INJ_ACTIVE
    MODWATCH_INJ_TAG := tag
    MODWATCH_INJ_AT := A_TickCount
    MODWATCH_INJ_ACTIVE := true
    DiagLog("注入: 开始 " tag)
}

ModInjRelease() {
    global MODWATCH_INJ_TAG, MODWATCH_INJ_AT, MODWATCH_INJ_ACTIVE
    tag := MODWATCH_INJ_TAG
    cost := A_TickCount - MODWATCH_INJ_AT
    MODWATCH_INJ_ACTIVE := false
    ; 只清理「逻辑按下 + 物理已抬」的键：物理仍按着的是用户自己的手指，不能替他抬起
    leftover := ""
    for name in ["Ctrl", "Shift", "Alt", "LWin", "RWin"] {
        if (GetKeyState(name) && !GetKeyState(name, "P"))
            leftover .= name " "
    }
    if (leftover != "") {
        DiagLog("注入: 异常结束 " tag "（" cost "ms），残留 " Trim(leftover) "，已补发 up")
        SendInput "{Ctrl up}{Shift up}{Alt up}{LWin up}{RWin up}"
    } else {
        DiagLog("注入: 结束 " tag "（" cost "ms）")
    }
}
; ==================================================================

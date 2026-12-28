; ==================================================================
; GUI 回归：钉屏右下角缩放手柄（光标一致性 / 命中区 / 放大封顶）
;
; 覆盖（对应「看得见」的用户反馈，尽量用可判定量替代肉眼）：
;   1) 命中手柄 → 斜向缩放光标；移回窗口中间 → 必须复位箭头（旧版会一直残留斜箭头）
;   2) 命中区边长 ≥ 视觉手柄、≥ PIN_HIT_MIN，且不超过窗口短边 / PIN_HIT_SHORT_RATIO
;      小窗口（100×75）命中区被短边上限压到 25，仍能拖动窗口
;   3) 放大封顶：任何系数下窗口都不超出工作区，右下角手柄始终留在屏内可继续抓
;   4) 拖动中光标保持箭头；缩放中即使光标在手柄外也保持斜箭头
;   5) 关闭钉屏（PinRemove）时若光标停在窗口上，光标立刻回箭头
;
; 取光标用 GetCursorInfo 比对系统光标句柄（IDC_ARROW / IDC_SIZENWSE），不依赖截图或肉眼。
; 带看门狗（15 秒），结果写 %TEMP%\_tmp_pin_handle.txt；会创建窗口，只应在沙箱里跑。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 独立加载 Pin.ahk 时跨模块全局静态误报，按项目约定屏蔽

resultFile := A_Temp "\_tmp_pin_handle.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
#Include "..\..\src\Lib\Gdip_All_v2.ahk"
#Include "..\..\src\Screenshot\Common\Overlay.ahk"
#Include "..\..\src\Screenshot\Pin.ahk"

Gdip_Startup()

failCount := 0
Check(cond, label) {
    global failCount, resultFile
    if cond
        FileAppend("PASS " label "`n", resultFile, "UTF-8")
    else {
        FileAppend("FAIL " label "`n", resultFile, "UTF-8")
        failCount++
    }
    try FileAppend((cond ? "PASS " : "FAIL ") label "`n", "*")
}

; 看门狗：15 秒强制收尾（防窗口残留/卡死）
SetTimer(Watchdog, -15000)
Watchdog() {
    _Cleanup()
    try FileAppend("TIMEOUT 看门狗触发`n", A_Temp "\_tmp_pin_handle.txt", "UTF-8")
    try FileAppend("TIMEOUT 看门狗触发`n", "*")
    ExitApp 1
}

OnError(TestOnError)
TestOnError(Thrown, Mode) {
    msg := Thrown is Error ? Thrown.Message " @" Thrown.Line : String(Thrown)
    try FileAppend("ERROR: " msg "`n", A_Temp "\_tmp_pin_handle.txt", "UTF-8")
    try FileAppend("ERROR: " msg "`n", "*")
    _Cleanup()
    ExitApp 2
}

; ------------------------------------------------------------------
; 辅助
; ------------------------------------------------------------------

; 当前系统光标句柄
CursorHandle() {
    ci := Buffer(24, 0)
    NumPut("UInt", 24, ci, 0)                  ; cbSize
    if !DllCall("GetCursorInfo", "Ptr", ci)
        return 0
    return NumGet(ci, 8, "Ptr")                ; CURSORINFO.hCursor
}

; IDC_* → 句柄（与 src 的 PinSetCursorId 同一取法：LoadCursor(0, id)）
CursorOf(id) {
    return DllCall("LoadCursor", "Ptr", 0, "Ptr", id, "Ptr")
}

IsArrow() {
    global PIN_CURSOR_ARROW
    h := CursorHandle()
    return h && h = CursorOf(PIN_CURSOR_ARROW)
}

IsSizeNWSE() {
    global PIN_CURSOR_SIZENWSE
    h := CursorHandle()
    return h && h = CursorOf(PIN_CURSOR_SIZENWSE)
}

; 哨兵光标 IDC_HAND：断言前先设它，用来区分「处理器真的改了光标」与「处理器没跑、
; 光标维持原样」。只断言 IsSizeNWSE() 时两种都是 FAIL，但排查时必须知道是哪种，
; 所以 CursorName() 会写进断言标签。
IDC_HAND_SENTINEL := 32649

SetCursorSentinel() {
    global IDC_HAND_SENTINEL
    h := CursorOf(IDC_HAND_SENTINEL)
    if h
        DllCall("SetCursor", "Ptr", h)
}

CursorName() {
    global PIN_CURSOR_ARROW, PIN_CURSOR_SIZENWSE, IDC_HAND_SENTINEL
    h := CursorHandle()
    if !h
        return "none"
    if (h = CursorOf(PIN_CURSOR_ARROW))
        return "arrow"
    if (h = CursorOf(PIN_CURSOR_SIZENWSE))
        return "sizenwse"
    if (h = CursorOf(IDC_HAND_SENTINEL))
        return "hand(哨兵未改：处理器没跑)"
    return Format("other(0x{:X})", h)
}

; 本线程光标句柄（GetCursor）→ 名字。SetCursor 改的就是这个值，所以它能分辨
; 「处理器有没有跑/设了什么」；而 GetCursorInfo 读的是**显示光标**，只有本线程
; 「拥有光标」（指针真身落在自己窗口上）时才跟随，窗口离屏或指针不在窗口上时会一直
; 读到别人的值（实测：线程光标已是 sizenwse，GetCursorInfo 仍是 arrow）。
ThreadCursorName() {
    global PIN_CURSOR_ARROW, PIN_CURSOR_SIZENWSE, IDC_HAND_SENTINEL
    h := DllCall("GetCursor", "Ptr")
    if !h
        return "none"
    if (h = CursorOf(PIN_CURSOR_ARROW))
        return "arrow"
    if (h = CursorOf(PIN_CURSOR_SIZENWSE))
        return "sizenwse"
    if (h = CursorOf(IDC_HAND_SENTINEL))
        return "hand(哨兵)"
    return Format("other(0x{:X})", h)
}

; 诊断行：无条件写入结果文件（不受断言成败影响）。
; WM_SETCURSOR 那条通路是**唯一**依赖「真实光标位置」而不是 lParam 坐标的，所以把它的
; 三个可观测输入一次打全：显示光标 / 本线程光标 / 处理器现查到的客户区坐标与命中结果。
Diag0x20(tag) {
    global resultFile, s, g_hwnd
    okp := PinClientCursorPos(g_hwnd, &dmx, &dmy)
    dh := okp && PinHitGrip(s, dmx, dmy)
    try FileAppend("DIAG " tag ": GetCursorInfo=" CursorName() " GetCursor=" ThreadCursorName()
        . " clientPos=" dmx "," dmy " hit=" dh " hit区=" s.hit "`n", resultFile, "UTF-8")
    try FileAppend("DIAG " tag ": GetCursor=" ThreadCursorName() " info=" CursorName()
        . " clientPos=" dmx "," dmy " hit=" dh "`n", "*")
}

; 打包客户区坐标成 lParam
LP(x, y) {
    return (x & 0xFFFF) | ((y & 0xFFFF) << 16)
}

; ------------------------------------------------------------------
; 全局收尾（幂等）
; ------------------------------------------------------------------
global g_hwnd := 0, g_gui := 0, g_src := 0, g_work := 0, g_oldCursor := 0, g_oldX := 0, g_oldY := 0

_Cleanup() {
    global g_hwnd, g_gui, g_src, g_work, g_oldCursor, g_oldX, g_oldY
    ResumePark()                      ; 无论从哪条路径收尾，都要把 park_cursor 放回来（幂等）
    if g_hwnd
        try PinRemove(g_hwnd)
    g_hwnd := 0
    if g_gui
        try g_gui.Destroy()
    g_gui := 0
    if g_src
        try Gdip_DisposeImage(g_src)
    g_src := 0
    if g_work
        try Gdip_DisposeImage(g_work)
    g_work := 0
    if g_oldCursor
        try DllCall("SetCursorPos", "Int", g_oldX, "Int", g_oldY)
}

; ------------------------------------------------------------------
; 搭台：一个 400×300 的钉屏会话（普通 Gui 即可，光标/命中逻辑不依赖分层窗口）
; ------------------------------------------------------------------
W := 400, H := 300
WX := 200, WY := 200
g_gui := Gui("-Caption +AlwaysOnTop -DPIScale ToolWindow +E0x08000000")
g_gui.Show("NA x" WX " y" WY " w" W " h" H)
g_hwnd := g_gui.Hwnd
g_src := Gdip_CreateBitmap(W, H)
g_work := Gdip_CreateBitmap(W, H)
handle := PinHandleSize(g_hwnd)
g_oldCursor := 1
pt := Buffer(8, 0)
DllCall("GetCursorPos", "Ptr", pt)
g_oldX := NumGet(pt, 0, "Int"), g_oldY := NumGet(pt, 4, "Int")
PinRegister(g_hwnd, g_gui, [], W, H, g_src, g_work, W, H, handle)
s := PinSessions[g_hwnd]          ; PinRegister 无返回值，会话从注册表取

; ------------------------------------------------------------------
; park_cursor 暂停 / 恢复
;
; 沙箱里 test\sandbox\park_cursor.ahk 每 100ms 把光标挪到 (0,0)，用来压住「光标压在新弹窗上
; 导致 GDI+ 绘制死锁」。但本用例的核心观测（WM_SETCURSOR → SetCursor → GetCursorInfo）必须让
; 指针**真的停在被测点上**，与这个 100ms 定时器天然打架：
;   实测 20261210-151709 那轮，4 条带重试的断言**每一条第 1 拍的 clientPos 都是 (-200,-200)**
;   （窗口矩形左上角 (200,200) ⇒ 屏幕 (0,0)，正是 park 的落点），第 2 拍才落到目标点；
;   两个周期在锁相，靠重试兜属于和定时器赌博。
; 故改为主动暂停：建标记文件，park_cursor 看到「修改时间在 120 秒内的标记」就跳过这一拍。
; 出任何口（正常结束 / 看门狗 / OnError 异常）都由 _Cleanup 里的 ResumePark 删掉标记，幂等。
; ------------------------------------------------------------------
ParkFlagPath() {
    return A_Temp "\_zestcaps_park_pause.flag"
}

PausePark() {
    p := ParkFlagPath()
    try FileDelete(p)
    try FileAppend(A_Now, p, "UTF-8")
}

ResumePark() {
    try FileDelete(ParkFlagPath())
}

; 客户区 (cx,cy) → 屏幕坐标并真的把光标挪过去。
; 为什么必须真挪：WM_SETCURSOR 的命中坐标取自 GetCursorPos（src 的 PinClientCursorPos），
;   只发消息不挪光标，处理器读到的仍是旧位置。客户区原点用 WinGetClientPos 现取，
;   不假设 Show 的 x/y 就是客户区左上角（有边框/DPI 时会偏）。
MoveCursorTo(cx, cy) {
    global g_hwnd
    ox := 0, oy := 0, ow := 0, oh := 0
    try WinGetClientPos(&ox, &oy, &ow, &oh, "ahk_id " g_hwnd)
    DllCall("SetCursorPos", "Int", ox + cx, "Int", oy + cy)
    Sleep 40
}

; 光标落点断言：把光标放到客户区 (cx,cy) 并核对它**真的在那里**，再断言当前光标句柄。
;
; 为什么必须重试（实测根因，不是「大概是 flake」）：
;   沙箱里 test\sandbox\park_cursor.ahk 每 100ms 执行一次 SetCursorPos(0,0)，用它压住
;   「光标停在新建弹窗上导致 GDI+ 绘制死锁」。但本用例有两条断言依赖「光标真的留在被测点上」，
;   与这个 100ms 定时器天然赛跑：MoveCursorTo 内部的 Sleep 40 有 ~40% 概率正好被它抢走。
;   证据：20261210-150138 那轮的结果文件里，**只有**这两条（真实鼠标移入 / WM_SETCURSOR 在斜纹上）
;   FAIL 且都读成 arrow，而同一次运行中所有不依赖真实光标位置的路径
;   （直接调用 PinMouseMove、WM_MOUSEMOVE 驱动、关闭前前置条件）全部 PASS —— 处理器没坏，
;   是观测时光标已被搬走。上一轮 20261210-145740 同样的代码这两条就是 PASS。
;   20261210-151709 那轮更直接：4 条带重试的断言**每一条第 1 拍的 clientPos 都是 (-200,-200)**
;   （= 屏幕 (0,0) = park 的落点），第 2 拍才命中 —— 锁相，不是随机。故外层另有 PausePark()
;   从源头停掉 park；这里保留重试只是第二道保险（暂停标记万一失效仍能自愈）。
; 做法：把「哨兵 → 放光标 → 触发 → 读光标」整体重试最多 10 次，任意一次观测到期望值即通过；
;   另外每次都核对 GetCursorPos，位置对不上/被抢走的那一拍直接作废（避免「光标被抢到窗口外、
;   系统给回箭头」被误判成「移回中间正确复位」的假通过）。
; mode："real" = 靠真实鼠标移动让系统自己发 WM_SETCURSOR（哨兵要在移动**之前**设）；
;       "setscursor" = 真实移动 + 合成 WM_SETCURSOR（哨兵要在移动**之后**设，否则会被真实那条改掉）；
;       "mousemove" = 真实移动 + 合成 WM_MOUSEMOVE（命中判定走 lParam 坐标，与真实光标位置无关，
;                     但「读出来的显示光标」仍需要指针真在窗口上，否则读到的是桌面箭头）。
;
; 「前置」为什么长在这里：它要证明的是「指针确实落在被测点上、且处理器现查到的客户区坐标
;   真能命中手柄」——而把光标挪过去的动作就在本函数里。原先它写成调用点之前的一条独立断言，
;   读到的只能是上一段留在窗口正中的位置（(200,150)/(400×300) 必然 hit=0），失败是构造性的。
;   折进来之后：开关是「wantNWSE 且目标点本身落在命中区」两条一起——光看 wantNWSE 会把
;   「缩放进行中」也套上（它是 wantNWSE=true 但目标点是窗口正中，验的是「缩放态压过命中判定」，
;   本就不该命中手柄 → 必然失败，20261210-153601 那轮即如此）；光看命中区又会给
;   「整窗拖动中」（wantNWSE=false、目标点恰在斜纹上，验的是「拖动态压过命中判定」）加一条
;   与它无关的前置。两条一起卡，只有「期望斜箭头且目标点在手柄上」那一条才做前置。
;   另外只在「这一拍指针真的到了目标点」时才判定 —— 位置被抢的那一拍直接作废，不冒充前置失败。
CheckCursorAt(cx, cy, wantNWSE, mode, label) {
    global g_hwnd, s, PIN_CURSOR_ARROW, PIN_CURSOR_SIZENWSE
    ox := 0, oy := 0, ow := 0, oh := 0
    try WinGetClientPos(&ox, &oy, &ow, &oh, "ahk_id " g_hwnd)
    tx := ox + cx, ty := oy + cy
    seen := "未观测"
    preChecked := false
    loop 10 {
        if (mode = "real")
            SetCursorSentinel()
        MoveCursorTo(cx, cy)
        if (mode = "setscursor") {
            if (wantNWSE && !preChecked && PinHitGrip(s, cx, cy)) {
                ; 这一拍指针真的在目标点上吗？不在就等下一拍（与主断言共用同一套位置核对）
                ptPre := Buffer(8, 0)
                DllCall("GetCursorPos", "Ptr", ptPre)
                if (NumGet(ptPre, 0, "Int") = tx && NumGet(ptPre, 4, "Int") = ty) {
                    preChecked := true
                    Diag0x20("0x20 前置")
                    okPos := PinClientCursorPos(g_hwnd, &pmx, &pmy)
                    hitPos := okPos && PinHitGrip(s, pmx, pmy)
                    Check(okPos && hitPos, "前置：真实光标确实落在手柄命中区内（okPos=" okPos " 客户区=" pmx "," pmy " hit=" hitPos " hit区=" s.hit "）")
                }
            }
            SetCursorSentinel()
            SendMessage(0x0020, g_hwnd, 1 | (0x0200 << 16), , "ahk_id " g_hwnd)
            ; 每一拍都留一条诊断：处理器现查到的客户区坐标/命中结果 + 两个光标口径
            ; （GetCursorInfo 显示光标 / GetCursor 本线程光标），失败时可直接判读是哪一类
            Diag0x20("0x20 第" A_Index "拍 " label)
        } else if (mode = "mousemove") {
            SetCursorSentinel()
            SendMessage(0x0200, 0, LP(cx, cy), , "ahk_id " g_hwnd)
        }
        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "Ptr", pt)
        atTarget := (NumGet(pt, 0, "Int") = tx && NumGet(pt, 4, "Int") = ty)
        h := CursorHandle()
        ok := wantNWSE ? (h && h = CursorOf(PIN_CURSOR_SIZENWSE)) : (h && h = CursorOf(PIN_CURSOR_ARROW))
        if (atTarget && ok) {
            Check(true, label "（实际 " CursorName() "）")
            return
        }
        cxNow := NumGet(pt, 0, "Int"), cyNow := NumGet(pt, 4, "Int")
        seen := atTarget ? CursorName() : Format("光标不在目标点({1},{2}) {3}", cxNow, cyNow, CursorName())
        Sleep 15
    }
    Check(false, label "（重试 10 次仍为 " seen "）")
}

; ------------------------------------------------------------------
; 1) 命中区尺寸
; ------------------------------------------------------------------
Check(s.hit >= handle, "命中区 ≥ 视觉手柄（hit=" s.hit " handle=" handle "）")
Check(s.hit >= PIN_HIT_MIN, "命中区 ≥ PIN_HIT_MIN（hit=" s.hit " min=" PIN_HIT_MIN "）")
Check(s.hit = Min(Max(PIN_HIT_MIN, handle * 3 // 2), Min(W, H) // PIN_HIT_SHORT_RATIO)
    , "命中区 = Min(max(28, 1.5×handle), 短边/3)（实际 " s.hit "）")
Check(PinHitSize(20, 100, 75) = 25, "小窗口 100×75 命中区被短边上限压到 25（实际 " PinHitSize(20, 100, 75) "）")
Check(PinHitSize(20, 10, 10) >= 1, "极小窗口 10×10 命中区仍 ≥ 1（实际 " PinHitSize(20, 10, 10) "）")

; 命中判定边界（右下角矩形）
Check(PinHitGrip(s, W - s.hit, H - s.hit), "命中区左上角端点应算命中")
Check(PinHitGrip(s, W - 1, H - 1), "窗口右下角应算命中")
Check(!PinHitGrip(s, W - s.hit - 1, H - 1), "命中区左边界外 1px 不算命中")
Check(!PinHitGrip(s, W - 1, H - s.hit - 1), "命中区上边界外 1px 不算命中")
Check(!PinHitGrip(s, W // 2, H // 2), "窗口正中不算命中（应走整窗拖动）")

; 四角皆可缩放（2026-12-25）：角名与光标一一对应
Check(PinHitCorner(s, 5, 5) = "lt", "左上角命中返回 lt（实际 [" PinHitCorner(s, 5, 5) "]）")
Check(PinHitCorner(s, W - 5, 5) = "rt", "右上角命中返回 rt（实际 [" PinHitCorner(s, W - 5, 5) "]）")
Check(PinHitCorner(s, 5, H - 5) = "lb", "左下角命中返回 lb（实际 [" PinHitCorner(s, 5, H - 5) "]）")
Check(PinHitCorner(s, W - 5, H - 5) = "rb", "右下角命中返回 rb（实际 [" PinHitCorner(s, W - 5, H - 5) "]）")
Check(PinCursorIdForHandle("lt") = PIN_CURSOR_SIZENWSE && PinCursorIdForHandle("rb") = PIN_CURSOR_SIZENWSE
    , "lt / rb 使用 NWSE 斜向光标")
Check(PinCursorIdForHandle("rt") = PIN_CURSOR_SIZENESW && PinCursorIdForHandle("lb") = PIN_CURSOR_SIZENESW
    , "rt / lb 使用 NESW 斜向光标")
Check(PinCursorIdForHandle("") = PIN_CURSOR_ARROW, "未命中四角回退箭头光标")

; 斜纹外侧 5~10px 按下仍应算命中（对应反馈「故意点斜纹外一点也要能缩放」）
Check(PinHitGrip(s, W - 5, H - 5), "斜纹外侧 5px 内仍算命中")
Check(PinHitGrip(s, W - 10, H - 10) || 10 > s.hit, "斜纹外侧 10px 内仍算命中（命中区 " s.hit "px）")

; 命中判定必须四个边界都判（回归：旧实现只判「≥ 手柄左上角」，等于「窗口右下方向无限远都算命中」。
; 实测客户区坐标 (35807,32088) 对 400×300 的窗口曾被判成命中——0x20 通路现查真实光标位置时
; 若指针不在窗口上，坐标就可能落在这种「右下无限远」区间，进而把「不在手柄上」误答成斜箭头。
; 下界 0 同样要判：缩放/拖动期间有 SetCapture，WM_MOUSEMOVE 的客户区坐标可以是负数或超出窗口）
Check(!PinHitGrip(s, W + 1, H), "窗口右边界外 1px 不算命中（上界 mx ≤ winW）")
Check(!PinHitGrip(s, -1, H - 1), "窗口左边界外 1px 不算命中（下界 mx ≥ 0）")
Check(!PinHitGrip(s, W - 1, H + 1), "窗口下边界外 1px 不算命中（上界 my ≤ winH）")
Check(!PinHitGrip(s, W - 1, -1), "窗口上边界外 1px 不算命中（下界 my ≥ 0）")
Check(PinHitGrip(s, W - 5, H - 5), "窗口内右下角附近仍算命中（上界修正未误伤正常命中）")

; ------------------------------------------------------------------
; 2) 光标：命中手柄=斜箭头，移回中间=箭头（主 bug）
;
; 断言前先把光标设成 IDC_HAND 做「哨兵」：SetCursor 设的是当前光标、不会自己复原，
;   所以「移进去是斜箭头」必须证明是处理器真的改了它 —— 若处理器没跑，光标会留着哨兵值，
;   IsSizeNWSE() 为假，标签里的 CursorName() 直接告诉我们「hand(哨兵)」，不会误判成通过。
; 三条驱动路径分别验：
;   a) 真实移动鼠标：用户路径，系统自己发 WM_MOUSEMOVE / WM_SETCURSOR；
;   b) 消息驱动：SendMessage 让脚本的 OnMessage 钩子跑一遍（贴近自动化/离屏场景）；
;   c) 直接调用 PinMouseMove：只验 lParam 坐标解码 + 命中判定 + SetCursor 这一段纯逻辑。
;
; 从这里到文件末尾的断言全部依赖「真实光标停在被测点上」，所以**先停掉 park_cursor 的 100ms
; 抢光标**（PausePark 建标记，_Cleanup 里 ResumePark 收尾）。不停的话每条断言都在和定时器
; 赌博：实测第 1 拍 100% 被抢（DIAG 里 clientPos 全是 -200,-200）。
; ------------------------------------------------------------------
PausePark()
hx := W - 5, hy := H - 5              ; 右下角斜纹上
cx0 := W // 2, cy0 := H // 2          ; 窗口正中

; a) 真实移动鼠标
CheckCursorAt(hx, hy, true, "real", "真实鼠标移入手柄区：光标应为斜向缩放")
CheckCursorAt(cx0, cy0, false, "real", "真实鼠标移回窗口中间：光标必须复位为箭头（旧版残留斜箭头）")

; c) 直接调用（不依赖消息通路）——先做，这样下面的消息断言若失败可直接定位到「消息没送到」
SetCursorSentinel()
PinMouseMove(0, LP(hx, hy), 0x0200, g_hwnd)
Check(IsSizeNWSE(), "直接调用 PinMouseMove 落在手柄上：光标应为斜向缩放（实际 " CursorName() "）")

SetCursorSentinel()
PinMouseMove(0, LP(cx0, cy0), 0x0200, g_hwnd)
Check(IsArrow(), "直接调用 PinMouseMove 落在中间：光标应为箭头（实际 " CursorName() "）")

; b) 消息驱动：WM_MOUSEMOVE（命中判定复用 lParam 里的客户区坐标）
SetCursorSentinel()
SendMessage(0x0200, 0, LP(hx, hy), , "ahk_id " g_hwnd)      ; WM_MOUSEMOVE
Check(IsSizeNWSE(), "WM_MOUSEMOVE 驱动：手柄上光标应为斜向缩放（实际 " CursorName() "）")

SetCursorSentinel()
SendMessage(0x0200, 0, LP(cx0, cy0), , "ahk_id " g_hwnd)
Check(IsArrow(), "WM_MOUSEMOVE 驱动：中间光标应复位为箭头（实际 " CursorName() "）")

; b') 消息驱动：WM_SETCURSOR（系统鼠标移动时走的正是这条；HTCLIENT=1 + 鼠标消息号）
; 注意：WM_SETCURSOR 的 lParam 只有「命中码 + 鼠标消息号」，没有坐标；src 的 PinSetCursor
;   是拿 GetCursorPos 现查光标位置。所以这里**必须先真把光标挪到被测位置**再发消息，
;   否则处理器读到的仍是上一段的旧坐标（上一段把它留在了窗口正中）→ 必然读到「不在手柄上」→
;   返回箭头。顺序也不能反：先 MoveCursorTo 再 SetCursorSentinel，哨兵才不会被系统发来的
;   那次真实 WM_SETCURSOR 提前改掉，断言才只反映这条合成消息的效果。
;
; ---- 判读规则（写进注释，别只留在脑子里）----
; 这条通路是全文件**唯一**依赖「真实光标位置」而不是 lParam 坐标的，所以先证明前置成立：
;   · 前置 FAIL（okPos / hit 不成立）→ 根因是坐标口径，不是 WM_SETCURSOR 通路：去查
;     SetCursorPos 落点、WinGetClientPos、DPI 虚拟化，以及沙箱里 park_cursor.ahk 每 100ms
;     的 SetCursorPos(0,0)（见上方 CheckCursorAt 的说明）；
;   · 前置 PASS 且 DIAG 里 GetCursor=sizenwse、GetCursorInfo=arrow → 显示光标不跟随
;     （与离屏窗口同一现象），此时判据应换成 GetCursor()（本线程光标，SetCursor 直接改的就是它）；
;     **这是换成能观测的量，不是弱化断言**；
;   · 前置 PASS 且 DIAG 里 GetCursor=hand(哨兵) → 回调真没被派发，此路作废，改走 WM_MOUSEMOVE。
;
; 已核对（临时探针实测，勿再当待办）：OnMessage(0x20) 回调 **return 1 确实抑制** DefWindowProc
;   的类光标覆盖——有处理器时线程光标留在 sizenwse，注销处理器后同一条消息变 arrow，
;   换成真实的 PinSetCursor 结论相同（R1→R2→R3 三连）。所以这里失败≠「return 1 没用」。
;
; ---- 坐标口径对照（纯测量，不改 src）：同一时刻算两份客户区坐标 ----
;   口径 A：GetCursorPos + ScreenToClient —— PinClientCursorPos 现在用的就是这条（src 里每个 0x20 应答都靠它）；
;   口径 B：GetCursorPos + GetWindowRect 反推 —— 自校准，不经过 ScreenToClient。
;           GetCursorPos 与 GetWindowRect 处于同一套虚拟化口径，两者相减自洽，
;           所以 A≠B 就说明 ScreenToClient 那一步被 DPI 虚拟化改写过。
; 判读：
;   · 口径 A ≠ 口径 B（差值与 DPI 比例同量级）→ **产品 bug**：PinSetCursor 用的坐标口径
;     与 PinHitGrip 的物理像素口径不一致（多屏混合 DPI 下更明显），要去改 src 的坐标取法，
;     不是改测试；
;   · 口径 A ≈ 口径 B 但都不在手柄区 → 是「落点假设错」（SetCursorPos / WinGetClientPos /
;     窗口被工作区钳位 / park_cursor 抢走），改测试的落点算法；
;   · 口径 A ≈ 口径 B 且都在手柄区、GetCursor 仍是 arrow → 再回来看回调是否真跑了。
; 在这里量口径 A/B：此刻光标仍停在上一条断言留下的窗口正中（(200,150)/(400×300)），
;   两份口径都算得出值就够用于比对 —— 这一条只验「两种算法是否一致」，不验命中。
okA := PinClientCursorPos(g_hwnd, &amx, &amy)
ptc := Buffer(8, 0)
DllCall("GetCursorPos", "Ptr", ptc)
gsx := NumGet(ptc, 0, "Int"), gsy := NumGet(ptc, 4, "Int")
rcc := Buffer(16, 0)
DllCall("GetWindowRect", "Ptr", g_hwnd, "Ptr", rcc)
dwl := NumGet(rcc, 0, "Int"), dwt := NumGet(rcc, 4, "Int")
dwr := NumGet(rcc, 8, "Int"), dwb := NumGet(rcc, 12, "Int")
bmx := gsx - dwl, bmy := gsy - dwt
try FileAppend(Format("DIAG coords: 屏幕={},{} 窗口矩形={},{}-{},{}({}x{}) 口径A={},{} 口径B={},{} s.winW/H={}x{} okA={}`n"
    , gsx, gsy, dwl, dwt, dwr, dwb, dwr - dwl, dwb - dwt, amx, amy, bmx, bmy, s.winW, s.winH, okA)
    , resultFile, "UTF-8")
try FileAppend(Format("DIAG coords: 屏幕={},{} 口径A={},{} 口径B={},{} 窗={}x{} s.win={}x{}`n"
    , gsx, gsy, amx, amy, bmx, bmy, dwr - dwl, dwb - dwt, s.winW, s.winH), "*")

; 「前置：指针确实落在手柄命中区内」已折进 CheckCursorAt 的 setscursor 分支（只对 wantNWSE=true
; 的目标点做）——它必须在「把光标挪到斜纹上并核对落点」之后才有意义，写成这里的一条独立断言
; 只能读到上一段故意留在窗口正中的位置，属于构造性失败（20261210-151709 那轮即如此）。
CheckCursorAt(hx, hy, true, "setscursor", "WM_SETCURSOR：光标在斜纹上应为斜向缩放")
CheckCursorAt(cx0, cy0, false, "setscursor", "WM_SETCURSOR：光标在中间应为箭头")

; ------------------------------------------------------------------
; 3) 拖动/缩放进行中的光标（必须压过命中判定）
;
; 这两条也必须「设哨兵 + 核对指针真在窗口上 + 重试」：它们期望的斜箭头/箭头与「什么都没发生」
; 在原写法下同值（原写法没设哨兵，且 MoveCursorTo 到的是同一个点、不产生真实 WM_MOUSEMOVE），
; 失败时读到的 arrow 没有信息量。语义不变，只是变成可观测：
;   缩放中 → 指针即使在窗口中间也必须是斜箭头；拖动中 → 指针经过角落也必须是箭头。
; ------------------------------------------------------------------
; 缩放中：指针甩到窗口外/中间也应保持斜箭头
s.resize := { active: true, anchorX: WX, anchorY: WY, wl: 0, wt: 0, wr: 4000, wb: 4000
    , mx: 0, my: 0, cornerX: 0, cornerY: 0, initScale: 1.0, txScale: 1.0, appliedScale: 1.0, previewed: false }
CheckCursorAt(cx0, cy0, true, "setscursor", "缩放进行中：光标即使在中间也保持斜向缩放")
s.resize := 0

; 拖动中：指针经过角落也应保持箭头
; 注意：拖动分支现在会当帧落位（跟手），真实移动光标会给 PinMouseMove 发 WM_MOUSEMOVE、
; 窗口跟着光标走（正是新行为），所以这里不再走 CheckCursorAt 的坐标断言，只验光标形状：
; 起拖点 = 当前光标（位移为零），再合成 WM_SETCURSOR（真正读光标形状的是它）。
MouseGetPos &dcurX, &dcurY
s.drag := { active: true, mx: dcurX, my: dcurY, wx: WX, wy: WY, tx: WX, ty: WY, lastX: WX, lastY: WY }
MoveCursorTo(hx, hy)
SetCursorSentinel()
SendMessage(0x0020, g_hwnd, 1 | (0x0200 << 16), , "ahk_id " g_hwnd)
Check(IsArrow(), "整窗拖动中：光标经过角落也保持箭头（不再变斜箭头；实际 " CursorName() "）")
s.drag := 0

; ------------------------------------------------------------------
; 4) 放大封顶：任何系数下都不超出工作区，手柄留在屏内
; ------------------------------------------------------------------
WorkAreaAt(WX + W // 2, WY + H // 2, &awl, &awt, &awr, &awb)
awW := awr - awl, awH := awb - awt

; 用真实会话（含缓存的 resize 工作区）验证封顶
s.resize := { active: true, anchorX: WX, anchorY: WY
    , wl: awl, wt: awt, wr: awr, wb: awb
    , mx: 0, my: 0, cornerX: WX + W, cornerY: WY + H, initScale: 1.0, txScale: 1.0, appliedScale: 1.0, previewed: false }
geoMax := PinResizeGeom(s, PIN_SCALE_MAX)
Check(geoMax.w <= awW, "放大到 PIN_SCALE_MAX 后窗口宽不超工作区（" geoMax.w " ≤ " awW "）")
Check(geoMax.h <= awH, "放大到 PIN_SCALE_MAX 后窗口高不超工作区（" geoMax.h " ≤ " awH "）")
Check(geoMax.x >= awl && geoMax.x + geoMax.w <= awr, "封顶后左/右边界都在工作区内（x=" geoMax.x " w=" geoMax.w "）")
Check(geoMax.y >= awt && geoMax.y + geoMax.h <= awb, "封顶后上/下边界都在工作区内（y=" geoMax.y " h=" geoMax.h "）")
Check(geoMax.y + geoMax.h - s.hit <= awb, "封顶后右下角手柄仍在屏内（手柄上沿 " (geoMax.y + geoMax.h - s.hit) " ≤ " awb "）")
s.resize := 0

; 极端长宽比：超宽图 / 竖图在封顶时各自先顶到哪个方向
gWide := PinResizeGeom({ imgW: 8000, imgH: 1000, resize: { anchorX: awl + 10, anchorY: awt + 10
    , wl: awl, wt: awt, wr: awr, wb: awb } }, PIN_SCALE_MAX)
Check(gWide.w <= awW && gWide.h <= awH, "8000×1000 超宽图放大后仍在工作区内（" gWide.w "×" gWide.h "）")
Check(Abs(gWide.w - awW) <= 1, "超宽图应由宽度先顶到工作区（实际宽 " gWide.w " vs 工作区 " awW "）")

gTall := PinResizeGeom({ imgW: 1000, imgH: 8000, resize: { anchorX: awl + 10, anchorY: awt + 10
    , wl: awl, wt: awt, wr: awr, wb: awb } }, PIN_SCALE_MAX)
Check(gTall.w <= awW && gTall.h <= awH, "1000×8000 竖图放大后仍在工作区内（" gTall.w "×" gTall.h "）")
Check(Abs(gTall.h - awH) <= 1, "竖图应由高度先顶到工作区（实际高 " gTall.h " vs 工作区 " awH "）")

; 缩小下限仍生效（封顶不破坏 1/4x 下限，除非工作区装不下）
gSmall := PinResizeGeom({ imgW: 400, imgH: 300, resize: { anchorX: awl + 10, anchorY: awt + 10
    , wl: awl, wt: awt, wr: awr, wb: awb } }, 0.01)
Check(gSmall.w = 100 && gSmall.h = 75, "缩小仍钳到 1/4x（期望 100×75，实际 " gSmall.w "×" gSmall.h "）")

; 命中区随窗口尺寸重算（缩到 100×75 时应被短边上限压成 25）
Check(PinHitSize(handle, 100, 75) = 25, "命中区随窗口重算：100×75 → 25（实际 " PinHitSize(handle, 100, 75) "）")

; ------------------------------------------------------------------
; 5) 关闭钉屏：光标停在窗口上时必须立刻回箭头
;
; 「关闭前」这条是下一条的前提，必须真的成立：它原来是一段单拍代码
;   SetCursorSentinel → MoveCursorTo(hx,hy) → SendMessage(WM_MOUSEMOVE) → Check(IsSizeNWSE())
; 处理器侧一定对（WM_MOUSEMOVE 带 lParam，「直接调用」「WM_MOUSEMOVE 驱动」两条同源路径都 PASS），
; 挂的是读出环节：IsSizeNWSE() 读 GetCursorInfo，而 park_cursor 把指针搬到 (0,0) 后
; 显示光标就是桌面箭头（DIAG 里 GetCursor=sizenwse 而 GetCursorInfo=arrow 即此现象）。
; 20261210-151709 那轮它就是这么 FAIL 的。改走 CheckCursorAt("mousemove")：位置核对 + 重试，
; 且外层已 PausePark。前提不成立时下一条会变成假通过，所以这条不能弱化。
; ------------------------------------------------------------------
CheckCursorAt(hx, hy, true, "mousemove", "关闭前：光标停在手柄上（斜箭头，作为前置条件）")
PinRemove(g_hwnd)
g_hwnd := 0
Sleep 30
Check(IsArrow(), "关闭钉屏后光标立刻回到箭头（不留残影；实际 " CursorName() "）")

_Cleanup()
FileAppend(failCount ? "RESULT: FAIL(" failCount ")`n" : "RESULT: PASS`n", resultFile, "UTF-8")
try FileAppend(failCount ? "RESULT: FAIL(" failCount ")`n" : "RESULT: PASS`n", "*")
ExitApp failCount ? 1 : 0

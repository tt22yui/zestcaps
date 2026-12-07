; ==================================================================
; OCR 结果窗 / 提示窗的 Esc 关闭回归 —— 「按 Esc 只关 OCR 窗，不动编辑会话」
;
; 背景（本次修的 bug，用户报「OCR 结果窗按 Esc 没反应」）：
;   在编辑窗里点「识别文字」时，Screenshot\Pin.ahk 的 EscRegister() 已经把 Esc 注册成
;   **全局热键**（EditorEscDispatch）。热键把键吞掉，按键落不到 OCR 窗口上，Gui 的
;   "Escape" 事件永不触发；实际发生的是 EditorEscDispatch 走「取消编辑」分支，把整个
;   截图会话关掉，而结果窗还挂在屏幕上 —— 用户看到的是「Esc 没反应」。
;   修法（被测）：Ocr.ahk 在 Show 之后反向登记 global OcrEscClose := {hwnd, close}，
;   EditorEscDispatch 最优先（0 号分支）消费它，并在 WinWaitClose 的 finally 里清空。
;
; 测法（不复制一份被测逻辑，全部跑真实窗口 + 真实热键）：
;   先 SetTimer(Step, -700) 把断言排进定时器，再直接调 OcrShowResult / OcrMessage ——
;   它们内部 WinWaitClose 会阻塞，而 AHK 在等待期间照常派发定时器线程，于是
;   「定时器里断言（必要时关窗）→ 被测函数返回 → 主线程再断 finally 的收尾」。
;   断言只读 OcrEscClose / 窗口存在性 / 哨兵是否被调用，不重写关闭逻辑。
;   范式同 test\Ocr\test_ocr_result_layout.ahk（同一个 WinWaitClose + 定时器套路）。
;
; 断言组：
;   1)  主路径：热键在册 + OCR 窗是活动窗口 → Esc 只关 OCR 窗（选区取消哨兵必须没被调用）
;   1b) 真按键链路（**诊断项，不计入失败**）：SendLevel 1 → Send {Esc} → 热键 → 0 号分支
;   2)  非活动窗口：Esc 被 0 号分支**吞掉** —— 「OCR 窗仍在」不算完（旧实现下也仍在），
;       真正有牙的是「下游两条分流都没被走到」；两条分流不可能在同一次分发里都命中，
;       故拆两个探针各咬一个回退变种：
;         2a 选区取消仍在册（块内 return 的经典回退）→ cancelHit 必须 false
;         2c 生产状态（OcrRun 已把 ScreenshotEscCancel 置 0）→ editorEscCloseHit 必须 false
;       切回前台后 Esc 才真的关窗
;   2b) 非活动窗口 + 真按键（Alt-Tab 后真按 Esc）：同上断言，走的是热键线程而非直调
;   3)  无热键通道：EscUnregister 后按键直达窗口，g.OnEvent("Escape") 仍是有效兜底
;   4)  提示窗 OcrMessage 同样受控（识别失败就开在编辑会话里，和结果窗同一个病）
;   5)  复制通道回归：点「复制并关闭」→ 窗口关闭 / 剪贴板正确 / OcrEscClose 也清空
;       （证明 finally 覆盖了非 Esc 出口，而不是只在 Esc 回调里清）
;
; ⚠️ 第 2 组的语义在 v2 版实现里变过一次，别再照旧读：
;   旧：「只在活动时接管；非活动就让下面原有分流照旧生效（→ Esc 关掉编辑会话、OCR 窗残留）」
;   今：「在册即拦截 —— 活动才真的关窗，非活动**直接吞掉**这次 Esc，绝不往下分流」
;   两种实现下「OCR 窗仍在」都成立，所以光靠窗口存在性挡不住回退（这正是第 2 组要两个哨兵的原因）。
;
; 口径约定：
;   · DetectHiddenWindows 全程保持默认 Off —— 被测窗口都是可见窗口，WinExist / WinActive
;     一律按「不检测隐藏窗口」判定，与产品里 EditorEscDispatch 的 WinActive 同口径；
;   · 每个断言都写明期望值与实测值，聚合器只回显 FAIL 行，序号便于定位。
;
; 带看门狗（30 秒：关掉所有被测窗口 + 注销热键 + 非零退出 + 回显 TIMEOUT）
; 结果写入 %TEMP%\_tmp_ocr_esc_close.txt（沙箱引导脚本会把 %TEMP%\_tmp_*.txt 收进 C:\out\tmpfiles）
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut
#Warn All, Off   ; 独立加载 Pin.ahk 时跨模块全局（EditorHwnd / EditorTextSessionActive 等）静态误报，
                 ; 按项目约定屏蔽（同 test\Screenshot\test_pin_borders.ahk）

resultFile := A_Temp "\_tmp_ocr_esc_close.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

; ------------------------------------------------------------------
; 依赖：按 Main.ahk 的真实相对顺序取本用例需要的那几层
;   Main.ahk：Config → DebugLog → … → Screenshot.ahk（内含 Gdip → **Ocr** → … → Editor.ahk → **Pin**）
; 即 Ocr.ahk 先于 Pin.ahk 载入，本用例保持同一顺序（OcrEscClose 的登记方先就位）。
; 不加载 Editor.ahk / Select.ahk / Screenshot.ahk 的其余部分：本用例只测 Esc 分发这一条链。
; ------------------------------------------------------------------
#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false             ; 屏蔽日志写入，避免污染正式日志
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Lib\Gdip_All_v2.ahk"
#Include "..\..\src\Ocr\Ocr.ahk"
#Include "..\..\src\Screenshot\Common\Overlay.ahk"
#Include "..\..\src\Screenshot\Pin.ahk"

; ------------------------------------------------------------------
; EditorEscDispatch 会引用的「编辑会话」一侧符号：本用例不加载 Editor.ahk，故补上。
; 这不是为了绕开断言 —— 反而加了第二道观察：被删掉的「取消编辑」分支一旦被走到，
; editorEscCloseHit 会被置位，主路径断言直接挂（用户报的症状正是走到了这里）。
; ------------------------------------------------------------------
global EditorHwnd := 0                 ; Editor.ahk 提供；本用例没有编辑窗，恒为 0
global ScreenshotEscCancel := 0        ; Screenshot.ahk 提供；下面用哨兵替换
global cancelHit := false              ; 选区取消哨兵：被调用即说明 Esc 落到了下一分支
global editorEscCloseHit := false      ; 编辑会话关闭哨兵（EditorEscClose 被调用）
global realKeyClosed := false          ; 1b 诊断：真按键链路是否关掉了窗口
global realKeyCancelHit := false       ; 1b 诊断：真按键链路是否误落到选区取消分支

EditorTextSessionActive() => false     ; Editor.ahk 提供；无文本输入会话
EditorEscClose() {                     ; Editor.ahk 提供；被调用就是错分流（主路径断言会挂）
    global editorEscCloseHit
    editorEscCloseHit := true
}

; 选区取消哨兵（ScreenshotEscCancel 的回调）：只记一笔，不做别的事
CancelSentinel() {
    global cancelHit
    cancelHit := true
}

; ------------------------------------------------------------------
; 运行期异常兜底：#ErrorStdOut 只覆盖加载期，运行期未捕获异常会弹模态框把脚本卡死
; （表现为只有看门狗超时、看不到真实原因）。统一落盘 + 回显 + 非零退出。
; ------------------------------------------------------------------
EscCaseOnError(thrown, mode) {
    global resultFile
    errText := thrown is Error
        ? thrown.Message " | what=" thrown.What " | line=" thrown.Line
        : String(thrown)
    try FileAppend "ERROR[" mode "] " errText "`n", resultFile
    try FileAppend "ERROR[" mode "] " errText "`n", "*"
    TryCopyOut()
    ExitApp 1
}
OnError(EscCaseOnError)

; ------------------------------------------------------------------
; 看门狗：30 秒强杀（关窗 + 注销热键 + 非零退出，防残留窗口/热键打扰）
; 超时必须回显 stdout，否则被强杀时越过末尾回显，聚合器只能看到退出码。
; ------------------------------------------------------------------
SetTimer Watchdog, -30000
Watchdog() {
    global resultFile, EscNeed
    try CloseAllTestWindows()
    try Hotkey "Esc", "Off"
    EscNeed := 0
    try FileAppend "TIMEOUT 看门狗触发（30s，卡在某个窗口没关掉）`n", resultFile
    try FileAppend "TIMEOUT 看门狗触发（30s，卡在某个窗口没关掉）`n", "*"
    TryCopyOut()
    ExitApp 1
}

; 结果文件另存一份到 C:\out（只有沙箱里存在，宿主上 try 静默）：
; 沙箱引导脚本本来就会把 %TEMP%\_tmp_*.txt 收进 C:\out\tmpfiles，
; 这里再直投一份，是为了「进程被强杀、tmp 文件来不及收」时仍能拿到现场。
TryCopyOut() {
    global resultFile
    try FileCopy resultFile, "C:\out\_tmp_ocr_esc_close.txt", 1
}

; 关掉所有被测窗口（先好好关，关不掉就强杀；不存在时 WinClose 会抛，故都包 try）
CloseAllTestWindows() {
    ; EscTestDummy：第 2 组用的「别的程序」窗口
    for title in ["识别结果", "文字识别", "EscTestDummy"] {
        try WinClose title
        Sleep 60
        try WinKill title
    }
}

; ------------------------------------------------------------------
; 断言 / 诊断输出
; ------------------------------------------------------------------
failCount := 0
checkNo := 0
Check(cond, label) {
    global failCount, resultFile, checkNo
    checkNo++
    line := (cond ? "PASS #" : "FAIL #") checkNo " " label "`n"
    if !cond
        failCount++
    FileAppend line, resultFile
    try FileAppend line, "*"
}

; 非断言的诊断信息（DPI / 窗口实测值 / 走了哪条回退路径），不算通过对错
Info(label) {
    global resultFile
    line := "INFO " label "`n"
    FileAppend line, resultFile
    try FileAppend line, "*"
}

; 只记录、不计失败的诊断项（用于「不在产品路径上」的观察，如 1b 的真按键链路）
Diag(label, cond) {
    global resultFile
    line := (cond ? "INFO 诊断符合： " : "WARN 诊断不符： ") label "`n"
    FileAppend line, resultFile
    try FileAppend line, "*"
}

; ------------------------------------------------------------------
; 小工具
; ------------------------------------------------------------------

; 等窗口出现（最多 timeoutMs）。定时器先触发时窗口可能还没 Show 完，轮询比「睡死」稳。
WaitWindow(title, timeoutMs) {
    loop Max(1, timeoutMs // 50) {
        h := 0
        try h := WinExist(title)
        if h
            return h
        Sleep 50
    }
    return 0
}

; 用真实鼠标消息点控件，走 Gui 的 Click 事件链路
; （范式同 test\Ocr\test_ocr_result_layout.ahk 的 ClickCtrl）
ClickCtrl(h) {
    if !h
        return
    lp := 6 | (6 << 16)
    DllCall("SendMessage", "ptr", h, "uint", 0x0201, "uptr", 0x0001, "ptr", lp)   ; WM_LBUTTONDOWN
    DllCall("SendMessage", "ptr", h, "uint", 0x0202, "uptr", 0x0000, "ptr", lp)   ; WM_LBUTTONUP
    Sleep 200
}

; 在窗口里按文字找一个 Button 控件的 hwnd（Gui 对象跨线程不可达，只能从 hwnd 还原）
; 返回 0 表示没找到
FindButton(hwnd, text) {
    for h in WinGetControlsHwnd("ahk_id " hwnd) {
        c := ""
        try c := GuiCtrlFromHwnd(h)
        if !IsObject(c)
            continue
        typ := "", txt := ""
        try typ := c.Type
        try txt := c.Text
        if (typ = "Button" && txt = text)
            return c.Hwnd
    }
    return 0
}

; 兜底关窗：万一断言路径没把窗口关掉，主线程会一直卡在 WinWaitClose 里。
; 正常路径下窗口早已关掉，被测函数返回后立刻注销本定时器。
ForceCloseResult() {
    try WinClose "识别结果"
}

ForceCloseMessage() {
    try WinClose "文字识别"
}

; ==================================================================
; 定时器步骤（都在 WinWaitClose 阻塞期间执行）
; ==================================================================

; ---- 1) 主路径：热键在册 + 活动窗口 → Esc 只关 OCR 窗 ----
Step1Main() {
    global OcrEscClose, cancelHit
    hwnd := WaitWindow("识别结果", 2500)
    Check(hwnd != 0, "1：结果窗已出现（按标题找到 hwnd=" hwnd "）")
    if !hwnd {
        ForceCloseResult()
        return
    }
    Check(IsObject(OcrEscClose), "1：OcrShowResult 在 Show 之后登记了 OcrEscClose 对象"
        . "（实际 " (IsObject(OcrEscClose) ? "已登记" : String(OcrEscClose)) "）")
    registered := IsObject(OcrEscClose) ? OcrEscClose.hwnd : -1
    Check(registered = hwnd, "1：登记的 hwnd 就是真实窗口（登记 " registered " / 窗口 " hwnd "）")
    Check(WinActive("ahk_id " hwnd) = hwnd, "1 前置：结果窗是活动窗口（WinActive 口径：不检测隐藏窗口）")
    Check(EscNeeded(), "1 前置：Esc 全局热键在册（键会被吞掉，窗口收不到）")
    EditorEscDispatch()      ; ← 被测入口；真按键只是更晚到达同一处（见 1b）
    Check(WinExist("ahk_id " hwnd) = 0, "1：Esc 后结果窗已关闭（WinExist=" WinExist("ahk_id " hwnd) "）")
    Check(!cancelHit, "1：关闭来自 OcrEscClose 优先分支 —— 选区取消哨兵未被调用")
}

; ---- 1b) 真按键链路（诊断）：SendLevel 1 → Send {Esc} → Esc 热键 → 0 号分支 ----
; 为什么必须 SendLevel 1：AHK 默认用级别 0 发键，而 0 级输入不会触发 0 级热键（防自触发）；
; 把发送级别提到 1 才能让合成按键走过热键钩子，等价于用户真按一次 Esc。
Step1bRealKey() {
    global cancelHit, realKeyClosed, realKeyCancelHit
    hwnd := WaitWindow("识别结果", 2500)
    if !hwnd {
        realKeyClosed := false
        ForceCloseResult()
        return
    }
    cancelHit := false
    SendLevel 1
    Send "{Escape}"
    SendLevel 0
    Sleep 400
    realKeyClosed := !WinExist("ahk_id " hwnd)
    realKeyCancelHit := cancelHit
    if !realKeyClosed
        ForceCloseResult()   ; 别把主线程吊在 WinWaitClose 里
}

; ---- 2) 非活动窗口：Esc 被 0 号分支吞掉（既不对 OCR 窗做事，也不往下分流）----
; 「OCR 窗仍在」这一条挡不住回退 —— 旧实现（只活动时才接管、非活动就放手往下走）下窗口也仍在。
; 所以真正有牙的是「下游两条分流都没被走到」。而这两条**不可能在同一次分发里同时被走到**
; （ScreenshotEscCancel 分支在前，命中就 return），故拆成两个探针，各咬一个回退变种：
;   · 2a 变种 A：选区取消仍在册 → 块内 return 的回退会命中它 → cancelHit 必须为 false
;   · 2c 变种 B：按**生产状态**把 ScreenshotEscCancel 置 0（OcrRun 在结果窗期间正是这样），
;     此时回退命中不了选区取消，会直接打到编辑会话 → editorEscCloseHit 必须为 false
;     （只看 2a 的话，这个变种会被「哨兵先把分支吃掉」掩盖掉，正是要补的那条）
; 两个探针里 EditorHwnd 都指向 dummy（WinExist 成立），保证编辑会话分支真的可达、能被抓。
Step2Inactive() {
    global OcrEscClose, cancelHit, editorEscCloseHit, EditorHwnd, ScreenshotEscCancel
    hwnd := WaitWindow("识别结果", 2500)
    if !hwnd {
        Check(false, "2：结果窗已出现（按标题找到 hwnd）")
        ForceCloseResult()
        return
    }
    ; 另开一个窗口抢到前台，模拟「用户已切到别的程序」。
    ; 也做 +AlwaysOnTop：被测窗是 +AlwaysOnTop，避免它压在上面导致激活/判定不稳。
    dummy := Gui("+AlwaysOnTop", "EscTestDummy")
    dummy.Add("Text", , "Esc 非活动窗口测试")
    dummy.Show("w240 h80 x80 y80")
    Sleep 250
    Check(WinActive("ahk_id " dummy.Hwnd) = dummy.Hwnd, "2 前置：dummy 窗口已成为活动窗口")
    Check(!WinActive("ahk_id " hwnd), "2 前置：OCR 窗已不在前台")
    Check(IsObject(OcrEscClose) && OcrEscClose.hwnd = hwnd, "2：OCR 窗在后台时登记信息仍在（不是没登记）")
    EditorHwnd := dummy.Hwnd     ; 让「编辑会话」分支可达（下游分流两条路都架好）

    ; ---- 2a) 直调 · 变种 A：选区取消仍在册（上一步设的哨兵）----
    cancelHit := false
    editorEscCloseHit := false
    EditorEscDispatch()
    Sleep 200
    Check(WinExist("ahk_id " hwnd) = hwnd, "2a：非活动窗口不关窗 —— OCR 窗仍在（实际 WinExist="
        . WinExist("ahk_id " hwnd) "，期望 " hwnd "）")
    Check(!cancelHit, "2a：非活动时 Esc 被吞掉，不落到选区取消分支（哨兵=" cancelHit "）")

    ; ---- 2c) 直调 · 变种 B：生产状态（ScreenshotEscCancel := 0，OcrRun 在结果窗期间如此）----
    ScreenshotEscCancel := 0
    editorEscCloseHit := false
    EditorEscDispatch()
    Sleep 200
    Check(WinExist("ahk_id " hwnd) = hwnd, "2c：非活动窗口不关窗 —— OCR 窗仍在（实际 WinExist="
        . WinExist("ahk_id " hwnd) "）")
    Check(!editorEscCloseHit, "2c：非活动时 Esc 被吞掉，不拆编辑会话（EditorEscClose 未被调用，哨兵="
        . editorEscCloseHit "）")

    ; ---- 2b) 真按键版：Alt-Tab 之后真按一次 Esc（走热键线程，不是直调）----
    ; SendLevel 1 的理由同 1b：0 级合成输入不会触发 0 级热键；提到 1 才等价于用户真按。
    ; 键落到前台窗口（dummy），钩子先看到它 → 热键线程 → 0 号分支 → 非活动 → 吞掉。
    ; 保持 2c 的生产状态（选区取消置 0、EditorHwnd 在册），断言同上。
    editorEscCloseHit := false
    SendLevel 1
    Send "{Escape}"
    SendLevel 0
    Sleep 400
    Check(WinExist("ahk_id " hwnd) = hwnd, "2b：Alt-Tab 后真按 Esc，OCR 窗仍在（不会被隔空关掉）")
    Check(!editorEscCloseHit, "2b：真按键被 0 号分支吞掉，未拆编辑会话（EditorEscClose 未被调用）")

    ; 切回 OCR 窗 → 这时才该被关（生产状态不变）
    WinActivate("ahk_id " hwnd)
    Sleep 250
    Check(WinActive("ahk_id " hwnd) = hwnd, "2 前置：OCR 窗已回到前台")
    editorEscCloseHit := false
    EditorEscDispatch()
    Sleep 200
    Check(WinExist("ahk_id " hwnd) = 0, "2：回到前台后 Esc 关闭 OCR 窗（实际 WinExist="
        . WinExist("ahk_id " hwnd) "）")
    Check(!editorEscCloseHit, "2：关闭来自 0 号分支 —— 未拆编辑会话")
    try dummy.Destroy()
    EditorHwnd := 0      ; dummy 已销毁，别把悬空 hwnd 留给后续用例（WinExist 会假命中 0 以外的值）
}

; ---- 3) 无热键通道：Esc 直达窗口，靠 Gui 自己的 Escape 事件 ----
Step3NoHook() {
    hwnd := WaitWindow("识别结果", 2500)
    if !hwnd {
        Check(false, "3：结果窗已出现（按标题找到 hwnd）")
        ForceCloseResult()
        return
    }
    Check(WinActive("ahk_id " hwnd) = hwnd, "3 前置：结果窗是活动窗口")
    Check(!EscNeeded(), "3 前置：此刻没有 Esc 热键（无人注册，键直达窗口，无钩子吞键）")
    ; 焦点在 Edit 上（OcrShowResult 里 try ed.Focus()），走真实按键路径
    Send "{Escape}"
    Sleep 350
    if WinExist("ahk_id " hwnd) {
        ; 回退：把 Esc 的 WM_KEYDOWN 直接投给 Gui 窗口本身。
        ; Send 的键落在 Edit 子控件上时不会向上转发给父窗口，而 Gui 的 Escape 事件由
        ; Gui 自己的窗口过程判定 —— 直投仍能证明「Escape 事件链还在」，只是键路由不同。
        Info("3：Send {Esc} 未关窗（键落在 Edit 子控件上），改用 PostMessage WM_KEYDOWN 直投 Gui 验证事件链")
        DllCall("PostMessage", "ptr", hwnd, "uint", 0x0100, "ptr", 0x1B, "ptr", 0)
        Sleep 350
    }
    Check(WinExist("ahk_id " hwnd) = 0
        , "3：无热键时结果窗自己的 Escape 事件仍能关窗（g.OnEvent「Escape」未被删）")
    if WinExist("ahk_id " hwnd)
        ForceCloseResult()
}

; ---- 4) 提示窗 OcrMessage 同样受控 ----
Step4Message() {
    global OcrEscClose
    hwnd := WaitWindow("文字识别", 2500)
    if !hwnd {
        Check(false, "4：提示窗已出现（按标题找到 hwnd）")
        ForceCloseMessage()
        return
    }
    registered := IsObject(OcrEscClose) ? OcrEscClose.hwnd : -1
    Check(registered = hwnd, "4：提示窗也登记了 OcrEscClose（登记 " registered " / 窗口 " hwnd "）")
    Check(WinActive("ahk_id " hwnd) = hwnd, "4 前置：提示窗是活动窗口")
    EditorEscDispatch()
    Check(WinExist("ahk_id " hwnd) = 0, "4：Esc 关闭提示窗（实际 WinExist=" WinExist("ahk_id " hwnd) "）")
}

; ---- 5) 复制通道：非 Esc 出口也必须清空登记 ----
Step5Copy() {
    hwnd := WaitWindow("识别结果", 2500)
    if !hwnd {
        Check(false, "5：结果窗已出现（按标题找到 hwnd）")
        ForceCloseResult()
        return
    }
    btn := FindButton(hwnd, "复制并关闭")
    Check(btn != 0, "5：「复制并关闭」按钮找得到（hwnd=" btn "）")
    ClickCtrl(btn)
}

; ==================================================================
; 主流程
; ==================================================================
anchor := { l: 200, t: 200, r: 600, b: 400 }
Info("A_ScreenDPI=" A_ScreenDPI " 锚点缩放比 s=" OcrDpiScaleAt(anchor)
    "（窗口几何随 DPI 变化，断言不涉及尺寸，仅供判读）")

clipBak := ""
clipSaved := false
try {
    clipBak := A_Clipboard
    clipSaved := true
}

; ---------------- 初始状态 ----------------
Check(OcrEscClose = 0, "初始：OcrEscClose = 0（无窗口占用）")
Check(!EscNeeded(), "初始：Esc 热键未在册（EscNeed=0）")

; ---------------- 1) 主路径 ----------------
; 模拟编辑窗打开：EscNeed=1、Esc 热键 On（这正是 bug 现场的状态）
EscRegister()
ScreenshotEscCancel := CancelSentinel
cancelHit := false
editorEscCloseHit := false
Check(EscNeeded() && EscNeed = 1, "1 前置：EscRegister 后热键在册（EscNeed=" EscNeed "）")

SetTimer Step1Main, -700
SetTimer ForceCloseResult, -3500
OcrShowResult("测试文本", anchor, "system", "")
SetTimer ForceCloseResult, 0
Sleep 120
Check(OcrEscClose = 0, "1：OcrShowResult 返回后 OcrEscClose 归零（finally 清空，实际 "
    . (IsObject(OcrEscClose) ? "{hwnd:" OcrEscClose.hwnd "}" : String(OcrEscClose)) "）")
Check(!cancelHit, "1：主线程复核 —— 选区取消哨兵全程未被调用")
Check(!editorEscCloseHit, "1：编辑会话未被关闭（EditorEscClose 未被调用：用户报的症状正是它被调了）")
Check(EscNeeded() && EscNeed = 1, "1：Esc 热键计数未被动过（EscNeed=" EscNeed "，期望 1）")
Check(WinExist("识别结果") = 0, "1：收尾 —— 结果窗不留残影")

; ---------------- 1b) 真按键链路（诊断，不计失败）----------------
SetTimer Step1bRealKey, -700
SetTimer ForceCloseResult, -3500
OcrShowResult("真按键链路", anchor, "system", "")
SetTimer ForceCloseResult, 0
Sleep 120
Check(OcrEscClose = 0, "1b：真按键链路返回后 OcrEscClose 也归零")
Diag("真按键 → Esc 热键 → 0 号分支关窗（期望关窗且不误伤选区取消），实测：关窗="
    . realKeyClosed " 哨兵=" realKeyCancelHit, realKeyClosed && !realKeyCancelHit)

; ---------------- 2) 非活动窗口：Esc 被 0 号分支吞掉（含 2a/2c 直调探针 + 2b 真按键）----------------
; 前置：ScreenshotEscCancel 仍是 1) 设的选区取消哨兵（2a 用），Step2Inactive 里会把
; EditorHwnd 指向 dummy、并在 2c 起把 ScreenshotEscCancel 置 0（生产状态）——
; 下游两条分流都被真正架起来过，任一条被走到都有断言抓。
cancelHit := false
editorEscCloseHit := false
SetTimer Step2Inactive, -700
SetTimer ForceCloseResult, -6000
OcrShowResult("非活动窗口测试", anchor, "system", "")
SetTimer ForceCloseResult, 0
Sleep 120
Check(OcrEscClose = 0, "2：返回后 OcrEscClose 归零")
Check(WinExist("识别结果") = 0, "2：收尾 —— 结果窗不留残影")
Check(EditorHwnd = 0, "2：收尾 —— EditorHwnd 已还原为 0（不把 dummy 的悬空 hwnd 留给后续组）")
ScreenshotEscCancel := 0        ; 2 之后不再需要哨兵，还原成「无截图会话」

; ---------------- 3) 无热键通道 ----------------
EscUnregister()
Check(!EscNeeded() && EscNeed = 0, "3 前置：EscUnregister 后热键注销（EscNeed=" EscNeed "）")
SetTimer Step3NoHook, -700
SetTimer ForceCloseResult, -4500
OcrShowResult("无热键通道", anchor, "system", "")
SetTimer ForceCloseResult, 0
Sleep 120
Check(OcrEscClose = 0, "3：返回后 OcrEscClose 归零")

; ---------------- 4) 提示窗 OcrMessage ----------------
EscRegister()                   ; 提示窗同样开在编辑会话里（识别失败就是这条）
SetTimer Step4Message, -700
SetTimer ForceCloseMessage, -3500
OcrMessage("没有识别到文字。", anchor)
SetTimer ForceCloseMessage, 0
Sleep 120
Check(OcrEscClose = 0, "4：返回后 OcrEscClose 归零")
Check(WinExist("文字识别") = 0, "4：收尾 —— 提示窗不留残影")

; ---------------- 5) 复制通道回归 ----------------
SetTimer Step5Copy, -700
SetTimer ForceCloseResult, -4000
OcrShowResult("复制内容 ABC", anchor, "system", "")
SetTimer ForceCloseResult, 0
Sleep 150
Check(WinExist("识别结果") = 0, "5：点「复制并关闭」后结果窗已关闭")
Check(OcrEscClose = 0, "5：非 Esc 出口（复制并关闭）也清空了登记 —— finally 覆盖所有退出路径")
clipText := ""
try clipText := A_Clipboard
Check(StrReplace(clipText, "`r`n", "`n") = "复制内容 ABC"
    , "5：剪贴板内容正确（实际 [" StrReplace(clipText, "`r`n", "<CRLF>") "]）")

; ---------------- 收尾：热键计数必须还原 ----------------
; 聚合运行器是逐个 Run 独立进程（test\run_gui_tests.ahk 的 RunOne），残留不会串味；
; 但单跑/嵌套运行时仍要还干净：EscNeed 是编辑/钉屏共享的引用计数，多留一格会让
; 后续会话的 Hotkey "Esc" 永远关不掉。
while EscNeeded()
    EscUnregister()
Check(!EscNeeded() && EscNeed = 0, "收尾：Esc 热键计数归零、热键已 Off（EscNeed=" EscNeed "）")
Check(WinExist("识别结果") = 0 && WinExist("文字识别") = 0, "收尾：不应残留任何被测窗口")
Check(OcrEscClose = 0, "收尾：OcrEscClose 保持 0")

if clipSaved
    try A_Clipboard := clipBak

FileAppend "DONE failCount=" failCount "`n", resultFile
; 回显结果到 stdout（重定向/CI 可见）。
; 结果文件**保留**（不删）：沙箱引导脚本靠 %TEMP%\_tmp_*.txt 收集逐条明细，
; 删掉就只能看到聚合器的 exit code —— 这正是 test\Ocr\test_ocr_result_layout.ahk 的做法。
try FileAppend FileRead(resultFile), "*"
TryCopyOut()
ExitApp(failCount ? 1 : 0)

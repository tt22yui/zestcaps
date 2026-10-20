; ==================================================================
; 剪贴板历史列表 GUI 回归测试
; 覆盖范围（此前无任何测试触及剪贴板运行期路径）：
;   - InitClipboardHistory 启动链路（载入落盘 + 注册监听）不抛异常
;   - 浮窗渲染：空历史占位、每行 4 个控件（行背景 + 置顶 + 纯文本 + 编辑）
;   - 行内 Tag 定位：行号 -> 行背景文字（验证「显示行号 == 存储下标」的不变式）
;   - 行内序号前缀、按像素宽度截断的长文本预览（不是按字符数）
;   - 置顶 / 取消置顶、编辑态（实时保存、底部「返回 / 粘贴」、Esc 返回、Ctrl+Enter 粘贴）、
;     清空后**离开编辑态**才删除、按对象引用改写（行号漂移保护）、行号失效保护
;   - 键盘选中模型：↑ ↓ PgUp PgDn Home End 移动「选中项」本身（不是在滚动视图），
;     且选中项恒落在可见窗口内；滚轮只滚动视图并把选中项带到边界
;   - 置顶重排的滑动过渡（点击路径）：补间期间不瞬移换序，落定后重挂新顺序并把控件归回规范行位
;   - 行内三个按钮与整行的「真实 Click 事件链路」（回归：Click 回调误写成 ByRef 形参）
;   - 失焦自动关闭：列表态与编辑态一样关（内容改过也关），但必须区分「焦点在浮窗内部迁移」
;     （回归：一进编辑态就自杀）；编辑态的真实失焦走控件的 LoseFocus 事件、真实失去激活走
;     顶层窗口的 WA_INACTIVE（回归：点了别处、编辑页不关）
;   - 空闲自动关闭（防假死兜底）：到点会关、有交互不关；编辑态同样按空闲关（内容实时落库，
;     关掉不丢），清空后的删除推迟到这一刻收尾
;   - 浮窗落位：落在输入法指示器的位置、开启期间抑制指示器（关掉恢复）、不越出工作区
;     （回归：物理/逻辑像素混用）
;   - 保留时间：打开浮窗时清理超期的普通项，置顶项永久保留；「不限」不清理
;   - 落盘往返：含制表符/换行/反斜杠的文本经 写盘 -> 读回 完全一致
; 带看门狗（20 秒强制退出），结果写入 %TEMP%\_tmp_clip_list_gui.txt
; 注意：浮窗「失焦即关闭」是设计行为，测试环境焦点会漂移，
;   故每组断言前统一调 EnsureOpen() 重开，避免假失败
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

resultFile := A_Temp "\_tmp_clip_list_gui.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false             ; 屏蔽日志写入，避免污染正式日志
#Include "..\..\src\DebugLog\DebugLog.ahk"
; 指示器模块也一并加载：浮窗落点用的正是指示器的偏移量（IND_OFFSET_*），且浮窗期间要抑制
; 指示器 —— 直接断言真实的抑制计数，比在测试里自搭回调桩更接近实际链路。
; IndicatorEnabled := false：不启动跟随定时器，也就不需要真的跑 IME 检测（IME.ahk 仍按
; Main.ahk 的顺序一并加载，否则 Indicator.ahk 里对它的调用会被 #Warn 报成 UseUnsetLocal）
IndicatorEnabled := false
#Include "..\..\src\Indicator\IME.ahk"
#Include "..\..\src\Indicator\Indicator.ahk"
#Include "..\..\src\Clipboard\Clipboard.ahk"

; 落盘重定向到临时目录：绝不读写开发机上真实的 src\Data\clipboard.txt
; （CLIP_STORE_DIR 指向已存在的 %TEMP%，ClipStoreSave 就不会新建目录）
CLIP_STORE_DIR  := A_Temp
CLIP_STORE_FILE := A_Temp "\zestcaps_test_clip_list.txt"
try FileDelete(CLIP_STORE_FILE)

; 运行期异常兜底：#ErrorStdOut 只覆盖「加载期」，运行期抛错会弹模态错误框把脚本卡死，
; 表现出来只有看门狗超时，看不出真实原因。这里统一落盘后非零退出。
OnError ClipTestOnError
ClipTestOnError(thrown, mode) {
    global resultFile
    try {
        what := thrown.What
    } catch {
        what := "?"
    }
    try {
        FileAppend "ERROR " thrown.Message " @ " what " (line=" thrown.Line ", file=" thrown.File ", mode=" mode ")`n", resultFile
    }
    try FileAppend "ERROR " thrown.Message " @ " what " (line=" thrown.Line ", file=" thrown.File ", mode=" mode ")`n", "*"   ; 同步回显到 stdout
    ExitApp 1
}

; 看门狗：20 秒强制退出，防止浮窗残留 / 卡死打扰用户
SetTimer Watchdog, -20000
Watchdog() {
    global resultFile
    try {
        FileAppend "TIMEOUT 看门狗触发`n", resultFile
        try FileAppend "TIMEOUT 看门狗触发`n", "*"   ; 同步回显到 stdout，聚合器/CI 才能看到超时原因
    }
    ExitApp 1   ; 超时按失败计（非零退出，聚合器 / CI 可见）
}

failCount := 0
; 每条结果带序号：聚合器只回显 FAIL/ERROR 行，序号便于定位是第几条断言出的问题
; （中文标签在部分控制台编码下会显示成乱码，序号不受影响）
checkNo := 0
Check(cond, label) {
    global failCount, resultFile, checkNo
    checkNo++
    if cond
        FileAppend "PASS #" checkNo " " label "`n", resultFile
    else {
        FileAppend "FAIL #" checkNo " " label "`n", resultFile
        failCount++
    }
}

; 确保浮窗处于打开态，返回窗口 hwnd（0 = 打开失败）
; 打开后注销「失焦自动关闭」的两条钩子：本测试进程没有前台窗口，浮窗会被毫秒级回收，
; 后续断言会随机失败。该行为本身在最后一节确定性验证（真实激活转移 + 投递消息两条路）。
EnsureOpen() {
    global ClipGui
    if !ClipGui {
        ClipListOpen()
        MuteFocusClose()          ; 仅测试期注销
    }
    return ClipGui ? ClipGui.Hwnd : 0
}

; 「失焦即关」有三条路，测试里要成对摘除 / 接回：
;   · 0x0008 WM_KILLFOCUS（焦点在浮窗窗口本身时）
;   · 0x0006 WM_ACTIVATE(WA_INACTIVE)（顶层窗口一律收到，与焦点在哪个子控件无关）
;   · Edit 控件的 LoseFocus 事件（编辑态焦点在子 Edit 上时的**真实**失焦路径，见 ListUI\Events.ahk ClipEditOnLoseFocus）
; 只摘前两条的话，环境里焦点偶发漂移仍会让第三条把浮窗关掉 —— 编辑态断言跑到一半
;   ClipEditBtnBack 变 0、浮窗消失，表现为随机假失败（沙箱里真机光标/桌面更容易触发）。
;   ⚠️ 第三条挂在**每次 ClipListOpen 新建的 Edit 控件**上，摘掉后任何一次 ClipListOpen 都会重新登记，
;     故 MuteFocusClose 必须在 ClipListOpen 之后调用（EnsureOpen 正是这个顺序）。
MuteFocusClose() {
    global ClipEditBox
    OnMessage(0x0008, ClipListOnLostFocus, 0)
    OnMessage(0x0006, ClipListOnActivate, 0)
    if ClipEditBox
        ClipEditBox.OnEvent("LoseFocus", ClipEditOnLoseFocus, 0)
}
RestoreFocusClose() {
    global ClipEditBox
    OnMessage(0x0008, ClipListOnLostFocus)
    OnMessage(0x0006, ClipListOnActivate)
    if ClipEditBox
        ClipEditBox.OnEvent("LoseFocus", ClipEditOnLoseFocus)
}

; 取浮窗的全部控件对象：AHK v2 的 Gui 对象没有 GetControls()，
; 需用 WinGetControlsHwnd 取子控件 hwnd 再经 GuiCtrlFromHwnd 还原
; （与 test\Settings\test_settings_gui.ahk 的 FindCtrlByText 同一范式）
GuiControls(g) {
    arr := []
    for h in WinGetControlsHwnd("ahk_id " g.Hwnd) {
        c := ""
        try c := GuiCtrlFromHwnd(h)
        if IsObject(c)
            arr.Push(c)
    }
    return arr
}

; 只数「可见」控件：浮窗用的是控件池，隐藏的槽位仍在窗口里，不该计入
; （AHK v2 无法销毁控件，故按 Visible 判定当前实际渲染出的内容）
; 排除 1px 外框（ClipFrame 的四根装饰线，始终可见，不属于内容控件池）
CountVisible(g) {
    global ClipFrame
    frame := Map()
    if IsSet(ClipFrame) && IsObject(ClipFrame)
        for c in ClipFrame
            try frame[c.Hwnd] := true
    n := 0
    for c in GuiControls(g) {
        try {
            if c.Visible && !frame.Has(c.Hwnd)
                n++
        }
    }
    return n
}

; 取某行「行背景」控件的原始文字（含行首序号，如 "  1. 第三条"）
; 行背景文字最长（序号 + 预览），三个按钮只有单字符图标，据此识别行背景
RowRawText(g, rowNo) {
    for c in GuiControls(g) {
        try {
            if c.Visible && c.Tag = rowNo && StrLen(c.Text) > 1
                return c.Text
        }
    }
    return ""
}

; 取某行行背景的预览正文：剥掉行首序号前缀，便于与条目正文直接比对
RowLabel(g, rowNo) {
    return RegExReplace(RowRawText(g, rowNo), "^\s*\d+\.\s", "")
}

; 统计某行可见且带该 Tag 的控件数（每行应为 4 个：行背景 + 三个按钮）
RowCtrlCount(g, rowNo) {
    n := 0
    for c in GuiControls(g) {
        try {
            if c.Visible && c.Tag = rowNo
                n++
        }
    }
    return n
}

; 构造 WM_MOUSEWHEEL 的 wParam：低位按键状态(0) + 高 16 位有符号增量
; 无符号 32 位形式，与真实消息一致（例如向下滚一格 = 0xFF880000）
WheelParam(delta) {
    return ((delta & 0xFFFF) << 16) & 0xFFFFFFFF
}

; 用真实鼠标消息点击控件，走 Gui 的 Click 事件链路
; （ControlClick 对静态控件报「Target control not found」，故直接投递鼠标消息。
;   AHK 对控件通知的派发不在 SendMessage 内同步完成，返回后要让消息循环跑一拍）
ClickCtrl(h) {
    lp := 6 | (6 << 16)
    DllCall("SendMessage", "ptr", h, "uint", 0x0201, "uptr", 0x0001, "ptr", lp)   ; WM_LBUTTONDOWN
    DllCall("SendMessage", "ptr", h, "uint", 0x0202, "uptr", 0x0000, "ptr", lp)   ; WM_LBUTTONUP
    Sleep 150
}

; 命中窗口的进程名：用来区分「浮窗自己的控件」与「第三方窗口压在浮窗上」
HitProcName(hwnd) {
    if !hwnd
        return "(空)"
    try
        return WinGetProcessName("ahk_id " hwnd)
    catch
        return "(未知)"
}

; 模拟光标移到某控件上：WM_MOUSEMOVE 必须 PostMessage（走消息队列）才会被 OnMessage 拦到。
; ⚠️ 每次调用都摘掉 0x2A3（WM_MOUSELEAVE），并且**不再接回**：产品在 WM_MOUSEMOVE 里会顺手
;   预约「移出通知」，而合成消息时真实光标并不在控件上 —— 系统对这种窗口会**立刻**补发一条
;   真实 MOUSELEAVE（本机实测：同一 tick 内到达，且没有「睡 N 毫秒就一定能排空」的保证）。
;   注册着它时，「点亮」类断言会被这条消息随机清掉（第一版就是这么随机挂的）。摘掉后无人处理
;   这条消息，「点亮」稳定；「移出清除」改用 LeaveCtrl 直接调回调。
HoverTipAt(hwnd) {
    OnMessage(0x2A3, ClipListOnMouseLeave, 0)
    DllCall("PostMessage", "ptr", hwnd, "uint", 0x200, "uptr", 0, "ptr", (4 | (4 << 16)))
    Sleep 120
}

; 模拟光标移出某控件 / 整个浮窗（清行悬停 + 清编辑态按钮高亮）。
; 直接调回调、不投递 0x2A3：注册态下真实 MOUSELEAVE 会插进来，「旧行的 LEAVE 不该清新行」
;   这类顺序断言就变成掷骰子（理由详见 HoverTipAt）。0x2A3 → 回调这条消息链由本节末尾
;   单独投递一条 WM_MOUSELEAVE 覆盖，不靠这里的合成调用。
LeaveCtrl(hwnd) {
    ClipListOnMouseLeave(0, 0, 0, hwnd)
    Sleep 40
}

; 推进「悬停提示计时」到点：提示现在是延迟显示的（ClipTooltipSync 只负责重新计时，ClipTipShow
;   到点才真正弹出），所以发一条 WM_MOUSEMOVE 只等于「刚移过来」。测试里直接触发那次计时回调，
;   不依赖真实等待 CLIP_TOOLTIP_DELAY_MS。
TipDwell() {
    ClipTipShow()
    Sleep 20
}

; 控件在屏幕上的矩形（像素）
CtrlRect(hwnd) {
    r := Buffer(16)
    DllCall("GetWindowRect", "ptr", hwnd, "ptr", r)
    return {x: NumGet(r, 0, "int"), y: NumGet(r, 4, "int")
        , w: NumGet(r, 8, "int") - NumGet(r, 0, "int"), h: NumGet(r, 12, "int") - NumGet(r, 4, "int")}
}

; 控件相对浮窗左上角的 y（物理像素）：断言行控件是否回到规范行位用
CtrlRelY(ctrl) {
    global ClipGui
    return CtrlRect(ctrl.Hwnd).y - CtrlRect(ClipGui.Hwnd).y
}

; 窗口宽 - 客户区宽（非客户区宽度）。系统滚动条占的就是这块：显示时 = SM_CXVSCROLL（实测 21），
;   隐藏时 = 0（输入框是 -E0x200 的平板，没有边框）。用它判「滚动条此刻是否真的显示着」，
;   比看样式位准确 —— WS_VSCROLL 一直挂在样式上（见 ClipEditScrollbarSync 的说明）
NonClientW(hwnd) {
    cli := Buffer(16)
    DllCall("GetClientRect", "ptr", hwnd, "ptr", cli)
    return CtrlRect(hwnd).w - NumGet(cli, 8, "int")
}

; 分层窗口当前的 alpha（0~255）；未分层（即完全不透明）返回 255。
; 断言「过渡收尾不残留半透明」用：WinSetTransparent 会把窗口变成分层窗口，收尾必须
;   WinSetTransparent "Off" 恢复；只看 WS_EX_LAYERED 样式位不够（分层但 alpha=255 也正常）。
WinAlpha(hwnd) {
    static WS_EX_LAYERED := 0x00080000
    ex := DllCall("GetWindowLongPtr", "ptr", hwnd, "int", -20, "ptr")
    if !(ex & WS_EX_LAYERED)
        return 255
    key := 0, alpha := 0, flags := 0
    if !DllCall("GetLayeredWindowAttributes", "ptr", hwnd, "uint*", &key, "uint*", &alpha, "uint*", &flags)
        return 255
    return alpha
}

; 两矩形是否相交（相切不算相交）
RectsIntersect(a, b) {
    return !(a.x + a.w <= b.x || b.x + b.w <= a.x || a.y + a.h <= b.y || b.y + b.h <= a.y)
}

; 把浮窗显式摆到「真实光标所在半屏的反方向」那一角。
; 悬停断言只验证「消息 → 行」的映射，但浮窗若正好落在**真实光标身下**，系统会给它补发
; 真实的 WM_MOUSEMOVE（鼠标没动、窗口挪过来了），悬停行会被真实光标覆盖成别的值 ——
; 表现为偶发失败。落位规则本来就会把浮窗夹到目标角，故取对角的角点当定位点即可，
; 天然与真实光标分开（浮窗尺寸远小于半个工作区）。
ParkPopupAwayFromCursor() {
    cp := Buffer(8)
    DllCall("GetCursorPos", "ptr", cp)
    cx := NumGet(cp, 0, "int"), cy := NumGet(cp, 4, "int")
    MonitorGetWorkArea(MonitorIndexAt(cx, cy), &wl, &wt, &wr, &wb)
    ; 角点取「工作区内侧 ±1」：越出工作区的坐标会落到别的显示器上，MonitorIndexAt 就选错屏了
    px := (cx < (wl + wr) // 2) ? wr - 1 : wl + 1
    py := (cy < (wt + wb) // 2) ? wb - 1 : wt + 1
    ClipListPosition(px, py)
    Sleep 80
}

; 控件中心点上「实际会收到鼠标消息」的窗口：WindowFromPoint 与真实鼠标路由同一套命中测试
; （会跳过对命中测试透明的窗口）。屏幕坐标为负（显示器在左/上方）时无法打包成 POINT，
; 返回 -1 表示本机无法判定，调用方按「跳过」处理。
HitUnder(hwnd) {
    r := CtrlRect(hwnd)
    x := r.x + r.w // 2
    y := r.y + r.h // 2
    if (x < 0 || y < 0)
        return -1
    return DllCall("WindowFromPoint", "int64", (y << 32) | (x & 0xFFFFFFFF), "ptr")
}

; 统计落盘文件里能解析成合法记录的行数（坏行会被 ClipParseRecord 拒绝）
CountParsableLines(path) {
    n := 0
    content := ""
    try {
        content := FileRead(path, "UTF-8")
    } catch {
        return 0
    }
    for line in StrSplit(content, "`n") {
        line := StrReplace(line, "`r")
        if line = ""
            continue
        p := false
        t := ""
        if ClipParseRecord(line, &p, &t)
            n++
    }
    return n
}

; 一段文字按某控件自己的字体渲染出来有多宽（物理像素）
; 静态控件放不下就是**静默裁掉**，代码里没有任何痕迹 —— 宽 320 的操作条里必须真量一次
TextWidthPx(text, ctrlHwnd) {
    hdc := DllCall("GetDC", "ptr", ctrlHwnd, "ptr")
    hFont := SendMessage(0x0031, 0, 0, ctrlHwnd)          ; WM_GETFONT
    old := hFont ? DllCall("SelectObject", "ptr", hdc, "ptr", hFont, "ptr") : 0
    sz := Buffer(8, 0)
    DllCall("GetTextExtentPoint32", "ptr", hdc, "str", text, "int", StrLen(text), "ptr", sz)
    if old
        DllCall("SelectObject", "ptr", hdc, "ptr", old)
    DllCall("ReleaseDC", "ptr", ctrlHwnd, "ptr", hdc)
    return NumGet(sz, 0, "int")
}

RunChecks() {
    global ClipItems, ClipGui, ClipScroll, ClipSel, ClipEditing, ClipEditBox, ClipListLimit, ClipKeepDays, ClipRows, ClipHoverRow
    global ClipReorder
    global ClipEditBtnBack, ClipEditBtnPaste, ClipPrevHwnd, ClipSelfWriteText, ClipBuilt
    global ClipEditHead, ClipEditCount, ClipHoverTip, ClipTooltips
    global IndicatorCaptureSuppress, IndicatorCaptureSuppressCount
    global ClipAnchorX, ClipAnchorY
    global CLIP_IDLE_MS, ClipIdleSince

    ; 本套断言大量是「直接调函数」而非产生真实交互，浮窗会长时间处于「无交互」状态 —— 先把空闲
    ; 超时设成「关闭」（≤0 即关闭该功能，见 ClipArmIdleTimer），否则中途被它关掉会变成随机假失败。
    ; 该行为在最后一节用自己的小节确定性验证。
    CLIP_IDLE_MS := 0

    ; ---------------- 启动链路 ----------------
    InitClipboardHistory()
    ; 注册链路验完就注销剪贴板监听：监听是「80ms 防抖后异步入库」，而本机**别的进程也会往
    ;   剪贴板写**（实测抓到「VIU_WakeUp_Flag」这类对方内部标记字串，几分钟一次）—— 一旦落在
    ;   断言中途就会凭空多出一条历史，把后面的条数 / 行号 / 滚动上界断言整片打挂（随机假失败）。
    ;   与 MuteFocusClose、CLIP_IDLE_MS := 0 同策略：把**环境驱动**的行为在测试期摘掉，
    ;   只留「直接调函数」这条确定路径（外部采集本身不在本套覆盖范围内）。
    ;   不摘的话，连「干净树 + 不碰剪贴板」都会随机挂：同一断言（滚动到底应停在 20）曾在本地复现。
    OnClipboardChange(ClipOnClipboardChange, 0)
    Check(ClipItemCount() = 0, "初始历史为空")

    ; ---------------- 空历史渲染 ----------------
    h := EnsureOpen()
    Check(h != 0, "浮窗已创建")
    Check(CountVisible(ClipGui) = 1, "空历史应只显示 1 个占位控件，实际 " CountVisible(ClipGui))
    Check(GuiControls(ClipGui).Length > 40, "控件池应一次性建好，实际 " GuiControls(ClipGui).Length)

    ; ---------------- 新增与显示顺序 ----------------
    ClipAdd("第一条", false)
    ClipAdd("第二条", false)
    ClipAdd("第三条", false)
    Check(ClipItemCount() = 3, "应新增 3 条")
    EnsureOpen()
    Check(CountVisible(ClipGui) = 3 * 4, "3 行应显示 12 个控件，实际 " CountVisible(ClipGui))
    Check(RowCtrlCount(ClipGui, 2) = 4, "第 2 行应有 4 个控件")
    Check(RowLabel(ClipGui, 1) = "第三条", "第 1 行应是最新一条，实际 [" RowLabel(ClipGui, 1) "]")
    Check(RowLabel(ClipGui, 3) = "第一条", "第 3 行应是最旧一条，实际 [" RowLabel(ClipGui, 3) "]")
    Check(RowRawText(ClipGui, 1) = "  1. 第三条", "第 1 行应带序号前缀，实际 [" RowRawText(ClipGui, 1) "]")
    Check(RowRawText(ClipGui, 10) = "", "只有 3 条时第 10 行不应渲染")
    Check(ClipSel = 1, "打开时默认选中第 1 行（最新一条），实际 " ClipSel)

    ; 控件池不随条目增减而变（AHK v2 无法销毁控件，靠 Visible 复用）
    poolSize := GuiControls(ClipGui).Length

    ; ---------------- 置顶 / 取消置顶 ----------------
    ClipTogglePinByDisplay(3)
    Check(ClipIsPinnedByDisplay(1), "置顶第 3 行后它应排到第 1 位并处于置顶态")
    Check(ClipGetTextByDisplay(1) = "第一条", "置顶项应排到最前，实际 [" ClipGetTextByDisplay(1) "]")
    Check(ClipItemCount() = 3, "置顶不应改变条数")
    ClipTogglePinByDisplay(1)
    Check(!ClipIsPinnedByDisplay(3), "再次点击应取消置顶")
    Check(ClipGetTextByDisplay(1) = "第三条", "取消置顶后应回到按新→旧排序")

    ; ---------------- 置顶重排：滑动过渡（点击路径）----------------
    ; 需求：点置顶后条目不再瞬移到最上面。点击走 ClipPinToggleAnimated —— 先起「滑动补间」、
    ;   内容暂不重排（屏幕上仍是旧顺序，避免瞬移），落定（ClipReorderSettle）后才统一重挂
    ;   序号 / 图钉态 / 配色。补间是异步逐帧（SetTimer），测试里**手工推进帧**（直接调
    ;   ClipReorderTick）去掉时序依赖，与编辑态过渡测试「显式收尾」同一策略。
    Check(RowRawText(ClipGui, 3) = "  3. 第一条", "前置：第 3 行应为第一条，实际 [" RowRawText(ClipGui, 3) "]")
    y3Before := CtrlRelY(ClipRows[3].bg)
    ClipPinToggleAnimated(3)                    ; 点击置顶第 3 行（第一条）
    Check(IsObject(ClipReorder), "点击置顶应起滑动补间")
    Check(RowRawText(ClipGui, 3) = "  3. 第一条",
        "补间期间不应瞬移换序（屏幕上仍是旧顺序），实际 [" RowRawText(ClipGui, 3) "]")
    ; 缓动是 inOutQuad（缓入缓出）：首帧位移不足 1px（会被 Round 吃掉），故推几帧再看 —— 断言的是
    ; 「往上带了、又没到位」，不依赖具体曲线。
    Loop 3                                      ; 手工推帧（约 47ms 处，位移已明显）
        ClipReorderTick()
    y3Mid := CtrlRelY(ClipRows[3].bg)
    Check(y3Mid < y3Before, "补间应把置顶行往上带（前 " y3Before " 后 " y3Mid "）")
    Check(y3Mid > 0, "几帧后不应直接到位（应为中途态，实际 y=" y3Mid "）")
    Loop 40                                     ; 推进到结束（帧数 16；收尾后再调是空操作）
        ClipReorderTick()
    Check(ClipReorder = 0, "补间跑完应自行收尾")
    Check(ClipGetTextByDisplay(1) = "第一条" && ClipIsPinnedByDisplay(1), "收尾后置顶项应排到第 1 位")
    Check(RowRawText(ClipGui, 1) = "  1. 第一条", "收尾后第 1 行应重挂为新顺序，实际 [" RowRawText(ClipGui, 1) "]")
    ; 控件必须归回规范行位（否则后续渲染会把内容挂到半路的 y 上）：三行等距即已归位
    Check(CtrlRelY(ClipRows[2].bg) - CtrlRelY(ClipRows[1].bg)
        = CtrlRelY(ClipRows[3].bg) - CtrlRelY(ClipRows[2].bg),
        "收尾后各行应等距（控件已归位）")
    ClipTogglePinByDisplay(1)                   ; 还原：取消置顶，回到小节前的顺序
    Check(!ClipIsPinnedByDisplay(1) && ClipGetTextByDisplay(1) = "第三条", "还原后应回到按新→旧排序")

    ; ---------------- 编辑态：实时保存 + 「返回 / 粘贴」 ----------------
    EnsureOpen()
    ClipListEnterEdit(1)
    Check(ClipEditing, "应进入编辑态")
    Check(ClipEditBox.Visible, "编辑态应显示多行 Edit 控件")
    ; 编辑态下整窗切成：标题条（左说明 + 右字数）+ 输入卡片 + 底部操作条（提示 + 两个按钮）= 6 个可见控件
    ; 回归：早期底部只有一行 dim 文字「Ctrl+Enter 保存」，没有任何可点的入口，拿鼠标操作的用户
    ;   找不到「保存」；改成实时保存后底部只剩「返回 / 粘贴」两个按钮
    Check(CountVisible(ClipGui) = 6, "编辑态应只剩标题条 / 输入卡片 / 操作条，实际 " CountVisible(ClipGui))
    Check(ClipEditHead.Visible && ClipEditCount.Visible && ClipEditTip.Visible
        && ClipEditBtnBack.Visible && ClipEditBtnPaste.Visible,
        "编辑态应显示标题条与「返回 / 粘贴」按钮")
    Check(ClipEditHead.Text = "编辑 · 第 1 条", "标题条应写明正在编辑第几条，实际 [" ClipEditHead.Text "]")
    Check(ClipEditCount.Text = StrLen(ClipEditBox.Value) " 字",
        "标题条应显示实时字数，实际 [" ClipEditCount.Text "]")
    Check(ClipEditBtnBack.Text = "返回" && ClipEditBtnPaste.Text = "粘贴", "两个按钮都应带文字标签")
    ; 回归：输入框必须占满卡片高度。曾用 `r8` 指定高度，而 AHK 的 Edit 里 R 会**覆盖 H** ——
    ;   控件只按 8 行文字高（≈150 物理像素），窗口却按整块高，输入框下方留出一大片空白
    boxR := CtrlRect(ClipEditBox.Hwnd)
    boxHpx := CLIP_EDIT_BOX_H * A_ScreenDPI / 96
    Check(Abs(boxR.h - boxHpx) <= 3, "编辑框高度应为 CLIP_EDIT_BOX_H（实际 " boxR.h "，期望 " boxHpx "）")
    winR := CtrlRect(ClipGui.Hwnd)
    padPx := CLIP_EDIT_PAD * A_ScreenDPI / 96
    Check(Abs(boxR.x - winR.x - padPx) <= 2 && Abs((winR.x + winR.w) - (boxR.x + boxR.w) - padPx) <= 2,
        "输入卡片左右应各留 " padPx " 物理像素（左 " (boxR.x - winR.x) "／右 "
        ((winR.x + winR.w) - (boxR.x + boxR.w)) "）")
    headR := CtrlRect(ClipEditHead.Hwnd)
    countR := CtrlRect(ClipEditCount.Hwnd)
    tipR := CtrlRect(ClipEditTip.Hwnd)
    Check(Abs(headR.h - CLIP_EDIT_HEAD_H * A_ScreenDPI / 96) <= 2,
        "标题条高度应为 " CLIP_EDIT_HEAD_H " 逻辑像素（实际 " headR.h "）")
    Check(!RectsIntersect(headR, countR), "标题条左右两块不得重叠")
    Check(Abs(tipR.y - (boxR.y + boxR.h) - CLIP_EDIT_GAP * A_ScreenDPI / 96) <= 2,
        "输入卡片与操作条之间应留 CLIP_EDIT_GAP，实际 " (tipR.y - (boxR.y + boxR.h)))
    ; 输入卡片不要客户区边框（-E0x200）：本机实测它按经典（未主题化）样式绘制 —— 深色界面里
    ;   就是卡片外圈的一圈浅色边框
    boxExStyle := DllCall("GetWindowLongPtr", "ptr", ClipEditBox.Hwnd, "int", -20, "ptr")
    Check(!(boxExStyle & 0x00000200), "输入框不应带客户区边框（WS_EX_CLIENTEDGE）")
    ; 纵向滚动条：复用了系统滚动条，但**只在文本超出可视区时**显示，所以这里断言的是「短文本时不
    ;   显示」，而不是「没有滚动条」—— WS_VSCROLL 样式位是**有意保留**的：滚动条只显隐、不动
    ;   样式位，GetScrollInfo 才有真实行数、隐藏时客户区又会变宽回来（见 ClipEditScrollbarSync）
    ncShort := NonClientW(ClipEditBox.Hwnd)
    Check(ncShort = 0, "短文本（" StrLen(ClipEditBox.Value) " 字）不该显示滚动条："
        "非客户区宽应为 0，实际 " ncShort)
    ; 文本四周留白：EM_SETMARGINS（0xD3）只管左右，上下留不出来（首行顶在卡片上缘），得靠
    ;   EM_SETRECT（0xB3）设「排版矩形」。⚠️ 该矩形的坐标**不随 A_ScreenDPI 缩放**：本进程 DPI 感知，
    ;   Add(...) 的 w/h 由 AHK 按 A_ScreenDPI/96 放大，而消息里的坐标就是物理像素 —— 断言同口径换算
    fmtR := Buffer(16)
    SendMessage(0x00B2, 0, fmtR.Ptr, ClipEditBox)
    cliR := Buffer(16)
    DllCall("GetClientRect", "ptr", ClipEditBox.Hwnd, "ptr", cliR)
    padXPx := Round(CLIP_TEXT_PAD_X * A_ScreenDPI / 96)
    padYPx := Round(CLIP_TEXT_PAD_Y * A_ScreenDPI / 96)
    Check(NumGet(fmtR, 0, "int") = padXPx && NumGet(fmtR, 4, "int") = padYPx
        && NumGet(fmtR, 8, "int") = NumGet(cliR, 8, "int") - padXPx
        && NumGet(fmtR, 12, "int") = NumGet(cliR, 12, "int") - padYPx,
        "输入框排版矩形应四周留白 " padXPx "/" padYPx " 物理像素（实际 "
        NumGet(fmtR, 0, "int") "," NumGet(fmtR, 4, "int") "," NumGet(fmtR, 8, "int") ","
        NumGet(fmtR, 12, "int") "；客户区 " NumGet(cliR, 8, "int") "x" NumGet(cliR, 12, "int") "）")
    ; 进入编辑态时光标应落在开头、且没有「全选」（否则接着输入会把整条内容替换掉）
    selS := Buffer(4)
    selE := Buffer(4)
    SendMessage(0x00B0, selS.Ptr, selE.Ptr, ClipEditBox)
    Check(NumGet(selS, "int") = 0 && NumGet(selE, "int") = 0,
        "进入编辑态应把光标放到开头并清掉全选（实际选 " NumGet(selS, "int") "–" NumGet(selE, "int") "）")
    ; 提示文字必须真的放得下：静态控件放不下就是静默裁掉，代码与截图里都看不出「少了一截」
    tipW := TextWidthPx(ClipEditTip.Text, ClipEditTip.Hwnd)
    Check(tipW <= tipR.w, "操作条提示文字应放得下（文字宽 " tipW " > 控件宽 " tipR.w "）")
    ; 两个按钮横向互不重叠（越窄越容易踩：物理像素换算会四舍五入）
    backR := CtrlRect(ClipEditBtnBack.Hwnd)
    pasteR := CtrlRect(ClipEditBtnPaste.Hwnd)
    Check(!RectsIntersect(tipR, backR) && !RectsIntersect(backR, pasteR),
        "编辑态操作条三个控件不得互相重叠（提示 " tipR.x "," tipR.w
        " / 返回 " backR.x "," backR.w " / 粘贴 " pasteR.x "," pasteR.w "）")
    Check(tipR.x < backR.x && backR.x < pasteR.x,
        "操作条应由左到右依次为 提示 / 返回 / 粘贴（主操作靠右）")
    Check(Abs((pasteR.x + pasteR.w) - (boxR.x + boxR.w)) <= 2,
        "操作条右缘应与输入卡片右缘对齐（" (pasteR.x + pasteR.w) " vs " (boxR.x + boxR.w) "）")
    ; 悬停反馈：光标移到操作条按钮上要把它点亮（列表态整行高亮那套的编辑态版本）
    ; ⚠️ 先把浮窗摆到真实光标的反方向：浮窗若正压在真实光标身下，系统会给它补发真实
    ;   WM_MOUSEMOVE（鼠标没动、窗口挪过来了），悬停值被真实光标下那个控件覆盖 ——
    ;   与合成消息的断言打架，表现为偶发失败（列表态那节开头同样要先摆开）
    ParkPopupAwayFromCursor()
    HoverTipAt(ClipEditBtnBack.Hwnd)
    Check(ClipHoverTip = "back", "悬停「返回」应点亮它，实际 [" ClipHoverTip "]")
    HoverTipAt(ClipEditBtnPaste.Hwnd)
    Check(ClipHoverTip = "paste", "悬停「粘贴」应点亮它，实际 [" ClipHoverTip "]")
    HoverTipAt(ClipEditBox.Hwnd)
    Check(ClipHoverTip = "", "光标移出按钮应清掉悬停，实际 [" ClipHoverTip "]")
    ; 工具按钮悬停提示：AHK v2 的 GuiControl 没有 .ToolTip 属性（写了也不显示），提示必须显式
    ;   登记并走全局 ToolTip()；显隐状态由 UiKit 的 HoverTipOwner/Key 协调（见 UiKit.ahk HoverTip*）
    Check(ClipTooltips.Has(ClipEditBtnBack.Hwnd) && ClipTooltips[ClipEditBtnBack.Hwnd] = CLIP_TOOLTIP_BACK,
        "「返回」按钮应登记悬停提示")
    Check(ClipTooltips.Has(ClipEditBtnPaste.Hwnd) && ClipTooltips[ClipEditBtnPaste.Hwnd] = CLIP_TOOLTIP_PASTE,
        "「粘贴」按钮应登记悬停提示")
    HoverTipAt(ClipEditBtnBack.Hwnd)
    TipDwell()
    Check(HoverTipKeyOf("clipboard") = ClipEditBtnBack.Hwnd,
        "悬停「返回」应显示提示，实际 " HoverTipKeyOf("clipboard"))
    HoverTipAt(ClipEditBox.Hwnd)
    Check(HoverTipKeyOf("clipboard") = 0, "光标移到输入框应清掉提示，实际 " HoverTipKeyOf("clipboard"))
    ; 移出**浮窗**（而不是移到浮窗里别的控件）：移出后不再有 WM_MOUSEMOVE，只能靠 WM_MOUSELEAVE
    ;   兜底，否则按钮高亮会一直亮着
    HoverTipAt(ClipEditBtnBack.Hwnd)
    Check(ClipHoverTip = "back", "前置：悬停「返回」应先点亮，实际 [" ClipHoverTip "]")
    LeaveCtrl(ClipEditBtnBack.Hwnd)
    Check(ClipHoverTip = "", "编辑态移出浮窗应清掉按钮高亮，实际 [" ClipHoverTip "]")
    ; 滚动条：文本超出可视区才出现（同步挂在 Change 上，而程序化赋值不触发 Change，故手动补一次）
    longLines := ""
    Loop 40
        longLines .= "第 " A_Index " 行：撑出滚动空间的文本。`r`n"
    ClipEditBox.Value := RTrim(longLines, "`r`n")
    ClipEditChanged(ClipEditBox, "")
    Sleep 100
    ncLong := NonClientW(ClipEditBox.Hwnd)
    Check(ncLong = DllCall("GetSystemMetrics", "int", 2),
        "长文本应显示纵向滚动条：非客户区宽应为 SM_CXVSCROLL，实际 " ncLong)
    ; 排版矩形要跟着客户区走：滚动条显示时文本右边界不得算到滚动条底下（否则末几字被压在条下）
    SendMessage(0x00B2, 0, fmtR.Ptr, ClipEditBox)
    DllCall("GetClientRect", "ptr", ClipEditBox.Hwnd, "ptr", cliR)
    Check(NumGet(fmtR, 8, "int") = NumGet(cliR, 8, "int") - padXPx,
        "滚动条显示时排版矩形右边界应为「客户区宽 - 留白」（实际 " NumGet(fmtR, 8, "int")
        "，客户区 " NumGet(cliR, 8, "int") "）")
    ; 滚轮：编辑态由浮窗自己转成 EM_LINESCROLL，并**吃掉**这条消息 —— 输入框带着 WS_VSCROLL，
    ;   若放行让控件自己处理，一格会滚 6 行（自己 3 行 + 控件 3 行）
    first0 := SendMessage(0x00CE, 0, 0, ClipEditBox)      ; EM_GETFIRSTVISIBLELINE
    Check(ClipListOnWheel(WheelParam(-120), 0, 0, ClipEditBox.Hwnd) = 1,
        "编辑态滚轮消息应被浮窗吃掉，不能放行给控件再滚一遍")
    Sleep 80
    Check(SendMessage(0x00CE, 0, 0, ClipEditBox) - first0 = 3,
        "编辑态滚轮一格应只滚 3 行（实际 " (SendMessage(0x00CE, 0, 0, ClipEditBox) - first0) "）")
    Check(ClipScroll = 1, "编辑态滚轮不应动列表的滚动位置，实际 " ClipScroll)
    first1 := SendMessage(0x00CE, 0, 0, ClipEditBox)
    ClipListOnWheel(WheelParam(120), 0, 0, ClipEditBox.Hwnd)
    Sleep 80
    Check(SendMessage(0x00CE, 0, 0, ClipEditBox) < first1, "编辑态滚轮上滚应回到前面")
    ; 走真实路径（消息队列）：滚轮消息被 OnMessage 拦下并吃掉，控件不会再滚第二遍
    top := SendMessage(0x00CE, 0, 0, ClipEditBox)
    DllCall("PostMessage", "ptr", ClipEditBox.Hwnd, "uint", 0x020A, "uptr", WheelParam(-120)
        , "ptr", (4 | (4 << 16)))                         ; WM_MOUSEWHEEL，光标打在控件内部
    Sleep 150
    Check(SendMessage(0x00CE, 0, 0, ClipEditBox) - top = 3,
        "编辑态滚轮一格只应滚 3 行（消息队列路径，实际 " (SendMessage(0x00CE, 0, 0, ClipEditBox) - top) "）")
    ; 文本变短 → 滚动条应收起（客户区宽度变宽回来）
    ClipEditBox.Value := "短了"
    ClipEditChanged(ClipEditBox, "")
    Sleep 80
    Check(NonClientW(ClipEditBox.Hwnd) = ncShort,
        "文本变短后滚动条应收起：非客户区宽应回到 " ncShort "，实际 " NonClientW(ClipEditBox.Hwnd))
    ; 鼠标路径：点「返回」离开编辑态 —— 内容保留。实时保存是唯一的保存途径，没有「取消」
    ;   （回归：早期这里靠「保存 / 取消 / 保存并粘贴」三个按钮）
    ClipEditBox.Value := "改过的内容"
    ClipEditChanged(ClipEditBox, "")              ; 模拟 Change 事件（程序化赋值不触发它）
    Check(ClipGetTextByDisplay(1) = "改过的内容",
        "输入即落库：尚未离开编辑态时库里就应已更新，实际 [" ClipGetTextByDisplay(1) "]")
    Check(ClipEditing, "实时保存不应连带退出编辑态")
    ClickCtrl(ClipEditBtnBack.Hwnd)
    Check(!ClipEditing, "点「返回」应退出编辑态")
    Check(ClipGetTextByDisplay(1) = "改过的内容", "「返回」应保留实时保存的内容，实际 [" ClipGetTextByDisplay(1) "]")
    Check(ClipItemCount() = 3, "编辑不应改变条数")
    ; 鼠标路径：点「粘贴」= 收尾落库后把内容粘回原窗口。这里把「原窗口」设成一个不存在的句柄：
    ;   测试进程没有前台窗口，真发 ^v 会把手感打进别的程序 —— 只验到「写剪贴板 + 关窗」为止，
    ;   真正粘进目标窗口由真机探针（自建窗口当粘贴目标）覆盖。
    ; 剪贴板本身验完就恢复：把测试机原来的内容还回去。
    ;   （监听已在本套测试开头注销，故恢复不会再被「外部复制」采集；这里仍摆一次
    ;     ClipSelfWriteText，纯属双保险——万一将来监听被重新打开，恢复这一步也不会污染历史）
    clipBak := ""
    clipOk := false
    try {
        clipBak := A_Clipboard
        clipOk := true
    }
    ClipListEnterEdit(1)
    Check(ClipEditing, "粘贴场景应能进入编辑态")
    ClipEditBox.Value := "要粘贴的内容"
    ClipEditChanged(ClipEditBox, "")
    ClipPrevHwnd := 0xDEADBEEF
    ClickCtrl(ClipEditBtnPaste.Hwnd)
    Check(!ClipEditing, "点「粘贴」应退出编辑态")
    Check(!ClipGui, "点「粘贴」应关闭浮窗（把焦点还给原窗口）")
    Check(A_Clipboard = "要粘贴的内容", "点「粘贴」应把内容写进剪贴板，实际 [" A_Clipboard "]")
    Check(ClipGetTextByDisplay(1) = "要粘贴的内容", "粘贴前应已实时落库，实际 [" ClipGetTextByDisplay(1) "]")
    if clipOk {
        ClipSelfWriteText := clipBak
        A_Clipboard := clipBak
    }
    ; 键盘路径：Ctrl+Enter 与「粘贴」按钮走同一个动作（注入按键在本机到不了控件，直接调函数）
    EnsureOpen()
    ClipListEnterEdit(1)
    Check(ClipEditing, "键盘粘贴场景应能进入编辑态")
    ClipEditBox.Value := "键盘粘贴"
    ClipEditChanged(ClipEditBox, "")
    ClipPrevHwnd := 0xDEADBEEF
    ClipEditPasteAndClose()
    Check(!ClipGui, "键盘粘贴后应关闭浮窗")
    Check(A_Clipboard = "键盘粘贴", "键盘粘贴应把内容写进剪贴板，实际 [" A_Clipboard "]")
    if clipOk {
        ClipSelfWriteText := clipBak
        A_Clipboard := clipBak
    }
    ; Esc = 「返回」（只退出编辑态、不关浮窗）：内容保留
    EnsureOpen()
    ClipListEnterEdit(1)
    Check(ClipEditing, "Esc 场景应能进入编辑态")
    ClipListOnKey(0x1B, 0, 0, ClipEditBox.Hwnd)
    Check(!ClipEditing, "编辑态 Esc 应回到列表")
    Check(ClipGui ? true : false, "编辑态 Esc 不应关掉浮窗")
    Check(ClipGetTextByDisplay(1) = "键盘粘贴", "Esc 返回不应改内容，实际 [" ClipGetTextByDisplay(1) "]")
    ; 实时保存的另一半：程序化赋值不触发 Change，产品里唯一的程序设值处自己补一次刷新；
    ;   这里用**真实输入**（WM_CHAR）驱动一次，验证「输入一个字符就落库」
    ClipAdd("实时保存用例", false)
    EnsureOpen()
    ClipListEnterEdit(1)
    Check(ClipEditing, "实时保存场景应能进入编辑态")
    Check(ClipEditBox.Value = "实时保存用例", "编辑框应是该条文本，实际 [" ClipEditBox.Value "]")
    DllCall("PostMessage", "ptr", ClipEditBox.Hwnd, "uint", 0x0102, "uptr", Ord("字"), "ptr", 0)
    Sleep 120
    Check(ClipEditBox.Value = "字实时保存用例",
        "真实输入应插在光标处（进编辑态时光标在开头），实际 [" ClipEditBox.Value "]")
    Check(ClipEditCount.Text = StrLen(ClipEditBox.Value) " 字",
        "输入后字数应实时更新（实际 [" ClipEditCount.Text "]，文本长度 " StrLen(ClipEditBox.Value) "）")
    Check(ClipGetTextByDisplay(1) = "字实时保存用例",
        "输入一个字符就应落库，实际 [" ClipGetTextByDisplay(1) "]")

    ; ---------------- 清空后**离开编辑态**才删除 ----------------
    ; 为什么不在清空的瞬间删：编辑框清空 → 重新打字的中途空档是正常的（全选后重打），
    ;   那一刻把条目删掉，接着敲的字就无处可落（用户视角：刚清空，条目就没了）
    beforeDel := ClipItemCount()
    ClipEditBox.Value := ""
    ClipEditChanged(ClipEditBox, "")
    Check(ClipItemCount() = beforeDel, "清空编辑框时不应立刻删除条目，实际 " ClipItemCount())
    Check(ClipGetTextByDisplay(1) = "字实时保存用例",
        "清空期间库里的文本应保持上次落库的值，实际 [" ClipGetTextByDisplay(1) "]")
    ClickCtrl(ClipEditBtnBack.Hwnd)               ; 离开编辑态才收尾：空文本 = 删除该条
    Check(!ClipEditing, "点「返回」应退出编辑态")
    Check(ClipItemCount() = beforeDel - 1, "清空后离开编辑态应删除该条，实际 " ClipItemCount())

    ; ---------------- 行号失效保护 ----------------
    Check(ClipTogglePinByDisplay(99) = false, "越界行号应被拒绝")
    Check(ClipSetTextByDisplay(99, "x") = false, "越界行号的编辑应被拒绝")
    Check(ClipGetTextByDisplay(0) = "", "行号 0 应返回空串")
    ; 粘贴目标守卫：浮窗打开后原窗口可能已经没了（被关掉 / 进程退出），这时**不该**照样发 ^v
    ;   —— 焦点会落在别的窗口上，内容粘进用户没预期的程序。断言纯函数，不真发按键。
    ;   0xDEADBEEF 只是「不存在的窗口句柄」的取值，WinExist 对它返回 0。
    Check(ClipPasteTargetAlive(0) = true, "没记录目标窗口时应视为可发（交给当前焦点）")
    Check(ClipPasteTargetAlive(0xDEADBEEF) = false, "目标窗口已消失时应判定为不可发（否则会粘进别的窗口）")
    ; 按**对象引用**改写（实时保存的收尾路径）：对象不在列表里就必须拒绝 ——
    ;   拿行号写会改到别人身上，这也是编辑期间行号漂移时要靠对象引用的原因
    Check(ClipSetTextByItem(0, "x") = false, "空对象引用应被拒绝")
    Check(ClipItemIndex(ClipItems, 0) = 0, "空对象引用不应匹配到任何条目")
    doomed := ClipItemByDisplay(1)
    Check(ClipSetTextByDisplay(1, "") = true, "前置：应能删掉第 1 条")
    Check(ClipSetTextByItem(doomed, "x") = false, "已被删除的条目应被按引用改写拒绝")
    Check(ClipSetItemTextLive(doomed, "x") = false, "已被删除的条目应被实时保存拒绝")

    ; ---------------- 显示行号 vs 新近下标（最易改错条目的一处）----------------
    ; ClipItems 保持「新→旧」新近顺序，显示顺序（置顶在前）是派生视图，两者下标不同。
    ; 删中间那条时若误用显示下标，会删掉置顶项。
    while ClipItemCount() > 0
        ClipSetTextByDisplay(1, "")          ; 本模块不提供「清空」，用逐条删除代替
    ClipAdd("A", false)
    ClipAdd("B", false)
    ClipAdd("C", false)
    ; 新近顺序 [C, B, A]；显示顺序相同
    ClipTogglePinByDisplay(2)                ; 显示行 2 = B
    ; 新近顺序仍是 [C, B, A]；显示顺序应变成 [B, C, A]
    Check(ClipGetTextByDisplay(1) = "B", "置顶项应显示在第 1 行，实际 [" ClipGetTextByDisplay(1) "]")
    Check(ClipGetTextByDisplay(2) = "C", "普通项应顺延到第 2 行，实际 [" ClipGetTextByDisplay(2) "]")
    Check(ClipGetTextByDisplay(3) = "A", "普通项应顺延到第 3 行，实际 [" ClipGetTextByDisplay(3) "]")
    ; 删除显示行 2（= C）：C 的新近下标是 1、显示下标是 2，正好考换算
    Check(ClipSetTextByDisplay(2, "") = true, "删除显示行 2 应成功")
    Check(ClipItemCount() = 2, "应剩 2 条，实际 " ClipItemCount())
    Check(ClipGetTextByDisplay(1) = "B" && ClipIsPinnedByDisplay(1), "置顶项 B 不应被误删")
    Check(ClipGetTextByDisplay(2) = "A", "剩下的应是 A，实际 [" ClipGetTextByDisplay(2) "]")

    ; ---------------- 落盘往返（含制表符 / 换行 / 反斜杠）----------------
    ClipAdd("含制表符`t与换行`n的内容", false)
    ClipAdd("C:\\Program Files\\zestcaps", false)
    expectCount := ClipItemCount()
    ClipStoreFlush()
    Check(FileExist(CLIP_STORE_FILE), "写盘后应存在历史文件")
    Check(CountParsableLines(CLIP_STORE_FILE) = expectCount,
        "落盘每行都应是可解析记录（写 " expectCount " 条）")
    loaded := []
    ClipStoreLoad(&loaded)
    Check(loaded.Length = expectCount, "读回条数应一致（写 " expectCount " 读 " loaded.Length "）")
    same := loaded.Length = expectCount
    if same {
        Loop expectCount
            if loaded[A_Index].text != ClipItems[A_Index].text
                same := false
    }
    Check(same, "落盘往返后每条正文应完全一致（含制表符 / 换行 / 反斜杠）")

    ; ---------------- 保留时间：超期普通项被清、置顶项保留 ----------------
    ; 直接置 ClipKeepDays 全局档位 + 手工构造新旧时间戳，确定性验证「打开浮窗时的过期清理」
    ;   （调 ClipExpireNow，与 ClipListOpen 内的调用是同一入口；不依赖真实等待）
    prevKeep := ClipKeepDays
    ClipItems := []
    ClipItems.Push(ClipNewItem("20200101120000", true, "很旧的置顶项"))
    ClipItems.Push(ClipNewItem("20200101120000", false, "很旧的普通项"))
    ClipItems.Push(ClipNewItem(FormatTime(A_Now, "yyyyMMddHHmmss"), false, "刚复制的普通项"))

    ; 不限（0）：全部保留
    ClipKeepDays := 0
    ClipExpireNow()
    Check(ClipItemCount() = 3, "保留时间「不限」时不应清理任何条目，实际 " ClipItemCount())

    ; 1 天：只清过期的普通项
    ClipKeepDays := 1
    ClipExpireNow()
    Check(ClipItemCount() = 2, "保留时间 1 天应清掉过期的普通项，实际 " ClipItemCount())
    Check(ClipIsPinnedByDisplay(1) && ClipGetTextByDisplay(1) = "很旧的置顶项",
        "置顶项永久保留且排在最前，实际 [" ClipGetTextByDisplay(1) "]")
    Check(ClipGetTextByDisplay(2) = "刚复制的普通项",
        "未超期的普通项应保留，实际 [" ClipGetTextByDisplay(2) "]")

    ; 恢复原档位：清理只删不增，后续小节自会按当前条数重算，不受影响
    ClipKeepDays := prevKeep

    ; ---------------- 滚动（超过可见行数才生效）----------------
    ClipListLimit := 30          ; 临时放大上限以制造可滚动场景
    expectTotal := ClipItemCount() + 25
    Loop 25
        ClipAdd("条目" A_Index, false)
    Check(ClipItemCount() = expectTotal, "上限 30 时总条数应为 " expectTotal "，实际 " ClipItemCount())
    maxScroll := Max(1, expectTotal - 10 + 1)
    ; 重新取 hwnd：浮窗可能被「失焦自动关闭」回收过，旧 hwnd 已失效
    h := EnsureOpen()
    Check(CountVisible(ClipGui) = 10 * 4, "条目超过可见行数时仍只显示 10 行，实际 " CountVisible(ClipGui))
    Check(ClipScroll = 1, "初始滚动位置应为 1")
    Check(ClipSel = 1, "初始选中项应为第 1 行")

    ; ---------------- 键盘选中模型（移动的是「选中项」，不是滚动视图）----------------
    ; 早期实现里 ↑↓ 只滚动列表、屏幕上没有任何选中标记，Enter 粘的是「首可见行」，
    ; 用户无从判断会粘哪一条 —— 这正是「交互不合用」的根因，故逐条钉住语义。
    ClipListOnKey(0x28, 0, 0, h)        ; ↓
    Check(ClipSel = 2, "↓ 应把选中项下移一行，实际 " ClipSel)
    Check(ClipScroll = 1, "选中项仍在首屏内时视图不应滚动，实际 " ClipScroll)
    ClipListOnKey(0x26, 0, 0, h)        ; ↑
    Check(ClipSel = 1, "↑ 应把选中项上移一行，实际 " ClipSel)
    ClipListOnKey(0x26, 0, 0, h)        ; ↑ 越界
    Check(ClipSel = 1, "顶部再按 ↑ 应停在 1，实际 " ClipSel)
    ClipListOnKey(0x22, 0, 0, h)        ; PgDn
    Check(ClipSel = Min(expectTotal, 11), "PgDn 应把选中项下移一屏，实际 " ClipSel)
    Check(ClipScroll = 2, "选中项移出首屏后视图应跟上，实际 " ClipScroll)
    Check(ClipSel >= ClipScroll && ClipSel <= ClipScroll + 9,
        "选中行必须落在可见窗口内（scroll=" ClipScroll " sel=" ClipSel "）")
    ClipListOnKey(0x21, 0, 0, h)        ; PgUp
    Check(ClipSel = 1, "PgUp 应把选中项移回首行，实际 " ClipSel)
    Check(ClipScroll = 1, "PgUp 后视图应回到顶部，实际 " ClipScroll)
    ClipListOnKey(0x23, 0, 0, h)        ; End
    Check(ClipSel = expectTotal, "End 应选中最早一条，实际 " ClipSel)
    Check(ClipScroll = maxScroll, "End 后视图应滚到最底，实际 " ClipScroll)
    ClipListOnKey(0x24, 0, 0, h)        ; Home
    Check(ClipSel = 1, "Home 应选中最新一条，实际 " ClipSel)
    Check(ClipScroll = 1, "Home 后视图应回到顶部，实际 " ClipScroll)
    ; Enter 粘贴的是 ClipSel 指向的那一条（不真的发 ^v：会粘进当前前台窗口，
    ; 这里只钉住「选中行 -> 真实条目」这条映射本身）
    ClipMoveSelTo(3)
    Check(ClipSel = 3 && ClipGetTextByDisplay(ClipSel) != "", "选中行必须指向一条真实条目")
    Check(CountVisible(ClipGui) = 10 * 4, "选中项移动后仍只渲染 10 行，实际 " CountVisible(ClipGui))

    ; ---------------- 滚轮：滚的是视图，选中项被带出可见区时贴到边界 ----------------
    ; 滚轮：wParam 低位是按键状态、高位是有符号增量（120 的整数倍，向下为负）
    ; ⚠️ 必须用真实消息的形状（无符号 32 位）构造，否则测不出解码 bug：
    ;   真实向下滚一格是 0xFF880000（右移得 65416），而不是 64 位符号扩展的 -120
    before := ClipScroll
    ClipListOnWheel(WheelParam(-120), 0, 0, h)
    Check(ClipScroll = before + 1, "滚轮下滚应下移一行，实际 " ClipScroll)
    ClipListOnWheel(WheelParam(120), 0, 0, h)
    Check(ClipScroll = before, "滚轮上滚应回到原位，实际 " ClipScroll)
    Loop 60
        ClipListOnWheel(WheelParam(-120), 0, 0, h)   ; 一路滚到底，验证不越界
    Check(ClipScroll = maxScroll, "滚到底应停在最后一屏（" maxScroll "），实际 " ClipScroll)
    Check(ClipScroll = Floor(ClipScroll), "滚动位置应始终是整数，实际 " ClipScroll)
    Check(ClipSel >= ClipScroll && ClipSel <= ClipScroll + 9,
        "滚到底后选中行仍须可见（scroll=" ClipScroll " sel=" ClipSel "）")
    selBefore := ClipSel
    ClipListOnKey(0x26, 0, 0, h)
    Check(ClipSel = selBefore - 1, "到底后 ↑ 应仍可上移选中项，实际 " ClipSel)
    Check(ClipSel >= ClipScroll && ClipSel <= ClipScroll + 9,
        "上移后选中行仍须可见（scroll=" ClipScroll " sel=" ClipSel "）")
    ; 非本浮窗的按键一律不处理（消息回调必须自行按 hwnd 过滤）
    Check(ClipListOnKey(0x28, 0, 0, 0) = "", "非本浮窗的按键应原样交给系统")
    Check(ClipSel = selBefore - 1, "非本浮窗的按键不应改变选中项")

    ; ---------------- 长文本预览按像素宽度截断 ----------------
    ; 早期把「像素宽度」当「字符数」传进 ClipPreviewText（传了 382 个字符），
    ; 一整段文本会被塞进一行、被控件裁掉，行里根本读不出内容。
    ; ⚠️ 不要写死行号：置顶项恒排在显示第 1 行，这里按「哪一行带省略号」定位
    longText := ""
    Loop 40
        longText .= "中文测试ABC"
    ClipAdd(longText, false)
    ClipScroll := 1
    ClipSel := 1
    ClipListRender()
    rawLong := ""
    Loop 10 {
        t := RowRawText(ClipGui, A_Index)
        if InStr(t, "…") {
            rawLong := t
            break
        }
    }
    Check(rawLong != "", "超宽预览应带省略号（可见 10 行内）")
    Check(StrLen(rawLong) > 0 && StrLen(rawLong) < 80,
        "一行预览长度应受像素宽度约束，实际 " StrLen(rawLong) " 字")
    found := false
    for it in ClipItems
        if it.text = longText
            found := true
    Check(found, "预览截断不得改动存储的原文")

    ; ---------------- 本浮窗 hwnd 识别 ----------------
    EnsureOpen()
    Check(ClipIsOwnHwnd(h), "浮窗自身 hwnd 应识别为本浮窗")
    childHwnd := 0
    for c in GuiControls(ClipGui) {
        childHwnd := c.Hwnd
        break
    }
    Check(ClipIsOwnHwnd(childHwnd), "子控件 hwnd 应识别为本浮窗")
    Check(!ClipIsOwnHwnd(0), "0 应识别为非本浮窗")

    ; ---------------- 行内控件命中测试：按钮必须真的收得到点击 ----------------
    ; 背景：行背景原先是铺满整行的一张 Text，四个控件都注册了 Click（AHK 自动补 SS_NOTIFY，
    ;   因而都对命中测试可见），而 AHK v2 **先建的子控件在上层** —— 后建的行背景把先建的
    ;   三个按钮整个盖住，点行内任何位置都命中行背景：表现为「按钮没反应、点哪都直接粘贴」。
    ;   合成点击是直接投给控件本身的，绕过命中测试，抓不到这个；必须问系统的命中结果。
    ClipListClose()
    ClipListOpen()
    while ClipItemCount() > 0
        ClipSetTextByDisplay(1, "")
    ClipAdd("命中测试：第一条要足够长，把行内预览撑满，看看会不会压到右侧按钮上", false)
    ClipAdd("命中测试：第二条", false)
    ClipScroll := 1
    ClipListRender()
    Loop 2 {
        rowIdx := A_Index
        rr := ClipRows[rowIdx]
        bgR := CtrlRect(rr.bg.Hwnd)
        ; 行背景里装的是用户内容（条目预览），必须带 SS_NOPREFIX(0x80)：静态控件默认把 `&` 当助记符，
        ;   实测 `q?a=1&b=2` 会显示成 `q?a=1b=2`（`&` 被吃掉、后一字符加下划线）。这条只能断言样式位
        ;   —— 控件文本读回来仍是原文，看不出渲染差异。
        bgStyle := DllCall("GetWindowLongPtr", "ptr", rr.bg.Hwnd, "int", -16, "ptr")
        Check((bgStyle & 0x80) != 0,
            "行 " rowIdx "：行背景应带 SS_NOPREFIX(0x80)，否则预览里的 & 会被当助记符吃掉")
        for c in [rr.pin, rr.plain, rr.edit] {
            cr := CtrlRect(c.Hwnd)
            Check(!RectsIntersect(bgR, cr),
                "行 " rowIdx "：行背景不得与行内按钮重叠（重叠即按钮点不到）")
            Check(cr.x >= bgR.x + bgR.w,
                "行 " rowIdx "：按钮应完全落在行背景右侧（按钮 x=" cr.x "，行背景右缘=" bgR.x + bgR.w "）")
        }
        ; 系统命中测试：这些控件的中心点必须回到控件自己（-1 = 本机坐标无法判定，跳过）
        ; ⚠️ 允许「命中第三方窗口」：常驻工具可能挂着铺满工作区的隐形窗口，在 z 序高于浮窗时
        ;   把整片区域盖住，此时系统命中结果当然不是浮窗控件 —— 属环境干扰，
        ;   不是浮窗自己的层级问题。真正要钉死的是：命中不得是本浮窗的**其它控件**
        ;   （那正是「行背景盖住按钮，点哪都没反应」的形态）
        for c in [rr.bg, rr.pin, rr.plain, rr.edit] {
            u := HitUnder(c.Hwnd)
            Check(u = -1 || u = c.Hwnd || !ClipIsOwnHwnd(u),
                "行 " rowIdx "：控件中心点不得被本浮窗的其它控件抢走（命中 hwnd=" u " 进程=" HitProcName(u)
                "，控件 hwnd=" c.Hwnd "）")
        }
    }

    ; ---------------- 行内按钮 / 整行：真实 Click 事件链路 ----------------
    ; 背景：四个点击回调曾被写成 `ClipXxxClick(ctrl, &info)`。AHK v2 里 `&info` 是
    ;   「按引用传参」，而 Gui 的 Click 事件传进来的是一个整数，绑定当场抛
    ;   「Parameter #2 ... requires a variable reference」，函数体一行都不执行 ——
    ;   表现为「点整行、点三个按钮全都没反应」。此前测试全部直接调函数，从未触发事件，
    ;   所以整条点击链路全废也没被测出来。本节用真实鼠标消息驱动控件，钉住事件链路本身。
    ; ⚠️「整行 / 纯文本」的回调会真的 Send "^v"：在跑测试的机器上会粘进用户当前窗口。
    ;   故只在**空历史**下驱动它们（ClipPasteRow 取不到文本会早退，不发 ^v），
    ;   作用是把「回调里还有没有 ByRef 形参」暴露成运行期异常（OnError -> 非零退出）。
    ;   先建一条再清空：新建控件池时 Tag 是「未赋值」，读 Tag 本身就抛异常，
    ;   必须先绑过一次（留下越界的陈旧 Tag），测到的才是回调而不是 Tag 读取。
    ClipListClose()
    ClipListOpen()                    ; 用 ClipListOpen（非 EnsureOpen）以确保 0x0008 钩子在注册态
    Check(ClipGui ? true : false, "按钮测试：浮窗应已打开")
    ; ⚠️ 下面这几个「点控件」只验 Click 链路，与失焦无关；而「失焦即关」是设计行为 ——
    ;   测试机上若恰好有别的窗口抢走焦点（不可控），浮窗会顺势关掉，断言就随机失败。
    ;   故点这些控件前先摘掉 0x0008 钩子，只在校验「点编辑按钮」那两行前接回来。
    MuteFocusClose()
    while ClipItemCount() > 0
        ClipSetTextByDisplay(1, "")
    Check(ClipItemCount() = 0, "按钮测试：应已清空历史")
    ClipAdd("占位行", false)
    ClipSetTextByDisplay(1, "")
    Check(ClipItemCount() = 0, "按钮测试：占位行应已删除")
    ClickCtrl(ClipRows[1].bg.Hwnd)
    ClickCtrl(ClipRows[1].plain.Hwnd)
    Check(ClipGui ? true : false, "空历史下点整行 / 纯文本应早退，不关闭浮窗")
    Check(ClipItemCount() = 0, "空历史下点整行 / 纯文本不应新增条目")

    ; 有数据时驱动两个「无副作用」按钮：置顶 / 编辑（可观测，能正面证明事件真的触发）
    ClipAdd("按钮乙", false)
    ClipAdd("按钮甲", false)
    ClipScroll := 1
    ClipListRender()
    Check(RowLabel(ClipGui, 1) = "按钮甲", "按钮测试：第 1 行应是按钮甲，实际 [" RowLabel(ClipGui, 1) "]")
    ClickCtrl(ClipRows[1].pin.Hwnd)
    Check(ClipIsPinnedByDisplay(1), "点置顶按钮应真的置顶（Click 事件必须触发到回调）")
    ClickCtrl(ClipRows[1].pin.Hwnd)
    Check(!ClipIsPinnedByDisplay(1), "再点置顶按钮应取消置顶")
    ; 接回失焦钩子：这一段要验的正是「进入编辑态时焦点从浮窗交给子 Edit，不得把浮窗关掉」
    ;   （产品按 WM_KILLFOCUS 的 wParam 与 WM_ACTIVATE 的 WA_*> 区分「内部迁移」，见两个回调）
    RestoreFocusClose()
    ClickCtrl(ClipRows[1].edit.Hwnd)
    Check(ClipEditing, "点编辑按钮应进入编辑态")
    Check(ClipEditBox.Visible, "点编辑按钮后应显示多行 Edit 控件")
    ClipEditLeave()
    ; 验完立刻摘掉：下面的悬停断言与失焦无关，别让它被环境抢焦点牵连
    MuteFocusClose()
    ; 悬停：真实 WM_MOUSEMOVE 必须点亮整行
    ; 回归：曾用 MouseGetPos 第 4 个输出参数当控件对象（v2 里它是 ClassNN 字符串），
    ;   鼠标一划过浮窗就抛异常，悬停高亮整条失效
    ClipListRender()
    Check(ClipRows[1].bg.Visible, "悬停测试：第 1 行应可见")
    ParkPopupAwayFromCursor()     ; 先躲开真实光标（见函数注释），否则下面的断言会被真实鼠标覆盖
    ; ⚠️ 消息要 PostMessage 走消息队列（OnMessage 在脚本消息循环里拦的是队列消息；SendMessage
    ;   直接调 wndproc，回调不会被触发，测出来是假失败）。0x2A3 的摘除由 HoverTipAt 负责。
    HoverTipAt(ClipRows[1].bg.Hwnd)
    Check(ClipHoverRow = ClipRows[1].bg.Tag, "鼠标移到行内控件上应点亮整行，实际 ClipHoverRow=" ClipHoverRow)
    HoverTipAt(ClipGui.Hwnd)
    Check(ClipHoverRow = 0, "鼠标移出到浮窗空白处应清除悬停，实际 ClipHoverRow=" ClipHoverRow)
    ; 工具按钮悬停提示：三个行内图标按钮都要登记提示，且只有光标落到按钮上时才显示
    Check(ClipTooltips.Has(ClipRows[1].pin.Hwnd) && ClipTooltips[ClipRows[1].pin.Hwnd] = CLIP_TOOLTIP_PIN,
        "置顶按钮应登记悬停提示")
    Check(ClipTooltips.Has(ClipRows[1].plain.Hwnd) && ClipTooltips[ClipRows[1].plain.Hwnd] = CLIP_TOOLTIP_PLAIN,
        "纯文本按钮应登记悬停提示")
    Check(ClipTooltips.Has(ClipRows[1].edit.Hwnd) && ClipTooltips[ClipRows[1].edit.Hwnd] = CLIP_TOOLTIP_EDIT,
        "编辑按钮应登记悬停提示")
    HoverTipAt(ClipRows[1].pin.Hwnd)
    TipDwell()
    Check(HoverTipKeyOf("clipboard") = ClipRows[1].pin.Hwnd,
        "悬停置顶按钮应显示提示，实际 " HoverTipKeyOf("clipboard"))
    HoverTipAt(ClipRows[1].bg.Hwnd)
    Check(HoverTipKeyOf("clipboard") = 0, "光标落到行背景应清掉提示，实际 " HoverTipKeyOf("clipboard"))
    ; 延迟显示走的是**真实定时器**（SetTimer），不能只靠直接调 ClipTipShow 验证：这里真等过去，
    ;   确认「停住不动满 CLIP_TOOLTIP_DELAY_MS 就自动弹出」这条真实链路是通的。
    HoverTipAt(ClipRows[1].plain.Hwnd)
    Sleep CLIP_TOOLTIP_DELAY_MS + 400
    Check(HoverTipKeyOf("clipboard") = ClipRows[1].plain.Hwnd,
        "停住不动满 CLIP_TOOLTIP_DELAY_MS 后应自动弹出提示，实际 " HoverTipKeyOf("clipboard"))
    HoverTipAt(ClipRows[1].bg.Hwnd)
    Check(HoverTipKeyOf("clipboard") = 0, "移动后应立刻收起提示，实际 " HoverTipKeyOf("clipboard"))
    ; 移出**浮窗**（不是移到窗口内空白处）：移出后不再有任何 WM_MOUSEMOVE，必须靠 WM_MOUSELEAVE
    ;   兜底清除 —— 否则最后划过的那一行底色会一直亮在屏幕上（回归）
    HoverTipAt(ClipRows[1].bg.Hwnd)
    Check(ClipHoverRow = ClipRows[1].bg.Tag, "前置：第 1 行应已被悬停点亮，实际 " ClipHoverRow)
    LeaveCtrl(ClipRows[1].bg.Hwnd)
    Check(ClipHoverRow = 0, "鼠标移出浮窗应清掉悬停，实际 " ClipHoverRow)
    ; 两行之间移动：旧行的 LEAVE 可能晚于新行的 MOUSEMOVE 到达，不得把刚点亮的新行也灭掉
    HoverTipAt(ClipRows[2].bg.Hwnd)
    Check(ClipHoverRow = ClipRows[2].bg.Tag, "前置：第 2 行应已被悬停点亮，实际 " ClipHoverRow)
    LeaveCtrl(ClipRows[1].bg.Hwnd)
    Check(ClipHoverRow = ClipRows[2].bg.Tag,
        "旧行的 MOUSELEAVE 不应清掉新行的悬停，实际 ClipHoverRow=" ClipHoverRow)
    LeaveCtrl(ClipRows[2].bg.Hwnd)
    Check(ClipHoverRow = 0, "新行自己移出后也应清掉，实际 " ClipHoverRow)
    ; 消息链：0x2A3 → 回调（上面都用直接调用绕开了真实 MOUSELEAVE 的干扰，这里补一次真消息）
    ;   当前悬停行先点亮（HoverTipAt 会摘掉 0x2A3），再接回并投递一条 WM_MOUSELEAVE
    HoverTipAt(ClipRows[2].bg.Hwnd)
    Check(ClipHoverRow = ClipRows[2].bg.Tag, "前置：第 2 行应已被悬停点亮，实际 " ClipHoverRow)
    OnMessage(0x2A3, ClipListOnMouseLeave)
    DllCall("PostMessage", "ptr", ClipRows[2].bg.Hwnd, "uint", 0x2A3, "uptr", 0, "ptr", 0)
    Sleep 120
    Check(ClipHoverRow = 0, "投递 WM_MOUSELEAVE 后应清掉当前悬停行，实际 " ClipHoverRow)
    ; 本节至此把 0x0008 钩子摘掉（它在「点编辑按钮」那两行前后才临时接回），
    ; 避免后续小节被测试机上的焦点漂移干扰（与 EnsureOpen 同策略）。
    MuteFocusClose()

    ; ---------------- 浮窗落位：指示器位置，且开启期间指示器让位 ----------------
    ; 需求：浮窗出现在输入法指示器的位置（光标右下方，偏移 IND_OFFSET_X/Y）；指示器在浮窗
    ;   打开期间隐藏、关掉浮窗再恢复 —— 占位 + 让位，取代早先「躲到光标左下方」的绕行方案。
    ; 回归：ClipListPosition 曾把「物理像素的光标 / 工作区」直接喂给 Gui.Move，而 AHK 会按
    ;   A_ScreenDPI/96 再缩放一次 → 125% 屏上浮窗落到光标坐标的 1.25 倍处（实测偏出约
    ;   290px），夹取也按错的边界算、右边会顶出屏幕。故这里同时钉住「落点相对光标」与「在
    ;   工作区内」，落位规则本身由单测（ClipPlacement）覆盖。
    ; 指示器就是本测试一并加载的 Indicator 模块，故这里断言真实的抑制计数：
    ; 打开置 1、关闭归 0（引用计数由该模块维护，成对调用是本模块的责任）。
    ClipListClose()
    ClipListOpen()
    MuteFocusClose()     ; 测试进程无前台窗口，避免浮窗被回收
    Check(IndicatorCaptureSuppress && IndicatorCaptureSuppressCount = 1,
        "打开浮窗应抑制输入法指示器（浮窗占的正是它的位置），实际计数=" IndicatorCaptureSuppressCount)
    while ClipItemCount() > 0
        ClipSetTextByDisplay(1, "")
    ClipAdd("落位测试甲", false)
    ClipAdd("落位测试乙", false)
    ClipAdd("落位测试丙", false)
    ClipScroll := 1
    ClipListRender()                              ; 3 行 → 浮窗高度固定，落点可精确断言
    MonitorGetWorkArea(MonitorGetPrimary(), &pwl, &pwt, &pwr, &pwb)
    ; 换算用的缩放比按「锚点所在显示器」取：主屏（原点所在屏）那一档必须与 A_ScreenDPI 一致，
    ;   副屏异缩放时才会不同（多屏异缩放在本机测不了，故这里只钉住主屏这一档的接口正确）
    Check(ClipDpiScale(0, 0) = A_ScreenDPI / 96,
        "主屏缩放比应与 A_ScreenDPI 一致，实际 " ClipDpiScale(0, 0) " vs " A_ScreenDPI / 96)
    ; ① 光标在工作区右侧中部（右、下都放得下）→ 必须落在指示器位置：
    ;    浮窗左上角 = 光标 + (IND_OFFSET_X, IND_OFFSET_Y)，即指示器本来出现的那个点
    ;    （x 要给浮窗宽高留足余量：贴太右会被夹取，断言就测不到「指示器位置」本身了）
    cx := pwr - 800, cy := (pwt + pwb) // 2
    ClipListPosition(cx, cy)
    Sleep 80
    rr := CtrlRect(ClipGui.Hwnd)
    Check(Abs(rr.x - (cx + IND_OFFSET_X)) <= 2,
        "浮窗左缘应在光标右侧偏移处（左缘=" rr.x " 期望=" cx + IND_OFFSET_X "）")
    Check(Abs(rr.y - (cy + IND_OFFSET_Y)) <= 2,
        "浮窗上缘应在光标下方偏移处（上缘=" rr.y " 期望=" cy + IND_OFFSET_Y "）")
    ; ② 四角附近各来一发：无论怎么翻上 / 夹取，都必须整块落在工作区内
    for pos in [[pwl + 10, pwt + 10], [pwr - 10, pwt + 10], [pwl + 10, pwb - 10], [pwr - 10, pwb - 10]] {
        ClipListPosition(pos[1], pos[2])
        Sleep 60
        rr := CtrlRect(ClipGui.Hwnd)
        Check(rr.x >= pwl && rr.y >= pwt && rr.x + rr.w <= pwr && rr.y + rr.h <= pwb,
            "落位不得越出工作区（光标 " pos[1] "," pos[2] " 浮窗 " rr.x "," rr.y " " rr.w "x" rr.h "）")
    }
    ; ③ 落点只在打开时确定：之后每次渲染都按「打开时的光标锚点」算，不跟实时光标走 ——
    ;    否则点一下横在光标下的置顶 / 编辑按钮，浮窗就会整块跳到光标右下方（旧实现每次
    ;    渲染都重新取实时光标）。这里直接改锚点后调一次 auto 定位来验证：
    ;    落点必须跟着锚点走，而不是真实光标当时所在处。
    ax := pwl + 100, ay := pwt + 100
    ClipAnchorX := ax, ClipAnchorY := ay
    ClipListPosition()
    Sleep 80
    rr := CtrlRect(ClipGui.Hwnd)
    Check(Abs(rr.x - (ax + IND_OFFSET_X)) <= 2 && Abs(rr.y - (ay + IND_OFFSET_Y)) <= 2,
        "落点应按打开时的锚点算（左缘=" rr.x " 期望=" ax + IND_OFFSET_X "；上缘=" rr.y " 期望=" ay + IND_OFFSET_Y "）")
    ; ④ 关闭浮窗：指示器抑制计数必须归零（否则指示器一直不显示）
    ClipListClose()
    Check(!IndicatorCaptureSuppress && IndicatorCaptureSuppressCount = 0,
        "关闭浮窗应恢复输入法指示器（引用计数归零），实际计数=" IndicatorCaptureSuppressCount)
    ; 还原成打开态，供后续小节继续断言控件池
    ClipListOpen()
    MuteFocusClose()

    ; ---------------- 进 / 退编辑态：过渡（钉边 + 补间 + 淡入）----------------
    ; 需求：进出编辑态不做「按新高度重算落点」的瞬移 —— 老实现在光标位于屏幕下半部时会整窗翻到
    ;   光标上方（实测上跳 300px 量级）。新实现钉住「靠锚点的那条边」原地长大 / 缩小，形变交给
    ;   补间、内容硬切交给淡入。这里钉住可判定的两端：
    ;     ① 下方有空间 → 上缘原地不动；② 空间不够 → 被工作区夹取，绝不翻面；③ 收尾不残留半透明。
    ;   ⚠️ 过渡是异步补间（SetTimer 逐帧）：断言前必须显式收尾，几何才是确定量。
    ;   （钉边规则本身由单测 ClipPinnedY 覆盖，这里验的是「接线 + 收尾 + 不越界」）
    MonitorGetWorkArea(MonitorGetPrimary(), &pwl2, &pwt2, &pwr2, &pwb2)
    hList := 3 * CLIP_ROW_H * A_ScreenDPI // 96      ; 3 条历史的列表高度（物理像素）
    hEdit := CLIP_VISIBLE_ROWS * CLIP_ROW_H * A_ScreenDPI // 96
    ; ① 上方有空间：锚点放工作区顶部附近，下方放得下编辑态 → 上缘必须原地不动
    ClipAnchorX := pwl2 + 60, ClipAnchorY := pwt2 + 10
    ClipListPosition()
    Sleep 40
    b1 := CtrlRect(ClipGui.Hwnd)
    ClipListEnterEdit(1)
    Check(IsObject(ClipTrans), "进编辑态应起一段过渡（补间状态已建立）")
    ClipTransitionFinish()                 ; 显式收尾：不等异步补间自己跑完
    Sleep 30
    a1 := CtrlRect(ClipGui.Hwnd)
    Check(a1.x = b1.x && a1.y = b1.y,
        "下方放得下时应钉住左上角原地长高（前 " b1.x "," b1.y " 后 " a1.x "," a1.y "）")
    Check(Abs(a1.h - hEdit) <= 2, "进编辑态后窗口高度应为 " CLIP_VISIBLE_ROWS " 行（实际 " a1.h "，期望 " hEdit "）")
    Check(a1.x >= pwl2 && a1.y >= pwt2 && a1.x + a1.w <= pwr2 && a1.y + a1.h <= pwb2,
        "编辑态浮窗不得越出工作区（" a1.x "," a1.y " " a1.w "x" a1.h "）")
    Check(WinAlpha(ClipGui.Hwnd) = 255, "过渡收尾后应恢复不透明（实际 alpha=" WinAlpha(ClipGui.Hwnd) "）")
    ; 退出编辑态：同样补间收缩回列表，上缘仍不动
    ClipEditLeave()
    Check(IsObject(ClipTrans), "退编辑态也应起过渡（补间状态已建立）")
    ClipTransitionFinish()
    Sleep 30
    b2 := CtrlRect(ClipGui.Hwnd)
    Check(b2.x = b1.x && b2.y = b1.y, "退出编辑态应钉住左上角收缩回列表（实际 " b2.x "," b2.y "）")
    Check(Abs(b2.h - hList) <= 2, "退出编辑态后窗口高度应回到列表那几行（实际 " b2.h "，期望 " hList "）")
    Check(WinAlpha(ClipGui.Hwnd) = 255, "退编辑态的过渡收尾后也应恢复不透明")
    ; ② 空间不够：锚点压到「列表放得下、编辑态放不下」的位置 —— 老实现按新高度重算会翻到锚点
    ;    上方（界面看起来像窗口被甩走）；新实现钉住上缘后被工作区夹取，窗口仍压在锚点下方
    ClipAnchorX := pwl2 + 60, ClipAnchorY := pwb2 - 40 - hList - 10
    ClipListPosition()
    Sleep 40
    b3 := CtrlRect(ClipGui.Hwnd)
    Check(b3.y >= ClipAnchorY, "前置：列表态应整体落在锚点下方（上缘 " b3.y " 锚点 " ClipAnchorY "）")
    ClipListEnterEdit(1)
    ClipTransitionFinish()
    Sleep 30
    a3 := CtrlRect(ClipGui.Hwnd)
    Check(a3.y + a3.h > ClipAnchorY,
        "屏幕下半部进编辑态不应整块翻到锚点上方（下缘 " (a3.y + a3.h) " 锚点 " ClipAnchorY "）")
    Check(a3.x >= pwl2 && a3.y >= pwt2 && a3.x + a3.w <= pwr2 && a3.y + a3.h <= pwb2,
        "下半屏编辑态浮窗不得越出工作区（" a3.x "," a3.y " " a3.w "x" a3.h "）")
    ClipEditLeave()
    ClipTransitionFinish()
    Sleep 30
    ParkPopupAwayFromCursor()              ; 还原到「远离真实光标」的落点，免得干扰后续小节

    ; ---------------- 关闭清理 ----------------
    Check(GuiControls(ClipGui).Length = poolSize,
        "反复渲染后控件总数不应增长（写 " poolSize " 读 " GuiControls(ClipGui).Length "）")
    ClipListClose()
    Check(!ClipGui, "浮窗应已关闭")
    Check(WinExist("ahk_id " h) = 0, "关闭后窗口不应残留")

    ; ---------------- 失焦自动关闭（列表态与编辑态都必须关）----------------
    ; 设计行为：AlwaysOnTop 浮窗不自动消失会一直压住别的窗口，故失焦即关 —— **列表态与编辑态
    ;   一样关**，且不看编辑框里有没有改动（「改过就不关」只是空闲超时的豁免，与失焦路径无关）。
    ; 两条路都要验：①③ 投递消息验处理逻辑；④ 用真实 SetFocus 验「焦点在子控件上」那条投递路径
    ;   （合成投递做不到）；⑥ 用真实激活转移验「点了别处」那条路（顶层窗口收 WA_INACTIVE）。
    ;   （一律从 ClipboardListToggle / ClipListOpen 打开，确保两条钩子处于注册态）
    ClipListOpen()
    Check(ClipGui ? true : false, "重新打开浮窗以便验证失焦关闭")
    focusHwnd := ClipGui.Hwnd
    ; ① 焦点在浮窗**内部**迁移不算失焦：进入编辑态时焦点从窗口本身交给子 Edit，
    ;   同样会收到 WM_KILLFOCUS，早期实现无条件关窗 —— 一进编辑态就自杀，
    ;   用户看到的就是「点编辑按钮没反应」。
    ; ⚠️ WM_KILLFOCUS 的 **wParam** 才是「将要获得焦点的窗口」（lParam 未使用）
    ClipListEnterEdit(1)
    Check(ClipEditing, "焦点迁移用例：应已进入编辑态")
    DllCall("PostMessage", "ptr", focusHwnd, "uint", 0x0008, "uptr", ClipEditBox.Hwnd, "ptr", 0)
    Sleep 120
    Check(ClipGui ? true : false, "焦点移到浮窗内的子控件不应关闭浮窗")
    Check(ClipEditing, "焦点内部迁移后应仍处于编辑态")
    ; ② 编辑态失焦也必须关：编辑态里持有焦点的是子 Edit，真实外部失焦时这条消息正是投给它的。
    ;   wParam 用「脚本自己的隐藏主窗口」代指「接手焦点的别的窗口」（同进程、同线程，最苛刻的
    ;   一种：只能靠 ClipIsOwnHwnd 的 GuiCtrlFromHwnd 判定它不是浮窗子控件）。
    ;   顺手改一次内容（实时保存已落库）：失焦路径不看内容改没改，改过也得关。
    ClipEditLeave()
    Check(!ClipEditing, "退出编辑态应复位 ClipEditing")
    ClipListEnterEdit(1)
    Check(ClipEditing, "失焦用例前置：应已重新进入编辑态")
    ClipEditBox.Value := "失焦用例改过的内容"
    ClipEditChanged(ClipEditBox, "")
    Check(ClipGetTextByDisplay(1) = "失焦用例改过的内容", "失焦用例前置：内容应已实时落库")
    DllCall("PostMessage", "ptr", ClipEditBox.Hwnd, "uint", 0x0008, "uptr", A_ScriptHwnd, "ptr", 0)
    Sleep 120
    Check(!ClipGui, "编辑态失焦也必须关闭（内容改过也一样关）")
    ; ③ 列表态外部失焦：wParam=0 表示没有窗口接手焦点，同样必须关
    ClipListOpen()
    listHwnd := ClipGui.Hwnd
    PostMessage(0x0008, 0, 0, listHwnd)
    Sleep 120
    Check(!ClipGui, "列表态失焦后浮窗应自动关闭")
    Check(WinExist("ahk_id " listHwnd) = 0 && WinExist("ahk_id " focusHwnd) = 0,
        "失焦关闭后窗口不应残留")
    ; ④ 编辑态的**真实**失焦路径：真实的 WM_KILLFOCUS 是直投给子 Edit 的，OnMessage 收不到，
    ;   只有控件的 LoseFocus 事件收得到 —— 用「另一个窗口真的被激活」造一次真实失焦（同 ⑥ 的手法：
    ;   系统投递，不靠合成消息；合成 PostMessage 投给子控件能收到、真实直投消息收不到，早期那条
    ;   断言就是这样假绿的）。两条消息钩子都摘掉，故这一步只有控件事件那条路能让浮窗关闭。
    ;   ⚠️ 别用 SetFocus 造这次转移：WM_KILLFOCUS 是「即将失去焦点前」发出的，回调里读 GetFocus
    ;     可能仍看到**旧的**焦点窗口（= 浮窗的 Edit，被当成「自己人」而不关）—— 实测偶发假失败；
    ;     真实激活转移时系统会先把焦点置空，回调里 GetFocus 为空，这条路才是确定的。
    ClipListOpen()
    MuteFocusClose()    ; 先摘掉两条消息钩子
    ClipListEnterEdit(1)
    ; MuteFocusClose 现在连控件事件（第三条路）一并摘掉，而本用例要验的正是它 —— 单独接回来
    ClipEditBox.OnEvent("LoseFocus", ClipEditOnLoseFocus)
    Check(ClipEditing, "控件事件用例：应已进入编辑态")
    Check(ClipGui ? true : false, "进入编辑态（焦点交给子 Edit）不应关闭浮窗")
    Check(DllCall("GetFocus", "ptr") = ClipEditBox.Hwnd,
        "前置：进入编辑态后焦点应在子 Edit 上（实际 " DllCall("GetFocus", "ptr") "）")
    editWin := Gui("+AlwaysOnTop -Caption +ToolWindow", "")   ; 抢走激活的陪练窗口
    editWin.BackColor := "101010"
    editWin.Show("w120 h60")
    ; 关闭走的是 `SetTimer ClipListClose, -10`，正常下一拍就到；轮询到条件成立（最多 1 秒），
    ;   免得偶发的调度抖动变成假失败
    Loop 50 {
        if !ClipGui
            break
        Sleep 20
    }
    Check(!ClipGui, "编辑态焦点被别的窗口接走必须关闭（回归：编辑页点了别处不关）"
        . "（诊断 editing=" (ClipEditing ? 1 : 0) "）")
    try editWin.Destroy()
    ; ⑤ 退出编辑态后焦点仍应留在浮窗**内部**（具体哪个控件不重要：键盘消息按 hwnd 过滤，照样收得到）。
    ;   顺带钉一个实测事实：SetFocus 对顶层窗口不生效（焦点会落到浮窗里的某个 Static 上），
    ;   所以「失焦即关」不能只押在「窗口本身持有焦点」那条路上 —— 见 ⑥ 的 WM_ACTIVATE 路。
    ClipListOpen()
    MuteFocusClose()
    ClipListEnterEdit(1)
    ; 同 ④：MuteFocusClose 连控件事件一并摘了，本用例要验「退编辑态时控件事件不误关」——接回来
    ClipEditBox.OnEvent("LoseFocus", ClipEditOnLoseFocus)
    Check(ClipEditing, "焦点归还用例：应已进入编辑态")
    ClipEditLeave()
    Check(ClipGui ? true : false, "退出编辑态不应关掉浮窗")
    Check(ClipIsOwnHwnd(DllCall("GetFocus", "ptr")),
        "退出编辑态后焦点应仍在浮窗内（实际 " DllCall("GetFocus", "ptr") "）")
    ClipListClose()

    ; ⑥ 真实「失去激活」——「点了别处」在生产里的等价路径，也是「编辑页失焦不关」那条回归的兜底：
    ;   新建一个窗口并 Show()，它真的会把激活抢走，浮窗作为**顶层窗口**收到 WA_INACTIVE。
    ;   这条路与「焦点在浮窗的哪个控件上」无关，子控件持焦点时同样有效。
    ClipListOpen()
    Check(ClipGui ? true : false, "激活用例前置：浮窗应已打开")
    actWin := Gui("+AlwaysOnTop -Caption +ToolWindow", "")
    actWin.BackColor := "101010"
    actWin.Show("w120 h60")
    Sleep 200
    Check(!ClipGui ? true : false, "失去激活（别的窗口被激活）必须关闭浮窗 —— 列表态"
        . "（诊断 popupActive=" (ClipGui ? (WinActive("ahk_id " ClipGui.Hwnd) ? 1 : 0) : -1)
        . " actActive=" (WinActive("ahk_id " actWin.Hwnd) ? 1 : 0) "）")
    ; 编辑态同样必须关：用户复现的就是「列表态点别处会关、编辑页不关」
    ClipListOpen()
    ClipListEnterEdit(1)
    Check(ClipEditing, "激活用例前置：应已进入编辑态")
    actWin.Show("w120 h60")
    Sleep 200
    Check(!ClipGui ? true : false, "失去激活必须关闭浮窗 —— 编辑态（回归：编辑页点了别处不关）"
        . "（诊断 popupActive=" (ClipGui ? (WinActive("ahk_id " ClipGui.Hwnd) ? 1 : 0) : -1)
        . " actActive=" (WinActive("ahk_id " actWin.Hwnd) ? 1 : 0) "）")
    ; ⑦ WA_ACTIVE 不得关闭：与「失去激活」共用 0x0006，判据写错会变成「一被激活就自杀」
    ClipListOpen()
    popupHwnd := ClipGui.Hwnd
    PostMessage(0x0006, 1, 0, popupHwnd)
    Sleep 120
    Check(ClipGui ? true : false, "WA_ACTIVE 不应关闭浮窗")
    ; ⑧ 别的窗口失去激活要忽略：OnMessage 是本线程全局的，不按 hwnd 过滤就会误关浮窗
    PostMessage(0x0006, 0, 0, actWin.Hwnd)
    Sleep 120
    Check(ClipGui ? true : false, "别的窗口的 WA_INACTIVE 不应关闭浮窗")
    actWin.Destroy()
    ClipListClose()

    ; ---------------- 窗口期里的数据层回调（回归：控件还没建好就渲染）----------------
    ; 复现路径：ClipGui 已指向新建的浮窗、控件还没建好（ClipListOpen 是「先建 Gui、Show、再建控件」），
    ;   此时数据层改完历史会回调 ClipListRefreshIfOpen → ClipListRender —— 渲染摸到一堆 0 控件直接抛
    ;   「This value of type "Integer" has no property named "Visible"」，整条浮窗链路被打断
    ;   （真机上表现为「按了热键没反应」，日志里什么都看不出来）。
    ;   这里手工摆出这个状态：比等真实时序（别的程序改剪贴板 + 恰好撞上打开动作）确定得多。
    ClipListClose()
    winProbe := Gui("+AlwaysOnTop -Caption +ToolWindow")
    ClipGui := winProbe                  ; 手工进入窗口期：Gui 有了、控件没有
    ClipBuilt := false
    winProbe.Show("w120 h60")
    renderErr := ""
    try ClipListRefreshIfOpen()
    catch as e
        renderErr := e.Message
    Check(renderErr = "", "窗口期（已建 Gui、未建控件）里的数据层回调不得抛异常（实际 [" renderErr "]）")
    ClipGui := 0
    winProbe.Destroy()
    EnsureOpen()                         ; 收尾：浮窗能从窗口期恢复
    Check(ClipGui ? true : false, "窗口期用例收尾：浮窗应能重新打开")
    ClipListClose()                      ; 后面的空闲用例要求「浮窗是关着的」这个起点

    ; ---------------- 空闲自动关闭（防假死的兜底）----------------
    ; 设计行为：浮窗全程持有焦点，正常靠「失焦即关」收场；但浮窗若**根本没拿到焦点**
    ;   （热键被别的程序抢走 / 前台窗口不给焦点），WM_KILLFOCUS 永远不会来，浮窗就会一直压在
    ;   屏幕上、把输入法指示器按在隐藏态。兜底 = 连续 CLIP_IDLE_MS 没有任何交互（按键 / 点击 /
    ;   滚轮 / 鼠标移动）就自动关闭。
    ; ①② 用真实计时器验「计时器真的上了表、到点真的会关」与「有交互就不关」（间隔随超时值走，
    ;   见 ClipArmIdleTimer，故这里把超时改小后等它自己到点，而不是直接调 ClipIdleCheck）。
    CLIP_IDLE_MS := 400
    ClipListOpen()
    MuteFocusClose()     ; 测试进程无前台窗口，避免浮窗被回收
    Check(ClipGui ? true : false, "空闲用例：浮窗应已打开")
    Check(Abs(A_TickCount - ClipIdleSince) < 2000,
        "打开浮窗应刷新空闲起点（实际距现在 " (A_TickCount - ClipIdleSince) "ms）")
    Sleep 1200
    Check(!ClipGui, "空闲超过 CLIP_IDLE_MS 应自动关闭")
    Check(!IndicatorCaptureSuppress && IndicatorCaptureSuppressCount = 0,
        "空闲自动关闭也必须恢复输入法指示器，实际计数=" IndicatorCaptureSuppressCount)

    ; ② 有交互就不该关：每 160ms 投递一条 WM_MOUSEMOVE（真实交互链路，会刷新空闲起点），
    ;    累计时长已明显超过 CLIP_IDLE_MS，浮窗必须还活着
    ClipListOpen()
    MuteFocusClose()
    t0 := A_TickCount
    loop 6 {
        Sleep 120
        DllCall("PostMessage", "ptr", ClipGui.Hwnd, "uint", 0x200, "uptr", 0, "ptr", 0)
        Sleep 40                                   ; 让消息循环把这条消息处理掉（刷新时间戳）
    }
    Check(A_TickCount - t0 > CLIP_IDLE_MS,
        "前置：本用例累计时长应已超过 CLIP_IDLE_MS（实际 " (A_TickCount - t0) "ms）")
    Check(ClipGui ? true : false, "持续有交互（鼠标移动）时不应自动关闭")

    ; ③④⑤ 只看「策略」，与计时器无关：改用显式时间戳 + 直接调 ClipIdleCheck 驱动，结果确定且不耗时
    ;   （超时同时改回一个大值：免得准备步骤的耗时把浮窗提前关掉）
    CLIP_IDLE_MS := 60000

    ; ③ 编辑态、改过内容：同样按空闲关闭 —— 内容实时落库，关掉不丢（早期靠「改过就不关」
    ;   护着用户敲到一半的字，那是没有实时保存之前的事）
    ClipAdd("空闲用例甲", false)
    ClipListRender()
    ClipListEnterEdit(1)
    Check(ClipEditing, "空闲用例：应已进入编辑态")
    ClipEditBox.Value := "改过了"
    ClipEditChanged(ClipEditBox, "")              ; 模拟 Change 事件（程序化赋值不触发它）
    Check(ClipGetTextByDisplay(1) = "改过了", "前置：改动应已实时落库，实际 [" ClipGetTextByDisplay(1) "]")
    ClipIdleSince := A_TickCount - CLIP_IDLE_MS - 1000     ; 摆成「早已超时」
    ClipIdleCheck()
    Check(!ClipGui, "编辑态改过内容同样应按空闲关闭（内容已实时保存）")

    ; ④ 编辑态清空后空闲关闭：删除推迟到「离开编辑态」的收尾（关窗也算离开）
    ClipListOpen()
    MuteFocusClose()
    ClipListEnterEdit(1)
    Check(ClipEditing, "清空用例：应已进入编辑态")
    cntBefore := ClipItemCount()
    ClipEditBox.Value := ""
    ClipEditChanged(ClipEditBox, "")
    Check(ClipItemCount() = cntBefore, "清空编辑框时不应立刻删条目，实际 " ClipItemCount())
    ClipIdleSince := A_TickCount - CLIP_IDLE_MS - 1000
    ClipIdleCheck()
    Check(!ClipGui, "清空后空闲关闭：浮窗应关闭")
    Check(ClipItemCount() = cntBefore - 1, "关窗时才删除该条，实际 " ClipItemCount())

    ; ⑤ 编辑态 → 返回 → 列表态：空闲超时照旧生效
    ClipListOpen()
    MuteFocusClose()
    ClipAdd("空闲用例乙", false)
    ClipListEnterEdit(1)
    Check(ClipEditing, "返回用例：应已进入编辑态")
    ClipEditLeave()
    Check(!ClipEditing, "返回后应回到列表态")
    ClipIdleSince := A_TickCount - CLIP_IDLE_MS - 1000
    ClipIdleCheck()
    Check(!ClipGui, "回到列表态后，空闲超时应重新生效")
}

RunChecks()

; 清空数据后再退出：OnExit 的强制落盘只会写一个空文件，不会残留真实历史
ClipItems := []
ClipListClose()
try FileDelete(CLIP_STORE_FILE)
FileAppend "DONE failCount=" failCount "`n", resultFile
ExitApp failCount ? 1 : 0

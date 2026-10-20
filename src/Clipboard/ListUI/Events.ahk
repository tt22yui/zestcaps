; ==================================================================
; ListUI 子模块：Events（由 ListUI.ahk 机械拆分，仅搬运、逻辑不变）
; ==================================================================
;
; 职责：全部输入与事件入口——控件点击回调（行/置顶/纯文本/编辑/返回/粘贴）、
;       选中移动与滚动可视、以及 OnMessage 注册的键盘/滚轮/鼠标/焦点回调。
;
; ⚠️ 本文件只允许顶层函数定义：不得出现任何顶层可执行语句（赋值 / SetTimer / OnMessage 等），
;    否则会插进 ListUI.ahk 顶部的常量与会话状态初始化序列中间，改变加载顺序。
;
; 依赖的模块级常量与会话全局全部在 ListUI.ahk 中定义，函数内以 global 声明访问。

; ------------------------------------------------------------------
; 共享事件回调（首参即控件，Tag 携带行号）
; ⚠️ 第二参必须写成普通形参（info），绝不能写 `&info`：
;   v1 的 ByRef 习惯在 v2 里是「按引用传参」，而 Click 事件传进来的是一个整数，
;   绑定 ByRef 形参会直接抛「Parameter #2 ... requires a variable reference」，
;   于是**每次点击都失败且函数体一行都不执行**（表现为「点了没反应」）。
;   这条曾让整个浮窗的点击链路（粘贴 / 置顶 / 纯文本 / 编辑）全部失效。
; ------------------------------------------------------------------
ClipRowClick(ctrl, info) {
    ClipPasteRow(ctrl.Tag, false)
}

ClipPinClick(ctrl, info) {
    ClipPinToggleAnimated(ctrl.Tag)
}

ClipPlainClick(ctrl, info) {
    ClipPasteRow(ctrl.Tag, true)
}

ClipEditClick(ctrl, info) {
    ClipListEnterEdit(ctrl.Tag)
}

; 编辑态底部条的两个按钮：与键盘路径（Ctrl+Enter / Esc）走同一套收尾逻辑
; 「返回」：离开编辑态回列表（内容已实时保存；清空则在这一步删除该条）
ClipEditBackClick(ctrl, info) {
    ClipEditLeave()
}

ClipEditPasteClick(ctrl, info) {
    ClipEditPasteAndClose()
}

; ------------------------------------------------------------------
; 选中项移动 / 可见性
; 「选中行 -> 要粘的那条」是唯一的映射，所以选中行必须始终合法且可见，
; 否则用户看不到 Enter 会粘哪一条（早期只滚动、无选中，等于键盘不可用）
; ------------------------------------------------------------------
ClipMoveSel(delta) {
    global ClipSel
    ClipMoveSelTo(ClipSel + delta)
}

ClipMoveSelTo(row) {
    global ClipSel
    total := ClipItemCount()
    if total < 1
        row := 1
    if row < 1
        row := 1
    if row > total
        row := total
    if row = ClipSel
        return
    ClipSel := row
    ClipListRender()          ; 渲染收口处会调 ClipEnsureSelVisible 把视图跟上
}

; 把视图滚到选中行所在处（不改变选中项本身）
ClipEnsureSelVisible() {
    global ClipScroll, ClipSel
    maxScroll := Max(1, ClipItemCount() - CLIP_VISIBLE_ROWS + 1)
    if ClipSel < ClipScroll
        ClipScroll := ClipSel
    if ClipSel > ClipScroll + CLIP_VISIBLE_ROWS - 1
        ClipScroll := ClipSel - CLIP_VISIBLE_ROWS + 1
    if ClipScroll > maxScroll
        ClipScroll := maxScroll
    if ClipScroll < 1
        ClipScroll := 1
}

; 滚轮滚的是「视图」而不是选中项；选中项被滚出可见区时带到最近边界，
; 以维持「选中项永远可见」这条不变式
ClipDragSelIntoView() {
    global ClipScroll, ClipSel
    total := ClipItemCount()
    if ClipSel < ClipScroll
        ClipSel := ClipScroll
    if ClipSel > ClipScroll + CLIP_VISIBLE_ROWS - 1
        ClipSel := ClipScroll + CLIP_VISIBLE_ROWS - 1
    if ClipSel > total
        ClipSel := total
    if ClipSel < 1
        ClipSel := 1
}

; ------------------------------------------------------------------
; 键盘：OnMessage(0x100) —— 只处理本浮窗（含其子控件）的按键
; 未处理的键一律 return ""（return 1 / 非空值会吞掉系统默认处理）
; ------------------------------------------------------------------
ClipListOnKey(w, l, m, h) {
    global ClipGui, ClipEditing, ClipSel
    if !ClipGui || !ClipIsOwnHwnd(h)
        return ""
    ClipIdleTouch()                    ; 有按键就算交互（编辑框里打字同样走这条：控件属于本线程）
    if ClipEditing {
        if w = 0x1B {                      ; Esc：返回列表（内容已实时保存，不丢）
            ClipEditLeave()
            return 1
        }
        ; Enter：Ctrl+Enter 粘贴（与「粘贴」按钮同一个动作）；裸 Enter 留给 Edit 自身换行（多行输入的关键）
        if w = 0x0D && GetKeyState("Ctrl", "P") {
            ClipEditPasteAndClose()
            return 1
        }
        return ""
    }
    total := ClipItemCount()
    switch w {
        case 0x1B:   ; Esc：关闭
            ClipListClose()
            return 1
        case 0x0D:   ; Enter：粘贴「高亮选中的那一条」
            if total > 0
                ClipPasteRow(ClipSel, false)
            return 1
        case 0x26:   ; ↑：选中上一条
            ClipMoveSel(-1)
            return 1
        case 0x28:   ; ↓：选中下一条
            ClipMoveSel(1)
            return 1
        case 0x21:   ; PgUp：选中项上移一屏
            ClipMoveSel(-CLIP_VISIBLE_ROWS)
            return 1
        case 0x22:   ; PgDn：选中项下移一屏
            ClipMoveSel(CLIP_VISIBLE_ROWS)
            return 1
        case 0x24:   ; Home：选中最新一条
            ClipMoveSelTo(1)
            return 1
        case 0x23:   ; End：选中最早一条
            ClipMoveSelTo(total)
            return 1
    }
    return ""
}

; 滚轮：WM_MOUSEWHEEL(0x20A)
; wParam 的低 16 位是按键状态、**高 16 位是有符号的滚轮增量**（120 的整数倍，向下为负）。
; ⚠️ 必须按「有符号 16 位」解码，不能直接 (w >> 16)：
;   wParam 是无符号 32 位，向下滚一格的 wParam = 0xFF880000，
;   直接右移得到 65416（正数），再 /120 就是 545，滚一格会直接跳到最底。
;   实测对照：raw=0xFF880000 naive=65416 signed16=-120
ClipListOnWheel(w, l, m, h) {
    global ClipGui, ClipScroll, ClipEditing, ClipEditBox
    if !ClipGui || !ClipIsOwnHwnd(h)
        return ""
    ClipIdleTouch()                    ; 滚轮算交互
    delta := (w >> 16) & 0xFFFF
    if delta >= 0x8000
        delta -= 0x10000
    if delta = 0
        return ""
    ; 编辑态：滚轮翻输入框的文本视图，且**不要**动列表的滚动位置 ——
    ;   否则退出编辑态后列表会莫名其妙停在别处。
    ;   这里自己发 EM_LINESCROLL(0xB6)（lParam 为正向下，一格滚 3 行）并**吃掉**这条消息：
    ;   输入框现在带系统滚动条（只在文本超出可视区时显示，见建控件处的说明），
    ;   若返回 "" 让消息继续走默认处理，控件自己还会再滚 3 行 —— 一格变 6 行。
    if ClipEditing {
        SendMessage(0x00B6, 0, -3 * Round(delta / 120), ClipEditBox)
        return 1
    }
    total := ClipItemCount()
    if total > CLIP_VISIBLE_ROWS {
        maxScroll := Max(1, total - CLIP_VISIBLE_ROWS + 1)
        ; 一格 = 120；取整保证 ClipScroll 始终是整数（/ 结果在 AHK v2 是浮点）
        next := ClipScroll - Round(delta / 120)
        next := Max(1, Min(maxScroll, next))
        if next != ClipScroll {
            ClipScroll := next
            ; 滚轮只动视图；选中项被滚出可见区时带到最近边界（保持「选中一定可见」）
            ClipDragSelIntoView()
            ClipListRender()
        }
    }
    return ""
}

; 悬停：WM_MOUSEMOVE(0x200)
;   列表态：光标落在行内任意控件上都把「整行」点亮；
;   编辑态：列表行都隐藏着，改成给底部三个按钮做悬停反馈（此前按下去才有反应，毫无预告）
; 为什么列表要整行亮：只亮右侧 3 个图标按钮时，鼠标扫过一整行毫无反馈，
;   行看着不像能点（「单击即粘贴」的可发现性全靠这个底色）
ClipListOnMouseMove(w, l, m, h) {
    global ClipGui, ClipEditing, ClipHit, ClipHoverRow, ClipRows, ClipHoverTip
    if !ClipGui || !ClipIsOwnHwnd(h)
        return ""
    ; 鼠标在浮窗上移动算交互：系统只在光标真的动了才发 WM_MOUSEMOVE，光标停在浮窗里不动
    ;   是不会来的 —— 故「算交互」不会让浮窗因为鼠标恰好停在自己身上而永远不关
    ClipIdleTouch()
    ; 预约 WM_MOUSELEAVE：光标一移出浮窗，消息就全归别的窗口，浮窗再也收不到鼠标消息，
    ;   最后划过的那一行底色会一直留在屏幕上（一次预约只管一次移出，故每次移动都要重约）
    ;   底层手法（TRACKMOUSEEVENT 结构体大小等）与截图工具栏共用，见 Common\UiKit.ahk
    TrackMouseLeave(h)
    ; 工具按钮悬停提示：光标落在三个行内按钮（或编辑态操作条按钮）上才显示，落在行背景 / 空白
    ;   处清掉。与「整行高亮」互不影响：提示按控件 hwnd 判定，高亮按行判定。
    ClipTooltipSync(h)
    if ClipEditing {
        name := ClipTipHitName(h)
        if name != ClipHoverTip {
            ClipHoverTip := name
            ClipPaintTips()
        }
        return ""
    }
    ; h 就是收到 WM_MOUSEMOVE 的窗口：行内控件都注册了 Click（AHK 会自动补 SS_NOTIFY），
    ; 于是它们对命中测试可见，鼠标划过时消息直达「光标下那个控件」本身；
    ; 再把控件 hwnd 经 ClipHit 反查成「行槽位 → 当前显示行号」。
    ; ⚠️ 不要改用 MouseGetPos 的第 4 个输出参数：v2 里它是 ClassNN 字符串（不是控件对象），
    ;   写成 mCtrl.Hwnd 会在鼠标一划过浮窗就抛「String has no property named Hwnd」，
    ;   悬停高亮整条失效（异常还会被全局处理器吞掉，只表现为「扫过行没反应」）。
    slotIdx := ClipHit.Has(h) ? ClipHit[h] : 0
    row := slotIdx ? ClipRows[slotIdx].bg.Tag : 0
    if row = ClipHoverRow
        return ""
    old := ClipHoverRow
    ClipHoverRow := row
    ; 只重画变化的两行（旧悬停行与新悬停行），不整屏重渲染，避免闪烁
    if old
        ClipPaintRow(old)
    if row
        ClipPaintRow(row)
    return ""
}

; 鼠标移出（WM_MOUSELEAVE(0x2A3)）：清掉悬停高亮（预约见 ToolbarUI.ahk 里共用的 TrackMouseLeave）
; ⚠️ 必须先确认「移出的是不是当前亮着的那一行」：两行之间移动时，旧行的 LEAVE 可能晚于新行的
;   MOUSEMOVE 到达（都是投递消息），无条件清除会把刚点亮的新行也灭掉，鼠标停在行上却没有高亮。
ClipListOnMouseLeave(w, l, m, h) {
    global ClipGui, ClipEditing, ClipHit, ClipRows, ClipHoverRow, ClipHoverTip, ClipTipHwnd
    if !ClipGui || !ClipIsOwnHwnd(h)
        return ""
    ; 提示只在「移出的正是待显示 / 已显示提示的那个控件」时清：两个按钮之间移动时，旧控件的 LEAVE
    ;   可能晚于新控件的 MOUSEMOVE 到达（与行悬停同理），无条件清会让新按钮的提示闪一下。
    ;   用 ClipTipHwnd（待显示或已显示的目标）而非 HoverTipKeyOf，才能把「还没弹出就移走」的计时也取消。
    if (h = ClipTipHwnd)
        ClipTooltipClear()
    if ClipEditing {
        ; 编辑态点亮的不是行，而是操作条按钮（ClipHoverTip 存按钮名）
        name := ClipTipHitName(h)
        if name && name != ClipHoverTip
            return ""
        if ClipHoverTip != "" {
            ClipHoverTip := ""
            ClipPaintTips()
        }
        return ""
    }
    if !ClipHoverRow
        return ""
    slotIdx := ClipHit.Has(h) ? ClipHit[h] : 0
    row := slotIdx ? ClipRows[slotIdx].bg.Tag : 0
    if row && row != ClipHoverRow
        return ""
    ; 先改状态再重画：ClipPaintRow 是按当前 ClipHoverRow 决定底色的
    old := ClipHoverRow
    ClipHoverRow := 0
    ClipPaintRow(old)
    return ""
}

; 鼠标按下（WM_LBUTTONDOWN(0x201)）：算一次交互（刷新空闲计时）。
; 为什么单独挂钩子、而不在 7 个点击回调（点行 / 置顶 / 纯文本 / 编辑 / 三个操作条按钮）里各写一句：
;   这些回调都是「按下 → 抬起 → Click 事件」三步才到，且分散在多处；按下这一拍统一在窗口消息
;   层面就能截到，一处收口。消息必须原样放行（return ""），否则控件收不到按下、Click 事件失效。
; 注：点击通常伴随 WM_MOUSEMOVE，但不必然（鼠标不动直接按下去），故这一条不能省。
ClipListOnLButtonDown(w, l, m, h) {
    global ClipGui
    if !ClipGui || !ClipIsOwnHwnd(h)
        return ""
    ClipIdleTouch()
    return ""
}

; 失焦（点了浮窗之外）即关闭：AlwaysOnTop 浮窗若不自动消失会一直压在别的窗口上
; 延迟一拍关闭：销毁窗口不能在它自己的消息处理过程中同步做（与截图文本框提交同策略）
; ⚠️ 必须排除「焦点在浮窗内部迁移」：进入编辑态时焦点从窗口本身交给子 Edit，同样会收到
;   WM_KILLFOCUS；不过滤的话一进编辑态就自杀，表现为「点编辑按钮没反应」。
;   ⚠️ WM_KILLFOCUS 的 **wParam** 才是「将要获得焦点的窗口」（lParam 未使用），
;     用错参数会让浮窗永不自动关闭 —— 而「用错的那个参数」恰好总能被识别成自己人。
ClipListOnLostFocus(w, l, m, h) {
    if ClipIsOwnHwnd(w)
        return ""
    SetTimer ClipListClose, -10
    return ""
}

; 失去激活即关闭：点别的窗口时，**顶层窗口**一定会收到 WM_ACTIVATE(WA_INACTIVE)，
;   与「这时焦点在窗口本身还是某个子控件上」无关 —— 这正是上面 WM_KILLFOCUS 那条路的漏洞：
;   WM_KILLFOCUS 只投给**当前持有焦点的那个窗口**，焦点在子控件上时它收不到、OnMessage 也就看不到
;   （编辑态失焦不关、编辑完回到列表后焦点落在某个 Static 上时同样不关）。
;   WM_ACTIVATE 由系统投给顶层窗口，与实测有效的「焦点在窗口本身时的 WM_KILLFOCUS」同一投递类别。
; 无需「曾经拿到过焦点」这类前置判定：只有**曾经激活**的窗口才会收到 WA_INACTIVE，
;   浮窗从没拿到焦点时根本收不到这条消息（那种情况交给空闲超时兜底）。
; ⚠️ 必须按 hwnd 过滤：OnMessage 是本线程全局的，别的窗口失去激活也会回调到这里。
ClipListOnActivate(w, l, m, h) {
    global ClipGui
    if !ClipGui || h != ClipGui.Hwnd
        return ""
    if w != 0                      ; 0 = WA_INACTIVE（1 = WA_ACTIVE，2 = WA_CLICKACTIVE）
        return ""
    SetTimer ClipListClose, -10
    return ""
}

; 编辑态的失焦（挂在子 Edit 的 LoseFocus 事件上）。
; 为什么不能只靠上面的 WM_KILLFOCUS + OnMessage：
;   编辑态焦点在**子控件**上，真实的 WM_KILLFOCUS 是投给子控件的（用户复现：列表态点了别处会关，
;   编辑页不关）。AHK 的 OnMessage 监控到的是投给浮窗**窗口**的那一份 —— 合成 PostMessage 投给
;   子控件能收到（所以早期那条合成断言是假绿），真实的直投消息收不到。
;   控件事件由 AHK 自身的控件子类化派发，直投消息同样收得到，才是可靠的那条路。
; 判据用「本线程当前焦点是否还在浮窗内」（GetFocus 只对调用线程有效，正合适）：
;   · 焦点在浮窗自己的控件之间挪（点操作条按钮 / 编辑框 ↔ 窗口）→ 不关；
;   · 焦点被别的窗口接走（GetFocus 为空或不是自己人）→ 关。
; 覆盖的是 WM_ACTIVATE 覆盖不到的场景：焦点被**本进程别的窗口**接走、但激活没变
;  （例如焦点落到脚本自己的隐藏主窗口上）。
ClipEditOnLoseFocus(*) {
    global ClipGui, ClipEditing
    if !ClipGui || !ClipEditing
        return
    if ClipIsOwnHwnd(DllCall("GetFocus", "ptr"))
        return
    SetTimer ClipListClose, -10
}

; 消息是否来自本浮窗或其子控件
; （AHK 的 OnMessage 对同线程窗口消息统一回调，必须自行按 hwnd 过滤）
ClipIsOwnHwnd(h) {
    global ClipGui
    if !h || !ClipGui
        return false
    if h = ClipGui.Hwnd
        return true
    ; 子控件：用 GuiCtrlFromHwnd 还原（v2 无 WinGetParent，且本脚本只有这一个 GUI）
    ctrl := GuiCtrlFromHwnd(h)
    return ctrl ? (ctrl.Gui.Hwnd = ClipGui.Hwnd) : false
}

; ==================================================================
; 剪贴板列表 —— 浮窗 UI
; 形态：+AlwaysOnTop -Caption +ToolWindow 的无边框浮窗（深/浅双主题；外圈 1px 外框由 ClipFrame* 叠在最上层）
;   - 不加 WS_EX_NOACTIVATE：编辑态需要真实焦点接收键盘
;   - 不用 -DPIScale：行高按像素算，缩放会让行高在不同 DPI 下错位
;     （代价：Gui.Move 收的是逻辑像素，而光标/工作区是物理像素，落位必须先换算，
;       否则高分屏上浮窗会偏移到光标坐标的 1.25 倍处 —— 见 ClipListPosition）
;   - 落位在输入法指示器的位置（光标右下方，偏移 IND_OFFSET_X/Y；落点在打开时定，之后
;     不再跟随鼠标）：浮窗打开期间把指示器抑制掉、关闭后再恢复（见 ClipSuppressIndicator），
;     两者不会同时出现 —— 见 ClipPlacement / ClipListPosition
; 行结构：一个 Text 当行背景（同时是「点行即原样粘贴」的命中区）+ 三个 Text 当按钮；
;   行背景左对齐、行首带序号（" 1. "），预览按像素宽度截断（见 ClipPreviewByPx）——
;   早期用 Center 且按「字符数」截断，长文本会顶满一行并钻到右侧按钮底下，完全读不出来；
;   行背景与三个按钮**横向不重叠**：行背景只铺到按钮列左侧（CLIP_BG_W），按钮铺满行高占满右侧列。
;   ⚠️ 早期写法是「行背景铺满整行 + 按钮叠在上面」，并想当然认为「后建的按钮 z 序在上」——
;   AHK v2 实际相反：**先建的子控件在上层**，后建的会被压在下面。四个控件都注册了 Click
;   （AHK 会自动补 SS_NOTIFY，因而都对命中测试可见），于是最上层那张铺满整行的行背景
;   把三个按钮整个盖住：点行内任何位置都命中行背景 → 一律「点行粘贴」，按钮永远收不到点击。
;   现在靠「几何不重叠」从结构上根除，不再依赖 z 序语义（工具栏的装饰性外框之所以没事，
;   是因为它没注册 Click → 没有 SS_NOTIFY → 命中测试透明，消息会穿到下层控件）
; 行三态（必须整行同色，否则选中行像「色带中间挖了三个洞」）：
;   常态 surface / 悬停 surface_hover / 键盘选中 accent_wash + accent_text
; 操作模型：
;   鼠标——单击行 = 原样粘贴；行内三个按钮 = 置顶 / 纯文本粘贴 / 编辑；
;         编辑态 = 顶部标题条（第几条 + 实时字数）+ 输入卡片 + 底部「返回 / 粘贴」按钮。
;         输入**实时保存**（没有保存按钮，关掉浮窗也不丢）；「粘贴」= 把编辑后的内容粘回原窗口；
;         「返回」= 回列表继续挑。清空内容后**离开编辑态**才删除该条（实时保存期间「全选重打」
;         的中途空档不能把条目删掉）；快捷键 Ctrl+Enter 粘贴、Esc 返回。
;         输入卡片带纵向滚动条，**只在文本超出可视区时**出现（系统滚动条，见 ClipEditScrollbarSync）；
;         滚轮在编辑态翻输入框的视图，不动列表的滚动位置
;         进出编辑态有一段过渡：钉住「靠锚点的那条边」原地长大 / 缩小 + 形变补间 + 新态淡入
;         （列表态高度随条数、编辑态固定 10 行，直接切会硬切 + 突然长高「啪」一下；
;          形变与钉边规则见 ClipTransitionStart / ClipPinnedY）
;   键盘——↑↓ 移动「高亮选中项」，Enter 粘贴选中项，Home / End 到首尾，PgUp / PgDn 翻屏；
;         滚轮只滚动视图（选中项被滚出可见区时带到最近边界，保证「选中一定可见」）
; 兜底——空闲自动关闭：浮窗全程持有焦点，正常靠「失焦即关」收场；但浮窗也可能**根本没拿到焦点**
;   （热键被别的程序抢走 / 前台窗口不给焦点），这时 WM_KILLFOCUS 永远不会来，窗口就无声地一直压
;   在屏幕上，还把输入法指示器按在隐藏态。故再加一道时间兜底：连续 CLIP_IDLE_MS 毫秒没有任何
;   交互（按键 / 点击 / 滚轮 / 鼠标移动）就自己关掉 —— 见 ClipIdleCheck / ClipArmIdleTimer
; 事件分发：控件用 .Tag 携带行号 + 共享回调，滚动重定位时只需改 Tag，无需重建闭包
; 悬停：OnMessage(0x200)，用消息自带的目标 hwnd 在 ClipHit 里反查行（比逐控件坐标判定省事）
;   ⚠️ 别改用 MouseGetPos 的第 4 个输出参数：v2 里它是 ClassNN 字符串，不是控件对象
; 键盘：AHK v2 的 GUI 控件没有 KeyDown 事件，一律走 OnMessage(0x100)
;
; ⚠️ 控件池（重要）：AHK v2 的 Gui 对象没有 Remove()，GuiCtrl 也没有 Dispose()，
;   控件一旦创建就无法销毁。所以浮窗打开时就把 CLIP_VISIBLE_ROWS 行控件一次性建好，
;   之后只靠 Visible 开关与改 Text / Tag 来复用，编辑态的输入框也用同一套开关切换。
;   早期「每次渲染清空重建」的实现会把控件越堆越多（实测 3 行重建 3 次 = 24 个控件），
;   且旧控件仍在原位可见。
;
; ⚠️ 命名约束：消息回调一律加 On 前缀（ClipListOnKey / ClipListOnWheel …）。
;   AHK v2 函数名与变量名共用一个全局命名空间且不区分大小写，回调若叫 ClipListKey
;   会与 Hotkeys.ahk 的配置变量 ClipListKey 撞名，赋值时报
;   「This Func cannot be used as an output variable」
; ==================================================================

; ----- 浮窗几何与样式 -----
; 间距一律取 4px 基线栅格的倍数（参考 IBM Carbon 间距标度：2/4/8/12/16/24/32…，不随意离格）
CLIP_ROW_H        := 32      ; 行高（像素；4 的倍数）
CLIP_WIN_W        := 320     ; 浮窗宽度（像素，逻辑；125% 屏上约 400 物理像素）
CLIP_VISIBLE_ROWS := 10      ; 最多显示几行，超出滚动
CLIP_BTN_W        := 28      ; 行内按钮宽度（像素；4 的倍数）
CLIP_BG_W         := CLIP_WIN_W - CLIP_BTN_W * 3   ; 行背景宽度：止于按钮列左侧，与按钮不重叠（见 ClipListBuildControls 的说明）
CLIP_INDEX_W      := 32      ; 行首序号区宽度（像素，含 " 1. " 与左留白）
CLIP_FRAME        := 1       ; 1px 外框厚度（见 ClipFrameBuild/ClipFrameLayout：浅色下全靠它把面板与背景分开）
; ----- 编辑态几何（标题条 + 输入卡片 + 底部操作条，从上到下铺满整窗）-----
CLIP_EDIT_HEAD_H  := 24      ; 标题条高度（像素）
CLIP_EDIT_PAD     := 8       ; 输入卡片与窗口左右边的留白（像素）
CLIP_EDIT_GAP     := 8       ; 输入卡片与底部操作条之间的留白（像素；4 的倍数）
CLIP_TIP_H        := 32      ; 底部操作条高度（像素；与行高同高——按钮是舒服的点击目标）
CLIP_TIP_BTN_W    := 56      ; 「返回 / 粘贴」按钮宽度（像素，2 个汉字）
CLIP_TIP_GAP      := 4       ; 操作条控件之间的缝隙（像素；防止物理像素换算后差出 1px 重叠）
CLIP_EDIT_BOX_H   := CLIP_VISIBLE_ROWS * CLIP_ROW_H - CLIP_EDIT_HEAD_H - CLIP_EDIT_GAP - CLIP_TIP_H
CLIP_TEXT_PAD_X   := 12      ; 输入框内文本的左右留白（逻辑像素；贴边时首字紧挨边框，读起来憋）
CLIP_TEXT_PAD_Y   := 12      ; 输入框内文本的上下留白（逻辑像素；EM_SETMARGINS 只管左右，上下要靠 EM_SETRECT）
CLIP_COUNT_W      := 96      ; 标题条右侧「字数」区宽度（像素）
CLIP_ICON_FONT    := "Segoe MDL2 Assets"   ; 图标字体（Win10/11 自带；其字形字宽/字面高度一致，混排天然对齐）
CLIP_UI_FONT      := "Microsoft YaHei UI"  ; 正文/输入字体（Windows 对简体中文的官方推荐 UI 字体）
CLIP_UI_FONT_PT   := 9       ; 正文字号（磅）：9pt ≈ 12px，对应 Windows 类型阶梯的 Caption 12/16
CLIP_EDIT_FONT_PT := 10.5    ; 编辑输入字号（磅）：10.5pt ≈ 14px，对应 Windows 阶梯的 Body 14/20

; ----- 主题取色 -----
; 调色板与深浅色判定集中在 Common\Theme.ahk（全应用单一来源：剪贴板浮窗与截图工具栏同一套角色
; 与同一套浅/深值）。本模块只做转发，从而仍可脱离 Config 单独 include（见文件头）。
; 主题模式在 Theme.ahk：ThemeMode（"auto" 跟随系统，唯一面向用户的行为）。
ClipPal() {
    return ThemeClipPal()
}

; 取色器：未登记的 key 用洋红兜底（明显的调试色，别静默变黑）
ClipColor(name) {
    pal := ClipPal()
    return pal.Has(name) ? pal[name] : "FF00FF"
}

; ----- 帧间隔有个硬约束（实测，见 .trae\rules\lessons-learned.md）-----
; SetTimer 的真实最小间隔 ≈ 15.6ms（系统时钟节拍）：请求 1 / 5 / 10 / 15ms 实测都落在 ≈15.5ms，
; 而 16ms 会跨到下一个节拍变成 ≈23.4ms、20 / 30ms 变成 ≈31ms。**帧间隔一律写 15，别写 16**：
; 差 1ms 就让整段动画慢一半。下面的「时长」都按 ≈15.6ms/帧 估（不是按标称值乘）。

; ----- 进出编辑态的过渡（窗口形变补间 + 新态淡入，见 ClipTransitionStart）-----
CLIP_TRANS_FRAMES := 8       ; 补间帧数
CLIP_TRANS_MS     := 16      ; 每帧间隔（毫秒）：⚠️ 16ms 跨节拍 → 实际 ≈23.4ms，8 帧 ≈190ms（既有观感，不动）
CLIP_TRANS_ALPHA  := 128     ; 过渡起始透明度（0~255）：先把新态压暗再涨回不透明，掩掉内容硬切

; ----- 置顶 / 取消置顶的重排滑动（见 ClipPinToggleAnimated）-----
CLIP_REORDER_FRAMES := 16    ; 补间帧数：16 × ≈15.6ms ≈ 250ms（「移动」类过渡的常见时长）
CLIP_REORDER_MS     := 15    ; 每帧间隔（毫秒）
; 曲线用缓入缓出，而不是原先的缓出（outQuad）。实测抓帧对比：outQuad 起步一帧就吃掉 16% 的行程
; （满行程 288px 时首帧跳 46px）、末几帧又几乎不动 —— 观感是「窜出去 → 蹭到位」，正是「不够丝滑」
; 的主因；inOutQuad 首末都轻、中段快（同行程峰值 ≈34px/帧），整段连续。
CLIP_REORDER_EASE   := "inOutQuad"

; ----- 空闲自动关闭（防假死兜底，见文件头部说明）-----
; 连续这么多毫秒没有任何交互就自动关掉浮窗。编辑态**同样**按空闲关闭：内容实时落库，
; 关掉不丢东西（早期编辑态靠「改过就不关」护着用户敲到一半的字，那是不丢内容之前的事）。
; ⚠️ ≤0 表示关闭该功能（回归测试长跑期间用它，避免中途被自动关闭而随机失败）
CLIP_IDLE_MS      := 30000   ; 空闲多久自动关闭（毫秒）
; MDL2 图标码位（已用 GetGlyphIndicesW(GGI_MARK_NONEXISTING_GLYPHS) 逐一核实确有字形）
CLIP_ICON_PIN      := Chr(0xE840)   ; 未置顶（空心图钉）
CLIP_ICON_PIN_FILL := Chr(0xE842)   ; 已置顶（实心图钉）
CLIP_ICON_PLAIN     := Chr(0xE8A5)   ; 纯文本粘贴
CLIP_ICON_EDIT      := Chr(0xE70F)   ; 编辑
; 行内图标按钮与编辑态操作条按钮的悬停提示文本（图标没有文字，靠提示说明用途）。
; ⚠️ 提示必须显式登记并走全局 ToolTip()（见 ClipTooltipSync）：AHK v2 的 GuiControl **没有** .ToolTip
;   属性，`ctrl.ToolTip := "..."` 既不报错也不显示 —— 实测只是给对象挂了个自定义属性。
; ⚠️ 前缀用 CLIP_TOOLTIP_ 而非 CLIP_TIP_：后者是编辑态操作条的布局常量（CLIP_TIP_H / CLIP_TIP_BTN_W …），
;   含义是「提示条」不是「tooltip」，共用前缀会看不出哪个是哪一个。
CLIP_TOOLTIP_PIN   := "置顶 / 取消置顶（置顶项永远排在前面）"
CLIP_TOOLTIP_PLAIN := "纯文本粘贴（去掉首尾空白）"
CLIP_TOOLTIP_EDIT  := "编辑这条（输入即保存；清空后离开即删除）"
CLIP_TOOLTIP_BACK  := "回到列表（Esc）；内容已实时保存"
CLIP_TOOLTIP_PASTE := "把内容粘回原来的窗口（Ctrl+Enter）"
; 悬停提示改为「延迟显示」：光标在按钮上停住这么久才弹出，中途移动就收起（标准 Windows 提示行为）。
; 见 ClipTooltipSync / ClipTipShow。
CLIP_TOOLTIP_DELAY_MS := 1000
; 「移动」判定阈值（像素）：光标在**同一个控件**内挪动不超过这么多，仍算「停着」，不重置计时。
; 为什么需要：高灵敏度鼠标 / 触控板手放着不动也会持续发 WM_MOUSEMOVE，若把每一条都当「移动」，
;   就永远凑不满那一段「完全静止」，提示根本弹不出来（实测反馈：悬停半天什么也没有）。
CLIP_TOOLTIP_MOVE_PX := 3

; 行底色三态（常态 / 悬停 / 键盘选中）直接引用设计语言 token，且只在函数里读：
; ⚠️ 不能写成顶层常量 —— 本模块必须能脱离 Config.ahk 单独 include（单测就只 include
;   Clipboard 链），顶层执行时 UI_* 尚未定义，会直接抛「unset variable」。
;   常态 surface ／ 悬停 surface_hover ／ 选中 accent_wash + accent_text

; 行内预览可用像素宽（ClipPreviewByPx 按此截断；行背景宽 - 行首序号区）
CLIP_PREVIEW_PX  := CLIP_BG_W - CLIP_INDEX_W

; ----- 浮窗会话状态 -----
ClipGui       := 0            ; 列表浮窗 Gui 对象（0 = 未打开）
ClipBuilt     := false        ; 控件池是否已建好（ClipGui 非 0 **不等于** 控件已就绪，见 ClipListRender）
ClipRows      := []           ; 控件池：每项 {bg, pin, plain, edit, hwnd, hover}
ClipEmpty     := 0            ; 「剪贴板历史为空」占位 Text
ClipEditBox   := 0            ; 编辑态的多行 Edit 控件
ClipEditHead  := 0            ; 编辑态标题条：「编辑 · 第 N 条」
ClipEditCount := 0            ; 编辑态标题条右侧的实时字数
ClipEditTip   := 0            ; 编辑态底部操作条的提示文字
ClipEditBtnBack  := 0         ; 编辑态「返回」按钮
ClipEditBtnPaste := 0         ; 编辑态「粘贴」按钮
ClipHoverTip  := ""           ; 编辑态操作条上被悬停的按钮（"" / "back" / "paste"）
ClipScroll    := 1            ; 首个可见行下标（1 起始）
ClipPrevHwnd  := 0            ; 打开浮窗前的前台窗口（粘贴后回跳用）
ClipEditing   := false        ; 是否处于整窗编辑态
ClipEditRow   := 0            ; 编辑中的显示行号（进编辑态时定住：实时保存只改文本，不重排）
ClipEditItem  := 0            ; 编辑中的条目对象（写库按引用定位——行号会漂移，见 ClipSetTextByItem）
ClipHit       := Map()        ; 控件 hwnd -> 行槽位下标（把任意行内控件反查成整行）
ClipTooltips  := Map()        ; 控件 hwnd -> 悬停提示文本（三个行内工具按钮 + 编辑态操作条按钮）
ClipTipHwnd   := 0            ; 悬停提示当前「待显示 / 已显示」的控件 hwnd（0 = 无；见 ClipTooltipSync）
ClipTipShown  := false        ; 该控件的提示是否已经弹出（延迟到点后才为 true）
ClipTipAnchorX := 0           ; 当前待显示计时的起点光标位置（判断「有没有真的移动」，见 ClipTooltipSync）
ClipTipAnchorY := 0
ClipSel       := 1            ; 键盘选中的显示行号（1 起；↑↓ 移动，Enter 粘贴它）
ClipHoverRow  := 0            ; 鼠标悬停的显示行号（0 = 无；整行高亮用）
ClipAnchorX   := 0            ; 打开浮窗时的光标位置（物理像素）：落点只按它算（见 ClipListPosition）
ClipAnchorY   := 0
ClipIdleSince := 0            ; 最后一次交互的时刻（A_TickCount；空闲超时按它判，见 ClipIdleCheck）
ClipLastRect  := 0            ; 最近一次定位的窗口矩形（逻辑像素，与 Gui.Move 同一套）：过渡补间的起点
ClipTweenFrom := 0            ; 非 0 = 下一次定位要从这个矩形补间过去（进 / 退编辑态时置上）
ClipTrans     := 0            ; 正在跑的过渡状态 {from, to, tween}（0 = 没有；见 ClipTransitionStart）
ClipReorder   := 0            ; 正在跑的置顶重排滑动 {targets, tween}（0 = 没有；见 ClipReorderStart）
ClipBackColor := ""           ; 当前窗口底色名（列表态 surface / 编辑态 bg）：避免重复设置触发整窗重画

; ------------------------------------------------------------------
; 打开 / 关闭
; ------------------------------------------------------------------
ClipboardListToggle() {
    if ClipGui
        ClipListClose()
    else
        ClipListOpen()
}

ClipListOpen() {
    global ClipGui, ClipScroll, ClipPrevHwnd, ClipEditing, ClipEditRow, ClipSel, ClipHoverRow
    global ClipAnchorX, ClipAnchorY, ClipEditItem, ClipBackColor, ClipTipHwnd, ClipTipShown
    global ClipTipAnchorX, ClipTipAnchorY
    if ClipGui
        return
    ; 过渡状态不跨会话残留（关窗时已撤，这里再兜一次）：定时器若对着已失效的窗口跑会反复报错
    ClipTransitionAbort()
    ClipReorderAbort()
    ; 打开前按保留时间清理过期项：保证展示与后续操作都基于过滤后的列表（置顶项不受影响）。
    ; 放在记录锚点/读状态之前，后面的渲染与选中夹取自然只看剩下的条目
    ClipExpireNow()
    ; 记录打开前的活动窗口：浮窗会抢焦点，粘贴后要把焦点还回去
    ClipPrevHwnd := WinExist("A")
    ; 落点基准 = 打开瞬间的光标位置（物理像素）：之后每次渲染（点置顶 / 进编辑态 / 滚轮）
    ; 都按这个锚点定位，浮窗不会跟着鼠标跑。旧实现每次渲染都取实时光标，于是「点一下
    ; 置顶按钮」就会让浮窗整块跳到光标右下方（光标正落在按钮上）。
    CursorPos(&ClipAnchorX, &ClipAnchorY)   ; 取不到时保持上值（初始 0），与旧写法同为「(0,0) 兜底」
    ClipScroll := 1
    ClipSel := 1                  ; 打开时默认选中最新一条
    ClipHoverRow := 0
    ClipBackColor := ""           ; 丢弃上会话缓存的窗口底色名，让本次渲染重新按状态设一次
    ClipTipHwnd := 0              ; 悬停提示状态不跨会话残留
    ClipTipShown := false
    ClipTipAnchorX := 0
    ClipTipAnchorY := 0
    ClipEditing := false
    ClipEditRow := 0
    ClipEditItem := 0
    ClipIdleTouch()               ; 空闲计时从打开这一刻起算

    g := Gui("+AlwaysOnTop -Caption +ToolWindow")
    g.BackColor := ClipColor("bg")
    g.MarginX := 0
    g.MarginY := 0
    g.SetFont("s" CLIP_UI_FONT_PT, CLIP_UI_FONT)
    g.OnEvent("Escape", (*) => ClipListClose())
    ClipGui := g

    ; 先 Show 再渲染：AHK v2 里未 Show 的窗口对 WinExist / WinGetControlsHwnd
    ; 不可见，而后续按 hwnd 枚举控件的操作会抛「Target window not found」。
    ; Show 与建控件在同一执行步内完成，中间不插入绘制，故不会出现空白帧
    g.Show()
    ClipListBuildControls()
    ClipListRender()
    ; 消息钩子在 Show 之后注册：构造期的消息无需处理
    OnMessage(0x100, ClipListOnKey)
    OnMessage(0x20A, ClipListOnWheel)
    OnMessage(0x200, ClipListOnMouseMove)
    OnMessage(0x201, ClipListOnLButtonDown)
    OnMessage(0x2A3, ClipListOnMouseLeave)
    OnMessage(0x0008, ClipListOnLostFocus)
    OnMessage(0x0006, ClipListOnActivate)
    ClipArmIdleTimer()
    ; 落点一并写进日志：排查「按了热键没反应」时先分辨是浮窗没开、还是开到了屏幕外
    ;（高分屏上曾因物理/逻辑像素混用把浮窗整块甩到屏幕外，日志里却只有一句「已打开」）
    wr := Buffer(16)
    DllCall("GetWindowRect", "ptr", g.Hwnd, "ptr", wr)
    DebugLog("剪贴板: 列表浮窗已打开，共 " ClipItemCount() " 条，落点 "
        NumGet(wr, 0, "int") "," NumGet(wr, 4, "int") " "
        (NumGet(wr, 8, "int") - NumGet(wr, 0, "int")) "x" (NumGet(wr, 12, "int") - NumGet(wr, 4, "int")))
    ; 让输入法指示器退场：浮窗就落在它的位置上（见 ClipPlacement）。
    ; 放在最后一步，是为了前面任何一步抛异常时都不会把指示器按在隐藏态
    ClipSuppressIndicator(true)
}

ClipListClose() {
    global ClipGui, ClipEditing, ClipEditBox, ClipEditTip, ClipEditRow, ClipHit, ClipHoverRow, ClipRows, ClipSel
    global ClipEditBtnBack, ClipEditBtnPaste, ClipEditHead, ClipEditCount, ClipHoverTip
    global ClipIdleSince, ClipEditItem, ClipBuilt, ClipTooltips, ClipFrame, ClipBackColor
    if !ClipGui
        return
    ; 先撤掉空闲计时器：下面几步（注销钩子 / 销毁窗口）万一抛异常，它不能再对着已失效的会话状态触发
    SetTimer ClipIdleCheck, 0
    ; 关窗前把编辑态的收尾做掉：实时保存已经落了库，这里补的是「离开编辑时才处理」的那部分
    ;   （空文本 = 删除该条、去重、超长截断），见 ClipEditLeave
    ClipEditLeave()
    ; 与 ClipListOpen 末尾的抑制成对：这里尽早恢复，后面几步（注销钩子 / 销毁窗口）万一抛异常，
    ; 也不会把指示器一直按在隐藏态
    ClipSuppressIndicator(false)
    ; 先注销再销毁（与注册对称）：销毁过程中的按键会回调到已失效的会话状态
    OnMessage(0x100, ClipListOnKey, 0)
    OnMessage(0x20A, ClipListOnWheel, 0)
    OnMessage(0x200, ClipListOnMouseMove, 0)
    OnMessage(0x201, ClipListOnLButtonDown, 0)
    OnMessage(0x2A3, ClipListOnMouseLeave, 0)
    OnMessage(0x0008, ClipListOnLostFocus, 0)
    OnMessage(0x0006, ClipListOnActivate, 0)
    ; 撤掉过渡补间（含上面 ClipEditLeave 可能刚置上的待启动补间）：窗口马上销毁，
    ;   别再对着失效的控件跑帧；这里不动窗口本身，免得销毁前还闪一下
    ClipTransitionAbort()
    ClipReorderAbort()
    ; 提示是全局 ToolTip 窗口，与浮窗生命周期无关，必须显式清掉，否则会残留在屏幕上
    ClipTooltipClear()
    try ClipGui.Destroy()
    ; 控件对象随窗口一起失效，必须整池丢弃，否则下次打开会往已销毁的控件上写
    ClipGui := 0
    ClipBuilt := false
    ClipRows := []
    ClipFrame := []
    ClipEditBox := 0
    ClipEditHead := 0
    ClipEditCount := 0
    ClipEditTip := 0
    ClipEditBtnBack := 0
    ClipEditBtnPaste := 0
    ClipHoverTip := ""
    ClipEditing := false
    ClipEditRow := 0
    ClipEditItem := 0
    ClipHit := Map()
    ClipTooltips := Map()
    ClipSel := 1
    ClipHoverRow := 0
    ClipIdleSince := 0
    ClipBackColor := ""
}

; 空闲计时：每次真实交互都刷新一次时间戳（调用点见 ClipListOnKey / OnWheel / OnMouseMove /
; OnLButtonDown；打开浮窗时也算一次，避免「刚打开就按上一轮的旧时间戳被立刻关掉」）
ClipIdleTouch() {
    global ClipIdleSince
    ClipIdleSince := A_TickCount
}

; 按当前超时值给空闲计时器上表。
; 间隔取 min(1000, 超时)：超时被改小（回归测试会改成百毫秒级）时也能按比例更快跳到；
; 超时 ≤0 视为关闭该功能，直接把计时器撤掉（SetTimer 的 0 就是撤表）。
ClipArmIdleTimer() {
    global CLIP_IDLE_MS
    if CLIP_IDLE_MS <= 0 {
        SetTimer ClipIdleCheck, 0
        return
    }
    SetTimer ClipIdleCheck, CLIP_IDLE_MS < 1000 ? Max(50, CLIP_IDLE_MS) : 1000
}

; 空闲到点（SetTimer）：距离最后一次交互超过 CLIP_IDLE_MS 就关窗（见文件头部说明）。
; 列表态与编辑态一视同仁：编辑态的内容是**实时落库**的，关掉不丢东西 —— 这正是「编辑态也敢超时」
;   的前提（早期没有实时保存，只能靠「改过就不关」护着用户敲到一半的字）。
; ⚠️ 判定只看时间戳，不看鼠标在不在浮窗上：光标停在浮窗里不动不算交互，该关还是要关。
ClipIdleCheck() {
    global ClipGui, ClipIdleSince, CLIP_IDLE_MS
    if !ClipGui
        return
    if A_TickCount - ClipIdleSince < CLIP_IDLE_MS
        return
    DebugLog("剪贴板: 浮窗空闲超过 " CLIP_IDLE_MS "ms 无交互，自动关闭")
    ClipListClose()
}

; 数据层改完历史后调用：浮窗没开就是空操作，供 History.ahk 统一回调
ClipListRefreshIfOpen() {
    if ClipGui
        ClipListRender()
}

; ------------------------------------------------------------------
; 建控件：一次性把可见行与编辑态控件全部建好，之后只做显隐与改字
; ------------------------------------------------------------------
; ------------------------------------------------------------------
; 1px 外框：四根 1px 的 Text，**最先创建**（AHK v2 先建的子控件在上层）叠在内容最上层，
;   只压住内容最外圈 1px，视觉上就是一圈外框；不注册 Click → 无 SS_NOTIFY → 命中测试透明，
;   点击照常穿到下面的行/按钮。浅色下整块面板与浅背景靠它分开（见文件头）。
;   窗口尺寸随条目数/状态变化，故每次定位与补间都要 ClipFrameLayout 重铺一遍。
; ------------------------------------------------------------------
ClipFrameBuild() {
    global ClipGui, ClipFrame, CLIP_WIN_W, CLIP_FRAME, CLIP_ROW_H
    fg := ClipColor("border")
    ClipFrame := [
        ClipGui.Add("Text", "x0 y0 w" CLIP_WIN_W " h" CLIP_FRAME " Background" fg, ""),                     ; 上
        ClipGui.Add("Text", "x0 y0 w" CLIP_FRAME " h" CLIP_ROW_H " Background" fg, ""),                    ; 左
        ClipGui.Add("Text", "x0 y0 w" CLIP_WIN_W " h" CLIP_FRAME " Background" fg, ""),                     ; 下
        ClipGui.Add("Text", "x" (CLIP_WIN_W - CLIP_FRAME) " y0 w" CLIP_FRAME " h" CLIP_ROW_H " Background" fg, ""),  ; 右
    ]
}

; 把四根外框线铺到「当前窗口客户区」四边（w/h = 逻辑像素窗口尺寸）
ClipFrameLayout(w, h) {
    global ClipFrame, CLIP_FRAME
    if !IsObject(ClipFrame) || ClipFrame.Length < 4
        return
    try {
        ClipFrame[1].Move(0, 0, w, CLIP_FRAME)
        ClipFrame[2].Move(0, 0, CLIP_FRAME, h)
        ClipFrame[3].Move(0, h - CLIP_FRAME, w, CLIP_FRAME)
        ClipFrame[4].Move(w - CLIP_FRAME, 0, CLIP_FRAME, h)
    }
}

ClipListBuildControls() {
    global ClipGui, ClipRows, ClipEmpty, ClipEditBox, ClipEditTip, ClipHit, ClipTooltips
    global ClipEditBtnBack, ClipEditBtnPaste
    global ClipEditHead, ClipEditCount, ClipBuilt
    ClipRows := []
    ClipHit := Map()
    ClipTooltips := Map()
    ClipFrameBuild()
    y := 0
    ; 用 Loop 计数而非 for i in <数字>：AHK v2 数字不可枚举（无 Range() 内置函数）
    Loop CLIP_VISIBLE_ROWS {
        bx := CLIP_BG_W          ; 按钮列紧接行背景右缘，两者零重叠（见下）
        ; 行背景：铺「行首序号 + 预览文本」区（宽 CLIP_BG_W，**只到按钮列左侧**），
        ;   同时是「点行即原样粘贴」的命中区。
        ; 左对齐：行首放序号、其后是预览文本；居中/右对齐会让长文本钻到右侧按钮底下。
        ; ⚠️ 宽度必须止于按钮列左侧，不能铺满整行：AHK v2 **先建的子控件在上层**，
        ;   铺满整行的背景会把后面创建的三个按钮整个盖住 —— 点击全部落到背景上，
        ;   表现为「按钮没反应、点哪都直接粘贴」。靠几何不重叠根除，别依赖 z 序。
        ; ⚠️ 必须加 SS_NOPREFIX(0x80)：这张 Text 里装的是**用户内容**（条目预览），而静态控件
        ;   默认把 `&` 当助记符 —— 实测（截图对照）不写时 `q?a=1&b=2` 显示成 `q?a=1b=2`
        ;   （`&` 消失、后一个字符加下划线，URL 的查询参数看着少了一个），`a & b` 显示成 `a_b`。
        bg := ClipGui.Add("Text", "x0 y" y " w" CLIP_BG_W " h" CLIP_ROW_H
            " Left 0x200 +0x80 Background" ClipColor("surface") " c" ClipColor("text"), "")
        bg.OnEvent("Click", ClipRowClick)
        ; 三个行内按钮：铺满行高（与行背景同高，右侧列无缝隙），彼此与行背景都不重叠
        ; 置顶按钮：已置顶用实心图钉 + 强调色，一眼区分收藏项
        pin := ClipGui.Add("Text", "x" bx " y" y " w" CLIP_BTN_W " h" CLIP_ROW_H
            " Center 0x200 Background" ClipColor("surface") " c" ClipColor("text_dim"), CLIP_ICON_PIN)
        pin.SetFont("s9", CLIP_ICON_FONT)
        pin.OnEvent("Click", ClipPinClick)
        ClipTooltips[pin.Hwnd] := CLIP_TOOLTIP_PIN
        ; 纯文本粘贴按钮
        plain := ClipGui.Add("Text", "x" (bx + CLIP_BTN_W) " y" y " w" CLIP_BTN_W " h" CLIP_ROW_H
            " Center 0x200 Background" ClipColor("surface") " c" ClipColor("text_dim"), CLIP_ICON_PLAIN)
        plain.SetFont("s9", CLIP_ICON_FONT)
        plain.OnEvent("Click", ClipPlainClick)
        ClipTooltips[plain.Hwnd] := CLIP_TOOLTIP_PLAIN
        ; 编辑按钮
        btnEdit := ClipGui.Add("Text", "x" (bx + CLIP_BTN_W * 2) " y" y " w" CLIP_BTN_W " h" CLIP_ROW_H
            " Center 0x200 Background" ClipColor("surface") " c" ClipColor("text_dim"), CLIP_ICON_EDIT)
        btnEdit.SetFont("s9", CLIP_ICON_FONT)
        btnEdit.OnEvent("Click", ClipEditClick)
        ClipTooltips[btnEdit.Hwnd] := CLIP_TOOLTIP_EDIT
        ; 悬停命中表：登记整行 4 个控件 → 行槽位下标。
        ; 光标落在行内任意控件（含 3 个按钮）都要把「整行」点亮，否则行看着不像能点
        slotIdx := A_Index
        ClipHit[bg.Hwnd] := slotIdx
        ClipHit[pin.Hwnd] := slotIdx
        ClipHit[plain.Hwnd] := slotIdx
        ClipHit[btnEdit.Hwnd] := slotIdx
        ClipRows.Push({bg: bg, pin: pin, plain: plain, edit: btnEdit})
        y += CLIP_ROW_H
    }
    ; 空历史占位（居中一行）
    ClipEmpty := ClipGui.Add("Text", "x0 y0 w" CLIP_WIN_W " h" CLIP_ROW_H
        " Background" ClipColor("surface") " c" ClipColor("text_dim") " Center", "剪贴板历史为空")
    ; 编辑态：标题条（这是什么 / 正在改第几条 / 实时字数）+ 输入卡片 + 底部操作条，
    ;   同样一次建好，切换只改 Visible。
    ; ⚠️ 早期这里只放了一行 dim 文字「Ctrl+Enter 保存」，没有任何可点的入口 —— 用户拿鼠标操作时
    ;   找不到保存的地方（键盘快捷键不能是唯一的保存方式）。现在编辑态是实时保存，按钮换成
    ;   「返回 / 粘贴」，快捷键（Ctrl+Enter 粘贴 / Esc 返回）继续可用。
    ; 版面栅格：正文、操作条一律左右各留 CLIP_EDIT_PAD（卡片 8..312），标题条也照此对齐
    barRight := CLIP_WIN_W - CLIP_EDIT_PAD
    barY := CLIP_EDIT_HEAD_H + CLIP_EDIT_BOX_H + CLIP_EDIT_GAP
    ; 标题条左右两块同底色相邻（左块与字数之间留 4px 缝，避免物理像素换算后差出 1px 重叠）
    headW := barRight - CLIP_EDIT_PAD - CLIP_COUNT_W - 4
    ClipEditHead := ClipGui.Add("Text", "x" CLIP_EDIT_PAD " y0 w" headW " h" CLIP_EDIT_HEAD_H
        " Left 0x200 Background" ClipColor("bg") " c" ClipColor("text_dim"), "编辑 · 第 1 条")
    ; 右侧字数实时显示：长文本要粘进表单时，顺手能看到长度
    ClipEditCount := ClipGui.Add("Text", "x" (CLIP_EDIT_PAD + headW + 4) " y0 w" CLIP_COUNT_W
        " h" CLIP_EDIT_HEAD_H " Right 0x200 Background" ClipColor("bg") " c" ClipColor("text_dim"), "")
    ; 输入卡片：左右各留 CLIP_EDIT_PAD，与标题条、操作条之间靠底色自然分段
    ; ⚠️ 多行靠 Multi 声明，高度只给 H —— 不要用 R（行数）：AHK 的 Edit 里 **R 会覆盖 H**，
    ;   控件高度只按「N 行文字」算（实测 r8 ≈ 150 物理像素），而窗口高度是按整块算的，
    ;   于是输入框下方留出一大片空白，看着像窗口没画完。
    ; 纵向滚动条用**系统**滚动条：只在文本超出可视区时出现（开关见 ClipEditScrollbarSync）。
    ;   ⚠️ 代价（当初改成 -VScroll 的原因）：本机实测系统滚动条按**经典**（未主题化）样式绘制 ——
    ;   深色界面右边缘挂一条亮白滚动条，换主题名（DarkMode_Explorer / DarkMode_CFD）都不生效；
    ;   客户区边框同理（-E0x200），卡片外圈那圈浅色边框也交给留白与底色区分。
    ;   滚动条由 ShowScrollBar 开关（它连带增删 WS_VSCROLL 样式位），显示与否都不影响判定。
    box := ClipGui.Add("Edit", "x" CLIP_EDIT_PAD " y" CLIP_EDIT_HEAD_H
        " w" (CLIP_WIN_W - CLIP_EDIT_PAD * 2) " h" CLIP_EDIT_BOX_H
        " Multi +VScroll -E0x200 Background" ClipColor("surface") " c" ClipColor("text"), "")
    box.SetFont("s" CLIP_EDIT_FONT_PT, CLIP_UI_FONT)
    ClipEditBox := box
    ; 建好就同步一次：此刻文本为空、不超出，滚动条会被收起；排版矩形也在这里设上
    ClipEditScrollbarSync()
    ; 实时字数：Change 只在**用户输入**时触发（程序设值不触发，故 ClipListEnterEdit 自己补一次刷新）
    box.OnEvent("Change", ClipEditChanged)
    ; 编辑态失焦即关：走控件事件，不走 OnMessage（理由见 ClipEditOnLoseFocus 的说明）
    box.OnEvent("LoseFocus", ClipEditOnLoseFocus)
    ; 操作条从右往左排：最右是主操作「粘贴」（强调色；落库已实时完成，点它就把内容粘回原窗口），
    ; 其左是「返回」（次要动作，文字压暗一档）；与卡片右缘同一条竖线（barRight），控件之间留 2px：
    ; 按物理像素换算会四舍五入，相切也可能差出 1px 重叠
    hintW := barRight - (CLIP_TIP_BTN_W * 2 + CLIP_TIP_GAP * 2)
    ; 提示文字只留界面上看不出来的两条语义：输入即保存（没有保存按钮）、清空后离开即删除。
    ; 宽度有限（宽 320 下没有放快捷键提示的余量），文案要短
    ClipEditTip := ClipGui.Add("Text", "x" CLIP_EDIT_PAD " y" barY " w" (hintW - CLIP_EDIT_PAD) " h" CLIP_TIP_H
        " Left 0x200 Background" ClipColor("bg") " c" ClipColor("text_dim"), "输入即保存 · 清空后离开即删除")
    bx := hintW + CLIP_TIP_GAP
    ; 「返回」是次要动作：文字压暗一档，把注意力让给右侧的粘贴
    ClipEditBtnBack := ClipGui.Add("Text", "x" bx " y" barY " w" CLIP_TIP_BTN_W " h" CLIP_TIP_H
        " Center 0x200 Background" ClipColor("surface") " c" ClipColor("text_dim"), "返回")
    ClipEditBtnBack.OnEvent("Click", ClipEditBackClick)
    ClipTooltips[ClipEditBtnBack.Hwnd] := CLIP_TOOLTIP_BACK
    bx += CLIP_TIP_BTN_W + CLIP_TIP_GAP
    ClipEditBtnPaste := ClipGui.Add("Text", "x" bx " y" barY " w" CLIP_TIP_BTN_W " h" CLIP_TIP_H
        " Center 0x200 Background" ClipColor("accent_wash") " c" ClipColor("accent_text"), "粘贴")
    ClipEditBtnPaste.OnEvent("Click", ClipEditPasteClick)
    ClipTooltips[ClipEditBtnPaste.Hwnd] := CLIP_TOOLTIP_PASTE
    ; 控件全部就位：此后数据层的刷新回调才允许渲染（见 ClipListRender 的说明）
    ClipBuilt := true
}

; 输入框的「排版矩形」：EM_SETMARGINS（0xD3）只管左右，上下留不出距离（首行会顶在卡片上缘）——
;   改用 EM_SETRECT（0xB3），一次把上下左右都收进去。多行 Edit 的**换行宽度**也由这个矩形决定，
;   所以右 / 下边界要给到「客户区 - 留白」。
;   ⚠️ 该矩形的坐标**不随 A_ScreenDPI 缩放**（本进程 DPI 感知：Add(...) 的 w/h 由 AHK 按
;   A_ScreenDPI/96 放大，而消息里的坐标就是物理像素），所以留白要自己换算，否则 125% 屏上
;   12px 的留白只画成 9.6px 逻辑像素（实测过：不换算时看着还是贴边）。
;   滚动条显隐会改客户区宽度，故每次同步都重算一遍（实测重设矩形**不动**首可见行，视图不跳）
ClipEditApplyTextRect() {
    global ClipEditBox, CLIP_TEXT_PAD_X, CLIP_TEXT_PAD_Y
    if !ClipEditBox
        return
    fmt := Buffer(16)
    DllCall("GetClientRect", "ptr", ClipEditBox.Hwnd, "ptr", fmt)
    padXPx := Round(CLIP_TEXT_PAD_X * A_ScreenDPI / 96)
    padYPx := Round(CLIP_TEXT_PAD_Y * A_ScreenDPI / 96)
    NumPut("int", padXPx, fmt, 0)
    NumPut("int", padYPx, fmt, 4)
    NumPut("int", NumGet(fmt, 8, "int") - padXPx, fmt, 8)
    NumPut("int", NumGet(fmt, 12, "int") - padYPx, fmt, 12)
    try DllCall("SendMessage", "ptr", ClipEditBox.Hwnd, "uint", 0x00B3, "uptr", 0, "ptr", fmt)
}

; 输入框纵向滚动条：内容超出可视区才显示，否则收起。
; 判据是最老实的一条：把视图滚到**最底**再看首可见行号 —— 最后一屏从第 0 行开始，说明内容没超出；
;   滚完立刻还原视图（同一次消息处理内完成，中间不绘制，所以看不到跳动）。
;   ⚠️ 别改用 GetScrollInfo(SB_VERT) 的 nMax/nPage（看着更直接）：本机实测 ShowScrollBar 隐藏滚动条时
;   会**顺手抹掉 WS_VSCROLL 样式位**，而多行 Edit 只在带这个样式位时才维护滚动信息 ——
;   隐藏状态下拿到的是假数据（恒为 max=0 page=1），「超出」判断永远为假、滚动条再也出不来。
;   EM_LINESCROLL + EM_GETFIRSTVISIBLELINE 与样式位无关，用的又是控件自己的排版结果（含自动换行的行）。
; 客户区宽度随显隐变化（ShowScrollBar 隐藏时变宽回来，实测 354 → 375 物理像素），故每次都要同步
;   排版矩形，否则文本会钻到滚动条底下 / 收起后留着一条多余的白边。
; 进编辑态（设值后）与每次输入都要调：文本变长变短都会改变「是否超出」。
ClipEditScrollbarSync() {
    global ClipEditBox
    if !ClipEditBox
        return
    hwnd := ClipEditBox.Hwnd
    first := SendMessage(0x00CE, 0, 0, ClipEditBox)          ; EM_GETFIRSTVISIBLELINE
    SendMessage(0x00B6, 0, 30000, ClipEditBox)               ; EM_LINESCROLL：滚到底（越界自己夹取）
    atBottom := SendMessage(0x00CE, 0, 0, ClipEditBox)
    SendMessage(0x00B6, 0, first - atBottom, ClipEditBox)    ; 还原视图
    try DllCall("ShowScrollBar", "ptr", hwnd, "int", 1, "int", atBottom > 0 ? 1 : 0)
    ClipEditApplyTextRect()
}

; 标题条文字：正在编辑第几条 + 实时字数（空文本时也不改口 —— 「清空即删除」由操作条提示负责，避免重复）
ClipEditHeadRefresh() {
    global ClipEditHead, ClipEditCount, ClipEditRow, ClipEditBox
    if !ClipEditHead
        return
    ClipEditHead.Text := "编辑 · 第 " ClipEditRow " 条"
    ClipEditCount.Text := StrLen(ClipEditBox.Value) " 字"
}

; 输入框内容变化（每个按键都会来）→ 实时保存 + 刷新标题条字数。
; 空内容**不落库**：留到离开编辑态时按「删除该条」处理 —— 否则「全选重打」的中途空档就会把
;   条目删掉，接着敲的字也没地方落（见 ClipEditLeave 的说明）。
; ⚠️ Change 只在**用户输入**时触发，程序化赋值（进编辑态时的 .Value := text）不会触发，
;   故进编辑态不会产生一次多余的写库。
ClipEditChanged(ctrl, info) {
    global ClipEditBox, ClipEditItem
    ClipEditHeadRefresh()
    ; 滚动条显隐放在空值判断之前：清空后文本不再超出，滚动条要收回去
    ClipEditScrollbarSync()
    if ClipEditBox.Value = ""
        return
    ClipSetItemTextLive(ClipEditItem, ClipEditBox.Value)
}

; 编辑态整条「外壳」显隐（标题条 + 底部提示与两个按钮）
; 输入卡片由 ClipListRender / ClipEditHide 单独开关（它不属于这条外壳）
ClipEditBarVisible(on) {
    global ClipEditHead, ClipEditCount, ClipEditTip
    global ClipEditBtnBack, ClipEditBtnPaste
    ClipEditHead.Visible := on
    ClipEditCount.Visible := on
    ClipEditTip.Visible := on
    ClipEditBtnBack.Visible := on
    ClipEditBtnPaste.Visible := on
}

; 退出编辑态的显隐复位（提交 / 取消共用；列表侧的重绘由调用方负责）
ClipEditHide() {
    global ClipEditBox
    ClipEditBox.Visible := false
    ClipEditBarVisible(false)
}

; ------------------------------------------------------------------
; 渲染：把控件池映射到当前滚动位置上的条目
; 每行 4 个控件 = 行背景 + 置顶 + 纯文本 + 编辑
; ------------------------------------------------------------------
ClipListRender() {
    global ClipGui, ClipScroll, ClipEditing, ClipRows, ClipEmpty, ClipSel, ClipBuilt, ClipReorder
    ; ⚠️ 必须连控件池一起判：ClipListOpen 是「先建 Gui、Show、再建控件」，而数据层改完历史会回调
    ;   ClipListRefreshIfOpen → 这里 —— 数据层的回调（浮窗自己写剪贴板 / 别的路径加条目）若正好落在
    ;   这个窗口期（ClipGui 已赋值、控件还没建），渲染会摸到一堆 0 控件，抛
    ;   「This value of type "Integer" has no property named "Visible"」把整个浮窗链路打断（实测复现）。
    if !ClipGui || !ClipBuilt
        return
    ; 置顶滑动还没落定就重挂内容，控件会停在半路的 y 上、内容与位置对不上：先收尾再渲染
    if ClipReorder
        ClipReorderSettle()
    total := ClipItemCount()
    ; 置顶/删除后总行数会变，旧滚动偏移可能越界，先夹取
    maxScroll := Max(1, total - CLIP_VISIBLE_ROWS + 1)
    if ClipScroll > maxScroll
        ClipScroll := maxScroll
    if ClipScroll < 1
        ClipScroll := 1
    ; 选中行同样要夹取：删除 / 置顶重排 / 上限裁剪都会让旧行号失效
    if total < 1
        ClipSel := 1
    else if ClipSel > total
        ClipSel := total
    if ClipSel < 1
        ClipSel := 1
    ClipEnsureSelVisible()

    if ClipEditing {
        ; 编辑态：只留标题条与输入卡片、底部操作条（行与占位全部隐藏）
        ClipSetBackColor("bg")            ; 卡片之间的缝隙靠窗口底色区分，编辑态必须用 bg
        for slot in ClipRows {
            ClipHideRow(slot)
        }
        ClipEmpty.Visible := false
        ClipEditBox.Visible := true
        ClipEditBarVisible(true)
        ClipListPosition()
        return
    }

    ; 列表态：窗口底色改成与行同色（surface）。行在静止时铺满整窗、看不出底色，但置顶重排滑动中
    ;   行会短暂让位露底——底色若还是 bg 就会闪出一条不同色的缝；同色后这条缝与行连成一片，看不见。
    ClipSetBackColor("surface")
    ClipEditBox.Visible := false
    ClipEditBarVisible(false)
    ClipEmpty.Visible := (total = 0)
    Loop CLIP_VISIBLE_ROWS {
        slot := ClipRows[A_Index]
        row := ClipScroll + A_Index - 1
        if row > total {
            ClipHideRow(slot)
            continue
        }
        ClipListBindRow(slot, row)
    }
    ClipListPosition()
}

; 设置窗口底色（只在真的变了才设：Gui.BackColor 赋值会触发整窗重画，渲染每帧都调就白闪）
ClipSetBackColor(name) {
    global ClipGui, ClipBackColor
    c := ClipColor(name)
    if (c = ClipBackColor)
        return
    ClipBackColor := c
    try ClipGui.BackColor := c
}

; 行内四个控件整体显隐（空行与编辑态共用）
ClipHideRow(slot) {
    slot.bg.Visible := false
    slot.pin.Visible := false
    slot.plain.Visible := false
    slot.edit.Visible := false
}

; 把一个控件槽绑定到指定条目：改文字、改 Tag、改图标，再按三态上色，并显示
; Tag 携带的是「浮窗里看到的行号」，故滚动后必须逐行重挂
; 条目按显示行号取（ClipItems 是新近顺序，显示顺序是派生视图）
ClipListBindRow(slot, row) {
    it := ClipItemByDisplay(row)
    if !it {
        ClipHideRow(slot)
        return
    }
    slot.bg.Visible := true
    ; 行首序号 + 按「像素宽度」截断的预览（不是按字符数，见 ClipPreviewByPx 的说明）
    slot.bg.Text := ClipRowPrefix(row) ClipPreviewByPx(it.text, CLIP_PREVIEW_PX)
    slot.bg.Tag := row
    ; 置顶态只看图标字形（实心/空心图钉）；具体颜色由 ClipApplyRowColors 按三态统一决定，
    ; 否则「已置顶的选中行」会出现强调色落在靛墨底上看不清的问题
    slot.pin.Text := it.pinned ? CLIP_ICON_PIN_FILL : CLIP_ICON_PIN
    slot.pin.Visible := true
    slot.pin.Tag := row
    slot.plain.Visible := true
    slot.plain.Tag := row
    slot.edit.Visible := true
    slot.edit.Tag := row
    ClipApplyRowColors(slot, row, it.pinned)
}

; 行首序号：" 1. " / " 10. "（个位数补前导空格，数字列右对齐便于纵向扫读）
ClipRowPrefix(row) {
    if row < 10
        return "  " row ". "
    return " " row ". "
}

; ------------------------------------------------------------------
; 行三态上色：键盘选中 > 鼠标悬停 > 常态
; 行背景与行内三个按钮必须同为一种底色，否则选中行会像「色带中间挖了三个洞」
;（按钮是不透明 Text 控件，没法做成透明，只能整行跟着变）
; ------------------------------------------------------------------
ClipApplyRowColors(slot, row, pinned) {
    global ClipSel, ClipHoverRow
    selected := (row = ClipSel)
    hovered := (!selected && row = ClipHoverRow)
    bg := ClipColor("surface")            ; 常态
    textFg := ClipColor("text")
    pinFg := pinned ? ClipColor("accent") : ClipColor("text_dim")
    btnFg := ClipColor("text_dim")
    if selected {
        bg := ClipColor("accent_wash")    ; 选中：强调色的浅底 + 强调文字（浅=浅蓝底/深蓝字，深=深靛底/亮靛字）
        textFg := ClipColor("accent_text")
        pinFg := ClipColor("accent_text")
        btnFg := ClipColor("accent_text")
    } else if hovered {
        bg := ClipColor("surface_hover")  ; 悬停：比常态亮一档的灰
    }
    try slot.bg.Opt("Background" bg)
    try slot.bg.Opt("c" textFg)
    try slot.pin.Opt("Background" bg)
    try slot.pin.Opt("c" pinFg)
    try slot.plain.Opt("Background" bg)
    try slot.plain.Opt("c" btnFg)
    try slot.edit.Opt("Background" bg)
    try slot.edit.Opt("c" btnFg)
}

; 重画屏幕上某一行（悬停态变化时只动变化的那两行，不整屏重渲染，避免闪烁）
ClipPaintRow(row) {
    global ClipGui, ClipScroll, ClipRows
    if !ClipGui
        return
    slotIdx := row - ClipScroll + 1
    if slotIdx < 1 || slotIdx > CLIP_VISIBLE_ROWS
        return
    slot := ClipRows[slotIdx]
    if !slot.bg.Visible
        return
    it := ClipItemByDisplay(row)
    if !it
        return
    ClipApplyRowColors(slot, row, it.pinned)
}

; 工具按钮的悬停提示：延迟显示 / 一移动就收起。
; ⚠️ 不能用 GuiControl 的 .ToolTip 属性：AHK v2 的 GuiControl **没有**这个属性，赋值既不报错也不
;   显示（实测 HasProp("ToolTip") 为真，其实是挂在对象上的自定义属性，屏幕上什么都没有）。
;   控件提示只能走全局 ToolTip() —— 与截图工具栏同一套。ToolTip() 是全局单例，两端共用
;   Common\UiKit.ahk 的 HoverTip* 做归属协调（否则被别的模块顶掉后，同一控件内移动就不再重新显示）。
;   hwnd 归一：只对登记过提示的控件显示，其余（行背景 / 输入框 / 窗口自身）一律视为「无提示」。
;
; 行为（对齐标准 Windows 提示，但对抖动留余量）：光标停住不动满 CLIP_TOOLTIP_DELAY_MS 才弹出提示；
;   在**同一控件内**挪动不超过 CLIP_TOOLTIP_MOVE_PX 像素仍算「停着」，不重置计时（否则高灵敏度鼠标
;   手放着不动也在发 WM_MOUSEMOVE，提示永远等不到那一段「完全静止」）；换控件 / 真的移动 /
;   移出控件都会立刻收起并重新计时。于是「放着不动才出现、一动就没」，不会被划过时的一串提示闪到。
ClipTooltipSync(hwnd) {
    global ClipTooltips, ClipTipHwnd, ClipTipAnchorX, ClipTipAnchorY
    global CLIP_TOOLTIP_DELAY_MS, CLIP_TOOLTIP_MOVE_PX
    if !(hwnd && ClipTooltips.Has(hwnd))
        hwnd := 0
    mx := 0, my := 0
    CursorPos(&mx, &my)              ; 取不到时按 (0,0) 兜底（与 ClipAnchor 同一策略），不抛未赋值错误
    ; 同一控件内的小幅抖动：不算移动，保留现有计时（提示才弹得出来）
    if (hwnd && hwnd = ClipTipHwnd
        && Max(Abs(mx - ClipTipAnchorX), Abs(my - ClipTipAnchorY)) <= CLIP_TOOLTIP_MOVE_PX)
        return
    ClipTipHideNow()                 ; 换控件 / 真移动 / 落到无提示处：先收起
    ClipTipHwnd := hwnd
    ClipTipAnchorX := mx
    ClipTipAnchorY := my
    if !hwnd
        return
    SetTimer ClipTipShow, -CLIP_TOOLTIP_DELAY_MS    ; 负间隔 = 一次性计时；停够时间才弹
}

ClipTooltipClear() {
    ClipTipHideNow()
}

; 立即收起提示并取消待显示计时（移出控件 / 鼠标移动 / 窗口关闭共用）
ClipTipHideNow() {
    global ClipTipHwnd, ClipTipShown
    ClipTipHwnd := 0
    ClipTipShown := false
    SetTimer ClipTipShow, 0
    HoverTipHide("clipboard")
}

; 悬停计时到点：光标停住够久，弹出当前控件的提示（由 ClipTooltipSync 的 SetTimer 触发）
ClipTipShow() {
    global ClipTipHwnd, ClipTipShown, ClipTooltips, ClipGui
    if !ClipGui || !ClipTipHwnd || !ClipTooltips.Has(ClipTipHwnd) {
        ClipTipHideNow()
        return
    }
    ClipTipShown := true
    HoverTipShow("clipboard", ClipTipHwnd, ClipTooltips[ClipTipHwnd])
}

; 编辑态操作条：控件 hwnd → 按钮名（"" = 光标不在按钮上）
ClipTipHitName(h) {
    global ClipEditBtnBack, ClipEditBtnPaste
    if ClipEditBtnBack && h = ClipEditBtnBack.Hwnd
        return "back"
    if ClipEditBtnPaste && h = ClipEditBtnPaste.Hwnd
        return "paste"
    return ""
}

; 按 ClipHoverTip 重画操作条两个按钮的底色（悬停亮一档）；主按钮保持强调色系
ClipPaintTips() {
    global ClipEditBtnBack, ClipEditBtnPaste, ClipHoverTip
    try ClipEditBtnBack.Opt("Background" (ClipHoverTip = "back" ? ClipColor("surface_hover") : ClipColor("surface")))
    try ClipEditBtnPaste.Opt("Background" (ClipHoverTip = "paste" ? ClipColor("accent_btn_hover") : ClipColor("accent_wash")))
}

; ------------------------------------------------------------------
; 浮窗落位（纯几何，便于单测；所有参数必须同一坐标系下的像素）
;   落点就是**输入法指示器的位置**：光标右下方的 (offX, offY) 处（即 IND_OFFSET_X/Y），
;   指示器本来就在那儿出现。敢直接占它的位置，是因为浮窗打开期间指示器被抑制隐藏、
;   关掉浮窗再恢复（见 ClipSuppressIndicator）——两者不会同时出现，无需互相避让。
;   早期方案是「躲开、放到光标左下方」，绕行的代价是落点离光标很远，靠屏幕右侧时还得
;   整块翻到光标上方；改成「占位 + 让位」后规则只剩夹取：
;     ① 首选 (mx + offX, my + offY)；
;     ② 下方放不下 → 翻到光标上方（镜像留同样的缝：my - h - offY）；
;     ③ 最后夹进工作区（硬约束：宁可压住光标，也不能跑出屏幕）。
;   参数：mx,my 光标（调用方传的是「打开浮窗时的光标锚点」，见 ClipListPosition）；
;        w,h 浮窗；wa={l,t,r,b} 工作区；
;        offX,offY 相对光标的偏移，同时用作与工作区边缘的留缝
; ------------------------------------------------------------------
ClipPlacement(mx, my, w, h, wa, offX, offY) {
    yMin := wa.t + offY, yMax := wa.b - offY - h
    x := mx + offX
    y := my + offY                          ; ① 指示器位置（光标右下方）
    if (y > yMax)
        y := my - h - offY                  ; ② 下方放不下 → 翻到光标上方
    ; ③ 夹进工作区
    return {x: Round(Min(Max(x, wa.l + offX), wa.r - offX - w))
        , y: Round(Min(Max(y, yMin), yMax))}
}

; ------------------------------------------------------------------
; 定位：把浮窗搬到输入法指示器的位置（光标右下方），并让指示器在浮窗期间隐藏
; ⚠️ 坐标有两套，必须换算，否则高分屏上浮窗会甩到「光标坐标 × 缩放比」处：
;   · GetCursorPos / MonitorGetWorkArea 给的是**物理像素**；
;   · 本窗口没加 -DPIScale（见文件头），Gui.Move 的位置与尺寸都会被 AHK 按**所在显示器那一档**
;     缩放（`ClipDpiScale`），所以传进去的必须是**逻辑像素**。
;   实测 125% 屏上旧写法把浮窗放到光标坐标的 1.25 倍处（偏出约 290px），且夹取时混用
;   两套单位，右边会顶出屏幕。这里先统一换算成逻辑像素，再全部在逻辑像素下计算。
; ⚠️ 锚点用 GetCursorPos 取而不是 MouseGetPos：后者受全局 CoordMode 影响，而
;   CoordMode "Mouse","Screen" 是 Indicator 模块设的（本模块不该依赖别处的副作用）。
; 参数 mx/my 可选：传物理像素坐标（测试用）；默认 "auto" = 用**打开浮窗时记录的光标锚点**
;   （ClipAnchorX/Y，不是实时光标 —— 否则每次渲染都会重定位，点按钮时浮窗会跳）
;   不用内置 IsNumber() 判定（项目约定：见 lessons-learned，库曾同名覆盖过它）
; ⚠️ 进 / 退编辑态时**不重算落点**：ClipPlacement 会按新高度重新判断「放下 / 翻上」，
;   而两种状态高度不同（列表随条数、编辑态固定 10 行），高度一变就可能整窗翻面。此时改走
;   ClipPinnedY 钉住「靠锚点的那条边」从当前矩形派生，并把形变交给补间（见 ClipTransitionStart）
; ------------------------------------------------------------------
ClipListPosition(mx := "auto", my := "auto") {
    global ClipGui, ClipEditing, ClipAnchorX, ClipAnchorY
    global ClipLastRect, ClipTweenFrom, ClipTrans
    if !ClipGui
        return
    rowsShown := ClipEditing ? CLIP_VISIBLE_ROWS : Max(1, Min(CLIP_VISIBLE_ROWS, ClipItemCount()))
    h := rowsShown * CLIP_ROW_H
    if (mx = "auto" || my = "auto")
        mx := ClipAnchorX, my := ClipAnchorY
    WorkAreaAt(mx, my, &wl, &wt, &wr, &wb)
    ; 物理像素 → 逻辑像素（Gui.Move 与控件尺寸用的那套）；缩放比取**锚点所在显示器**那一档
    scale := ClipDpiScale(mx, my)
    lx := mx / scale, ly := my / scale
    wl /= scale, wt /= scale, wr /= scale, wb /= scale
    ; 指示器偏移是物理像素（它用 SetWindowPos 物理坐标定位），故换算到逻辑像素再套用
    offX := IND_OFFSET_X / scale, offY := IND_OFFSET_Y / scale
    p := ClipPlacement(lx, ly, CLIP_WIN_W, h, {l: wl, t: wt, r: wr, b: wb}, offX, offY)
    if ClipTweenFrom {
        ; 进 / 退编辑态：钉边派生上缘（不重算落点），形变交给补间
        from := ClipTweenFrom
        ClipTweenFrom := 0
        p.y := ClipPinnedY(from.y, from.h, h, ly, wt + offY, wb - offY - h)
        ClipTransitionStart(from, {x: p.x, y: p.y, w: CLIP_WIN_W, h: h})
        return
    }
    target := {x: p.x, y: p.y, w: CLIP_WIN_W, h: h}
    if ClipTrans {
        ; 过渡进行中又有渲染（数据层回调等）：只改目标，绝不中途硬跳 —— 否则动画白做还闪一下
        ClipTrans.to.x := target.x, ClipTrans.to.y := target.y
        ClipTrans.to.w := target.w, ClipTrans.to.h := target.h
    } else {
        ClipGui.Move(target.x, target.y, target.w, target.h)
        ClipFrameLayout(target.w, target.h)
        ClipLastRect := target
    }
}

; ------------------------------------------------------------------
; 进 / 退编辑态时浮窗的目标上缘（纯几何，便于单测）。
; 为什么不直接重算落点：ClipPlacement 的「下方放不下就翻到光标上方」按**新高度**重新判一次，
;   两种状态高度不等（列表 = 条数行，编辑态 = 10 行）时跨度一大就翻面 —— 整窗从光标下方
;   瞬移到上方（实测 300px 量级），看着像窗口被甩出去了。
; 这里改为钉住「靠锚点的那条边」：窗口在锚点下方就钉上缘（高度朝下长），在锚点上方就钉下缘
;   （朝上长），最后夹进工作区。空间不够时被夹取吸收（窗口会跨过光标，但绝不翻面）。
; ------------------------------------------------------------------
ClipPinnedY(fromY, fromH, h, ly, yMin, yMax) {
    y := (fromY >= ly) ? fromY : fromY + fromH - h
    return Round(Min(Max(y, yMin), yMax))
}

; ------------------------------------------------------------------
; 进出编辑态的过渡：窗口形变补间 + 新态淡入
; 为什么需要：两个状态高度不等（列表 = 条数行、编辑态 = 10 行），切换又是「同一帧内换掉整窗
;   内容」——硬切 + 突然长高看着就是「啪」一下。这里做两件事，把这次切换变成一段过渡：
;     ① 形变补间：从当前矩形插值到目标矩形（缓出、收尾软），顺带把「因工作区夹取而必须挪位」
;        的情况也变成滑动而非瞬移；
;     ② 淡入：换内容前先把窗口压暗到 CLIP_TRANS_ALPHA，再线性涨回不透明 —— 硬切发生在最暗的
;        那一帧，眼睛读到的是「淡入」而不是「换脸」。
; ⚠️ 只挂在「进 / 退编辑态」两个入口（ClipTweenFrom 只在那里置位）。滚动 / 改字数等高频渲染
;   必须保持瞬时定位，否则会拖成一串动画。
; ⚠️ 过渡中再次定位只在 ClipListPosition 里改目标；再切一次状态或关窗都会先收尾，
;   保证任何时刻只有一个定时器在跑。
; ------------------------------------------------------------------
ClipTransitionStart(from, to) {
    global ClipTrans, ClipLastRect, ClipGui
    global CLIP_TRANS_FRAMES, CLIP_TRANS_MS, CLIP_TRANS_ALPHA
    if !ClipGui
        return
    ClipTransitionAbort()           ; 上一段没跑完：直接接管
    ; 不能先「落到旧终态」再起新补间 —— 那一帧会把窗口弹到旧目标再拉回来，看着就是闪一下。
    ;   调用方给的 from 就是**当前在屏上**的矩形（ClipLastRect 逐帧更新），接着走即可。
    ClipTrans := {from: {x: from.x, y: from.y, w: from.w, h: from.h}
        , to: {x: to.x, y: to.y, w: to.w, h: to.h}}
    ClipLastRect := {x: from.x, y: from.y, w: from.w, h: from.h}
    ; 压暗到起始透明度：内容硬切就发生在这一帧上（先压暗、后换内容，用户看不到「切」本身）
    try WinSetTransparent CLIP_TRANS_ALPHA, "ahk_id " ClipGui.Hwnd
    ClipTrans.tween := AnimTweenNew({total: CLIP_TRANS_FRAMES, step: CLIP_TRANS_MS
        , ease: "outQuad", tick: ClipTransitionFrame, done: ClipTransitionFinish})
    AnimTweenRun(ClipTrans.tween)
}

; 每帧：几何走缓出（e）、透明度走线性（t）—— 两套曲线各管各的，观感是「先亮起来、再落定」
ClipTransitionFrame(tw, t, e) {
    global ClipTrans, ClipGui, ClipLastRect, CLIP_TRANS_ALPHA
    src := ClipTrans ? ClipTrans.from : 0
    dst := ClipTrans ? ClipTrans.to : 0
    if !src || !ClipGui {
        ClipTransitionFinish()
        return
    }
    x := Round(AnimLerp(src.x, dst.x, e)), y := Round(AnimLerp(src.y, dst.y, e))
    w := Round(AnimLerp(src.w, dst.w, e)), h := Round(AnimLerp(src.h, dst.h, e))
    a := Round(AnimLerp(CLIP_TRANS_ALPHA, 255, t))
    try {
        ClipGui.Move(x, y, w, h)
        ClipFrameLayout(w, h)
        WinSetTransparent a, "ahk_id " ClipGui.Hwnd
    } catch {
        ClipTransitionFinish()                ; 窗口被别的路径销毁：静默收尾，别让定时器反复报错
        return
    }
    ClipLastRect := {x: x, y: y, w: w, h: h}
}

; 收尾：撤定时器、落到终态、恢复不透明。幂等（没有过渡时是空操作），故关窗 / 再切换都能直接调
ClipTransitionFinish() {
    global ClipTrans, ClipGui, ClipLastRect
    t := ClipTrans
    ClipTrans := 0
    if t
        AnimTweenStop(t.tween)
    if !t
        return
    ClipLastRect := {x: t.to.x, y: t.to.y, w: t.to.w, h: t.to.h}
    if !ClipGui
        return
    ; 三步都吞异常：收尾路径可能在窗口刚被销毁 / 正在销毁时走到
    try ClipGui.Move(t.to.x, t.to.y, t.to.w, t.to.h)
    try ClipFrameLayout(t.to.w, t.to.h)
    try WinSetTransparent "Off", "ahk_id " ClipGui.Hwnd
}

; 关窗专用：只撤定时器与状态，**不动窗口**（窗口马上销毁，此时移动 / 改透明度只会闪一下）
; 也清 ClipTweenFrom：那是「已置位但还没轮到渲染」的待启动补间，跨会话残留会让下一次打开
;   的首次定位走补间（从 (0,0) 飞进来），必须在会话边界上一起清掉
ClipTransitionAbort() {
    global ClipTrans, ClipTweenFrom
    if ClipTrans
        AnimTweenStop(ClipTrans.tween)
    ClipTrans := 0
    ClipTweenFrom := 0
}

; ------------------------------------------------------------------
; 置顶 / 取消置顶的重排过渡（仅**鼠标点击**走这里；数据层 ClipTogglePinByDisplay 仍是纯翻转）
; 为什么需要：点置顶后条目会从原行**瞬移**到最上面，硬切太突兀。这里让它滑过去，分两种情况：
;   · 可见区内一次**纯置换**（重排前后可见的是同一批条目，只是顺序变了）→ 逐行从旧位补间到新位，
;     内容（序号 / 图钉态 / 配色）等落定后再统一重挂，避免「滑到一半就换脸」；
;   · 可见集变了（条目移出 / 移入可见区，例如浮窗已滚动）→ 退回「压暗换脸再淡入」，与进出编辑态同一套观感。
; 不在这里做的情况：编辑态没有列表行、控件尚未建好（窗口期），都直接走数据层（其内部会渲染）。
; ⚠️ 滑动期间任何一次普通渲染都会先 ClipReorderSettle 收尾（见 ClipListRender 开头），
;   否则会把内容重挂到停在半路的控件上（位置与内容对不上）。
; ⚠️ 被搬动的那一行在滑动前会被提到**所有行之上**（见 ClipRaiseRowZ）：行是一个个不透明子控件、
;   z 序按槽位固定，点下面某行置顶时它正好在最底层，否则会一路从别的行**下面**钻过去、每穿过一行
;   就被切掉半个字（实测抓帧：两行的序号/文字在同一个 32px 行带里互相压住）。
; ------------------------------------------------------------------
ClipPinToggleAnimated(row) {
    global ClipGui, ClipBuilt, ClipEditing, ClipScroll, ClipReorder
    if !ClipGui || !ClipBuilt || ClipEditing {
        ClipTogglePinByDisplay(row)
        return
    }
    ; 上一次滑动还没落定：先收尾，别把「半路的控件位置」当成重排前的基准
    if ClipReorder
        ClipReorderSettle()
    ; 记下重排前的可见条目（按槽位顺序，对象引用）
    before := []
    Loop CLIP_VISIBLE_ROWS {
        it := ClipItemByDisplay(ClipScroll + A_Index - 1)
        if !it
            break
        before.Push(it)
    }
    ; 数据层翻转，但先不渲染（渲染交给下面的滑动 / 淡入收口）
    if !ClipTogglePinByDisplay(row, false)
        return
    targets := ClipReorderTargets(before)
    if !targets {
        ClipFadeRelayout()               ; 可见集变了：淡入换脸
        return
    }
    ClipReorderStart(targets)
}

; 重排后的可见条目应与重排前是同一批（只是顺序不同）。是则返回「每个槽位要滑到的目标槽位」，
; 否则返回 0。条目是对象引用，用 ObjPtr 比身份（不能比值：同秒同文的两条内容一模一样）。
ClipReorderTargets(before) {
    global ClipScroll
    after := []
    Loop CLIP_VISIBLE_ROWS {
        it := ClipItemByDisplay(ClipScroll + A_Index - 1)
        if !it
            break
        after.Push(it)
    }
    if after.Length != before.Length
        return 0
    idx := Map()
    Loop after.Length
        idx[ObjPtr(after[A_Index])] := A_Index
    targets := []
    for b in before {
        p := ObjPtr(b)
        if !idx.Has(p)
            return 0
        targets.Push(idx[p])
    }
    return targets
}

; 起一段滑动补间：targets[i] = 第 i 个槽位的内容重排后应去的槽位（1 起始）
ClipReorderStart(targets) {
    global ClipReorder
    global CLIP_REORDER_FRAMES, CLIP_REORDER_MS, CLIP_REORDER_EASE
    moving := false
    carried := 1, travel := 0
    for i, tgt in targets {
        d := Abs(tgt - i)
        if (d > 0)
            moving := true
        if (d > travel) {                 ; 行程最长的那个槽位就是「被搬动的那一行」（置顶 / 取消置顶各只一个）
            travel := d
            carried := i
        }
    }
    if !moving {                          ; 顺序没变：不需要动画，直接渲染
        ClipListRender()
        return
    }
    ClipReorder := {targets: targets}
    ClipReorder.tween := AnimTweenNew({total: CLIP_REORDER_FRAMES, step: CLIP_REORDER_MS
        , ease: CLIP_REORDER_EASE, tick: ClipReorderFrame, done: ClipReorderSettle})
    ClipRaiseRowZ(carried)                ; 先提层再起动画：第一帧就是「卡片在上层」的样子
    AnimTweenRun(ClipReorder.tween)
}

; 把某个槽位的 4 个控件提到**所有行之上**（四根外框线若本就在行之上，则仍留在它们之下）。
; 静止时行与行不重叠、z 序无意义；只有滑动穿越才看得见，故只在起滑动时提一次，落定**不用**还原：
;   · 静止的各行 y 互不重叠 → 谁高谁低不影响显示，也不影响命中测试（点到的仍是那一行自己的控件）；
;   · 下一次滑动会把自己那一行提到「四根外框线之下、其余行之上」，仍然压住上一次提起来的行。
ClipRaiseRowZ(slot) {
    global ClipRows
    if (!IsObject(ClipRows) || slot < 1 || slot > ClipRows.Length)
        return
    ref := ClipZRefAboveRows()
    SWP := 0x0001 | 0x0002 | 0x0010      ; NOSIZE | NOMOVE | NOACTIVATE
    c := ClipRows[slot]
    try {
        for ctrl in [c.bg, c.pin, c.plain, c.edit]
            DllCall("SetWindowPos", "ptr", ctrl.Hwnd, "ptr", ref, "int", 0, "int", 0, "int", 0, "int", 0, "uint", SWP)
    }
}

; 见 ClipRaiseRowZ：返回「插在它后面 = 仍在四根外框线之下、但在所有行之上」的参考窗口（0 = 提到最上层）。
; 不去赌 AHK 的子控件 z 序约定（仓库里踩过坑，见 lessons-learned），而是直接问系统当前谁在上层：
; 沿子窗口链从最上层往下走，只要还是外框线就记下、碰到非外框线就停 —— 记下的最后一根就是「最低那根外框线」。
; 若最上层子窗口根本不是外框线（说明外框线本就不在行之上），退回 HWND_TOP：
; 两种情况都保持外框线原有的可见性，不会因为一次滑动凭空多出一圈边框。
ClipZRefAboveRows() {
    global ClipGui, ClipFrame
    if (!ClipGui || !IsObject(ClipFrame))
        return 0
    GW_CHILD := 5, GW_HWNDNEXT := 2
    isFrame := Map()
    for f in ClipFrame
        if f
            isFrame[f.Hwnd] := true
    h := DllCall("GetWindow", "ptr", ClipGui.Hwnd, "uint", GW_CHILD, "ptr")   ; 最上层子窗口
    ref := 0
    while (h && isFrame.Has(h)) {
        ref := h
        h := DllCall("GetWindow", "ptr", h, "uint", GW_HWNDNEXT, "ptr")       ; 往下走一层
    }
    return ref
}

; 推一帧：定时器（见 Common\Anim.ahk）与测试手工推帧共用 AnimTweenStep 这**一条**推进路径。
;   测试为去掉时序依赖而直接调本函数（见 test\Clipboard\test_clip_list_gui.ahk）；
;   落定后 ClipReorder 归 0，再调是空操作。
ClipReorderTick() {
    global ClipReorder
    if ClipReorder
        AnimTweenStep(ClipReorder.tween)
}

; 每帧：只动**位置**（内容等落定后由 ClipReorderSettle 统一重挂，避免滑到一半就换脸）
ClipReorderFrame(tw, t, e) {
    global ClipReorder, ClipRows, CLIP_ROW_H
    st := ClipReorder
    if !st
        return
    try {
        for i, tgt in st.targets {
            if (tgt = i)
                continue
            ; 起点 = 规范行位（i-1），终点 = 目标槽位（tgt-1）；Move 用的逻辑坐标与建控件时同一套
            y := Round((i - 1) * CLIP_ROW_H + (tgt - i) * CLIP_ROW_H * e)
            slot := ClipRows[i]
            slot.bg.Move(, y)
            slot.pin.Move(, y)
            slot.plain.Move(, y)
            slot.edit.Move(, y)
        }
    } catch {
        ClipReorderSettle()               ; 窗口被别的路径销毁：静默收尾，别让定时器反复报错
    }
}

; 收尾：控件归回规范行位 + 按新顺序重挂内容。两步在同一执行步内完成（不返回消息循环），故不闪。
; 归位后每个 y 上显示的仍是同一条（补间终点就是它该在的位置），所以「归位 + 重挂」看着是静止的。
; 幂等（没有滑动时是空操作），故 ClipListRender / 滑动起点 / 推帧收尾都能直接调。
ClipReorderSettle() {
    global ClipReorder
    if !ClipReorder
        return
    AnimTweenStop(ClipReorder.tween)
    ClipReorder := 0
    ClipRestoreRowPositions()
    ClipListRender()
}

; 关窗专用：只撤定时器与状态，**不动控件**（窗口马上销毁，此时移动只会闪一下）
ClipReorderAbort() {
    global ClipReorder
    if ClipReorder
        AnimTweenStop(ClipReorder.tween)
    ClipReorder := 0
}

; 把每个槽位的四个控件挪回规范行位（内容由随后的 ClipListRender 重挂）
ClipRestoreRowPositions() {
    global ClipRows, CLIP_ROW_H
    Loop CLIP_VISIBLE_ROWS {
        if (A_Index > ClipRows.Length)     ; 控件池已丢弃（关窗窗口期）：无可归位
            break
        slot := ClipRows[A_Index]
        y := (A_Index - 1) * CLIP_ROW_H
        try {
            slot.bg.Move(, y)
            slot.pin.Move(, y)
            slot.plain.Move(, y)
            slot.edit.Move(, y)
        }
    }
}

; 可见集变化（条目移出 / 移入可见区）时的兜底过渡：压暗 → 换内容 → 淡回，硬切发生在最暗的一帧。
; 复用进出编辑态的补间，只是 from == to（窗口不改变形）；没有可用矩形时退化为直接渲染。
ClipFadeRelayout() {
    global ClipGui, ClipLastRect
    if !ClipGui || !ClipLastRect {
        ClipListRender()
        return
    }
    ClipTransitionStart(ClipLastRect, ClipLastRect)
    ClipListRender()
}

; 物理像素 → AHK 逻辑像素的缩放比（本进程 DPI 感知，Gui.Move / 控件尺寸都会被 AHK 再缩放一次）
; ⚠️ 不能直接用 A_ScreenDPI：多显示器各自设了不同缩放时它给的是主屏（系统）那一档，光标在副屏上
;   就会按错的因子换算 —— 落点整体偏移，夹取用的工作区边界也跟着错。取法：用锚点问「它落在哪个
;   显示器」（MonitorFromPoint）→ 取该显示器的有效 DPI（GetDpiForMonitor）。
;   单屏 / 锚点在主屏时结果与 A_ScreenDPI 完全一致；API 拿不到（老系统）时回退到 A_ScreenDPI。
ClipDpiScale(px, py) {
    static MONITOR_DEFAULTTONEAREST := 2
    static MDT_EFFECTIVE_DPI := 0
    ; POINT 结构按值传：8 字节 = x 在低 32 位、y 在高 32 位（负数坐标靠补码天然成立）
    pt := (py << 32) | (px & 0xFFFFFFFF)
    hMon := 0
    try
        hMon := DllCall("MonitorFromPoint", "int64", pt, "uint", MONITOR_DEFAULTTONEAREST, "ptr")
    if hMon {
        dpiX := 0, dpiY := 0
        try {
            hr := DllCall("Shcore\GetDpiForMonitor", "ptr", hMon, "int", MDT_EFFECTIVE_DPI
                , "uint*", &dpiX, "uint*", &dpiY, "int")
            if (hr = 0 && dpiX >= 96)
                return dpiX / 96
        }
    }
    return A_ScreenDPI / 96
}

; ------------------------------------------------------------------
; 抑制 / 恢复输入法指示器（软调用，必须成对）
;   浮窗占的正是指示器那块位置（见 ClipPlacement），打开期间得让它让位，否则两个窗口叠在
;   一起；关掉浮窗再恢复，指示器会按当前光标状态自己淡入（鼠标回到文本上 = IBeam 时重现）。
;   经 Indicator.ahk 注册的 super-global 回调调用：只 include Clipboard 链的测试里该变量
;   不存在，IsSet 判定后跳过 —— 本模块不对 Indicator 模块产生硬依赖（同 Screenshot.ahk
;   的 SuppressIndicator，两个模块互不 include，故各自留一份这段软调用）。
;   引用计数在 Indicator 模块里维护，这里只管成对 on/off。
; ------------------------------------------------------------------
ClipSuppressIndicator(on) {
    global IndicatorCaptureSuppressFn
    if IsSet(IndicatorCaptureSuppressFn) && IsObject(IndicatorCaptureSuppressFn)
        try IndicatorCaptureSuppressFn.Call(on)
}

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
; 「粘贴」动作（按钮与 Ctrl+Enter 共用）：先收尾（实时保存之外的去重 / 清空即删除），
; 再把编辑后的内容粘回原窗口
ClipEditPasteAndClose() {
    global ClipEditBox
    text := ClipEditBox.Value
    ClipEditLeave()
    ClipPasteText(text)
}
ClipEditPasteClick(ctrl, info) {
    ClipEditPasteAndClose()
}

; ------------------------------------------------------------------
; 粘贴：写剪贴板 → 关闭浮窗 → 把焦点还给原窗口 → ^v
; plain=true 时先做纯文本清洗（去首尾空白），与原纯文本粘贴语义一致
; ------------------------------------------------------------------
ClipPasteRow(row, plain) {
    text := ClipGetTextByDisplay(row)
    if plain
        text := PlainTextClean(text)
    ClipPasteText(text)
}

; 粘贴指定文本（行点击粘贴与编辑态「粘贴」共用）；空文本直接返回，无内容可粘
ClipPasteText(text) {
    global ClipPrevHwnd
    if text = ""
        return
    ClipWriteClipboard(text)
    target := ClipPrevHwnd
    ClipListClose()
    ; 目标窗口在打开浮窗后可能已经没了（被关掉 / 进程退出）：这时**不能照样发 ^v** ——
    ;   浮窗已销毁，焦点会落在别的窗口上，内容粘进用户没预期的程序，而且从界面上看不出来。
    ;   文本已经写进剪贴板，直接不发，让用户自己决定粘到哪。
    if !ClipPasteTargetAlive(target)
        return
    ; 回跳原窗口再发 ^v：浮窗抢过焦点，直接发送会粘到浮窗自己身上
    if target {
        SetWinDelay(-1)
        WinActivate("ahk_id " target)
        SetWinDelay(20)
        Sleep 60
    }
    Send "^v"
}

; 目标窗口还能不能收这次 ^v。
;   · 没记录过目标（0：例如由别的路径直接调 ClipPasteText）：无从判断，交给当前焦点，尽力而为；
;   · 记录过就必须仍然存在 —— 不在就不发（理由见 ClipPasteText）。
;   ⚠️ 不能拿 WinActivate 的返回值代替判断：窗口不存在时它只是「没激活成功」，而焦点这时
;     可能已经自动落到别的窗口上，照样发 ^v 就粘错地方。
ClipPasteTargetAlive(target) {
    if !target
        return true
    return WinExist("ahk_id " target) ? true : false
}

; ------------------------------------------------------------------
; 编辑态：整窗切换为「顶部标题条（`编辑 · 第 N 条` + 实时字数）+ 输入卡片 + 底部操作条」
;   （控件在 ClipListBuildControls 里一次建好，这里只负责显隐与取值）
; 为什么不用行内编辑：30px 行高放不下多行输入与光标，且一次只改一条时
; 整窗切换比在行内塞控件更省心，误触概率也更小
; ------------------------------------------------------------------
ClipListEnterEdit(row) {
    global ClipGui, ClipEditing, ClipEditRow, ClipEditBox, ClipHoverRow, ClipHoverTip, ClipEditItem
    global ClipTweenFrom, ClipLastRect
    if !ClipGui || ClipEditing
        return
    it := ClipItemByDisplay(row)
    if !it
        return
    ; 记下当前矩形：下面的渲染会从它补间到编辑态矩形（钉边 + 淡入，见 ClipListPosition / ClipTransitionStart），
    ;   而不是按新高度重算落点（那会在屏幕下半部整窗翻面）
    ClipTweenFrom := ClipLastRect
    ClipEditing := true
    ClipEditRow := row
    ; 按**对象引用**记住在编辑哪一条：实时保存要写回它，而显示行号在编辑期间可能漂移
    ;   （比如浮窗自己写剪贴板 / 其它路径加了条目），按行号写会改到别人身上
    ClipEditItem := it
    ; 进编辑态前的悬停态一律清掉：列表行悬停不再有意义，操作条按钮也不该带着上次的高亮
    ClipHoverRow := 0
    ClipHoverTip := ""
    ClipTooltipClear()      ; 进编辑态时悬停的行内按钮已隐藏，其提示也要收起
    ClipPaintTips()
    ; Text 属性原样存取不翻译换行；多行输入要用 Value（内部走 CRLF 转换）
    ClipEditBox.Value := it.text
    ClipEditBox.Visible := true
    ClipListRender()
    ClipEditHeadRefresh()
    ; 文本（可能很长）已经进控件了，这时才谈得上「是否超出可视区」→ 决定滚动条是否出现
    ClipEditScrollbarSync()
    ClipEditBox.Focus()
    ; 光标放到开头，并清掉 WM_SETTEXT 带来的「全选」（否则接着输入会把整条内容替换掉）：
    ; 直接发 EM_SETSEL(0xB1)，不走注入按键 —— 注入按键在某些输入状态下根本到不了控件
    ; （本机实测 Send 的按键对任何窗口都不生效，而 SendMessage 直投消息有效）
    SendMessage(0x00B1, 0, 0, ClipEditBox)
}

; 离开编辑态（「返回」按钮 / Esc / 「粘贴」按钮 / 关窗前的收尾，全部走这里）：
;   · 文本实时落过库了，这里补的是「只能离开时才算得准」的那几件事 —— 空文本 = 删除该条、
;     去重、超长截断、上限裁剪（数据层 ClipSetTextByItem 一次做掉）；
;   · 空文本特意推迟到这一刻才删：实时保存期间「全选重打」的中途空档不能把条目删掉；
;   · 幂等：已经不在编辑态就是空操作，故「粘贴」之后再跟一次关窗不会重复写库。
ClipEditLeave() {
    global ClipGui, ClipEditing, ClipEditRow, ClipEditItem, ClipEditBox, ClipHoverTip
    global ClipTweenFrom, ClipLastRect
    if !ClipEditing
        return
    ; 退编辑态同样走补间（钉边 + 淡入）：先记下当前矩形，下面的渲染从它出发
    ClipTweenFrom := ClipLastRect
    it := ClipEditItem
    text := ClipEditBox.Value
    ; 先退出编辑态再写库：写库末尾会回调 ClipListRefreshIfOpen 重绘，此时编辑界面已收，
    ;   浮窗才会画回列表（与早期「保存」同一条理由）
    ClipEditing := false
    ClipEditItem := 0
    ClipHoverTip := ""
    ClipTooltipClear()      ; 退编辑态时操作条按钮已隐藏，其提示也要收起
    ClipPaintTips()
    ClipEditHide()
    ; 文本与库里一致就不写库：免得每次进出编辑都触发一次改写 + 去重 + 落盘调度
    if it && text != it.text {
        ; 写库被拒（条目已被别的路径删掉 / 被上限裁掉）也要把浮窗画回列表，不能停在编辑界面
        if !ClipSetTextByItem(it, text)
            ClipListRender()
    } else if ClipGui {
        ClipListRender()
    }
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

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
;
; 子模块（本文件是入口：常量 + 会话状态 + 开/关与空闲兜底，细节在下列文件）：
;   ListUI\Build.ahk    控件池装配（外框 / 行 / 按钮 / 编辑态控件与编辑控件同步）
;   ListUI\Render.ahk   控件池 → 数据的映射、行三态配色、悬停提示
;   ListUI\Motion.ahk   落位 / DPI 换算 / 进出编辑态的形变补间
;   ListUI\Reorder.ahk  置顶重排滑动
;   ListUI\Edit.ahk     编辑态进出 + 粘贴出口
;   ListUI\Events.ahk   点击回调 + 键盘 / 滚轮 / 鼠标 / 焦点事件
; ==================================================================

; ---- 子模块：只含函数定义（#Include 在加载期注册，与下面的常量初始化顺序无关）----
#Include "ListUI\Build.ahk"
#Include "ListUI\Render.ahk"
#Include "ListUI\Motion.ahk"
#Include "ListUI\Reorder.ahk"
#Include "ListUI\Edit.ahk"
#Include "ListUI\Events.ahk"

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


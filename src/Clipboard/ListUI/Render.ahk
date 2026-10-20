; ==================================================================
; ListUI 子模块：Render（由 ListUI.ahk 机械拆分，仅搬运、逻辑不变）
; ==================================================================
;
; 职责：把控件池映射到当前滚动位置上的条目（行背景/序号/文本/Tag、行三态配色），
;       以及悬停提示的显隐与命中反查（ClipTooltip* / ClipTip*）。
;
; ⚠️ 本文件只允许顶层函数定义：不得出现任何顶层可执行语句（赋值 / SetTimer / OnMessage 等），
;    否则会插进 ListUI.ahk 顶部的常量与会话状态初始化序列中间，改变加载顺序。
;
; 依赖的模块级常量与会话全局全部在 ListUI.ahk 中定义，函数内以 global 声明访问。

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

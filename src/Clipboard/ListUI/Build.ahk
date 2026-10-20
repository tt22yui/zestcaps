; ==================================================================
; ListUI 子模块：Build（由 ListUI.ahk 机械拆分，仅搬运、逻辑不变）
; ==================================================================
;
; 职责：把浮窗控件池一次性建好（外框 + 行 + 行内按钮 + 编辑态输入框/标题条/操作条），
;       以及编辑态控件的尺寸、滚动条、标题条同步。控件建好后只靠 Visible 与改 Text/Tag 复用。
;
; ⚠️ 本文件只允许顶层函数定义：不得出现任何顶层可执行语句（赋值 / SetTimer / OnMessage 等），
;    否则会插进 ListUI.ahk 顶部的常量与会话状态初始化序列中间，改变加载顺序。
;
; 依赖的模块级常量与会话全局全部在 ListUI.ahk 中定义，函数内以 global 声明访问。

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

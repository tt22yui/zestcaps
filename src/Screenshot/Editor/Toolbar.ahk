; ==================================================================
; Editor 子模块：Toolbar（由 Editor.ahk 机械拆分，仅搬运、逻辑不变）
; ==================================================================

; 「选区→编辑」过渡动画的当前实例（0=无）。销毁工具栏前必须经 _ToolbarTransitionStop() 中止：
; 动画定时器会在窗口销毁途中继续 Move/WinSetTransparent，而 WinSetTransparent 已把 row2 变成
; 分层窗口，分层窗口在动画途中被 Destroy 偶发死锁。
global ToolbarTransitionAnim := 0

; 过渡参数（补间按帧推进，见 Common\Anim.ahk）：帧数 × 每帧毫秒。
; ⚠️ 每帧毫秒写 15：SetTimer 的真实最小间隔 ≈15.6ms（系统时钟节拍），写 16 会跨节拍变 ≈23.4ms。
;   10 帧 × ≈15.6ms ≈ 156ms，对齐改造前「按实际耗时 160ms」的墙钟时长。
TOOLBAR_TRANS_FRAMES := 10
TOOLBAR_TRANS_MS     := 15

; ------------------------------------------------------------------
; 悬浮工具栏：快捷路径（单击窗口截图）进入编辑时的构建入口
; ------------------------------------------------------------------
; 快捷路径（单击窗口截图，无选区微调阶段）进入编辑：row1 走与拖框路径完全相同的两段式
;   第一段：按「选区阶段」建 row1（第 7 槽位 = 滚动截图，撤销隐藏）
;   第二段：EditorPromoteSelectionToolbar 补 row2、切阶段、播过渡动画，并顺手把槽位换成撤销
; 为什么不再一次建两行：那样第 7 槽位会直接落在「撤销可见」的终态，同一个按钮在两条路径下
; 长相不同，且单击窗口后彻底失去滚动截图入口。
; region：选区矩形，仅用于给过渡动画一个「从选区下方滑向编辑窗」的起点（可省略）。
EditorCreateToolbar(region := 0) {
    global EditorHwnd, EditorToolbar, ToolbarPhase
    if EditorToolbar
        return  ; 已被选区 promote，不该走全量（防御）
    ; dpiFrom 传编辑窗：它此刻已显示、DPI 有效，避开「临时 Show 到鼠标位置读 DPI」那条分支
    ; ——那条分支会闪一个 10x10 的窗口，而这里编辑窗已经显示，闪现正好压在图片上。
    ScreenToolbarCreateRow1(EditorHwnd)
    ToolbarPhase := "selection"
    EditorPromoteSelectionToolbar(region)
}

; ------------------------------------------------------------------
; 构建工具栏第一行（工具 + 保存/钉屏/复制）：选区与编辑共用同一行、跨阶段持久
; dpiFrom > 0：复用该已显示窗口 DPI（编辑窗路径）；否则按选区写法临时显示读鼠标所在屏 DPI
; phase：构建时第 7 槽位显示谁 —— "selection"=滚动截图（默认）/ "editor"=撤销。
;        进入编辑统一由 EditorPromoteSelectionToolbar → EditorHideScrollButton 完成切换，
;        所以「拖框」与「单击窗口」两条入口都从 selection 起步，槽位切换时机与最终长相一致。
; 幂等：已存在则直接返回，避免同一控件二次 OnEvent 注册（AHK v2 二次注册是追加 handler）
; ------------------------------------------------------------------
ScreenToolbarCreateRow1(dpiFrom := 0, phase := "selection") {
    global EditorToolbar, EditorToolbarW, EditorToolbarH
    global EditorToolButtons
    global EditorScrollButton, EditorUndoButton
    global ToolbarHoverActive
    global EDIT_TB_BG, EDIT_TB_SEP
    if EditorToolbar
        return EditorToolbar
    ; 按当前系统主题刷新工具栏配色（「打开即定」：切系统主题后下次打开才变）
    ThemeApplyScreenshotTokens()
    ; 防御性重置（正常流程中清理函数已清空，这里兜底防重复调用时累积）
    EditorToolButtons := Map()
    ; 主题面板（深浅随系统，见 ThemeApplyScreenshotTokens），微软雅黑字体（按钮统一 24 高：文字按钮/色块/分隔线对齐）
    ; +E0x08000000(WS_EX_NOACTIVATE)：工具栏不抢焦点/不激活，点击无需「先激活再点击」，
    ; 首次点击即触发按钮（否则从其它前台应用切来时首击会被激活吞掉，表现为「点了没反应」）
    EditorToolbar := Gui("-Caption +AlwaysOnTop -DPIScale ToolWindow +E0x08000000")
    EditorToolbar.BackColor := EDIT_TB_BG
    EditorToolbar.SetFont("s11", "Microsoft YaHei")
    tb := EditorToolbar
    if dpiFrom > 0
        SetToolbarDpiScale(dpiFrom)
    else {
        ; 未 Show 的窗口无有效 DPI：先临时显示到鼠标位置读取所在显示器 DPI，再按缩放因子建控件
        MouseGetPos &dpiX, &dpiY
        tb.Show("NA x" dpiX " y" dpiY " w10 h10")
        SetToolbarDpiScale(tb.Hwnd)
        tb.Hide()  ; 读完 DPI 立即隐藏，剩余构建全程不可见，仅以离屏方式量尺寸
    }
    tb.MarginX := ToolbarDpi(6)
    tb.MarginY := ToolbarDpi(5)
    ; 通用扁平按钮悬停状态（选区工具栏与编辑窗工具栏共用同一套窗口级鼠标处理）
    tb.HoverState := ToolbarHoverState()
    ToolbarHoverActive := tb.HoverState
    tb.HoverState.selFn := EditorIsSelectedTool.Bind(EditorToolButtons)  ; 仅工具按钮参与选中态

    ; 工具按钮区（PixPin 风格：矩形 / 箭头 / 椭圆 / 文本 / 马赛克 / 画笔，选中态由 EditorToolbarRefresh 刷新）
    ; 点击行为由 ToolbarPhase 分流：选区阶段=选工具+自动选第1色+进入编辑；编辑阶段=仅切工具
    ; 图标改为**自绘矢量图标**（Common\VectorIcon.ahk）。为什么从这一组开始换：它们正是图标字体
    ; 最将就的地方 —— 几何字形各自字面大小/基线不一（旧实现用 Segoe UI Symbol 时混排歪斜），
    ; 「文本 T」MDL2 没有直译字形、只能拿 Segoe UI Semibold 顶替，「画笔」也只能借铅笔 E70F；
    ; 而矢量图标能逐笔画调线宽/透明度、按 DPI 精确缩放，18px 下比 15pt 字形更挺。
    ; 系统动作类（保存/钉屏/复制/撤销/滚动）继续用 Segoe MDL2 Assets：那些字形本身设计得好。
    tools := [["rect", "矩形"], ["arrow", "箭头"], ["ellipse", "椭圆"], ["text", "文本"], ["mosaic", "马赛克"], ["brush", "画笔"]]
    ; 选中底条延后统一创建：AddSelBar 会新建控件，若插在按钮链中间，后续 "x+m" 会以底条为基准
    ; 定位（底条在按钮右下角），整排按钮会被逐个错开。
    barHosts := []
    for t in tools {
        c := tb.HoverState.AddVectorIcon(tb, t[1], ToolbarToolClick.Bind(t[1]), t[2])
        barHosts.Push([c, t[1]])
        EditorToolButtons[t[1]] := c
    }

    ; 分隔线 + 输出按钮：保存 / 钉屏 / 复制（复制最右），点击行为由 ToolbarPhase 分流
    ; 系统动作类统一用 Segoe MDL2 Assets（E74E 保存 / E840 钉屏 / E8C8 复制）
    ToolbarSeparator(tb)
    ; 文字识别：选区阶段识别选区画面，编辑阶段识别合成后的整张图（EditorRenderFull）。
    ; 放在分隔线之后、滚动截图之前：两阶段都在，不需要像滚动/撤销那样做槽位互斥替换，
    ; 工具栏宽度也不会在阶段切换时变化。
    tb.HoverState.AddVectorIcon(tb, "ocr", ToolbarOcrClick, "文字识别")
    ; 第 7 槽位：选区阶段=「滚动截图」，编辑阶段=「撤销」——两枚按钮**叠在同一槽位互斥显示**。
    ; 旧实现进编辑时只把滚动按钮隐藏、槽位留空，于是分隔线到「保存」之间出现 ~42px 断档，
    ; 看起来像少了一个按钮；现在用同样宽度的「撤销」把它补上，槽宽不变 → 工具栏中心不动，
    ; 也不会重现「进编辑时整条往右挪」的副作用（见 EditorHideScrollButton 注释）。
    EditorScrollButton := tb.HoverState.AddIcon(tb, Chr(0xEC8F), "Segoe MDL2 Assets", ToolbarScrollClick, "滚动截图")  ; ScrollUpDown
    EditorScrollButton.GetPos(&slotX, &slotY)
    tb.HoverState.AddIcon(tb, Chr(0xE74E), "Segoe MDL2 Assets", ToolbarOutputClick.Bind("save"), "保存")
    tb.HoverState.AddIcon(tb, Chr(0xE840), "Segoe MDL2 Assets", ToolbarOutputClick.Bind("pin"), "钉屏")  ; 实心图钉 PinnedFill
    tb.HoverState.AddIcon(tb, Chr(0xE8C8), "Segoe MDL2 Assets", ToolbarOutputClick.Bind("copy"), "复制")
    ; 撤销按钮：最后建、走显式坐标，精确压在滚动截图的槽位上（不推进布局宽度）
    ; 显示谁由 phase 决定，不再按 dpiFrom 推断 —— 否则「单击窗口直接进编辑」会把这枚按钮
    ; 直接落在终态（撤销可见），与拖框路径「滚动截图 → 撤销」的切换过程不一致。
    editorPhase := (phase = "editor")
    EditorUndoButton := tb.HoverState.AddIconAt(tb, Chr(0xE7A7), "Segoe MDL2 Assets", EditorUndo, "撤销", slotX, slotY)
    EditorUndoButton.Visible := editorPhase
    if editorPhase
        EditorScrollButton.Visible := false

    ; 工具按钮的选中底条（2px 强调色）：浅色板下「选中填色」与按钮底只有 ~1.15:1，仅靠填色认不出选中。
    ; 放在按钮链尾统一创建，避免底条成为后续 "x+m" 的定位基准而把整排按钮错开。
    for pair in barHosts
        tb.HoverState.AddSelBar(tb, pair[1], ToolbarToolClick.Bind(pair[2]))

    ; 先 AutoSize 拿实际尺寸（缓存，拖动定位时复用，避免每帧 WinGetPos），
    ; 再缓存按钮客户区坐标（布局定稿后悬停命中测试用）。
    ; 离屏测量（x-32000）：量尺寸全程不可见，两行量好后由调用方统一定位再显示，杜绝「先闪现再跳位」
    tb.Show("NA x-32000 y-32000 AutoSize")
    WinGetPos &tx, &ty, &tw, &th, "ahk_id " EditorToolbar.Hwnd
    EditorToolbarW := tw, EditorToolbarH := th
    tb.HoverState.CacheRects()
    tb.Hide()
    return EditorToolbar
}

; ------------------------------------------------------------------
; 构建工具栏第二行（色块 + 三档线宽 + 清除）—— 仅编辑阶段显示，选区阶段隐藏
; 幂等：已存在则直接返回
; ------------------------------------------------------------------
ScreenToolbarCreateRow2() {
    global EditorColorToolbar, EditorColorToolbarW, EditorColorToolbarH
    global EditorColorSwatches, EditorSwatchFrames, EditorPenWidthFrames
    global ToolbarHoverAux
    global EDIT_COLORS, EDIT_TB_BG, EDIT_LINE_WIDTH_DOT
    if EditorColorToolbar
        return EditorColorToolbar
    ; 按当前系统主题刷新配色（工具栏与颜色条同一套值；「打开即定」）
    ThemeApplyScreenshotTokens()
    EditorColorSwatches := []
    EditorSwatchFrames := []
    EditorPenWidthFrames := []
    EditorColorToolbar := Gui("-Caption +AlwaysOnTop -DPIScale ToolWindow +E0x08000000")
    EditorColorToolbar.MarginX := ToolbarDpi(6)
    EditorColorToolbar.MarginY := ToolbarDpi(5)
    EditorColorToolbar.BackColor := EDIT_TB_BG
    EditorColorToolbar.SetFont("s11", "Microsoft YaHei")
    ctb := EditorColorToolbar
    ; 色块组直接从面板最左开始（无前导竖线），保持与下方工具行(row1)的紧凑对齐
    for i, color in EDIT_COLORS {
        pair := SwatchCreate(ctb, color, EditorSetColor.Bind(i))
        EditorSwatchFrames.Push(pair[1])
        EditorColorSwatches.Push(pair[2])
    }
    ; 颜色块组与笔触粗细组之间的分隔线（组间边界，与工具行/输出组节奏一致）
    ToolbarSeparator(ctb)
    ; 三档粗细图标（细/中/粗）：结构与色块一致（外框 24×24 + 内块 20×20 盖中心形成 2px 环），
    ; 内块中央 ● 圆点表示档位（字号 8/11/15 = 细/中/粗，取 EDIT_LINE_WIDTH_DOT，纯视觉）；
    ; 选中态外框白环（同色块），点击切换线宽档位
    for i, dotSize in EDIT_LINE_WIDTH_DOT {
        pair := PenWidthIconCreate(ctb, dotSize, EditorSetPenWidth.Bind(i))
        EditorPenWidthFrames.Push(pair[1])
    }
    ; 分隔线 + 清除（ToolbarSeparator 前导留白含 y0，打断色块内块 yp+2 的 y 继承，保证按钮顶端对齐）
    toolSep := ToolbarSeparator(ctb)
    ctb.HoverState := ToolbarHoverState()  ; 清除按钮走同一套悬停样式（独立实例，经 ToolbarHoverAux 分发）
    clearBtn := ctb.HoverState.AddIcon(ctb, Chr(0xE74D), "Segoe MDL2 Assets", EditorClear, "清除")  ; MDL2 Delete 清除
    ToolbarHoverAux := ctb.HoverState
    ctb.Show("NA x-32000 y-32000 AutoSize")  ; 离屏测量，避免在系统默认放置点闪现后跳位
    WinGetPos &ctx, &cty, &ctw, &cth, "ahk_id " EditorColorToolbar.Hwnd
    ; 两行同宽：颜色行比工具行窄（少一个输出按钮宽度），各自居中的结果是左缘错位 ~18px，
    ; 视觉上像「两个独立浮窗」。这里把差值摊进最后一组分隔线的**前导留白**（加宽留白 + 后移
    ; 分隔线与清除按钮），而不是在行尾堆一段空白 —— 后者会在「分隔线 ↔ 清除」之间留出断档。
    ; pad 上限 120：跨屏 DPI 不一致（row1 在选区屏、row2 在编辑屏）时量出的差值不可信，宁可不补。
    pad := EditorToolbarW - ctw
    if (pad > 0 && pad <= 120) {
        sp := toolSep[1], line := toolSep[2]
        sp.GetPos(&spx, &spy, &spw)
        line.GetPos(&lnx, &lny)
        clearBtn.GetPos(&clx, &cly)
        sp.Move(spx, spy, spw + pad)          ; 加宽透明留白 → 分组间距自然变大
        line.Move(lnx + pad, lny)             ; 分隔线与清除整体右移（布局是静态的，需逐个移动）
        clearBtn.Move(clx + pad, cly)
        ctb.Show("NA x-32000 y-32000 AutoSize")
        WinGetPos &ctx, &cty, &ctw, &cth, "ahk_id " EditorColorToolbar.Hwnd
    }
    EditorColorToolbarW := ctw, EditorColorToolbarH := cth
    ctb.HoverState.CacheRects()
    ctb.Hide()
    return EditorColorToolbar
}

; ------------------------------------------------------------------
; 选区 → 编辑「完整过渡动画」：row1 保持不透明、平滑移动到编辑窗锚点第一行（不重淡入，
; 消除「重淡入闪白」）；row2 从 row1 下缘向下展开 + 淡入，衔接两种模式更丝滑
; 两条入口（拖框 / 单击窗口截图）都走这里，不再有「全量建两行后直接淡入」的分支
; ------------------------------------------------------------------
ShowToolbarRowsAnimated() {
    global EditorToolbar, EditorToolbarW, EditorToolbarH
    global EditorColorToolbar, EditorColorToolbarW, EditorColorToolbarH
    global EditorHwnd, EditorWinW, EditorWinH
    if !EditorToolbar || !IsObject(EditorColorToolbar)
        return
    ; 起点：row1 当前坐标（选区下方；编辑窗覆盖选区后的原位）
    EditorToolbar.GetPos(&sx, &sy)
    ; 两行都在：提示条改弹在按钮上方，避免压住颜色行
    if IsObject(EditorToolbar.HoverState)
        EditorToolbar.HoverState.tipAbove := true
    ; 用编辑窗锚点一次性算出两行最终布局（居中 + 工作区钳制，与 EditorRepositionToolbar 同法）
    WinGetPos &ex, &ey, , , "ahk_id " EditorHwnd
    rows := [{hb: EditorToolbar, w: EditorToolbarW, h: EditorToolbarH}
        , {hb: EditorColorToolbar, w: EditorColorToolbarW, h: EditorColorToolbarH}]
    ToolbarPlaceUnder(rows, {l: ex, t: ey, r: ex + EditorWinW, b: ey + EditorWinH})
    EditorToolbar.GetPos(&fx, &fy)           ; row1 目标（第一行）
    EditorColorToolbar.GetPos(&cx, &cy)      ; row2 目标（第二行）
    ; 回滚到动画起点：row1 回原位；row2 用**自己的居中 X(cx)**、紧贴 row1 下缘且先全透明（从贴合处向下展开）
    ; 注意：row2 与 row1 宽度不同，不能复用 row1 的 X(fx)，否则动画落地后颜色行会偏左、两行中心不对齐
    ; 兜底：row1 仍在离屏测量位置（-32000，说明没有选区锚点可摆，如独立调用）时用最终位置作起点，
    ; 否则工具栏会横跨整个屏幕「飞入」——那种位移不是过渡，是事故。
    if (sx < -10000)
        sx := fx, sy := fy
    EditorToolbar.Move(sx, sy)
    r2StartY := fy + EditorToolbarH
    EditorColorToolbar.Move(cx, r2StartY)
    try WinSetTransparent 0, "ahk_id " EditorColorToolbar.Hwnd
    ; 显示两行（row1 本就可见，Show 无副作用；row2 首次 Show）
    EditorToolbar.Show("NA")
    EditorColorToolbar.Show("NA")
    _ToolbarTransitionRun({r1: EditorToolbar, r2: EditorColorToolbar
        , sx: sx, sy: sy, fx: fx, fy: fy
        , w1: EditorToolbarW, h1: EditorToolbarH, w2: EditorColorToolbarW, h2: EditorColorToolbarH
        , r2x: cx, r2sy: r2StartY, r2ey: cy})
}

; ---------------------------------------------------------------
; 编排过渡动画：ease-out（Cubic）；row1 平移插值到目标位，row2 展开 + 透明度渐升
; （按帧推进，见 Common\Anim.ahk；推满帧后走 _ToolbarTransitionDone）
; ---------------------------------------------------------------
_ToolbarTransitionRun(anim) {
    global ToolbarTransitionAnim
    ToolbarTransitionAnim := anim
    anim.tween := AnimTweenNew({total: TOOLBAR_TRANS_FRAMES, step: TOOLBAR_TRANS_MS
        , ease: "outCubic", tick: _ToolbarTransitionFrame, done: _ToolbarTransitionDone})
    AnimTweenRun(anim.tween)
}

; 每帧：row1 平移 + row2 展开（都用缓出后的 e）；row2 透明度随 e 渐升
_ToolbarTransitionFrame(tw, t, e) {
    global ToolbarTransitionAnim
    a := ToolbarTransitionAnim
    ; 窗口可能已中途销毁（用户取消/切换）：安全终止
    if !a || !WinExist("ahk_id " a.r1.Hwnd) || !WinExist("ahk_id " a.r2.Hwnd) {
        _ToolbarTransitionStop()
        return
    }
    a.r1.Move(Round(AnimLerp(a.sx, a.fx, e)), Round(AnimLerp(a.sy, a.fy, e)))
    a.r2.Move(a.r2x, Round(AnimLerp(a.r2sy, a.r2ey, e)))
    try WinSetTransparent Round(255 * e), "ahk_id " a.r2.Hwnd
}

; 落地：撤掉 row2 整窗透明度，并同步悬停命中测试的窗口坐标缓存（与 ToolbarPlaceUnder 一致）
_ToolbarTransitionDone() {
    global ToolbarTransitionAnim
    a := ToolbarTransitionAnim
    if !a
        return
    try WinSetTransparent "Off", "ahk_id " a.r2.Hwnd
    if IsObject(a.r1.HoverState)
        a.r1.HoverState.SetWindowPos(a.fx, a.fy, a.w1, a.h1)
    if IsObject(a.r2.HoverState)
        a.r2.HoverState.SetWindowPos(a.r2x, a.r2ey, a.w2, a.h2)
    ToolbarTransitionAnim := 0
    ; 落地后把两行重新抬到置顶组最前：动画期间 row2 被 WinSetTransparent 变成分层窗口，
    ; 落地再抬一次可确保它与 row1 都在编辑窗之上（否则颜色行可能落在编辑窗下面）。
    ToolbarRaiseBoth()
}

; ---------------------------------------------------------------
; 中止进行中的「选区→编辑」过渡动画：取消补间定时器，并撤掉 row2 的整窗透明度
; ---------------------------------------------------------------
; 必须在销毁工具栏**之前**调用。过渡动画通过 WinSetTransparent 把 row2 变成**分层窗口**，
; 分层窗口在动画途中被 Destroy 偶发与窗口消息处理死锁（与 test_pin_resize.ahk 记录的光标
; 悬停死锁同属一类）；用户在动画播放期（约 160ms）内 Esc 取消同样会命中。幂等。
_ToolbarTransitionStop() {
    global ToolbarTransitionAnim
    if !IsObject(ToolbarTransitionAnim)
        return
    a := ToolbarTransitionAnim
    try AnimTweenStop(a.tween)
    try WinSetTransparent "Off", "ahk_id " a.r2.Hwnd
    ToolbarTransitionAnim := 0
}

; 编辑窗激活（WM_ACTIVATE，wParam!=0）：把两行工具栏重新抬到 WS_EX_TOPMOST 组最前
; 为什么需要：编辑窗可激活、工具栏不可激活（WS_EX_NOACTIVATE），同组内「被激活者」排最前，
; 用户一点图片，编辑窗就跑到工具栏上面。平时两者不重叠看不出问题；编辑窗接近满屏时
; 两行工具栏被布局挤进编辑窗矩形内，颜色行就被整条盖住（看不见、点不到），只能靠显式抬前解决。
; 抬升开销极小（一次 SetWindowPos，不重绘），但只在激活时做 —— 拖动绘制时每帧抬会掉帧。
EditorActivated(wParam, lParam, msg, hwnd) {
    global EditorHwnd
    if (hwnd != EditorHwnd)
        return
    if (wParam = 0)   ; WA_INACTIVE：失活不用管
        return
    ToolbarRaiseBoth()
}

; 把两行工具栏抬到置顶组最前（HWND_TOPMOST=-1；SWP_NOSIZE|NOMOVE|NOACTIVATE=0x13）
; 顺序：先 row1 后 row2（row2 最后抬 → 稳定在 row1 之上，便于两行有交叠时颜色行可见）
ToolbarRaiseBoth() {
    global EditorToolbar, EditorColorToolbar
    if IsObject(EditorToolbar) && EditorToolbar.Hwnd
        try DllCall("SetWindowPos", "Ptr", EditorToolbar.Hwnd, "Ptr", -1
            , "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
    if IsObject(EditorColorToolbar) && EditorColorToolbar.Hwnd
        try DllCall("SetWindowPos", "Ptr", EditorColorToolbar.Hwnd, "Ptr", -1
            , "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
}

; 选区 → 编辑过渡：row1 已在选区阶段持久存在，这里只补行2、切阶段、把锚点从「选区矩形」
; 重锚到「编辑窗」并播完整过渡动画（row1 平滑归位 + row2 展开淡入）
; 两条入口共用：拖框路径（row1 早已显示在选区下方）+ 单击窗口路径（row1 刚建好、仍在离屏）
; region：选区矩形，仅用于把「刚建好的 row1」预摆到选区下方当动画起点（可省略）
EditorPromoteSelectionToolbar(region := 0) {
    global EditorHwnd, ToolbarPhase
    SetToolbarDpiScale(EditorHwnd)  ; row2 与编辑窗同屏，复用其 DPI
    _ToolbarStageRow1UnderRegion(region)  ; 动画起点：row1 先站到选区下方（拖框路径已在位则跳过）
    EditorHideScrollButton()        ; 编辑阶段去除「滚动截图」入口（最右按钮，隐藏后收缩工具栏即可）
    ScreenToolbarCreateRow2()
    ToolbarPhase := "editor"
    ShowToolbarRowsAnimated()
}

; 把 row1 预摆到「选区正下方」——与拖框路径 row1 在选区阶段的停留位置一致，作为过渡动画起点。
; 只在 row1 还停在离屏测量位置（x=-32000）时才摆：拖框路径的 row1 早就显示在选区下方，
; 重摆是多余的窗口移动（会多一次 Move 消息）。定位异常不外抛：起点不对顶多动画落点偏移，
; 不能因此把整个编辑器初始化搞挂。
_ToolbarStageRow1UnderRegion(region) {
    global EditorToolbar, EditorToolbarW, EditorToolbarH
    try {
        if !IsObject(EditorToolbar) || !region
            return
        EditorToolbar.GetPos(&sx, &sy)
        if (sx > -30000)
            return
        region.GetRegionRect(&rl, &rt, &rw, &rh)
        ToolbarPlaceUnder([{hb: EditorToolbar, w: EditorToolbarW, h: EditorToolbarH}]
            , {l: rl, t: rt, r: rl + rw, b: rt + rh})
    }
}

; ------------------------------------------------------------------
; 工具栏按钮回调（阶段分发，单一回调避免 OnEvent 二次注册追加 handler）
; ------------------------------------------------------------------
; 工具按钮：选区阶段 = 选工具 + 自动选第 1 色（红）+ 进入编辑（ScreenToolbarResult）；
;          编辑阶段 = 仅切工具（颜色/线宽独立，不重置）
ToolbarToolClick(name, *) {
    global ToolbarPhase, EditorTool, EditorColorIdx, ScreenToolbarResult
    if ToolbarPhase = "selection" {
        EditorTool := name
        EditorColorIdx := 1
        ScreenToolbarResult := "editor"
        return
    }
    ; 文本输入会话期间点击工具 = 先提交当前文本再切换工具
    if EditorTextSessionActive()
        EditorTextCommit()
    EditorTool := name
    EditorToolbarRefresh()
    ; 鼠标静止时 WM_SETCURSOR 不触发，切工具后需主动刷新光标：
    ; 矩形/椭圆/箭头/画笔=系统十字、文本=系统工字形、马赛克=圆环、其余=标准箭头
    ; （注意不可用 SetCursor(NULL)——NULL 会把光标隐藏直到下次 WM_SETCURSOR，表现为「鼠标偶发被遮挡」）
    EditorRefreshCursor()
}

; 输出按钮：选区阶段 = 写结果给选区调度；编辑阶段 = 转发编辑器动作
ToolbarOutputClick(action, *) {
    global ToolbarPhase, ScreenToolbarResult
    if ToolbarPhase = "selection" {
        ScreenToolbarResult := action
        return
    }
    ; 输出前先提交进行中的文本输入，确保其被纳入保存/复制/钉屏
    if EditorTextSessionActive()
        EditorTextCommit()
    switch action {
        case "save": EditorSave()
        case "pin": EditorPin()
        case "copy": EditorCopy()
    }
}

; 滚动截图按钮：仅选区阶段存在，点击即写结果通道，由选区调度进入滚动截图流程
ToolbarScrollClick(*) {
    global ScreenToolbarResult
    ScreenToolbarResult := "scroll"
}

; ------------------------------------------------------------------
; 文字识别按钮：选区阶段识别当前选区画面；编辑阶段识别合成后的整张图
; 为什么两阶段都支持：按钮在 row1 里，选区→编辑只是把同一行换锚点重定位，
;   若在编辑阶段隐藏它，工具栏宽度会变、整行左右位移；两阶段都能用既省布局功夫也更实用。
; 识别是同步的（约 300~500ms），期间界面不响应 —— 用提示条给出「正在识别」的反馈。
; ------------------------------------------------------------------
ToolbarOcrClick(*) {
    global ToolbarPhase, ScreenshotAdjustCtx, EditorHwnd, EditorWinW, EditorWinH
    ; 进行中的文本标注先落地，否则它既不在识别结果里、又会被结果窗挡住输入框
    if EditorTextSessionActive()
        EditorTextCommit()
    pBmp := 0
    anchor := 0
    if (ToolbarPhase = "selection") {
        ctx := ScreenshotAdjustCtx
        if !IsObject(ctx) || !IsObject(ctx.region) {
            DebugLog("OCR: 选区上下文缺失，忽略本次点击")
            return
        }
        ctx.region.GetRegionRect(&rx, &ry, &rw, &rh)
        anchor := {l: rx, t: ry, r: rx + rw, b: ry + rh}
        pBmp := CaptureRegionLive(ctx.region)
    } else {
        pBmp := EditorRenderFull()
        WinGetPos(&ex, &ey, , , "ahk_id " EditorHwnd)
        anchor := {l: ex, t: ey, r: ex + EditorWinW, b: ey + EditorWinH}
    }
    if !pBmp
        return
    try OcrRun(pBmp, anchor)
    finally Gdip_DisposeImage(pBmp)
}

; ------------------------------------------------------------------
; 隐藏「滚动截图」按钮（进入编辑阶段时调用），并在同一槽位换上「撤销」
; 仅隐藏，**不左移后续控件、不收缩窗口**：槽位由撤销按钮接替，工具栏宽度与中心都不变，
; 于是「选区 → 编辑」过渡动画里 row1 的水平位移为 0，不再出现整条右移。
; （原实现隐藏后左移输出按钮并收窄窗口：整条变窄后重新居中的副作用是左缘右移约半个按钮宽，
;   看起来就是「点工具进入编辑时工具栏往右挪一下」；后来改为留空槽，又出现 ~42px 断档。）
; 同时把滚动按钮从悬停命中列表移除，避免隐藏控件仍被命中而误亮 / 误弹提示。
; ------------------------------------------------------------------
EditorHideScrollButton() {
    global EditorToolbar, EditorScrollButton, EditorUndoButton
    if !EditorToolbar
        return
    if EditorScrollButton {
        try EditorScrollButton.Visible := false
        if IsObject(EditorToolbar.HoverState) {
            try EditorToolbar.HoverState.RemoveIcon(EditorScrollButton)
            EditorToolbar.HoverState.CacheRects()
        }
        EditorScrollButton := 0
    }
    ; 槽位接替：撤销与原滚动按钮同坐标、同尺寸，布局零位移
    if EditorUndoButton {
        try EditorUndoButton.Visible := true
        EditorUndoRefresh()   ; 进入编辑先按当前标注数决定撤销是亮还是暗（通常为空 → 暗）
    }
}

; ------------------------------------------------------------------
; 选区工具栏被销毁时的 Editor 侧清理（由选区 _DestroyOverlays 回调调用）
; 目的：选区块不再直接写 Editor 的全局引用（去除「下层模块清理上层内部状态」的反向依赖），
;       改由 Editor 自己清理。仅当被销毁的正是 Editor 当前 row1 时清引用与滚动按钮，
;       否则不动（避免误清仍在使用的状态）。
; ------------------------------------------------------------------
EditorOnToolbarDestroyed(toolbar) {
    global EditorToolbar, EditorScrollButton, EditorUndoButton
    if (toolbar && toolbar = EditorToolbar) {
        EditorToolbar := 0       ; 防残留非零引用误判下一会话 promote
        EditorScrollButton := 0  ; 滚动截图 / 撤销按钮随 row1 一起销毁，清引用防悬空
        EditorUndoButton := 0
    }
}

; ------------------------------------------------------------------
; 选区 ↔ 编辑 跨阶段工具栏状态访问入口（P1-1）
; 选区块不再直接读写这些 Editor 全局，统一经本组函数，便于集中维护与检索耦合点。
; ------------------------------------------------------------------
; 新会话开始前重置工具栏单一真源与结果通道（防止上一会话的选中态/阶段残留误判）
EditorResetToolbarForSelection() {
    global EditorTool, EditorColorIdx, ToolbarPhase, ScreenToolbarResult
    EditorTool := ""
    EditorColorIdx := 1
    ToolbarPhase := "selection"
    ScreenToolbarResult := ""
}

; 标记工具栏处于选区阶段
EditorSetToolbarPhaseSelection() {
    global ToolbarPhase
    ToolbarPhase := "selection"
}

; 写选区阶段的动作结果通道（"editor"/save/pin/copy/scroll/空）
EditorSetToolbarResult(v) {
    global ScreenToolbarResult
    ScreenToolbarResult := v
}

; 读选区阶段的动作结果通道（选区循环轮询用）
EditorGetToolbarResult() {
    global ScreenToolbarResult
    return ScreenToolbarResult
}

; 读当前工具名 / 颜色索引（选区工具栏点选后，选区块据此预选进入编辑；P1-1）
EditorGetTool() {
    global EditorTool
    return EditorTool
}
EditorGetColorIdx() {
    global EditorColorIdx
    return EditorColorIdx
}

; ------------------------------------------------------------------
; 扁平按钮悬停/选中态：统一由 Common\ToolbarUI.ahk 的 ToolbarHoverState 处理
; （创建按钮用 tb.HoverState.Add，刷新选中态用 tb.HoverState.Refresh）
; ------------------------------------------------------------------

; 工具按钮选中判断（悬停系统选中态回调用；输出按钮等非工具按钮恒 false）
EditorIsSelectedTool(toolButtons, ctrl) {
    global EditorTool
    for name, c in toolButtons
        if (c = ctrl)
            return name = EditorTool
    return false
}

; 工具栏定位：置于编辑窗正下方居中（拖动编辑窗时也调用，保持跟随）
; 两行整体定位（工具行 + 颜色行，与选区工具栏同一手法）；交给公共定位（ToolbarUI.ahk），
; 以编辑窗为锚点矩形，边界用编辑窗中心所在显示器工作区（修复原蒙版全屏并集导致的跨屏/压任务栏）
EditorRepositionToolbar() {
    global EditorToolbar, EditorToolbarW, EditorToolbarH
    global EditorColorToolbar, EditorColorToolbarW, EditorColorToolbarH
    global EditorHwnd, EditorWinW, EditorWinH
    if !EditorToolbar
        return
    WinGetPos &ex, &ey, , , "ahk_id " EditorHwnd
    rows := [{hb: EditorToolbar, w: EditorToolbarW, h: EditorToolbarH}]
    if EditorColorToolbar
        rows.Push({hb: EditorColorToolbar, w: EditorColorToolbarW, h: EditorColorToolbarH})
    ToolbarPlaceUnder(rows, {l: ex, t: ey, r: ex + EditorWinW, b: ey + EditorWinH})
}

; 刷新工具栏选中态：选中的工具按钮高亮，选中的色块/粗细图标外框高亮
; 注意：不能在批量修改期间用 WM_SETREDRAW 暂停窗口重绘 —— 实测 WM_SETREDRAW=false 包裹
; 会阻断 Text 控件 Opt("Background...") 的背景色生效（按钮选中蓝 / 色块外框高亮均无法显示），
; 故这里直接逐个刷新，不做重绘抑制
EditorToolbarRefresh() {
    global EditorToolbar, EditorToolButtons, EditorColorSwatches, EditorSwatchFrames
    global EditorPenWidthFrames, EditorTool, EditorColorIdx, EditorPenWidthIdx
    global EDIT_COLORS
    if EditorToolbar && IsObject(EditorToolbar.HoverState) {
        hover := EditorToolbar.HoverState
        for name, ctrl in EditorToolButtons
            hover.Refresh(ctrl, name = EditorTool)
    }
    for i, sw in EditorColorSwatches
        SwatchRefresh(sw, EditorSwatchFrames[i], EDIT_COLORS[i], i = EditorColorIdx)
    for i, f in EditorPenWidthFrames
        RingRefresh(f, i = EditorPenWidthIdx)
}

; 工具栏按钮回调（工具切替由 ToolbarToolClick 统一分发，编辑阶段在此标注）
EditorSetColor(idx, *) {
    global EditorColorIdx
    EditorColorIdx := idx
    EditorToolbarRefresh()
}

EditorSetPenWidth(idx, *) {
    global EditorPenWidthIdx
    EditorPenWidthIdx := idx
    EditorToolbarRefresh()
}

EditorClear(*) {
    global EditorAnnotations
    ; 清除前先提交进行中的文本输入（随后一并被清空）
    if EditorTextSessionActive()
        EditorTextCommit()
    ; 标注缓存（马赛克格索引/平均色 Map）随对象一并回收，无需显式释放
    EditorAnnotations := []
    EditorBuildAnnotationLayer(EditorAnnotations)  ; 清空标注层（清除后画面立即干净，不残留旧标注）
    EditorRender()
    EditorUndoRefresh()   ; 全清了 → 撤销按钮转禁用态
}

; ------------------------------------------------------------------
; 撤销最后一笔标注（工具栏第 7 槽位「撤销」按钮 / Ctrl+Z）
; 语义：一笔一层 —— pop 出最后一笔后**整层重建**（Render.ahk 的 EditorBuildAnnotationLayer 全量重绘）。
; 截图场景标注量级很小（十几笔），全量重建远低于可感知耗时；不做逐笔增量撤销，
; 免得把图层差分复杂度引进渲染主路径。
; 进行中的文本输入不在此提交：撤销只回退「已落地的笔画」，输入框草稿由它自己收场。
; ------------------------------------------------------------------
EditorUndo(*) {
    global EditorAnnotations
    if EditorTextSessionActive()
        return
    if (EditorAnnotations.Length = 0)
        return
    EditorAnnotations.Pop()
    EditorBuildAnnotationLayer(EditorAnnotations)
    EditorRender()
    EditorUndoRefresh()
}

; ------------------------------------------------------------------
; 撤销按钮的可用态：没有标注时变暗
; 为什么需要：点了没反应必须让用户「看出来」，否则会以为程序卡了/按钮坏了
; ------------------------------------------------------------------
EditorUndoRefresh() {
    global EditorUndoButton, EditorAnnotations, EditorToolbar
    if !EditorUndoButton || !IsObject(EditorToolbar) || !IsObject(EditorToolbar.HoverState)
        return
    EditorToolbar.HoverState.SetDisabled(EditorUndoButton, EditorAnnotations.Length = 0)
}

; ------------------------------------------------------------------
; 会话内接管 Ctrl+Z（随 Esc 一起注册/注销，见 Editor.ahk 的 ShowEditor）
; 编辑窗不是前台窗口（Show 用 NA），没法用 WinActive 做门禁，故与 Esc 同一套路：
; 只在编辑会话期间注册，会话结束立刻 Off；保存对话框期间也临时 Off。
; 文本标注正在输入时转交给输入框（让 Edit 自己撤销文字），不吞掉用户的 Ctrl+Z。
; ------------------------------------------------------------------
EditorUndoHotkey(*) {
    if EditorTextSessionActive() {
        Send "^z"      ; 热键注册用了 $ 前缀，不会被自己二次触发
        return
    }
    EditorUndo()
}

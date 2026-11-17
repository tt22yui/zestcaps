; ==================================================================
; 滚动截图界面：提示条（状态 + 完成/取消）与右侧缩略进度条
;
; 为什么单独一层：手动滚动模式下界面是唯一的反馈渠道 ——
;   拼到多长了、有没有因为对不上而停下（「往回滚一点」）、当前页在长图哪个位置，
;   全都靠这两个窗口表达；把它们和拼接算法分开，算法侧才能被单测直接驱动。
;
; 两个窗口都摆在选区之外（下方/上方/左右），并置顶 + 不激活：
; 摆不进选区外时允许压住选区边缘（与旧提示条同一取舍），但正常情况不会进画面。
; ==================================================================

; ------------------------------------------------------------------
; 提示条：状态文字 + 「完成」「取消」按钮
; rect：选区 {l,t,r,b}；onDone/onCancel：按钮回调
; 返回 {gui, hwnd, status, done, cancel, w, h}
; ------------------------------------------------------------------
ScrollBarCreate(rect, onDone, onCancel) {
    global SCROLL_TIP_BG, SCROLL_TIP_TEXT
    ThemeApplyScreenshotTokens()
    ; 不激活（+E0x08000000）：点按钮不会把前台窗口抢走，页面也不会失焦
    g := Gui("-Caption +AlwaysOnTop -DPIScale ToolWindow +E0x08000000")
    g.BackColor := SCROLL_TIP_BG
    g.SetFont("s10", "Microsoft YaHei")
    g.MarginX := 12
    g.MarginY := 8
    status := g.Add("Text", "c" SCROLL_TIP_TEXT " w230", "滚动页面开始拼接…")
    done := g.Add("Button", "x+10 yp-3 w66 h26 Default", "完成")
    cancel := g.Add("Button", "x+6 yp w66 h26", "取消")
    done.OnEvent("Click", onDone)
    cancel.OnEvent("Click", onCancel)
    g.Show("NA x-32000 y-32000 AutoSize")   ; 先离屏量尺寸再定位，避免默认位置闪现
    g.GetPos(, , &tw, &th)
    pos := ScrollPlaceBeside(rect, tw, th)
    g.Move(pos.x, pos.y)
    return {gui: g, hwnd: g.Hwnd, status: status, done: done, cancel: cancel, w: tw, h: th}
}

; 更新状态文字；warn=true 用警示色（定位失败/已到上限）
ScrollBarUpdate(bar, text, warn := false) {
    global SCROLL_TIP_TEXT, SCROLL_TIP_WARN
    if !bar || !IsObject(bar.status)
        return
    try bar.status.Opt("c" (warn ? SCROLL_TIP_WARN : SCROLL_TIP_TEXT))
    try bar.status.Text := text
}

ScrollBarDestroy(bar) {
    if bar && IsObject(bar.gui)
        try bar.gui.Destroy()
}

; ------------------------------------------------------------------
; 缩略进度条：右侧优先，其次左侧，两边都放不下就不显示（返回 0）
; rect：选区；返回 {gui, hwnd, w, h, lastRows, lastPos}
; ------------------------------------------------------------------
ScrollStripCreate(rect) {
    idx := MonitorIndexAt((rect.l + rect.r) // 2, (rect.t + rect.b) // 2)
    MonitorGet(idx, &ml, &mt, &mr, &mb)
    w := rect.r - rect.l, h := rect.b - rect.t
    tw := Min(Max(Round(w / 5), 90), 180)
    gap := 8
    x := rect.r + gap
    if (x + tw > mr)
        x := rect.l - gap - tw
    ; 条不能比选区还宽（窄选区时缩略图会反过来糊掉），也必须在屏幕内
    if (x < ml || tw >= w)
        return 0
    ; 分层 + 点击穿透 + 不激活：纯展示，不参与交互，也不会挡鼠标
    g := Gui("-Caption +AlwaysOnTop -DPIScale ToolWindow +E0x08000000 +E0x80000 +E0x20")
    g.Show("NA x" x " y" rect.t " w" tw " h" h)
    return {gui: g, hwnd: g.Hwnd, w: tw, h: h, lastRows: -1, lastPos: -1, lastLost: false}
}

; ------------------------------------------------------------------
; 重画缩略条：底部对齐显示长图末尾 + 蓝框标出当前页位置
; 只在 rows/pos/lost 变化时调用（每帧重画没有必要，还会白花 UpdateLayeredWindow）
; ------------------------------------------------------------------
ScrollStripDraw(strip, cv) {
    global EDIT_TB_ACCENT
    if !strip || !IsObject(strip.gui) || !cv || cv.rows < 1
        return
    if (strip.lastRows = cv.rows && strip.lastPos = cv.pos && strip.lastLost = cv.lost)
        return
    strip.lastRows := cv.rows, strip.lastPos := cv.pos, strip.lastLost := cv.lost

    tw := strip.w, th := strip.h
    pBmp := Gdip_CreateBitmap(tw, th)
    if !pBmp
        return
    g := Gdip_GraphicsFromImage(pBmp)
    Gdip_SetSmoothingMode(g, 4)
    Gdip_SetInterpolationMode(g, 7)          ; HighQualityBicubic：缩略图要平滑
    Gdip_GraphicsClear(g, 0xFF141414)

    ; 画布像素直接包成 GDI+ 位图（零拷贝），画完立刻释放包装
    pCanvas := 0
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", cv.w, "int", cv.rows, "int", cv.w * 4
        , "int", 0x26200A, "ptr", cv.buf.Ptr, "ptr*", &pCanvas)
    if pCanvas {
        scale := tw / cv.w
        thumbH := cv.rows * scale
        shownH := Min(th, thumbH)             ; 长图比条短时只占底部一段
        srcRows := shownH / scale
        if (srcRows > 0)
            Gdip_DrawImage(g, pCanvas, 0, th - shownH, tw, shownH, 0, cv.rows - srcRows, cv.w, srcRows)
        Gdip_DisposeImage(pCanvas)
        ; 当前位置：页顶在画布第 pos 行，换算到条里的 y
        if !cv.lost {
            top := th - (cv.rows - cv.pos) * scale
            bot := top + cv.h * scale
            top := Max(top, 0), bot := Min(bot, th)
            if (bot - top >= 2) {
                pPen := Gdip_CreatePen(0xFF000000 | Integer("0x" EDIT_TB_ACCENT), 2)
                Gdip_DrawRectangle(g, pPen, 1, top + 1, tw - 3, bot - top - 2)
                Gdip_DeletePen(pPen)
            }
        }
    }
    Gdip_DeleteGraphics(g)
    LayeredWindowFromBitmap(strip.hwnd, pBmp)
    Gdip_DisposeImage(pBmp)
}

ScrollStripDestroy(strip) {
    if strip && IsObject(strip.gui)
        try strip.gui.Destroy()
}

; ------------------------------------------------------------------
; 摆在选区外：下方 → 上方 → 右侧 → 左侧（与旧提示条同一套策略）
; rect：选区；tw/th：待摆窗口尺寸
; ------------------------------------------------------------------
ScrollPlaceBeside(rect, tw, th) {
    global SCROLL_TIP_GAP
    idx := MonitorIndexAt((rect.l + rect.r) // 2, (rect.t + rect.b) // 2)
    MonitorGetWorkArea(idx, &ml, &mt, &mr, &mb)
    gap := SCROLL_TIP_GAP
    x := Min(Max(rect.l + (rect.r - rect.l - tw) // 2, ml), mr - tw)
    y := rect.b + gap
    if (y + th > mb)
        y := rect.t - gap - th
    if (y < mt)
        y := mt
    if (y + th > rect.t && y < rect.b) {
        if (rect.r + gap + tw <= mr) {
            x := rect.r + gap
            y := rect.t
        } else if (rect.l - gap - tw >= ml) {
            x := rect.l - gap - tw
            y := rect.t
        }
    }
    return {x: x, y: y}
}

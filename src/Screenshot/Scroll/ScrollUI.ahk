; ==================================================================
; 滚动截图界面：提示条（状态 + 按钮）与右侧缩略进度条
;
; 为什么单独一层：手动滚动模式下界面是唯一的反馈渠道 ——
;   拼到多长了、有没有因为对不上而停下（「往回滚一点」）、当前页在长图哪个位置，
;   全都靠这两个窗口表达；把它们和拼接算法分开，算法侧才能被单测直接驱动。
;
; 提示条只有一种形态：状态文字 + 「复制」「保存」「取消」三个按钮，从出现到销毁不变。
;   点「复制」/「保存」本身就是收尾动作 —— 原来那句「先点完成、再选输出方式」被隐形掉了，
;   一次点击就出结果（用户明确要求：不要再确认一次，只想少点一次按钮）。
;   自动收尾（静止达阈值 / 超时 / 到长度上限）不结束流程，只把状态改成「已拼接 W × H」，
;   三个按钮原样留着等用户点。
;
; 两个窗口都摆在选区之外（下方/上方/左右），并置顶 + 不激活：
; 摆不进选区外时允许压住选区边缘（与旧提示条同一取舍），但正常情况不会进画面。
; ==================================================================

; ------------------------------------------------------------------
; 提示条：状态文字 + 「复制」「保存」「取消」三个按钮（全程只有这一种形态）
;   三个按钮从 Add 起就都可见，没有「先完成、再选输出方式」这一步：
;   点「复制」/「保存」= 隐形地做掉原来那个「完成」，用户只需要点一次。
;   「复制」设 Default 只为**视觉强调主操作**（默认按钮有加粗边框）：提示条是
;   WS_EX_NOACTIVATE，点击不取焦点，键盘输入仍归前台窗口，Enter 实际到不了这里。
; rect：选区 {l,t,r,b}；onCancel：「取消」按钮回调
; 返回 {gui, hwnd, status, copy, save, cancel, rect, wantCopy, wantSave, w, h}
;   wantCopy/wantSave：两个输出按钮的「被点击」标记，由 RunScrollCapture 的主循环
;     轮询消费（不在回调里直接做复制/保存：那要合成长图、还可能弹系统对话框，
;     放进 Gui 事件回调就等于在 pseudo-thread 里改主循环的结果，重入顺序不可控）
; ------------------------------------------------------------------
ScrollBarCreate(rect, onCancel) {
    global SCROLL_TIP_BG, SCROLL_TIP_TEXT
    ThemeApplyScreenshotTokens()
    ; 不激活（+E0x08000000）：点按钮不会把前台窗口抢走，页面也不会失焦
    g := Gui("-Caption +AlwaysOnTop -DPIScale ToolWindow +E0x08000000")
    g.BackColor := SCROLL_TIP_BG
    g.SetFont("s10", "Microsoft YaHei")
    g.MarginX := 12
    g.MarginY := 8
    status := g.Add("Text", "c" SCROLL_TIP_TEXT " w230", "滚动页面开始拼接…")
    ; 三个按钮从一开始就都在，顺序固定「复制 | 保存 | 取消（最右）」：
    ; 拼接中随时可点，点了就直接收尾，不再有第二次确认。
    ; 「复制」设 Default 只用于视觉强调主操作（默认按钮有加粗边框）。
    ;   注意窗口是 WS_EX_NOACTIVATE、点击不取焦点，Enter 实际到不了这里，
    ;   不要声称「回车即复制」
    copy := g.Add("Button", "x+10 yp-3 w66 h26 Default", "复制")
    save := g.Add("Button", "x+6 yp w66 h26", "保存")
    cancel := g.Add("Button", "x+6 yp w66 h26", "取消")
    ; 先建 bar 容器再挂按钮回调：回调要写进同一个对象，而控件必须在 Add 之后才能绑事件
    bar := {wantCopy: false, wantSave: false}
    copy.OnEvent("Click", (*) => (bar.wantCopy := true))
    save.OnEvent("Click", (*) => (bar.wantSave := true))
    cancel.OnEvent("Click", onCancel)
    ; 先离屏量尺寸再定位，避免默认位置闪现
    g.Show("NA x-32000 y-32000 AutoSize")
    ; 窗口标题（-Caption 下不显示，但仍是窗口文字）：本进程可能同时存在多个 AutoHotkeyGUI 窗口，
    ; GUI 用例靠它 + ahk_pid 唯一定位这条提示条。用 WinSetTitle 而不用 Show 的 Title 参数：
    ;   后者在本机 v2.0.26 实测不接受第二参数（Too many parameters passed to function）
    ScrollBarSetTitle(g)
    g.GetPos(, , &tw, &th)
    pos := ScrollPlaceBeside(rect, tw, th)
    g.Move(pos.x, pos.y)
    bar.gui := g, bar.hwnd := g.Hwnd, bar.status := status
    bar.copy := copy, bar.save := save, bar.cancel := cancel
    bar.rect := rect, bar.w := tw, bar.h := th
    return bar
}

; ------------------------------------------------------------------
; 给提示条打上可被 WinTitle 匹配的标题（见 SCROLL_TIP_WIN_TITLE）。
; 为什么单独一个函数：任何一次 Show 之后标题都可能被重置，写成一行调用免得漏；
;   失败不影响功能（标题只服务自动化用例定位），故整体 try。
; ------------------------------------------------------------------
ScrollBarSetTitle(g) {
    global SCROLL_TIP_WIN_TITLE
    if !g || !g.Hwnd
        return
    try WinSetTitle(SCROLL_TIP_WIN_TITLE, "ahk_id " g.Hwnd)
}

; ------------------------------------------------------------------
; 更新状态文字；warn=true 用警示色（往回滚提示 / 已到上限 / 复制保存失败）
;
; ⚠ 文案必须塞进那格 230px 的状态文字里：它的高度在 Add 时就按首行文字定死（23px），
;   之后再改 Text **不会**重新量高 —— 超宽的长句会折到第二行并被裁掉
;   （曾出现用户只看到半句「已拼接 300 × 200，请选择」）。
;   实测 10pt 微软雅黑自然宽：「已拼接 300 × 200，请选择输出方式」275px（超宽 ✗）、
;   「已拼接 300 × 200」139px、「已拼接 3840 × 99000」169px —— 宽高都写全也不到 170。
;   输出方式已由右侧三个按钮表达，文字里不必再重复一遍。
; 本函数只改文字与颜色，不碰布局（窗口尺寸由 ScrollBarCreate 的 Show AutoSize 决定）
; ------------------------------------------------------------------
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
; 缩略条几何：把整张长图等比缩进条内，并换算当前页蓝框的上下边
;
; 为什么抽成纯函数：缩略图和蓝框必须用同一个缩放比，这三处数字互相自洽才画得对；
;   放进绘制函数就只能连着窗口、位图、UpdateLayeredWindow 一起测，单测驱动不了。
;
; cvW/cvRows：画布宽、已拼接行数；cvPos/cvH：上一帧顶部行号、帧高（= 选区高）
; tw/th：缩略条位图宽高
; 返回 {scale, x, y, w, h, top, bot}：缩略图在条内的矩形 + 当前页上下边；
;   任一边长/尺寸 <= 0（参数非法）返回 0，调用方据此跳过绘制。
;   top/bot 已夹在 [0, th]，且可能带小数（缩放比是浮点，蓝框位置也是浮点）。
; ------------------------------------------------------------------
ScrollStripFit(cvW, cvRows, cvPos, cvH, tw, th) {
    if (cvW <= 0 || cvRows <= 0 || tw <= 0 || th <= 0)
        return 0
    ; 宽、高两个约束取小者：整张长图都进条，长图越长缩得越小 —— 上方内容不会被裁掉
    scale := Min(tw / cvW, th / cvRows)
    ; 至少 1px：极端长宽比下 Round 会得到 0，0 尺寸既画不出来也会被 GDI+ 当非法参数
    w := Max(1, Min(tw, Round(cvW * scale)))
    h := Max(1, Min(th, Round(cvRows * scale)))
    x := (tw - w) // 2                       ; 水平居中（宽约束生效时结果为 0）
    y := th - h                              ; 底部对齐：短图贴底，长图向上生长
    ; 当前页：页顶在第 cvPos 行、页高 cvH 行，用同一个 scale 换算再夹到条内
    top := Max(0, Min(th, y + cvPos * scale))
    bot := Max(top, Min(th, top + cvH * scale))
    return {scale: scale, x: x, y: y, w: w, h: h, top: top, bot: bot}
}

; ------------------------------------------------------------------
; 长图抽样：把画布压成「cv.w × wantH」的中间位图（每行取所在区间的中位行）
;
; 用途：缩略条只需 wantH 行像素，整图交给 GDI+ 缩放会让耗时随总行数线性上升；
;   这里自己按目标行抽源行，搬运量恒为 cv.w × wantH × 4 字节，与长图多长无关。
; 取区间中位行（而非区间首行）：首行会让缩略整体向上偏半行、末行会偏下，中位行偏差最小。
; 返回位图（调用方 Gdip_DisposeImage）；建位图/锁位图失败返回 0，由调用方回退整图直绘。
; ------------------------------------------------------------------
ScrollStripSample(cv, wantH) {
    if (!cv || wantH < 1 || cv.w < 1 || cv.rows < 1)
        return 0
    pMid := Gdip_CreateBitmap(cv.w, wantH)
    if !pMid
        return 0
    stride := 0, scan0 := 0, bd := 0
    ; 0x26200A = PixelFormat32bppARGB，与 ScrollCanvas 的 buf 及上面的包装位图一致
    if Gdip_LockBits(pMid, 0, 0, cv.w, wantH, &stride, &scan0, &bd, 3, 0x26200A) {
        Gdip_DisposeImage(pMid)
        return 0
    }
    rowBytes := cv.w * 4
    two := 2 * wantH
    i := 0
    while (i < wantH) {
        ; 第 i 个目标行覆盖源行区间 [i*rows/wantH, (i+1)*rows/wantH)，取其中点行
        srcRow := ((2 * i + 1) * cv.rows) // two
        if (srcRow > cv.rows - 1)
            srcRow := cv.rows - 1
        DllCall("RtlMoveMemory", "Ptr", scan0 + i * stride
            , "Ptr", cv.buf.Ptr + srcRow * rowBytes, "UPtr", rowBytes)
        i++
    }
    Gdip_UnlockBits(pMid, &bd)
    return pMid
}

; ------------------------------------------------------------------
; 重画缩略条：整张长图等比缩进条内（未填充区域透明）+ 蓝框标出当前页位置
; 只在 rows/pos/lost 变化时调用（每帧重画没有必要，还会白花 UpdateLayeredWindow）
; 几何一律由 ScrollStripFit 给出，这里只负责取尺寸、建位图、绘制、呈现
; ------------------------------------------------------------------
ScrollStripDraw(strip, cv) {
    global EDIT_TB_ACCENT
    if !strip || !IsObject(strip.gui) || !cv || cv.rows < 1
        return
    if (strip.lastRows = cv.rows && strip.lastPos = cv.pos && strip.lastLost = cv.lost)
        return
    strip.lastRows := cv.rows, strip.lastPos := cv.pos, strip.lastLost := cv.lost

    tw := strip.w, th := strip.h
    fit := ScrollStripFit(cv.w, cv.rows, cv.pos, cv.h, tw, th)
    if !fit
        return
    pBmp := Gdip_CreateBitmap(tw, th)
    if !pBmp
        return
    g := Gdip_GraphicsFromImage(pBmp)
    Gdip_SetSmoothingMode(g, 4)
    Gdip_SetInterpolationMode(g, 7)          ; HighQualityBicubic：缩略图要平滑
    ; 未填充区域必须透明：分层窗口（WS_EX_LAYERED + UpdateLayeredWindow）是 per-pixel alpha，
    ; 全 0 即「这里什么都没有」，不会再出现一块黑框；不能改用 LayeredWindowFromBitmap 的
    ; 全局 alpha 参数代替 —— 那是整层统一半透明，填不出局部透明的效果
    Gdip_GraphicsClear(g, 0x00000000)

    ; 画布像素直接包成 GDI+ 位图（零拷贝），画完立刻释放包装
    pCanvas := 0
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", cv.w, "int", cv.rows, "int", cv.w * 4
        , "int", 0x26200A, "ptr", cv.buf.Ptr, "ptr*", &pCanvas)
    if pCanvas {
        ; 两条绘制路径，画出来是同一个矩形、同一份几何：
        ;   rows > fit.h * 2（长图）：先抽样压成「宽 cv.w × 高 fit.h」的中间位图再画 ——
        ;       整图直绘的耗时随总行数线性增长（实测 800×32000 要 206ms，吃掉两个 tick，
        ;       滚动反馈变钝，还会让相邻帧位移过大、投票定位容易失败），而抽样后
        ;       搬运量恒为 cv.w × fit.h × 4 字节（约 3MB），与长图长度无关；
        ;   rows <= fit.h * 2（短图）：整图一次画完，画质不降。
        pMid := cv.rows > fit.h * 2 ? ScrollStripSample(cv, fit.h) : 0
        if pMid {
            ; 中间位图纵向已经是目标高度，这里只做横向缩放（纵向 1:1，不会二次发虚）
            Gdip_DrawImage(g, pMid, fit.x, fit.y, fit.w, fit.h, 0, 0, cv.w, fit.h)
            Gdip_DisposeImage(pMid)
        } else
            ; 抽样失败（建位图/锁位图失败）退回整图直绘：宁可慢一帧，也不能让条空白
            Gdip_DrawImage(g, pCanvas, fit.x, fit.y, fit.w, fit.h, 0, 0, cv.w, cv.rows)
        Gdip_DisposeImage(pCanvas)
        ; 当前位置蓝框：与缩略图同一个 scale，位置才对得上；定位失败（lost）时不画
        if (!cv.lost && fit.bot - fit.top >= 2) {
            ; 内缩 1px 再叠 2px 笔宽（笔沿路径居中），让线落在缩略图内而不是压到条外透明区
            bx := fit.x + 1
            bw := Max(1, Min(fit.w, tw - bx) - 3)
            by := fit.top + 1
            bh := Max(1, fit.bot - fit.top - 2)
            pPen := Gdip_CreatePen(0xFF000000 | Integer("0x" EDIT_TB_ACCENT), 2)
            Gdip_DrawRectangle(g, pPen, bx, by, bw, bh)
            Gdip_DeletePen(pPen)
        }
    }
    Gdip_DeleteGraphics(g)
    ScrollStripPresent(strip.hwnd, pBmp)
    Gdip_DisposeImage(pBmp)
}

; ------------------------------------------------------------------
; 把缩略条位图呈现到分层窗口 —— 逐像素 alpha，四周空白处真透明
;
; 为什么不能用共用的 LayeredWindowFromBitmap（Common\Overlay.ahk）：它走
;   Gdip_CreateHBITMAPFromBitmap，而该 GDI+ 函数会把 alpha=0 的区域用 background
;   参数**填成实色、同时丢掉 alpha**（默认 background 是 0xffffffff = 不透明白）。
;   20261210 探针实测（源位图左上不透明、其余 Clear 成 0x00000000）：
;     源位图 (7,7)=0x00000000（真透明）；
;     默认背景转出后读回 0xFFFFFFFF，换绿底读回 0xFF00FF00，换零值读回 0xFF000000
;   —— 也就是说空白处只会得到「background 那个颜色的不透明像素」。
;   缩略条按整图等比缩放后，四周就是这种空白，于是整条看起来是一块白底。
;
; 这里的做法：先用 GDI+ 把位图转成 PARGB（格式转换时 GDI+ 自己做 premultiply），
;   再按行拷进自建的 32bpp DIB section，原样交给 UpdateLayeredWindow ——
;   ULW 要的正是 premultiplied alpha，alpha 于是逐像素保留。
; 不用库里的 CreateDIBSection：它的 &ppvBits 实测写不回来（探针里读到 pBits=0），
;   这里直接 DllCall 并取像素指针。
; 负高度 = 自上而下，与 GDI+ 的 scan0 行序一致；用正高度整幅会上下颠倒。
; 返回 true=已呈现；false=资源创建失败（调用方保持上一帧，不崩不闪）
; ------------------------------------------------------------------
ScrollStripPresent(hwnd, pBmp) {
    Gdip_GetImageDimensions(pBmp, &w, &h)
    if (w < 1 || h < 1)
        return false
    ; 0xE200B = PixelFormat32bppPArgb
    pPar := Gdip_CreateBitmap(w, h, 0xE200B)
    if !pPar
        return false
    g := Gdip_GraphicsFromImage(pPar)
    Gdip_SetInterpolationMode(g, 7)
    Gdip_DrawImage(g, pBmp, 0, 0, w, h, 0, 0, w, h)   ; 1:1，只为让 GDI+ 完成 ARGB→PARGB
    Gdip_DeleteGraphics(g)

    hdc := CreateCompatibleDC()
    bi := Buffer(40, 0)
    NumPut("uint", 40, bi, 0)     ; biSize
    NumPut("int", w, bi, 4)       ; biWidth
    NumPut("int", -h, bi, 8)      ; biHeight 取负 = 自上而下
    NumPut("ushort", 1, bi, 12)   ; biPlanes
    NumPut("ushort", 32, bi, 14)  ; biBitCount
    NumPut("uint", 0, bi, 16)     ; biCompression = BI_RGB
    pBits := 0
    hbm := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", bi, "UInt", 0
        , "Ptr*", &pBits, "Ptr", 0, "UInt", 0, "Ptr")
    if (!hdc || !hbm || !pBits) {
        if hbm
            DllCall("DeleteObject", "Ptr", hbm)
        if hdc
            DeleteDC(hdc)
        Gdip_DisposeImage(pPar)
        return false
    }
    obm := SelectObject(hdc, hbm)

    rowBytes := w * 4
    stride := 0, scan0 := 0, bd := 0
    if !Gdip_LockBits(pPar, 0, 0, w, h, &stride, &scan0, &bd, 1, 0xE200B) {
        i := 0
        while (i < h) {
            DllCall("RtlMoveMemory", "Ptr", pBits + i * rowBytes
                , "Ptr", scan0 + i * stride, "UPtr", rowBytes)
            i++
        }
        Gdip_UnlockBits(pPar, &bd)
    }
    UpdateLayeredWindow(hwnd, hdc, , , w, h, 255)

    SelectObject(hdc, obm)
    DllCall("DeleteObject", "Ptr", hbm)
    DeleteDC(hdc)
    Gdip_DisposeImage(pPar)
    return true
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

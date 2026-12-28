; ==================================================================
; 截图覆盖层共享组件（蒙版 + 边框）
; 选区 / 编辑器 / 钉屏 三阶段复用同一套覆盖层，保证界面视觉一致：
;   - 蒙版：全屏单窗口挖洞（灰色半透明，矩形处露出下层），覆盖所有显示器并集
;   - 边框：4 条半透明窗口围绕矩形（统一为编辑窗天蓝框样式 EDIT_BORDER_COLOR）
; 依赖：Config.ahk（MASK_COLOR / MASK_TRANSPARENCY / EDIT_BORDER_COLOR / EDIT_BORDER_WIDTH）
; ==================================================================

; 显示器命中（MonitorIndexAt）抽到 Monitor.ahk 共享（P1-4 去重）
#Include "..\..\Common\Monitor.ahk"

; ------------------------------------------------------------------
; 工具函数
; ------------------------------------------------------------------

; 所有显示器的并集边界（覆盖全部屏幕，支持负坐标的左侧/上方显示器）
GetAllMonitorsBounds(&mx, &my, &mw, &mh) {
    mx := my := 0x7FFFFFFF
    maxR := maxB := -0x7FFFFFFF
    Loop MonitorGetCount() {
        MonitorGet(A_Index, &l, &t, &r, &b)
        mx := Min(mx, l), my := Min(my, t)
        maxR := Max(maxR, r), maxB := Max(maxB, b)
    }
    mw := maxR - mx, mh := maxB - my
}

; 快速移动/缩放窗口：DllCall SetWindowPos 异步移动（不等待窗口过程/DWM，消除多窗口拖动卡顿）
; 与钉屏 PinMoveWindow 同思路；选区拖动需同时改尺寸，故不设 SWP_NOSIZE；
; 不设 SWP_NOREDRAW：边框为普通窗口，尺寸变化时新区域需重绘避免黑边（纯色填充无闪烁）
; flags：0x0004 SWP_NOZORDER | 0x0010 SWP_NOACTIVATE | 0x0400 SWP_NOSENDCHANGING
;      | 0x2000 SWP_DEFERERASE | 0x4000 SWP_ASYNCWINDOWPOS
MoveWindowFast(hwnd, x, y, w, h) {
    DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", x, "Int", y, "Int", w, "Int", h, "UInt", 0x6414)
}

; ------------------------------------------------------------------
; 分层窗口刷新：把 GDI+ 位图呈现到分层窗口（钉屏 / 编辑窗共用，P1-4 去重）
; 尺寸取位图自然尺寸；alpha 默认 255（不透明，由层内像素 alpha 决定圆角/透明）
; ⚠️ 仅适用于全不透明位图（钉屏图片 / 编辑窗画面）：走 Gdip_CreateHBITMAPFromBitmap，
;    该函数会把 alpha=0 的区域用默认白色 background 填成不透明方块并丢弃 alpha。
;    含透明/半透明像素的位图必须用 LayeredWindowFromBitmapAlpha（PARGB + DIB section）。
; 返回 true=已更新；false=GDI 句柄创建失败（调用方保持上一帧内容，不崩不闪）
; ------------------------------------------------------------------
LayeredWindowFromBitmap(hwnd, pBmp, alpha := 255) {
    Gdip_GetImageDimensions(pBmp, &w, &h)
    hBitmap := Gdip_CreateHBITMAPFromBitmap(pBmp)
    hdc := CreateCompatibleDC()
    ; 任一创建失败都必须立即退出：否则会拿 0 句柄继续 SelectObject/UpdateLayeredWindow，
    ; 且已成功创建的句柄会因提前返回而泄漏
    if (!hBitmap || !hdc) {
        if hBitmap
            DeleteObject(hBitmap)
        if hdc
            DeleteDC(hdc)
        return false
    }
    obm := SelectObject(hdc, hBitmap)
    UpdateLayeredWindow(hwnd, hdc, , , w, h, alpha)
    SelectObject(hdc, obm)
    DeleteObject(hBitmap)
    DeleteDC(hdc)
    return true
}

; ------------------------------------------------------------------
; 分层窗口刷新（保留逐像素 alpha）：用于圆徽等带透明/半透明像素的位图
; 为什么不能走 LayeredWindowFromBitmap：Gdip_CreateHBITMAPFromBitmap 会用 background 参数
;   （默认 0xffffffff 白）把 alpha=0 区域填成不透明实色并丢掉 alpha → 透明圆徽变成白底方块
;   （同款坑见 ScrollUI.ahk 的 ScrollStripPresent）。
; 做法：GDI+ 把位图转成 PARGB（顺带正确 premultiply）→ 逐行拷进自建 32bpp DIB section
;   → UpdateLayeredWindow（ULW 要的正是 premultiplied alpha，逐像素透明得以保留）。
; alpha：整层统一不透明度（0-255，入场淡入用）；逐像素透明由位图自身 alpha 决定。
; 返回 true=已呈现；false=资源创建失败（调用方保持上一帧，不崩不闪）
; ------------------------------------------------------------------
LayeredWindowFromBitmapAlpha(hwnd, pBmp, alpha := 255) {
    Gdip_GetImageDimensions(pBmp, &w, &h)
    if (w < 1 || h < 1)
        return false
    ; 0xE200B = PixelFormat32bppPArgb
    pPar := Gdip_CreateBitmap(w, h, 0xE200B)
    if !pPar
        return false
    G := Gdip_GraphicsFromImage(pPar)
    Gdip_SetInterpolationMode(G, 7)
    Gdip_DrawImage(G, pBmp, 0, 0, w, h, 0, 0, w, h)   ; 1:1，只为让 GDI+ 完成 ARGB→PARGB
    Gdip_DeleteGraphics(G)

    hdc := CreateCompatibleDC()
    bi := Buffer(40, 0)
    NumPut("uint", 40, bi, 0)      ; biSize
    NumPut("int", w, bi, 4)        ; biWidth
    NumPut("int", -h, bi, 8)       ; biHeight 取负 = 自上而下（与 GDI+ scan0 行序一致）
    NumPut("ushort", 1, bi, 12)    ; biPlanes
    NumPut("ushort", 32, bi, 14)   ; biBitCount
    NumPut("uint", 0, bi, 16)      ; biCompression = BI_RGB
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
    UpdateLayeredWindow(hwnd, hdc, , , w, h, alpha)

    SelectObject(hdc, obm)
    DllCall("DeleteObject", "Ptr", hbm)
    DeleteDC(hdc)
    Gdip_DisposeImage(pPar)
    return true
}

; ------------------------------------------------------------------
; 蒙版：全屏单窗口挖洞
; 灰色半透明盖住全屏，矩形处挖洞露出下层（选区 / 编辑窗内容），并拦截非矩形区点击
; 单窗口挖洞仅需 SetWindowRgn 换 region（实测 0.63ms/次），远快于 4 块窗口的
; 尺寸变化重绘（实测 4.6ms/次），且无多窗口接缝线/贯穿全屏的透明线
; ------------------------------------------------------------------

; 创建蒙版，返回对象 {gui, hwnd, shown, faded, last, mx, my, mw, mh}
; shown：是否已 Show（首次 Show 定位，后续仅改挖洞 region）
; faded：是否已执行过淡入（MaskOverlayFadeIn 幂等，编辑器继承的蒙版不重复淡入）
; last：上次矩形 {x,y,w,h}，未变化时跳过（避免每帧 SetWindowRgn 重绘导致闪烁）
MaskOverlayCreate() {
    global MASK_COLOR, MASK_TRANSPARENCY
    GetAllMonitorsBounds(&mx, &my, &mw, &mh)
    ; +E0x08000000(WS_EX_NOACTIVATE)：点击蒙版不激活/不抬升 z-order，否则拖动选区边缘改大小时
    ; 蒙版会被顶到动作工具栏之上，工具栏按钮被蒙版拦截而「点不动」（与 Indicator.ahk 同款处理）
    g := Gui("-Caption +ToolWindow +AlwaysOnTop -DPIScale +E0x08000000")
    g.BackColor := MASK_COLOR
    WinSetTransparent MASK_TRANSPARENCY, g
    return { gui: g, hwnd: g.Hwnd, shown: false, faded: false, fadeOut: false, last: {x: -1, y: -1, w: -1, h: -1}, mx: mx, my: my, mw: mw, mh: mh }
}

; 蒙版淡入：把蒙版由全透明渐变到 MASK_TRANSPARENCY（约 MASK_FADE_MS），给截图启动一个明确过渡
; 需在首次 Show 之前调用（未显示时改透明度不会闪），定时器驱动、不阻塞；幂等，同一蒙版只淡入一次
; （编辑器继承的蒙版已淡入过，不会再触发；MASK_FADE_MS<=0 时直接置为目标透明度）
MaskOverlayFadeIn(ov) {
    global MASK_TRANSPARENCY, MASK_FADE_MS
    if !ov || ov.faded
        return
    ov.faded := true
    if (MASK_FADE_MS <= 0) {
        try WinSetTransparent MASK_TRANSPARENCY, ov.gui
        return
    }
    try WinSetTransparent 0, ov.gui
    fade := { start: A_TickCount }
    fade.tick := () => _MaskFadeTick(ov, fade)
    ov.fadeInTimer := fade.tick
    ; 15ms 而不是 16ms：SetTimer 的真实节拍 ≈15.6ms，写 16 会跨到下一拍变成 ≈23.4ms
    ;（渐进本身就是按 elapsed 算的，时长不受影响，但帧数会少一半、观感发顿）。见 lessons-learned。
    SetTimer fade.tick, 15
}

; 淡入步进：按已用时间线性推进透明度，到达时长即定为目标值并停表（窗口已销毁时静默停止）
_MaskFadeTick(ov, fade) {
    global MASK_TRANSPARENCY, MASK_FADE_MS
    ; 淡入途中被淡出接管：立刻停掉自己的表，避免两套定时器抢透明度
    if ov.fadeOut {
        SetTimer fade.tick, 0
        return
    }
    elapsed := A_TickCount - fade.start
    if (elapsed >= MASK_FADE_MS) {
        SetTimer fade.tick, 0
        try WinSetTransparent MASK_TRANSPARENCY, ov.gui
        return
    }
    a := Max(1, Round(MASK_TRANSPARENCY * elapsed / MASK_FADE_MS))
    try WinSetTransparent a, ov.gui
}

; 蒙版淡出后销毁（编辑/选区 → 钉住过渡用）：由当前透明度渐隐到 0 再销毁窗口，不阻塞调用方
; durationMs<=0 时等价于立即销毁；幂等，可安全重复调用
MaskOverlayFadeOutDestroy(ov, durationMs := 0) {
    global MASK_TRANSPARENCY
    if !ov || !IsObject(ov) || !IsObject(ov.gui)
        return
    if ov.fadeOut
        return
    ov.fadeOut := true
    if ov.HasOwnProp("fadeInTimer") && ov.fadeInTimer
        try SetTimer ov.fadeInTimer, 0
    if (durationMs <= 0) {
        MaskOverlayDestroy(ov)
        return
    }
    fade := { start: A_TickCount, ms: durationMs }
    fade.tick := () => _MaskFadeOutTick(ov, fade)
    ov.fadeOutTimer := fade.tick
    SetTimer fade.tick, 15
}

; 淡出步进：透明度线性收到 0 后销毁窗口；窗口已提前销毁则静默停表
_MaskFadeOutTick(ov, fade) {
    global MASK_TRANSPARENCY
    if !DllCall("IsWindow", "Ptr", ov.hwnd) {
        SetTimer fade.tick, 0
        return
    }
    p := (A_TickCount - fade.start) / fade.ms
    if (p >= 1) {
        SetTimer fade.tick, 0
        MaskOverlayDestroy(ov)
        return
    }
    a := Max(0, Round(MASK_TRANSPARENCY * (1 - p)))
    try WinSetTransparent a, ov.gui
}

; 纯几何（便于单测）：全屏减矩形的 4 条补集矩形（窗口客户区坐标，[l,t,r,b]×4）
; 顺序：上带 / 下带 / 左带 / 右带（与被挖洞矩形互补，并集即「全屏减洞」）
MaskHoleBands(x, y, w, h, mx, my, mw, mh) {
    rx := x - mx, ry := y - my  ; 矩形在窗口客户区坐标中的位置
    return [
        [0, 0, mw, Max(0, ry)],
        [0, ry + h, mw, mh],
        [0, ry, Max(0, rx), ry + h],
        [rx + w, ry, mw, ry + h]
    ]
}

; 构建「全屏减矩形」挖洞 region（4 矩形并集），返回 GDI region 句柄
; 注意：句柄传给 SetWindowRgn 后归窗口所有，调用者不得再 DeleteObject
MaskHoleRegion(x, y, w, h, mx, my, mw, mh) {
    bands := MaskHoleBands(x, y, w, h, mx, my, mw, mh)
    hRgn := DllCall("CreateRectRgn", "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UPtr")
    for b in bands {
        hTmp := DllCall("CreateRectRgn", "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UPtr")
        DllCall("SetRectRgn", "UPtr", hTmp, "Int", b[1], "Int", b[2], "Int", b[3], "Int", b[4])
        DllCall("CombineRgn", "UPtr", hRgn, "UPtr", hRgn, "UPtr", hTmp, "Int", 2)  ; RGN_OR
        DllCall("DeleteObject", "UPtr", hTmp)
    }
    return hRgn
}

; 把蒙版挖出矩形洞（矩形处透明露出下层，其余灰色半透明并拦截点击）
; 矩形无效（w/h < 1）时全屏遮罩（移除挖洞 region）；矩形未变化时跳过（去重防闪烁）
MaskOverlayHole(ov, x, y, w, h) {
    if (w < 1 || h < 1) {
        ; 矩形无效：全屏遮罩
        if !ov.shown {
            ov.gui.Show("NA x" ov.mx " y" ov.my " w" ov.mw " h" ov.mh)
            ov.shown := true
        }
        DllCall("SetWindowRgn", "UPtr", ov.hwnd, "UPtr", 0, "Int", 1)
        ov.last.x := -1, ov.last.y := -1, ov.last.w := -1, ov.last.h := -1
        return
    }
    if (x = ov.last.x && y = ov.last.y && w = ov.last.w && h = ov.last.h)
        return  ; 矩形未变化，跳过
    if !ov.shown {
        ov.gui.Show("NA x" ov.mx " y" ov.my " w" ov.mw " h" ov.mh)
        ov.shown := true
    }
    hRgn := MaskHoleRegion(x, y, w, h, ov.mx, ov.my, ov.mw, ov.mh)
    ; SetWindowRgn 失败时窗口不接管 region，必须自行 DeleteObject，否则每帧泄漏一个 GDI 区域句柄；
    ; 失败时不记录 last，让下次调用重试（避免把一次失败当成已应用而永久不更新）
    if !DllCall("SetWindowRgn", "UPtr", ov.hwnd, "UPtr", hRgn, "Int", 1) {
        DllCall("DeleteObject", "UPtr", hRgn)
        return
    }
    ov.last.x := x, ov.last.y := y, ov.last.w := w, ov.last.h := h
}

; 销毁蒙版（幂等）
MaskOverlayDestroy(ov) {
    if ov
        try ov.gui.Destroy()
}

; ------------------------------------------------------------------
; 边框：4 条半透明窗口围绕矩形（统一为编辑窗天蓝框样式）
; 边框画在矩形外侧（不覆盖内容）：
;   - 抓屏区域 = 矩形本身，天然不含边框，矩形内容结束时边框可保持显示直到后续流程就绪，
;     避免「隐藏边框 → 新界面出现」之间的边框消失闪烁
;   - 蒙版挖洞 = 矩形本身，边框落在蒙版上（边框窗口后建、置顶于蒙版之上），显示不受影响
; 原因：单窗口 WinSetRegion 挖洞在矩形尺寸每帧变化时强制整窗重绘导致边框抖动；
;       4 条小窗口只需 Move，零区域重设，拖动平滑
; 点击穿透由 WS_EX_TRANSPARENT (+E0x20) 交给下层窗口统一交互
; ------------------------------------------------------------------

; 创建 4 条边框窗口，返回数组
BorderStripsCreate() {
    global EDIT_BORDER_COLOR
    alpha := (EDIT_BORDER_COLOR >> 24) & 0xFF   ; 半透明度（0xCC=204，半透明天蓝）
    rgb := Format("{:06X}", EDIT_BORDER_COLOR & 0xFFFFFF)
    borders := []
    loop 4 {
        b := Gui("-Caption +ToolWindow +AlwaysOnTop -DPIScale +E0x20")
        b.BackColor := rgb
        WinSetTransparent alpha, b
        borders.Push(b)
    }
    return borders
}

; 移动 4 条边框到矩形外侧（上/下/左/右细条，围绕矩形不覆盖内容）
; 注意：Gui.Move 不会让隐藏窗口显现（实测：仅 Move 后 IsWindowVisible 仍为 0），
;       故对尚不可见的边框改用 Show("NA x/y/w/h") 一步到位「显示 + 定位」。
;       否则「新建边框后只 Move」的路径（编辑器直接进入、独立钉屏）边框会整场不可见。
; thick：本帧用的边框宽度（0 = 用 EDIT_BORDER_WIDTH）。仅悬停预览时传 SEL_PREVIEW_BORDER，
;        用细线表达「还没定下来」；按下拖框后回到标准宽度，与已定选区一致。
BorderStripsMove(borders, x, y, w, h, thick := 0) {
    global EDIT_BORDER_WIDTH
    b := (thick > 0) ? thick : EDIT_BORDER_WIDTH
    rects := [
        [x - b, y - b, w + 2 * b, b],    ; 上（矩形外上沿）
        [x - b, y + h, w + 2 * b, b],    ; 下（矩形外下沿）
        [x - b, y, b, h],                ; 左（矩形外左沿）
        [x + w, y, b, h]                 ; 右（矩形外右沿）
    ]
    for i, r in rects {
        g := borders[i]
        if DllCall("IsWindowVisible", "Ptr", g.Hwnd)
            g.Move(r[1], r[2], r[3], r[4])
        else
            g.Show("NA x" r[1] " y" r[2] " w" r[3] " h" r[4])
    }
}

; 把 4 条边框的属主设为宿主窗口（钉屏 / 编辑窗）
; 作用：边框窗口与宿主形成 owner 关系后，始终压在宿主之上、随宿主最小化隐藏、随宿主销毁，
; 多张钉屏重叠时各自边框跟随各自窗口的 Z 序，不会出现「后一张图的边框被前一张图盖住」的错乱。
; 改属主后按文档要求发一次 SWP_FRAMECHANGED 刷新窗口缓存（不改位置/尺寸/Z 序/不激活）
BorderStripsSetOwner(borders, ownerHwnd) {
    if !IsObject(borders) || !ownerHwnd
        return
    for b in borders {
        try {
            if (A_PtrSize = 8)
                DllCall("SetWindowLongPtrW", "Ptr", b.Hwnd, "Int", -8, "Ptr", ownerHwnd)
            else
                DllCall("SetWindowLongW", "Ptr", b.Hwnd, "Int", -8, "Int", ownerHwnd)
            ; SWP_NOSIZE(1)|NOMOVE(2)|NOZORDER(4)|NOACTIVATE(0x10)|FRAMECHANGED(0x20)
            DllCall("SetWindowPos", "Ptr", b.Hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x37)
        }
    }
}

; 显示 4 条边框（保持当前位置；已显示的跳过）
; 用于宿主窗口还原/恢复显示时复原边框——最小化不改窗口位置，沿用缓存坐标即可，
; 不必对分层窗口查询位置（WinGetPos 对刚 UpdateLayeredWindow 过的分层窗口有卡死风险，见测试脚本注释）
BorderStripsShow(borders) {
    if !IsObject(borders)
        return
    for b in borders {
        if !DllCall("IsWindowVisible", "Ptr", b.Hwnd)
            try b.Show("NA")
    }
}

; 隐藏 4 条边框（幂等）
; 用于宿主窗口最小化时同步隐藏——边框是独立顶层窗口(+AlwaysOnTop)，不会跟随宿主最小化，
; 不隐藏就会在桌面上残留 4 条蓝边
BorderStripsHide(borders) {
    if !IsObject(borders)
        return
    for b in borders
        try b.Hide()
}

; 销毁边框窗口数组（幂等）
BorderStripsDestroy(borders) {
    if !IsObject(borders)
        return
    for b in borders
        try b.Destroy()
}

; ------------------------------------------------------------------
; 8 个选区手柄（可选视觉件，仅选区阶段用）：四角强调色小方块 + 四边中点短条（飞书式）
;   解决的是「缩放入口不可见」：原实现的缩放手柄是选区**外侧**隐形抓取带，
;   只有光标形状变化，四角没有任何标记，新用户基本发现不了能拖角改大小。
;   纯视觉：窗口带 +E0x20(WS_EX_TRANSPARENT) 点击穿透，不参与命中测试
;   （命中仍走 Select.ahk 的 _AdjustHitTest 按手柄位置判定，职责不重叠）。
; size / midLen / midThick 由调用方按 DPI 换算后传入——本文件是 Common 层，不引入工具栏的 DPI 助手。
; ------------------------------------------------------------------
BorderHandlesCreate() {
    global EDIT_BORDER_COLOR
    rgb := Format("{:06X}", EDIT_BORDER_COLOR & 0xFFFFFF)
    handles := []
    loop 8 {
        g := Gui("-Caption +ToolWindow +AlwaysOnTop -DPIScale +E0x20")
        g.BackColor := rgb
        handles.Push(g)
    }
    return handles
}

; 定位（并首次显示）8 个手柄：1 左上 2 右上 3 左下 4 右下（方块），
; 5 上中 6 下中（横条），7 左中 8 右中（竖条）；中心都压在矩形边框上。
; 选区过窄/过矮时对应方向的中点手柄隐藏（避免与角手柄叠在一起），命中判定同条件不启用。
BorderHandlesMove(handles, x, y, w, h, size, midLen := 0, midThick := 0) {
    if !IsObject(handles)
        return
    half := size // 2
    if (midLen <= 0)
        midLen := size * 2
    if (midThick <= 0)
        midThick := Max(2, size // 2)
    xs := [x - half, x + w - half + 1, x - half, x + w - half + 1]   ; 四角
    ys := [y - half, y - half, y + h - half + 1, y + h - half + 1]
    ws := [size, size, size, size]
    hs := [size, size, size, size]
    mh := midThick // 2
    ; 上 / 下中点：横条
    xs.Push(x + (w - midLen) // 2), ys.Push(y - mh)
    ws.Push(midLen), hs.Push(midThick)
    xs.Push(x + (w - midLen) // 2), ys.Push(y + h - mh + 1)
    ws.Push(midLen), hs.Push(midThick)
    ; 左 / 右中点：竖条
    xs.Push(x - mh), ys.Push(y + (h - midLen) // 2)
    ws.Push(midThick), hs.Push(midLen)
    xs.Push(x + w - mh + 1), ys.Push(y + (h - midLen) // 2)
    ws.Push(midThick), hs.Push(midLen)
    showTB := (w >= midLen)
    showLR := (h >= midLen)
    for i, g in handles {
        if (i > xs.Length)
            break
        if ((i = 5 || i = 6) && !showTB) || ((i = 7 || i = 8) && !showLR) {
            if DllCall("IsWindowVisible", "Ptr", g.Hwnd)
                try g.Hide()
            continue
        }
        if DllCall("IsWindowVisible", "Ptr", g.Hwnd)
            g.Move(xs[i], ys[i], ws[i], hs[i])
        else
            try g.Show("NA x" xs[i] " y" ys[i] " w" ws[i] " h" hs[i])
    }
}

; 隐藏手柄（悬停预览态：还没按下，用细边框 + 无手柄表示「预览中」）
BorderHandlesHide(handles) {
    if !IsObject(handles)
        return
    for g in handles
        try g.Hide()
}

; 销毁手柄窗口（幂等）
BorderHandlesDestroy(handles) {
    if !IsObject(handles)
        return
    for g in handles
        try g.Destroy()
}

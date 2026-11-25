; ==================================================================
; 启动器绘制层（Gdip）
;   内容模型（view）由 Launcher.ahk 组装，本层只负责画：
;     view.secs[i] = { type: grid|list|row, title, kind, countText, headY, headH,
;                      rows:[ { y, h, gi, items:[...], empty: 0|Map(t1,t2) } ] }
;     view.h    本次窗口高度（随内容变，见 Layout.LauncherFlow）
;     view.selR / view.selC / view.hoverR   选中与悬停
;     view.badge / view.statusLeft / view.hint  状态栏
;   约定：
;     - 入参 graphics 的坐标系是**物理像素**；本层内部把逻辑像素乘 scale 再画；
;     - 不碰窗口消息、不读全局会话状态，因此也能在离屏位图上跑（探针出图靠这点）；
;     - 字体 / 画刷 / 图标位图按需缓存，窗口关闭时由 LauncherPaintRelease() 统一释放。
; 依赖：..\Lib\Gdip_All_v2.ahk、Layout.ahk
; ==================================================================

#Include "..\Lib\Gdip_All_v2.ahk"

; 字体名与 Launcher.ahk 的 LAUNCHER_FONT 保持一致（单独定义，避免依赖 include 顺序）
LAUNCHER_UI_FONT := "Microsoft YaHei UI"

; ----- 字号（逻辑像素；绘制时乘 scale）-----
LAUNCHER_FS_TITLE   := 13.5
LAUNCHER_FS_SEC     := 12
LAUNCHER_FS_CELL    := 12.5
LAUNCHER_FS_CELLSUB := 10
LAUNCHER_FS_FNAME   := 13
LAUNCHER_FS_FDIR    := 11
LAUNCHER_FS_ENG     := 13
LAUNCHER_FS_ENGSUB  := 10.5
LAUNCHER_FS_DIRECT  := 15.5
LAUNCHER_FS_SUB     := 11
LAUNCHER_FS_STATUS  := 11
LAUNCHER_FS_BADGE   := 10
LAUNCHER_FS_EMPTY1  := 13
LAUNCHER_FS_EMPTY2  := 11.5
LAUNCHER_FS_KEY     := 9.5
LAUNCHER_FS_KEYTXT  := 10.5
LAUNCHER_FS_TAG     := 8.5

; ----- 资源缓存（进程内复用；窗口关闭时整体释放）-----
LauncherPaintFamily  := 0
LauncherPaintFonts   := Map()
LauncherPaintBrushes := Map()
LauncherPaintFormats := Map()
LauncherPaintStarted := false
LauncherPaintWarmUpDone := false

LauncherPaintEnsure() {
    global LauncherPaintStarted
    if LauncherPaintStarted
        return
    Gdip_Startup()
    LauncherPaintStarted := true
}

; 预热中日韩回退字体（进程内一次，必须在首帧之前跑）。
; 英文字体里没有汉字，第一次画中文时 Windows 才加载回退字体（微软雅黑等）；
; 开机后紧接着那一次要几百毫秒，若落在 WM_PAINT 里就是「首屏空白 + 定时器不响应」。
LauncherPaintWarmUp() {
    global LauncherCanvasBitmap, LauncherScale, LauncherPaintWarmUpDone
    if LauncherPaintWarmUpDone || !LauncherCanvasBitmap
        return
    LauncherPaintWarmUpDone := true
    g := Gdip_GraphicsFromImage(LauncherCanvasBitmap)
    if !g
        return
    started := A_TickCount
    text := "记事本 メモ帳 한글"
    for role in ["sec", "cell", "fname", "engname", "direct", "status", "badge", "empty2", "key", "keytext"]
        LauncherMeasureW(g, text, LauncherPaintFont(role, LauncherScale))
    Gdip_DeleteGraphics(g)
    DebugLog("启动器: 字体预热 " (A_TickCount - started) " ms")
}

; 6 位 hex（RRGGBB）→ 0xAARRGGBB
LauncherArgb(hex, alpha := 255) {
    if (StrLen(hex) != 6)
        return 0
    r := Integer("0x" SubStr(hex, 1, 2))
    g := Integer("0x" SubStr(hex, 3, 2))
    b := Integer("0x" SubStr(hex, 5, 2))
    return (alpha << 24) | (r << 16) | (g << 8) | b
}

; 同色、指定 alpha（0-255）
LauncherArgbA(hex, alpha) {
    return LauncherArgb(hex, alpha)
}

; 项的底色：没给 color（有真图标的 app）时退回占位色
LauncherItemArgb(item, fallback) {
    c := item.Has("color") ? item["color"] : ""
    return (c = "") ? fallback : LauncherArgb(c)
}

; 底色是不是浅色（Rec.601 亮度）：只用来决定「副标题弱化多少」这类纯视觉量
LauncherIsLightColor(hex) {
    if (StrLen(hex) != 6)
        return true
    r := Integer("0x" SubStr(hex, 1, 2))
    g := Integer("0x" SubStr(hex, 3, 2))
    b := Integer("0x" SubStr(hex, 5, 2))
    return (r * 299 + g * 587 + b * 114) / 1000 > 128
}

; ------------------------------------------------------------------
; 资源
; ------------------------------------------------------------------
LauncherPaintBrush(argb) {
    global LauncherPaintBrushes
    if LauncherPaintBrushes.Has(argb)
        return LauncherPaintBrushes[argb]
    brush := Gdip_BrushCreateSolid(argb)
    LauncherPaintBrushes[argb] := brush
    return brush
}

LauncherPaintFont(role, scale, bold := false) {
    global LauncherPaintFonts, LauncherPaintFamily, LAUNCHER_UI_FONT
    key := role "|" scale "|" (bold ? 1 : 0)
    if LauncherPaintFonts.Has(key)
        return LauncherPaintFonts[key]
    if !LauncherPaintFamily
        LauncherPaintFamily := Gdip_FontFamilyCreate(LAUNCHER_UI_FONT)
    size := LauncherFontSize(role) * scale
    font := LauncherPaintFamily ? Gdip_FontCreate(LauncherPaintFamily, size, bold ? 1 : 0) : 0
    LauncherPaintFonts[key] := font
    return font
}

LauncherFontSize(role) {
    switch role {
        case "title":
            return LAUNCHER_FS_TITLE
        case "sec":
            return LAUNCHER_FS_SEC
        case "cell":
            return LAUNCHER_FS_CELL
        case "cellsub":
            return LAUNCHER_FS_CELLSUB
        case "fname":
            return LAUNCHER_FS_FNAME
        case "fdir":
            return LAUNCHER_FS_FDIR
        case "engname":
            return LAUNCHER_FS_ENG
        case "engsub":
            return LAUNCHER_FS_ENGSUB
        case "direct":
            return LAUNCHER_FS_DIRECT
        case "sub":
            return LAUNCHER_FS_SUB
        case "status":
            return LAUNCHER_FS_STATUS
        case "badge":
            return LAUNCHER_FS_BADGE
        case "empty1":
            return LAUNCHER_FS_EMPTY1
        case "empty2":
            return LAUNCHER_FS_EMPTY2
        case "key":
            return LAUNCHER_FS_KEY
        case "keytext":
            return LAUNCHER_FS_KEYTXT
        case "tag":
            return LAUNCHER_FS_TAG
    }
    return LAUNCHER_FS_STATUS
}

; 文本格式缓存
;   align: 0 左 / 1 中 / 2 右   trim: 0 不裁 / 3 字符省略 / 5 路径省略
;   nowrap: 默认单行；网格名称要允许换行（两行）
;   lineAlign: 0 顶部 / 1 垂直居中
LauncherPaintFormat(align := 0, trim := 3, nowrap := true, lineAlign := 1) {
    global LauncherPaintFormats
    key := align "|" trim "|" (nowrap ? 1 : 0) "|" lineAlign
    if LauncherPaintFormats.Has(key)
        return LauncherPaintFormats[key]
    ; ⚠️ StringFormatFlagsNoWrap = 0x1000（0x4000 是 NoClip，写错会让「单行」文本照样折行）
    fmt := Gdip_StringFormatCreate(nowrap ? 0x1000 : 0)
    if !fmt
        return 0
    DllCall("gdiplus\GdipSetStringFormatAlign", "ptr", fmt, "int", align)
    DllCall("gdiplus\GdipSetStringFormatLineAlign", "ptr", fmt, "int", lineAlign)
    DllCall("gdiplus\GdipSetStringFormatTrimming", "ptr", fmt, "int", trim)
    LauncherPaintFormats[key] := fmt
    return fmt
}

; 直接 DllCall：库里的 Gdip_DrawString 第 6 参是 ByRef，传 Buffer 会抛错
LauncherDrawText(g, text, font, fmt, argb, x, y, w, h) {
    if (text = "" || !font || !fmt)
        return
    rect := Buffer(16, 0)
    NumPut("float", x, "float", y, "float", w, "float", h, rect)
    DllCall("gdiplus\GdipDrawString", "ptr", g, "wstr", text, "int", -1
        , "ptr", font, "ptr", rect.Ptr, "ptr", fmt, "ptr", LauncherPaintBrush(argb))
}

LauncherMeasureW(g, text, font) {
    if (text = "" || !font)
        return 0
    rect := Buffer(16, 0)
    NumPut("float", 0, "float", 0, "float", 100000, "float", 100000, rect)
    res := Buffer(16, 0)
    DllCall("gdiplus\GdipMeasureString", "ptr", g, "wstr", text, "int", -1
        , "ptr", font, "ptr", rect.Ptr, "ptr", LauncherPaintFormat(0, 0)
        , "ptr", res.Ptr, "ptr", 0, "ptr", 0)
    return NumGet(res, 8, "float")
}

; ------------------------------------------------------------------
; 基础图元
; ------------------------------------------------------------------
LauncherPathRoundRect(x, y, w, h, r) {
    path := Gdip_CreatePath(0)
    if !path
        return 0
    if (r * 2 > w)
        r := Floor(w / 2)
    if (r * 2 > h)
        r := Floor(h / 2)
    d := r * 2
    DllCall("gdiplus\GdipAddPathArc", "ptr", path, "float", x, "float", y, "float", d, "float", d, "float", 180, "float", 90)
    DllCall("gdiplus\GdipAddPathArc", "ptr", path, "float", x + w - d, "float", y, "float", d, "float", d, "float", 270, "float", 90)
    DllCall("gdiplus\GdipAddPathArc", "ptr", path, "float", x + w - d, "float", y + h - d, "float", d, "float", d, "float", 0, "float", 90)
    DllCall("gdiplus\GdipAddPathArc", "ptr", path, "float", x, "float", y + h - d, "float", d, "float", d, "float", 90, "float", 90)
    DllCall("gdiplus\GdipClosePathFigure", "ptr", path)
    return path
}

LauncherFillRoundRect(g, argb, x, y, w, h, r) {
    path := LauncherPathRoundRect(x, y, w, h, r)
    if !path
        return
    Gdip_FillPath(g, LauncherPaintBrush(argb), path)
    Gdip_DeletePath(path)
}

LauncherStrokeRoundRect(g, argb, x, y, w, h, r, width) {
    path := LauncherPathRoundRect(x, y, w, h, r)
    if !path
        return
    pen := Gdip_CreatePen(argb, width)
    if pen {
        DllCall("gdiplus\GdipDrawPath", "ptr", g, "ptr", pen, "ptr", path)
        Gdip_DeletePen(pen)
    }
    Gdip_DeletePath(path)
}

LauncherHLine(g, argb, x1, x2, y, scale) {
    w := Max(1, Round(scale))
    pen := Gdip_CreatePen(argb, w)
    if !pen
        return
    Gdip_DrawLine(g, pen, x1, y, x2, y)
    Gdip_DeletePen(pen)
}

; 搜索区模式图标：放大镜 / 文件夹 / 终端
LauncherDrawGlyph(g, kind, x, y, size, argb, scale) {
    w := Max(1.2, Round(1.6 * scale))
    pen := Gdip_CreatePen(argb, w)
    if !pen
        return
    if (kind = "file") {
        s := size
        path := Gdip_CreatePath(0)
        if path {
            DllCall("gdiplus\GdipAddPathLine", "ptr", path, "float", x + 0.08 * s, "float", y + 0.80 * s, "float", x + 0.08 * s, "float", y + 0.24 * s)
            DllCall("gdiplus\GdipAddPathLine", "ptr", path, "float", x + 0.08 * s, "float", y + 0.24 * s, "float", x + 0.40 * s, "float", y + 0.24 * s)
            DllCall("gdiplus\GdipAddPathLine", "ptr", path, "float", x + 0.40 * s, "float", y + 0.24 * s, "float", x + 0.48 * s, "float", y + 0.34 * s)
            DllCall("gdiplus\GdipAddPathLine", "ptr", path, "float", x + 0.48 * s, "float", y + 0.34 * s, "float", x + 0.92 * s, "float", y + 0.34 * s)
            DllCall("gdiplus\GdipAddPathLine", "ptr", path, "float", x + 0.92 * s, "float", y + 0.34 * s, "float", x + 0.92 * s, "float", y + 0.80 * s)
            DllCall("gdiplus\GdipClosePathFigure", "ptr", path)
            DllCall("gdiplus\GdipDrawPath", "ptr", g, "ptr", pen, "ptr", path)
            Gdip_DeletePath(path)
        }
    } else if (kind = "cmd") {
        DllCall("gdiplus\GdipDrawRectangle", "ptr", g, "ptr", pen
            , "float", x + size * 0.04, "float", y + size * 0.14, "float", size * 0.92, "float", size * 0.72)
        DllCall("gdiplus\GdipDrawLine", "ptr", g, "ptr", pen
            , "float", x + size * 0.24, "float", y + size * 0.38, "float", x + size * 0.38, "float", y + size * 0.5)
        DllCall("gdiplus\GdipDrawLine", "ptr", g, "ptr", pen
            , "float", x + size * 0.38, "float", y + size * 0.5, "float", x + size * 0.24, "float", y + size * 0.62)
    } else {
        d := size * 0.66
        DllCall("gdiplus\GdipDrawEllipse", "ptr", g, "ptr", pen
            , "float", x + size * 0.06, "float", y + size * 0.06, "float", d, "float", d)
        DllCall("gdiplus\GdipDrawLine", "ptr", g, "ptr", pen
            , "float", x + size * 0.66, "float", y + size * 0.66
            , "float", x + size * 0.94, "float", y + size * 0.94)
    }
    Gdip_DeletePen(pen)
}

; 地球图标（网页直达卡片）
LauncherDrawGlobe(g, x, y, size, argb, scale) {
    pen := Gdip_CreatePen(argb, Max(1.2, Round(1.5 * scale)))
    if !pen
        return
    s := size
    DllCall("gdiplus\GdipDrawEllipse", "ptr", g, "ptr", pen, "float", x, "float", y, "float", s, "float", s)
    DllCall("gdiplus\GdipDrawLine", "ptr", g, "ptr", pen, "float", x, "float", y + s * 0.38, "float", x + s, "float", y + s * 0.38)
    DllCall("gdiplus\GdipDrawLine", "ptr", g, "ptr", pen, "float", x, "float", y + s * 0.62, "float", x + s, "float", y + s * 0.62)
    DllCall("gdiplus\GdipDrawEllipse", "ptr", g, "ptr", pen, "float", x + s * 0.30, "float", y, "float", s * 0.40, "float", s)
    Gdip_DeletePen(pen)
}

; 行内/单元图标：优先真图标（按目标像素尺寸取图 + 高质量下采样，见 Launcher.ahk 的
; LauncherIconBitmap），取不到才退回「色块 + 首字」。
; ⚠️ x / y / px 全部是**物理像素**：取图与落位同一口径，源图与目标尺寸一一对应；
;    旧签名是 (g, il, index, ..., size)，size 由 40 逻辑 ×1.25 得来却是拿 40 的源图放大 ——
;    那一次二次重采样正是「图标发虚」的根因，现已删掉这条路径。
; 落位取整：整数坐标才是 1:1 贴图，小数偏移会让 GDI+ 又插一次值（等于白缩放）。
LauncherDrawRowIcon(g, item, px, x, y, argbBg, argbFg, placeholder, scale, radius := 0, fontRole := "cellsub", chars := 1) {
    px := Round(px)
    if (px > 0) {
        bmp := LauncherIconBitmap(item, px)
        if bmp {
            Gdip_DrawImage(g, bmp, Round(x), Round(y), px, px)
            return
        }
    }
    r := radius ? radius : Round(px * 0.23)
    LauncherFillRoundRect(g, argbBg, x, y, px, px, r)
    if (placeholder != "") {
        font := LauncherPaintFont(fontRole, scale, true)
        fmt := LauncherPaintFormat(1, 0)
        LauncherDrawText(g, SubStr(placeholder, 1, chars), font, fmt, argbFg, x, y, px, px)
    }
}

; ------------------------------------------------------------------
; 主绘制
; ------------------------------------------------------------------
LauncherPaint(g, scale, view, pal, layout) {
    if !g
        return
    LauncherPaintEnsure()
    Gdip_SetSmoothingMode(g, 4)
    Gdip_SetTextRenderingHint(g, 4)
    ; 图标要在这里显出「高质量」：图标位图已是目标像素尺寸，本行只兜住「被单独调用」
    ; （探针 / 单测直接调 LauncherPaint）时的默认值。作用域只限 DrawImage：
    ; 文字走 TextRenderingHint、线条与填充走 SmoothingMode，两者都不受 InterpolationMode 影响。
    Gdip_SetInterpolationMode(g, 7)   ; HighQualityBicubic

    W := layout["w"] * scale
    H := view["h"] * scale
    headerH := layout["headerH"] * scale
    statusY := (view["h"] - layout["statusH"]) * scale
    statusH := layout["statusH"] * scale
    padX := layout["padX"]
    padW := layout["w"] - padX * 2

    argbBg      := LauncherArgb(pal["surface"])
    argbText    := LauncherArgb(pal["text"])
    argbDim     := LauncherArgb(pal["text_dim"])
    argbBorder  := LauncherArgb(pal["border"])
    argbAccent  := LauncherArgb(pal["accent"])
    argbSel     := LauncherArgbA(pal["accent"], 36)
    argbHover   := LauncherArgbA(pal["text"], 14)
    argbStatus  := LauncherArgbA(pal["text"], 6)
    argbCardBg  := LauncherArgbA(pal["text"], 10)
    argbCardSel := LauncherArgbA(pal["accent"], 34)
    argbWeak    := LauncherArgbA(pal["text_dim"], LauncherIsLightColor(pal["surface"]) ? 215 : 180)
    argbPlaceholderBg := LauncherArgbA(pal["text"], 22)

    ; 底色 + 外描边（外描边压住 Win10 区域裁剪的整像素阶梯）
    Gdip_FillRectangle(g, LauncherPaintBrush(argbBg), 0, 0, W, H)
    LauncherStrokeRoundRect(g, argbBorder, 0.5 * scale, 0.5 * scale
        , W - scale, H - scale, (layout["cornerRadius"] - 1) * scale, Max(1, Round(scale)))

    ; ----- 搜索区 -----
    glyphSize := layout["glyphSize"]
    glyphY := (headerH - glyphSize * scale) / 2
    mode := view["mode"]
    if (mode = "url")
        LauncherDrawGlobe(g, layout["glyphX"] * scale, glyphY, glyphSize * scale, argbDim, scale)
    else if (mode = "file")
        LauncherDrawGlyph(g, "file", layout["glyphX"] * scale, glyphY, glyphSize * scale, argbDim, scale)
    else if (mode = "cmd")
        LauncherDrawGlyph(g, "cmd", layout["glyphX"] * scale, glyphY, glyphSize * scale, argbDim, scale)
    else
        LauncherDrawGlyph(g, "loupe", layout["glyphX"] * scale, glyphY, glyphSize * scale, argbDim, scale)

    ; ----- 各段 -----
    for sec in view["secs"] {
        if (sec["headH"] > 0) {
            LauncherDrawText(g, sec["title"], LauncherPaintFont("sec", scale), LauncherPaintFormat(0, 3)
                , LauncherArgb(pal["text_dim"]), (padX + 4) * scale, sec["headY"] * scale
                , padW * scale, sec["headH"] * scale)
            if (sec["countText"] != "")
                LauncherDrawText(g, sec["countText"], LauncherPaintFont("keytext", scale), LauncherPaintFormat(2, 3)
                    , argbWeak, (padX + 4) * scale, sec["headY"] * scale, (padW - 8) * scale, sec["headH"] * scale)
        }

        for row in sec["rows"] {
            if (row["empty"]) {
                LauncherDrawText(g, row["empty"]["t1"], LauncherPaintFont("empty1", scale), LauncherPaintFormat(0, 0)
                    , LauncherArgb(pal["text_dim"]), (padX + 4) * scale, (row["y"] + 4) * scale, padW * scale, 20 * scale)
                LauncherDrawText(g, row["empty"]["t2"], LauncherPaintFont("empty2", scale), LauncherPaintFormat(0, 0)
                    , argbWeak, (padX + 4) * scale, (row["y"] + 25) * scale, padW * scale, 18 * scale)
                continue
            }
            isSel := (row["gi"] = view["selR"])
            hovered := (row["gi"] = view["hoverR"])
            if (sec["type"] = "grid") {
                LauncherDrawGridRow(g, scale, row, isSel, view, pal, layout
                    , argbText, argbDim, argbSel, argbHover, argbPlaceholderBg, argbAccent)
            } else if (sec["type"] = "row") {
                LauncherDrawEngineRow(g, scale, row, isSel, view, pal, layout, argbAccent, argbBorder
                    , argbCardBg, argbCardSel, argbText, argbWeak)
            } else if (sec["kind"] = "url") {
                LauncherDrawDirect(g, scale, row, isSel, layout, pal, argbAccent, argbText, argbWeak)
            } else {
                LauncherDrawListRow(g, scale, row, isSel, hovered, layout, pal
                    , argbText, argbWeak, argbSel, argbHover, argbAccent, argbPlaceholderBg)
            }
        }
    }

    ; ----- 状态栏 -----
    ; 状态栏底用极淡 tint（6/255）即可：内容区已被 LauncherFlow 的行过滤限制在
    ; (maxH - statusH - bottomPad) 以内，不会有内容行延伸到状态栏下面，所以不需要不透明底。
    LauncherHLine(g, argbBorder, 0, W, statusY, scale)
    Gdip_FillRectangle(g, LauncherPaintBrush(argbStatus), 0, statusY + Max(1, Round(scale)), W, statusH)

    badge := view["badge"]
    badgeW := 0
    if (badge != "") {
        badgeFont := LauncherPaintFont("badge", scale)
        badgeW := LauncherMeasureW(g, badge, badgeFont) + 12 * scale
        LauncherStrokeRoundRect(g, argbBorder, 14 * scale, statusY + 9 * scale
            , badgeW, 16 * scale, 4 * scale, Max(1, Round(scale)))
        LauncherDrawText(g, badge, badgeFont, LauncherPaintFormat(1, 0), LauncherArgb(pal["text_dim"])
            , 14 * scale, statusY + 9 * scale, badgeW, 16 * scale)
    }

    keysW := LauncherMeasureHints(g, view["hint"], scale)
    pathX := (badge != "" ? 14 * scale + badgeW + 8 * scale : 14 * scale)
    pathW := W - pathX - keysW - 14 * scale
    if (pathW > 20 * scale)
        LauncherDrawText(g, view["statusLeft"], LauncherPaintFont("status", scale)
            , LauncherPaintFormat(0, 5), argbDim, pathX, statusY, pathW, statusH)
    LauncherDrawHints(g, view["hint"], scale, W - 14 * scale, statusY + statusH / 2, pal)
}

; 网格/引擎的选中判定：行号与列号都要对上。
;   ⚠️ 只判行号会让一行 6 个图标全部高亮，←→ 移动看不出变化（表现为「没有焦点框」）。
;   抽成纯函数是为了让单测能钉住「同行其它列不算选中」。
;   ⚠️ 传进来的 col 必须是 **0 基**：`for c, item in row["items"]` 的 c 是 1 基，
;      要与 view["selC"] / hoverC 比较必须先减 1（否则第一列永远选不中、其余列右移一格）。
LauncherCellSelected(rowGi, col, view) {
    return (rowGi = view["selR"] && col = view["selC"])
}

; ---- 网格行：背板 + 图标 + 名称 ----
LauncherDrawGridRow(g, scale, row, isSel, view, pal, layout
    , argbText, argbDim, argbSel, argbHover, argbPlaceholderBg, argbAccent) {
    padX := layout["padX"]
    cellW := layout["cellW"]
    padSize := layout["padSize"]
    iconSize := layout["iconSize"]
    iconPx := Round(iconSize * scale)                 ; 图标按**物理像素**取图与落位
    for c, item in row["items"] {
        col := c - 1                                  ; 1 基遍历下标 → 0 基列号
        cellX := padX + col * cellW
        padLeft := cellX + (cellW - padSize) / 2
        padTop := row["y"] + 2
        cellSel := isSel && LauncherCellSelected(row["gi"], col, view)
        hovered := (row["gi"] = view["hoverR"] && col = view["hoverC"])
        if cellSel {
            LauncherFillRoundRect(g, argbSel, padLeft * scale, padTop * scale, padSize * scale, padSize * scale, 14 * scale)
            ; 焦点框：只靠 14% 填充在深色下几乎看不出来，再补一圈强调色描边
            LauncherStrokeRoundRect(g, LauncherArgbA(pal["accent"], 170)
                , padLeft * scale, padTop * scale, padSize * scale, padSize * scale, 14 * scale
                , Max(1, Round(1.5 * scale)))
        } else if hovered
            LauncherFillRoundRect(g, argbHover, padLeft * scale, padTop * scale, padSize * scale, padSize * scale, 14 * scale)

        ix := cellX + (cellW - iconSize) / 2
        iy := padTop + (padSize - iconSize) / 2
        placeholder := (item["kind"] = "cmd") ? ">" : item["name"]
        iconBg := (item["kind"] = "cmd") ? LauncherArgbA(pal["accent"], 40) : argbPlaceholderBg
        iconFg := (item["kind"] = "cmd") ? argbAccent : argbDim
        LauncherDrawRowIcon(g, item, iconPx, ix * scale, iy * scale
            , iconBg, iconFg, placeholder, scale, Round(13 * scale), "cell")

        ; 名称区顶边：cellH(104) 已经包含背板下方的 2px 间隙，这里不再额外 +2
        ; （多加会让两行名称的下沿溢出单元高、被裁掉 2px）
        nameY := padTop + padSize
        nameColor := cellSel ? argbAccent : argbText
        LauncherDrawText(g, item["name"], LauncherPaintFont("cell", scale)
            , LauncherPaintFormat(1, 3, false, 0), nameColor
            , cellX * scale, nameY * scale, cellW * scale, layout["cellNameH"] * scale)
    }
}

; ---- 引擎行：两张并排卡片 ----
LauncherDrawEngineRow(g, scale, row, isSel, view, pal, layout, argbAccent, argbBorder
    , argbCardBg, argbCardSel, argbText, argbWeak) {
    padX := layout["padX"]
    padW := layout["w"] - padX * 2
    gap := layout["engineGap"]
    n := row["count"]
    if (n < 1)
        return
    cardW := (padW - gap * (n - 1)) / n
    for c, item in row["items"] {
        col := c - 1                                  ; 1 基遍历下标 → 0 基列号
        x := padX + col * (cardW + gap)
        selected := isSel && LauncherCellSelected(row["gi"], col, view)
        LauncherFillRoundRect(g, selected ? argbCardSel : argbCardBg, x * scale, row["y"] * scale
            , cardW * scale, row["h"] * scale, 12 * scale)
        if selected
            LauncherStrokeRoundRect(g, LauncherArgbA(pal["accent"], 150), x * scale, row["y"] * scale
                , cardW * scale, row["h"] * scale, 12 * scale, Max(1, Round(scale)))
        else
            LauncherStrokeRoundRect(g, argbBorder, x * scale, row["y"] * scale
                , cardW * scale, row["h"] * scale, 12 * scale, Max(1, Round(scale)))

        iconSize := 28
        ix := x + 14
        iy := row["y"] + (row["h"] - iconSize) / 2
        ; 引擎卡片没有真图标（kind="web" → LauncherIconBitmap 直接给 0），
        ; 这里只画「色块 + 引擎短名」，与旧行为一致
        LauncherDrawRowIcon(g, item, Round(iconSize * scale), ix * scale, iy * scale
            , LauncherArgb(item["color"]), LauncherArgb("FFFFFF"), item["tag"], scale
            , Round(8 * scale), "engname")

        textX := ix + iconSize + 11
        keyW := 50
        textW := Max(40, x + cardW - textX - keyW - 6)
        LauncherDrawText(g, "用 " item["name"] " 搜索", LauncherPaintFont("engname", scale)
            , LauncherPaintFormat(0, 3), selected ? argbAccent : argbText
            , textX * scale, (row["y"] + 9) * scale, textW * scale, 18 * scale)
        LauncherDrawText(g, item["sub"], LauncherPaintFont("engsub", scale)
            , LauncherPaintFormat(0, 3), argbWeak
            , textX * scale, (row["y"] + 28) * scale, textW * scale, 16 * scale)

        if (item["alt"] != "") {
            kw := Max(30 * scale, LauncherMeasureW(g, item["alt"], LauncherPaintFont("key", scale)) + 10 * scale)
            kx := x + cardW - kw - 12
            ky := row["y"] + (row["h"] - 16) / 2
            LauncherFillRoundRect(g, LauncherArgbA(pal["text"], 16), kx * scale, ky * scale, kw, 16 * scale, 3 * scale)
            LauncherStrokeRoundRect(g, LauncherArgbA(pal["text"], 30), kx * scale, ky * scale, kw, 16 * scale, 3 * scale, Max(1, Round(scale)))
            LauncherDrawText(g, item["alt"], LauncherPaintFont("key", scale), LauncherPaintFormat(1, 0)
                , LauncherArgb(pal["text_dim"]), kx * scale, ky * scale, kw, 16 * scale)
        }
    }
}

; ---- 网页直达：整条大卡片 ----
LauncherDrawDirect(g, scale, row, isSel, layout, pal, argbAccent, argbText, argbWeak) {
    padX := layout["padX"]
    padW := layout["w"] - padX * 2
    item := row["items"][1]
    if !IsObject(item)
        return
    LauncherFillRoundRect(g, LauncherArgbA(pal["accent"], isSel ? 30 : 16)
        , padX * scale, row["y"] * scale, padW * scale, row["h"] * scale, 12 * scale)
    LauncherStrokeRoundRect(g, LauncherArgbA(pal["accent"], isSel ? 160 : 80), padX * scale, row["y"] * scale
        , padW * scale, row["h"] * scale, 12 * scale, Max(1, Round(scale)))

    box := 40
    bx := padX + 16
    by := row["y"] + (row["h"] - box) / 2
    LauncherFillRoundRect(g, LauncherArgbA(pal["accent"], 40), bx * scale, by * scale, box * scale, box * scale, 11 * scale)
    LauncherDrawGlobe(g, (bx + 9) * scale, (by + 9) * scale, 22 * scale, argbAccent, scale)

    textX := bx + box + 14
    textW := padX + padW - textX - 96
    LauncherDrawText(g, item["name"], LauncherPaintFont("direct", scale, true), LauncherPaintFormat(0, 3)
        , argbText, textX * scale, (row["y"] + 12) * scale, textW * scale, 22 * scale)
    LauncherDrawText(g, item["sub"], LauncherPaintFont("sub", scale), LauncherPaintFormat(0, 5)
        , argbWeak, textX * scale, (row["y"] + 36) * scale, textW * scale, 16 * scale)

    key := "↵ 打开"
    kw := LauncherMeasureW(g, key, LauncherPaintFont("key", scale)) + 14 * scale
    kx := padX + padW - kw - 14
    ky := row["y"] + (row["h"] - 18) / 2
    LauncherFillRoundRect(g, LauncherArgbA(pal["text"], 16), kx * scale, ky * scale, kw, 18 * scale, 4 * scale)
    LauncherStrokeRoundRect(g, LauncherArgbA(pal["text"], 30), kx * scale, ky * scale, kw, 18 * scale, 4 * scale, Max(1, Round(scale)))
    LauncherDrawText(g, key, LauncherPaintFont("key", scale), LauncherPaintFormat(1, 0)
        , LauncherArgb(pal["text_dim"]), kx * scale, ky * scale, kw, 18 * scale)
}

; ---- 列表行：文件 / 命令 ----
LauncherDrawListRow(g, scale, row, isSel, hovered, layout, pal
    , argbText, argbWeak, argbSel, argbHover, argbAccent, argbPlaceholderBg) {
    padX := layout["padX"]
    padW := layout["w"] - padX * 2
    item := row["items"][1]
    if !IsObject(item)
        return
    if isSel {
        LauncherFillRoundRect(g, argbSel, padX * scale, row["y"] * scale, padW * scale, row["h"] * scale, 8 * scale)
        LauncherFillRoundRect(g, argbAccent, padX * scale, (row["y"] + (row["h"] - 20) / 2) * scale
            , 3 * scale, 20 * scale, 1.5 * scale)
    } else if hovered {
        LauncherFillRoundRect(g, argbHover, padX * scale, row["y"] * scale, padW * scale, row["h"] * scale, 8 * scale)
    }

    iconSize := layout["rowIcon"]
    ix := padX + layout["rowPadL"]
    iy := row["y"] + (row["h"] - iconSize) / 2
    LauncherDrawRowIcon(g, item, Round(iconSize * scale), ix * scale, iy * scale
        , LauncherItemArgb(item, argbPlaceholderBg), LauncherArgb("FFFFFF"), item["tag"], scale
        , Round(5 * scale), "tag", 3)

    textX := ix + iconSize + layout["iconGap"]
    rightPad := isSel ? 96 : 12
    avail := padX + padW - textX - rightPad
    nameW := Min(LauncherMeasureW(g, item["name"], LauncherPaintFont("fname", scale)) / scale, avail * 0.52)
    LauncherDrawText(g, item["name"], LauncherPaintFont("fname", scale), LauncherPaintFormat(0, 3)
        , argbText, textX * scale, row["y"] * scale, nameW * scale, row["h"] * scale)
    if (item["sub"] != "") {
        dirX := textX + nameW + 10
        dirW := Max(0, avail - nameW - 10)
        if (dirW > 20)
            LauncherDrawText(g, item["sub"], LauncherPaintFont("fdir", scale), LauncherPaintFormat(0, 5)
                , argbWeak, dirX * scale, row["y"] * scale, dirW * scale, row["h"] * scale)
    }

    if isSel {
        key := "Ctrl+↵"
        kw := LauncherMeasureW(g, key, LauncherPaintFont("key", scale)) + 10 * scale
        kx := padX + padW - kw - 10
        ky := row["y"] + (row["h"] - 16) / 2
        LauncherStrokeRoundRect(g, LauncherArgbA(pal["text"], 26), kx * scale, ky * scale, kw, 16 * scale, 3 * scale, Max(1, Round(scale)))
        LauncherDrawText(g, key, LauncherPaintFont("key", scale), LauncherPaintFormat(1, 0)
            , LauncherArgb(pal["text_dim"]), kx * scale, ky * scale, kw, 16 * scale)
    }
}

; ---- 键帽提示 ----
LauncherMeasureHints(g, hints, scale) {
    if (!IsObject(hints) || !hints.Length)
        return 0
    keyFont := LauncherPaintFont("key", scale)
    txtFont := LauncherPaintFont("keytext", scale)
    total := 0
    for i, token in hints {
        if token.Has("k")
            total += Max(15 * scale, LauncherMeasureW(g, token["k"], keyFont) + 8 * scale)
        else
            total += LauncherMeasureW(g, token["t"], txtFont)
        if (i > 1)
            total += 5 * scale
    }
    return total
}

LauncherDrawHints(g, hints, scale, rightX, midY, pal) {
    if (!IsObject(hints) || !hints.Length)
        return
    keyFont := LauncherPaintFont("key", scale)
    txtFont := LauncherPaintFont("keytext", scale)
    x := rightX
    i := hints.Length
    while (i >= 1) {
        token := hints[i]
        if token.Has("k") {
            w := Max(15 * scale, LauncherMeasureW(g, token["k"], keyFont) + 8 * scale)
            x -= w
            LauncherFillRoundRect(g, LauncherArgbA(pal["text"], 16), x, midY - 8 * scale, w, 16 * scale, 3 * scale)
            LauncherStrokeRoundRect(g, LauncherArgbA(pal["text"], 30), x, midY - 8 * scale, w, 16 * scale, 3 * scale, Max(1, Round(scale)))
            LauncherDrawText(g, token["k"], keyFont, LauncherPaintFormat(1, 0)
                , LauncherArgb(pal["text_dim"]), x, midY - 8 * scale, w, 16 * scale)
        } else {
            w := LauncherMeasureW(g, token["t"], txtFont)
            x -= w
            LauncherDrawText(g, token["t"], txtFont, LauncherPaintFormat(0, 0)
                , LauncherArgbA(pal["text_dim"], 235), x, midY - 10 * scale, w, 20 * scale)
        }
        x -= 5 * scale
        i--
    }
}

; ----------------------------------------------------------------
; 释放：窗口关闭时调用
; ----------------------------------------------------------------
LauncherPaintRelease() {
    global LauncherPaintFamily, LauncherPaintFonts, LauncherPaintBrushes, LauncherPaintFormats
    for k, font in LauncherPaintFonts
        if font
            Gdip_DeleteFont(font)
    for k, brush in LauncherPaintBrushes
        if brush
            Gdip_DeleteBrush(brush)
    for k, fmt in LauncherPaintFormats
        if fmt
            Gdip_DeleteStringFormat(fmt)
    if LauncherPaintFamily
        Gdip_DeleteFontFamily(LauncherPaintFamily)
    LauncherPaintFamily := 0
    LauncherPaintFonts := Map()
    LauncherPaintBrushes := Map()
    LauncherPaintFormats := Map()
    ; 图标位图缓存住在 Launcher.ahk（LauncherIconBitmaps，与本次会话同生命周期）：
    ; 由这里一并释放，避免「绘制层释放了、图标缓存还在」的半释放状态。
    LauncherIconCacheRelease()
}

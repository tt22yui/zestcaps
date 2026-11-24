; ==================================================================
; 启动器绘制层（Gdip）
;   约定：
;     - 入参 graphics 的坐标系是**物理像素**；本层内部把逻辑像素乘 scale 再画
;       （Gui 的 w/h 是逻辑像素，见 Lessons「窗口没加 -DPIScale 时两套单位混用」）；
;     - 不碰窗口消息、不读全局会话状态：view / pal / layout 全部由调用方传入。
;       因此同一份代码既能在真窗口上画，也能在离屏位图上画（探针出图就靠这点）；
;     - 字体 / 画刷 / 图标位图按需缓存，窗口关闭时由 LauncherPaintRelease() 统一释放。
; 依赖：..\Lib\Gdip_All_v2.ahk、Layout.ahk（几何纯函数）
; ==================================================================

#Include "..\Lib\Gdip_All_v2.ahk"

; 字体名与 Launcher.ahk 的 LAUNCHER_FONT 保持一致（这里单独定义，避免依赖 include 顺序）
LAUNCHER_UI_FONT := "Microsoft YaHei UI"

; ----- 字号（逻辑像素；绘制时乘 scale）-----
LAUNCHER_FS_TITLE  := 13.5
LAUNCHER_FS_SUB    := 11
LAUNCHER_FS_GROUP  := 10.5
LAUNCHER_FS_STATUS := 11
LAUNCHER_FS_BADGE  := 10
LAUNCHER_FS_EMPTY1 := 13
LAUNCHER_FS_EMPTY2 := 11.5
LAUNCHER_FS_KEY    := 9.5
LAUNCHER_FS_KEYTXT := 10.5

; ----- 资源缓存（进程内复用；窗口关闭时整体释放）-----
LauncherPaintFamily  := 0            ; 字体族
LauncherPaintFonts   := Map()        ; "role|scale" → hFont
LauncherPaintBrushes := Map()        ; ARGB → hBrush
LauncherPaintFormats := Map()        ; "flags|align|line|trim" → hFormat
LauncherPaintIcons   := Map()        ; 图标序号 → pBitmap（ImageList 进程内不变，序号稳定）
LauncherPaintStarted := false        ; GDI+ 是否已启动（幂等，防止调用早于其它模块启动 GDI+）
LauncherPaintWarmUpDone := false     ; CJK 回退字体是否预热过（进程内一次）

; 确保 GDI+ 已启动：本模块可能在没有任何 GDI+ 使用者的进程里被 include（如单测）
LauncherPaintEnsure() {
    global LauncherPaintStarted
    if LauncherPaintStarted
        return
    Gdip_Startup()
    LauncherPaintStarted := true
}

; 预热中日韩回退字体（进程内一次，必须在首帧之前跑）。
; 参考 ALTRun 的实测结论（GPL-3.0，只借思路）：英文字体里没有汉字，第一次画中文时
; Windows 才去加载回退字体（微软雅黑等），开机后紧接着那一次要几百毫秒；如果正好发生在
; WM_PAINT 里，就是「首屏结果行空白 + 定时器/热键全不响应」。
; 这里改成开窗时同步量一遍 —— 只让第一次开窗慢一点，换来之后每帧都正常。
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
    for role in ["title", "sub", "group", "status", "badge", "empty1", "empty2", "key", "keytext"]
        LauncherMeasureW(g, text, LauncherPaintFont(role, LauncherScale))
    Gdip_DeleteGraphics(g)
    DebugLog("启动器: 字体预热 " (A_TickCount - started) " ms")
}

; 6 位 hex（RRGGBB）→ 0xAARRGGBB；alpha 省略时按不透明处理
LauncherArgb(hex, alpha := 255) {
    if (StrLen(hex) != 6)
        return 0
    r := Integer("0x" SubStr(hex, 1, 2))
    g := Integer("0x" SubStr(hex, 3, 2))
    b := Integer("0x" SubStr(hex, 5, 2))
    return (alpha << 24) | (r << 16) | (g << 8) | b
}

; 底色是不是浅色（按 Rec.601 亮度）：只用来决定「副标题弱化多少」这类纯视觉量
LauncherIsLightColor(hex) {
    if (StrLen(hex) != 6)
        return true
    r := Integer("0x" SubStr(hex, 1, 2))
    g := Integer("0x" SubStr(hex, 3, 2))
    b := Integer("0x" SubStr(hex, 5, 2))
    return (r * 299 + g * 587 + b * 114) / 1000 > 128
}

; 同色、指定 alpha（0-255）：用于「强调色 14% 叠加」「文字 5% 悬浮」这类派生色
LauncherArgbA(hex, alpha) {
    return LauncherArgb(hex, alpha)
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

; role 决定字号与字重；scale 参与 key，DPI 变化时自然换一份字体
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
    global LAUNCHER_FS_TITLE, LAUNCHER_FS_SUB, LAUNCHER_FS_GROUP, LAUNCHER_FS_STATUS
    global LAUNCHER_FS_BADGE, LAUNCHER_FS_EMPTY1, LAUNCHER_FS_EMPTY2, LAUNCHER_FS_KEY
    global LAUNCHER_FS_KEYTXT
    switch role {
        case "title":
            return LAUNCHER_FS_TITLE
        case "sub":
            return LAUNCHER_FS_SUB
        case "group":
            return LAUNCHER_FS_GROUP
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
    }
    return LAUNCHER_FS_STATUS
}

; 文本格式：单行(NOWRAP 0x4000)、垂直居中(LineAlign=Center)、末尾省略号默认开
;   align: 0 左 / 1 中 / 2 右   trim: 0 不裁 / 3 字符省略号
LauncherPaintFormat(align := 0, trim := 3) {
    global LauncherPaintFormats
    key := align "|" trim
    if LauncherPaintFormats.Has(key)
        return LauncherPaintFormats[key]
    fmt := Gdip_StringFormatCreate(0x4000)
    if !fmt
        return 0
    DllCall("gdiplus\GdipSetStringFormatAlign", "ptr", fmt, "int", align)
    DllCall("gdiplus\GdipSetStringFormatLineAlign", "ptr", fmt, "int", 1)
    DllCall("gdiplus\GdipSetStringFormatTrimming", "ptr", fmt, "int", trim)
    LauncherPaintFormats[key] := fmt
    return fmt
}

; 一次文本绘制的矩形（Gdip 要 RectF，坐标是 float）
; ⚠️ 这里直接 DllCall 而不走库封装的 Gdip_DrawString：后者第 6 参声明成 `&RectF`（ByRef），
;    v2 里传 Buffer 对象会抛「requires a variable reference」，绕开最省事。
LauncherDrawText(g, text, font, fmt, argb, x, y, w, h) {
    if (text = "" || !font || !fmt)
        return
    rect := Buffer(16, 0)
    NumPut("float", x, "float", y, "float", w, "float", h, rect)
    DllCall("gdiplus\GdipDrawString", "ptr", g, "wstr", text, "int", -1
        , "ptr", font, "ptr", rect.Ptr, "ptr", fmt, "ptr", LauncherPaintBrush(argb))
}

; 量文字宽度（物理像素）。GdipMeasureString 的矩形参数同样是 RectF*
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

; 圆角矩形路径（四段 90° 弧 + 闭合）
LauncherPathRoundRect(x, y, w, h, r) {
    path := Gdip_CreatePath(0)
    if !path
        return 0
    if (r * 2 > w)
        r := Floor(w / 2)
    if (r * 2 > h)
        r := Floor(h / 2)
    d := r * 2
    ; 角度：0° 在三点钟方向、顺时针为正。四段弧依次从左上起顺时针一周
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

; 1 逻辑像素的线（物理像素取整，避免 125% 下糊成两像素）
LauncherHLine(g, argb, x1, x2, y, scale) {
    w := Max(1, Round(scale))
    pen := Gdip_CreatePen(argb, w)
    if !pen
        return
    Gdip_DrawLine(g, pen, x1, y, x2, y)
    Gdip_DeletePen(pen)
}

; 输入区模式图标：放大镜 / 文件夹 / 终端提示符
;   都用基本图元描边（16px 下足够清楚），避免引入外部图标资源
LauncherDrawGlyph(g, kind, x, y, size, argb, scale) {
    w := Max(1.2, Round(1.5 * scale))
    pen := Gdip_CreatePen(argb, w)
    if !pen
        return
    if (kind = "file") {
        ; 文件夹轮廓：一条闭合折线（左竖 → 上盖 → 斜肩 → 前盖 → 底边）
        ; 不用「矩形 + 斜线」的拼法：16px 下会看着像书签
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
        ; 终端：矩形外框 + 里面一个 ">" 与下划线
        DllCall("gdiplus\GdipDrawRectangle", "ptr", g, "ptr", pen
            , "float", x + size * 0.04, "float", y + size * 0.14, "float", size * 0.92, "float", size * 0.72)
        DllCall("gdiplus\GdipDrawLine", "ptr", g, "ptr", pen
            , "float", x + size * 0.24, "float", y + size * 0.38, "float", x + size * 0.38, "float", y + size * 0.5)
        DllCall("gdiplus\GdipDrawLine", "ptr", g, "ptr", pen
            , "float", x + size * 0.38, "float", y + size * 0.5, "float", x + size * 0.24, "float", y + size * 0.62)
    } else {
        ; 放大镜：圆 + 斜柄
        d := size * 0.66
        DllCall("gdiplus\GdipDrawEllipse", "ptr", g, "ptr", pen
            , "float", x + size * 0.06, "float", y + size * 0.06, "float", d, "float", d)
        DllCall("gdiplus\GdipDrawLine", "ptr", g, "ptr", pen
            , "float", x + size * 0.66, "float", y + size * 0.66
            , "float", x + size * 0.94, "float", y + size * 0.94)
    }
    Gdip_DeletePen(pen)
}

; 行内图标：优先画真图标；取不到时画「占位块 + 首字」，避免列表出现空洞
;   index: ImageList 序号（0 = 无）；il: ImageList 句柄；placeholder: 占位文字
LauncherDrawRowIcon(g, il, index, x, y, size, argbBg, argbFg, placeholder, scale) {
    global LauncherPaintIcons
    if (il && index > 0) {
        if !LauncherPaintIcons.Has(index) {
            pBitmap := 0
            hIcon := 0
            try {
                hIcon := DllCall("ImageList_GetIcon", "ptr", il, "int", index - 1, "uint", 0x1, "ptr")
                if hIcon
                    pBitmap := Gdip_CreateBitmapFromHICON(hIcon)
            } catch {
                pBitmap := 0
            }
            if hIcon
                try DllCall("DestroyIcon", "ptr", hIcon)
            LauncherPaintIcons[index] := pBitmap
        }
        pBitmap := LauncherPaintIcons[index]
        if pBitmap {
            Gdip_DrawImage(g, pBitmap, x, y, size, size)
            return
        }
    }
    ; 占位：圆角块 + 首字符
    ; ⚠️ 只取 1 个字符：22px 方块里放两个字时英文两字母会被裁掉右半（实测 "VS"/"Wi" 都缺一半）
    LauncherFillRoundRect(g, argbBg, x, y, size, size, Round(size * 0.23))
    if (placeholder != "") {
        font := LauncherPaintFont("sub", scale, true)
        fmt := LauncherPaintFormat(1, 0)
        LauncherDrawText(g, SubStr(placeholder, 1, 1), font, fmt, argbFg, x, y, size, size)
    }
}

; ------------------------------------------------------------------
; 主绘制
;   view:
;     mode        "app" / "file" / "cmd"（决定输入区图标与文字布局）
;     group       "" 或分组标题文字
;     rows        [{name, sub, icon, kind}]  kind: app/manual/uwp/cmd/file
;     sel         1 起；0 = 无选中
;     hover       悬停行号（0 = 无）
;     empty       空状态 Map(t1,t2) 或 0
;     badge       状态栏左侧徽章文字（"" = 不画）
;     statusLeft  状态栏左侧正文（路径）
;     hint        键帽提示 token 数组：[{k:"↑"} 或 {t:"选择"}]
;   pal: ThemeClipPal() 的调色板；layout: LauncherLayout()
; ------------------------------------------------------------------
LauncherPaint(g, scale, view, pal, layout, il) {
    if !g
        return
    LauncherPaintEnsure()
    Gdip_SetSmoothingMode(g, 4)          ; AntiAlias
    Gdip_SetTextRenderingHint(g, 4)      ; AntiAliasGridFit（位图/透明底上比 ClearType 稳）

    W := layout["w"] * scale
    H := layout["h"] * scale
    headerH := layout["headerH"] * scale
    statusY := layout["statusY"] * scale
    statusH := layout["statusH"] * scale

    argbBg      := LauncherArgb(pal["surface"])
    argbText    := LauncherArgb(pal["text"])
    argbDim     := LauncherArgb(pal["text_dim"])
    ; 副标题再弱一档。弱化强度必须按底色亮度选：同一 alpha 在深色底上还不够弱、
    ; 在浅色底上又会掉到 WCAG AA 以下（11px 要 4.5:1）。
    ;   深色 #212225 + 180 → ≈4.6:1    浅色 #FFFFFF + 215 → ≈4.7:1
    argbDimWeak := LauncherArgbA(pal["text_dim"], LauncherIsLightColor(pal["surface"]) ? 215 : 180)
    argbBorder  := LauncherArgb(pal["border"])
    argbAccent  := LauncherArgb(pal["accent"])
    argbSel     := LauncherArgbA(pal["accent"], 36)      ; 强调色 14%：选中行底
    argbHover   := LauncherArgbA(pal["text"], 14)        ; 文字 5.5%：悬停行底
    argbStatus  := LauncherArgbA(pal["text"], 6)         ; 状态栏略深一档
    argbChipBg  := LauncherArgbA(pal["text"], 14)
    argbPlaceholderBg := LauncherArgbA(pal["text"], 22)

    ; 底色：整窗铺满（圆角由窗口区域裁剪 / DWM 负责，见 LauncherApplyChrome）
    Gdip_FillRectangle(g, LauncherPaintBrush(argbBg), 0, 0, W, H)
    ; 外描边：Win10 的区域裁剪是按整像素阶梯走的，沿边补一道 1px 描边能把阶梯压住，
    ; 圆角半径比裁剪半径略小一点，否则圆弧会被裁掉半个像素、看着发毛
    LauncherStrokeRoundRect(g, argbBorder, 0.5 * scale, 0.5 * scale
        , W - scale, H - scale, (layout["cornerRadius"] - 1) * scale, Max(1, Round(scale)))

    ; ----- 输入区 -----
    glyphSize := layout["glyphSize"]
    glyphY := (headerH - glyphSize * scale) / 2
    LauncherDrawGlyph(g, view["mode"], layout["glyphX"] * scale, glyphY, glyphSize * scale, argbDim, scale)
    LauncherHLine(g, argbBorder, 0, W, headerH, scale)

    ; ----- 列表 -----
    hasGroup := (view["group"] != "")
    if hasGroup {
        LauncherDrawText(g, view["group"], LauncherPaintFont("group", scale), LauncherPaintFormat(0, 0)
            , argbDim, layout["glyphX"] * scale, layout["contentTop"] * scale
            , layout["w"] * scale - layout["glyphX"] * 2 * scale, layout["groupH"] * scale)
    }

    rowH := layout["rowH"]
    rowW := layout["rowW"]
    rows := view["rows"]
    listTop := LauncherListTop(layout, hasGroup)
    for i, row in rows {
        rowTop := listTop + (i - 1) * rowH
        if (i = view["sel"])
            LauncherFillRoundRect(g, argbSel, layout["rowX"] * scale, rowTop * scale
                , rowW * scale, rowH * scale, layout["rowRadius"] * scale)
        else if (i = view["hover"])
            LauncherFillRoundRect(g, argbHover, layout["rowX"] * scale, rowTop * scale
                , rowW * scale, rowH * scale, layout["rowRadius"] * scale)

        ; 选中行左侧竖条（3 逻辑像素、20 高、右端圆角）
        if (i = view["sel"])
            LauncherFillRoundRect(g, argbAccent, layout["rowX"] * scale
                , (rowTop + (rowH - 20) / 2) * scale, 3 * scale, 20 * scale, 1.5 * scale)

        iconRect := LauncherRowIconRect(layout, i, hasGroup)
        placeholder := (row["kind"] = "cmd") ? ">" : row["name"]
        iconBg := (row["kind"] = "cmd") ? LauncherArgbA(pal["accent"], 40) : argbPlaceholderBg
        iconFg := (row["kind"] = "cmd") ? argbAccent : argbDim
        LauncherDrawRowIcon(g, il, row["icon"], iconRect["x"] * scale, iconRect["y"] * scale
            , iconRect["size"] * scale, iconBg, iconFg, placeholder, scale)

        textX := layout["textX"]
        textW := (layout["rowX"] + rowW - 10 - textX) * scale
        if (row["sub"] != "") {
            ; 两行：名称在上、副标题在下（文件模式的父目录 / 命令的 cmd 行）
            LauncherDrawText(g, row["name"], LauncherPaintFont("title", scale), LauncherPaintFormat(0, 3)
                , argbText, textX * scale, (rowTop + 3) * scale, textW, 20 * scale)
            LauncherDrawText(g, row["sub"], LauncherPaintFont("sub", scale), LauncherPaintFormat(0, 5)
                , argbDimWeak, textX * scale, (rowTop + 21) * scale, textW, 16 * scale)
        } else {
            LauncherDrawText(g, row["name"], LauncherPaintFont("title", scale), LauncherPaintFormat(0, 3)
                , argbText, textX * scale, rowTop * scale, textW, rowH * scale)
        }
    }

    ; ----- 空状态（列表区居中，只给文案）-----
    if IsObject(view["empty"]) && !rows.Length {
        mid := (headerH + statusY) / 2
        LauncherDrawText(g, view["empty"]["t1"], LauncherPaintFont("empty1", scale)
            , LauncherPaintFormat(1, 0), LauncherArgb(pal["text_dim"])
            , 0, mid - 22 * scale, W, 20 * scale)
        LauncherDrawText(g, view["empty"]["t2"], LauncherPaintFont("empty2", scale)
            , LauncherPaintFormat(1, 0), argbDimWeak
            , 0, mid + 2 * scale, W, 18 * scale)
    }

    ; ----- 状态栏 -----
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

    ; 键帽从右往左排，先量总宽以决定左侧正文的可用宽度
    keysW := LauncherMeasureHints(g, view["hint"], scale)
    pathX := (badge != "" ? 14 * scale + badgeW + 8 * scale : 14 * scale)
    pathW := W - pathX - keysW - 14 * scale
    if (pathW > 20 * scale)
        LauncherDrawText(g, view["statusLeft"], LauncherPaintFont("status", scale)
            , LauncherPaintFormat(0, 3), argbDim, pathX, statusY, pathW, statusH)
    LauncherDrawHints(g, view["hint"], scale, W - 14 * scale, statusY + statusH / 2, pal)
}

; 键帽提示总宽（含 token 间距）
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
            total += 6 * scale
    }
    return total
}

; 键帽提示：从右边界倒着排，保证右对齐且不抖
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
            LauncherFillRoundRect(g, LauncherArgbA(pal["text"], 16), x, midY - 8 * scale
                , w, 16 * scale, 3 * scale)
            LauncherStrokeRoundRect(g, LauncherArgbA(pal["text"], 30), x, midY - 8 * scale
                , w, 16 * scale, 3 * scale, Max(1, Round(scale)))
            LauncherDrawText(g, token["k"], keyFont, LauncherPaintFormat(1, 0)
                , LauncherArgb(pal["text_dim"]), x, midY - 8 * scale, w, 16 * scale)
        } else {
            w := LauncherMeasureW(g, token["t"], txtFont)
            x -= w
            LauncherDrawText(g, token["t"], txtFont, LauncherPaintFormat(0, 0)
                , LauncherArgbAMix(pal["text_dim"]), x, midY - 10 * scale, w, 20 * scale)
        }
        x -= 6 * scale
        i--
    }
}

; 键帽之间的说明文字用「次要文字 92%」：比纯 text_dim 再轻一点，不抢键帽
LauncherArgbAMix(hex) {
    return LauncherArgbA(hex, 235)
}

; ----------------------------------------------------------------
; 释放：窗口关闭时调用，清掉字体/画刷/格式/图标位图与字体族
; ----------------------------------------------------------------
LauncherPaintRelease() {
    global LauncherPaintFamily, LauncherPaintFonts, LauncherPaintBrushes, LauncherPaintFormats
    global LauncherPaintIcons
    for k, font in LauncherPaintFonts
        if font
            Gdip_DeleteFont(font)
    for k, brush in LauncherPaintBrushes
        if brush
            Gdip_DeleteBrush(brush)
    for k, fmt in LauncherPaintFormats
        if fmt
            Gdip_DeleteStringFormat(fmt)
    for k, bmp in LauncherPaintIcons
        if bmp
            Gdip_DisposeImage(bmp)
    if LauncherPaintFamily
        Gdip_DeleteFontFamily(LauncherPaintFamily)
    LauncherPaintFamily := 0
    LauncherPaintFonts := Map()
    LauncherPaintBrushes := Map()
    LauncherPaintFormats := Map()
    LauncherPaintIcons := Map()
}

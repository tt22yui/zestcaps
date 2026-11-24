; ==================================================================
; 启动器布局几何 —— 纯函数，不碰任何窗口句柄
;   三层信息架构：段(section) → 视觉行(row) → 单元(cell)
;     段有三种：grid（应用网格，6 列）/ list（文件列表，每项一行）/ row（引擎卡片并排）
;   为什么单独一层：绘制（Gdip）与命中测试（鼠标点击）用的是同一批矩形，
;   两边各写一遍必然漂移；抽成纯函数后可以单测「某个点落在哪一行哪一列」。
;   单位：逻辑像素（与 Gui 的 w/h 选项一致）。绘制前统一乘 scale = A_ScreenDPI/96，
;   鼠标命中测试则把物理坐标除以 scale 后再调用这里的函数。
; 依赖：无（常量 + 纯函数，可脱离 Launcher.ahk 单独 include 做单测）
; ==================================================================

; ----- 窗口与区块（逻辑像素）-----
LAUNCHER_W          := 760    ; 窗口宽（横版；高度随内容算，见 LauncherFlow）
LAUNCHER_MIN_H      := 250    ; 窗口最小高度（内容极短时不要让窗口塌成一条）
LAUNCHER_HEADER_H   := 64     ; 顶部搜索区高度
LAUNCHER_STATUS_H   := 34     ; 底部状态栏高度
LAUNCHER_PAD_X      := 20     ; 内容左右内边距
LAUNCHER_CONTENT_TOP := 66    ; 内容顶边（搜索区 64 + 2）
LAUNCHER_SEC_HEAD_H := 26     ; 段标题高度
LAUNCHER_SEC_GAP    := 6      ; 段与段之间的间距
LAUNCHER_BOTTOM_PAD := 10     ; 内容与状态栏之间的留白

; 网格（应用结果 / 最近使用）
LAUNCHER_COLS       := 6      ; 每行几个
LAUNCHER_CELL_H     := 104    ; 单元高度（背板 72 + 名称两行）
LAUNCHER_PAD_SIZE   := 72     ; 图标背板边长（选中时填色）
LAUNCHER_ICON_SIZE  := 40     ; 图标边长（ImageList 大图标源 32 逻辑，放大 1.25 倍）
LAUNCHER_CELL_NAME_H := 30    ; 名称区高度（两行 × 15）

; 列表（文件结果）
LAUNCHER_ROW_H      := 38     ; 列表行高
LAUNCHER_ROW_GAP    := 1      ; 列表行间距
LAUNCHER_ROW_ICON   := 22     ; 列表图标边长
LAUNCHER_ROW_PAD_L  := 13     ; 行内左内边距（选中竖条不压图标）
LAUNCHER_ICON_GAP   := 11     ; 图标与文字的间距
LAUNCHER_ROW_RADIUS := 8      ; 行圆角

; 引擎卡片 / 网页直达
LAUNCHER_ENGINE_H   := 58     ; 引擎卡片高
LAUNCHER_ENGINE_GAP := 10     ; 两张卡片之间
LAUNCHER_DIRECT_H   := 68     ; 「网页直达」大卡片高

; 其它
LAUNCHER_EMPTY_H    := 48     ; 段内空状态高度
LAUNCHER_CORNER_RADIUS := 14  ; 窗口圆角（Win10 走区域裁剪、Win11 走 DWM）
LAUNCHER_GLYPH_X    := 22     ; 搜索区图标左边距
LAUNCHER_GLYPH_SIZE := 18     ; 搜索区图标边长

; 一次打包成 Map：绘制与命中测试都按名字取值，避免各处传一长串位置参数
LauncherLayout() {
    return Map(
        "w", LAUNCHER_W,
        "minH", LAUNCHER_MIN_H,
        "headerH", LAUNCHER_HEADER_H,
        "statusH", LAUNCHER_STATUS_H,
        "padX", LAUNCHER_PAD_X,
        "contentTop", LAUNCHER_CONTENT_TOP,
        "secHeadH", LAUNCHER_SEC_HEAD_H,
        "secGap", LAUNCHER_SEC_GAP,
        "bottomPad", LAUNCHER_BOTTOM_PAD,
        "cols", LAUNCHER_COLS,
        "cellH", LAUNCHER_CELL_H,
        "cellW", Round((LAUNCHER_W - LAUNCHER_PAD_X * 2) / LAUNCHER_COLS),
        "padSize", LAUNCHER_PAD_SIZE,
        "iconSize", LAUNCHER_ICON_SIZE,
        "cellNameH", LAUNCHER_CELL_NAME_H,
        "rowH", LAUNCHER_ROW_H,
        "rowGap", LAUNCHER_ROW_GAP,
        "rowIcon", LAUNCHER_ROW_ICON,
        "rowPadL", LAUNCHER_ROW_PAD_L,
        "iconGap", LAUNCHER_ICON_GAP,
        "rowRadius", LAUNCHER_ROW_RADIUS,
        "engineH", LAUNCHER_ENGINE_H,
        "engineGap", LAUNCHER_ENGINE_GAP,
        "directH", LAUNCHER_DIRECT_H,
        "emptyH", LAUNCHER_EMPTY_H,
        "cornerRadius", LAUNCHER_CORNER_RADIUS,
        "glyphX", LAUNCHER_GLYPH_X,
        "glyphSize", LAUNCHER_GLYPH_SIZE)
}

; ------------------------------------------------------------------
; 流向布局：把「段列表」摊成「每段的顶边 + 每行的矩形 + 窗口总高」
;   sections: [{type:"grid"|"list"|"row", count:N, kind:"app"|"file"|"web"|"url"|"cmd", title:"", empty:bool}]
;   返回: Map("h", 窗口高,
;            "secs", [{y, headY, bodyY, bodyH, rows:[{y, h, count, kind, gi}]}])
;   gi（全局行号）用于导航：键盘只需要在 gi 上加减。
; ------------------------------------------------------------------
LauncherFlow(layout, sections) {
    padX := layout["padX"]
    padW := layout["w"] - padX * 2
    cols := layout["cols"]
    cellW := layout["cellW"]

    y := layout["contentTop"]
    secs := []
    gi := 0

    for index, sec in sections {
        if (index > 1)
            y += layout["secGap"]
        secY := y
        headH := sec["title"] != "" ? layout["secHeadH"] : 0
        bodyY := secY + headH
        rows := []

        if sec["empty"] {
            rows.Push(Map("y", bodyY, "h", layout["emptyH"], "count", 0, "kind", sec["kind"], "gi", 0))
            bodyH := layout["emptyH"]
        } else if (sec["type"] = "grid") {
            n := sec["count"]
            bodyH := Ceil(n / cols) * layout["cellH"]
            i := 0
            while (i < n) {
                rows.Push(Map("y", bodyY + (i // cols) * layout["cellH"], "h", layout["cellH"]
                    , "count", Min(cols, n - i), "kind", sec["kind"], "gi", gi))
                gi += 1
                i += cols
            }
        } else if (sec["type"] = "row") {
            bodyH := layout["engineH"]
            rows.Push(Map("y", bodyY, "h", bodyH, "count", sec["count"], "kind", sec["kind"], "gi", gi))
            gi += 1
        } else {
            ; list：网页直达用大卡片高度，其余用列表行高
            isDirect := (sec["kind"] = "url")
            rowH := isDirect ? layout["directH"] : layout["rowH"]
            gap := isDirect ? 0 : layout["rowGap"]
            n := sec["count"]
            bodyH := n > 0 ? n * rowH + (n - 1) * gap : 0
            i := 0
            while (i < n) {
                rows.Push(Map("y", bodyY + i * (rowH + gap), "h", rowH, "count", 1, "kind", sec["kind"], "gi", gi))
                gi += 1
                i += 1
            }
        }

        secs.Push(Map("y", secY, "headY", secY, "headH", headH, "bodyY", bodyY
            , "bodyH", bodyH, "rows", rows, "kind", sec["kind"], "type", sec["type"]
            , "title", sec["title"], "padW", padW, "cellW", cellW))
        y := bodyY + bodyH
    }

    total := y + layout["bottomPad"] + layout["statusH"]
    if (total < layout["minH"])
        total := layout["minH"]
    return Map("h", total, "secs", secs, "rows", gi)
}

; 逻辑坐标 → 命中位置；未命中返回 0，否则 Map("gi", 全局行号, "c", 列号)
;   gi 与 LauncherFlow 里给的 gi 一致，调用方再用它去 rows 数组取项
LauncherFlowHit(layout, flow, x, y) {
    ; 坐标一律先取整：绘制层用浮点缩放没问题，但下面全是整数除法 `//`——
    ; 传进 10.4 这种浮点会直接抛 "Expected an Integer but got a Float"（鼠标因此整个失灵）
    x := Round(x)
    y := Round(y)
    padX := layout["padX"]
    if (x < padX || x > layout["w"] - padX)
        return 0
    for sec in flow["secs"] {
        ; ⚠️ 只用 headY + headH 判断标题区：调用方传进来的可能是「视图段的子集」
        ;    （view 里的段没有 bodyY 字段），读不存在的键会抛 Item has no value
        if (sec["headH"] && y >= sec["headY"] && y < sec["headY"] + sec["headH"])
            return 0                                  ; 落在段标题上
        for row in sec["rows"] {
            if (row["count"] < 1)
                continue
            if (y < row["y"] || y >= row["y"] + row["h"])
                continue
            if (sec["type"] = "grid") {
                c := (x - padX) // layout["cellW"]
                if (c >= row["count"])
                    c := row["count"] - 1
                return Map("gi", row["gi"], "c", c)
            }
            if (sec["type"] = "row") {
                w := (sec["padW"] - layout["engineGap"] * (row["count"] - 1)) // row["count"]
                c := (x - padX) // (w + layout["engineGap"])
                if (c < 0)
                    c := 0
                if (c >= row["count"])
                    c := row["count"] - 1
                return Map("gi", row["gi"], "c", c)
            }
            return Map("gi", row["gi"], "c", 0)
        }
    }
    return 0
}

; 网格单元的矩形（绘制用）：unitRect 给出该行第 c 个单元的 left/top/w/h
LauncherCellRect(layout, rowY, c) {
    return Map(
        "x", layout["padX"] + c * layout["cellW"],
        "y", rowY,
        "w", layout["cellW"],
        "h", layout["cellH"])
}

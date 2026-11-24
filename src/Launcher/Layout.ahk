; ==================================================================
; 启动器布局几何 —— 纯函数，不碰任何窗口句柄
;   为什么单独一层：绘制（Gdip）与命中测试（鼠标点击）用的是同一批矩形，
;   两边各写一遍必然漂移；抽成纯函数后可以单测「第 N 行落在哪个 y」。
;   单位：逻辑像素（与 Gui 的 w/h 选项一致）。绘制前统一乘 scale = A_ScreenDPI/96，
;   鼠标命中测试则把物理坐标除以 scale 后再调用这里的函数。
; 依赖：无（常量 + 纯函数，可脱离 Launcher.ahk 单独 include 做单测）
; ==================================================================

; ----- 窗口与区块（逻辑像素；取 2 的倍数，缩放后不易出现半像素缝）-----
LAUNCHER_W          := 620    ; 窗口宽
LAUNCHER_H          := 462    ; 窗口高：52(输入) + 8 + 26(分组) + 8×42 + 6 + 34(状态栏)
LAUNCHER_HEADER_H   := 52     ; 顶部输入区高度
LAUNCHER_STATUS_H   := 34     ; 底部状态栏高度
LAUNCHER_ROW_H      := 42     ; 单行高度
LAUNCHER_GROUP_H    := 26     ; 「最近使用」分组标题高度
LAUNCHER_CONTENT_TOP := 60    ; 列表内容顶边（输入区 52 + 8 内边距）
LAUNCHER_PAD_X      := 8      ; 结果行左右外边距
LAUNCHER_ICON_SIZE  := 22     ; 行内图标边长（与 ImageList 边长保持一致，避免拉伸糊）
LAUNCHER_ROWS       := 8      ; 结果最多显示几行（也是匹配结果条数上限）
LAUNCHER_ROW_PAD_L  := 13     ; 行内左内边距（选中竖条不压图标）
LAUNCHER_ICON_GAP   := 11     ; 图标与文字的间距
LAUNCHER_ROW_RADIUS := 8      ; 行圆角
LAUNCHER_CORNER_RADIUS := 12  ; 窗口圆角（Win10 走区域裁剪、Win11 走 DWM，两处都用它）
LAUNCHER_GLYPH_X    := 18     ; 输入区模式图标左边距
LAUNCHER_GLYPH_SIZE := 16     ; 输入区模式图标边长

; 一次打包成 Map：绘制与命中测试都按名字取值，避免各处传一长串位置参数
LauncherLayout() {
    rowX := LAUNCHER_PAD_X
    return Map(
        "w", LAUNCHER_W,
        "h", LAUNCHER_H,
        "headerH", LAUNCHER_HEADER_H,
        "statusH", LAUNCHER_STATUS_H,
        "statusY", LAUNCHER_H - LAUNCHER_STATUS_H,
        "contentTop", LAUNCHER_CONTENT_TOP,
        "rowH", LAUNCHER_ROW_H,
        "groupH", LAUNCHER_GROUP_H,
        "rowX", rowX,
        "rowW", LAUNCHER_W - rowX * 2,
        "rowRadius", LAUNCHER_ROW_RADIUS,
        "cornerRadius", LAUNCHER_CORNER_RADIUS,
        "iconSize", LAUNCHER_ICON_SIZE,
        "iconX", rowX + LAUNCHER_ROW_PAD_L,
        "textX", rowX + LAUNCHER_ROW_PAD_L + LAUNCHER_ICON_SIZE + LAUNCHER_ICON_GAP,
        "glyphX", LAUNCHER_GLYPH_X,
        "glyphSize", LAUNCHER_GLYPH_SIZE,
        "rows", LAUNCHER_ROWS)
}

; 列表第一行的顶边（有分组标题时整体下移一个标题高度）
LauncherListTop(layout, hasGroup) {
    return hasGroup ? layout["contentTop"] + layout["groupH"] : layout["contentTop"]
}

; 第 index 行（1 起）的顶边
LauncherRowY(layout, index, hasGroup) {
    return LauncherListTop(layout, hasGroup) + (index - 1) * layout["rowH"]
}

; 逻辑坐标 → 行号；未落在任何行上返回 0
;   x/y 为相对窗口客户区的**逻辑**坐标；行矩形左右按 rowX..rowX+rowW 判定
LauncherRowAtPoint(layout, x, y, hasGroup, count) {
    if (x < layout["rowX"] || x > layout["rowX"] + layout["rowW"])
        return 0
    top := LauncherListTop(layout, hasGroup)
    if (y < top)
        return 0
    index := Floor((y - top) / layout["rowH"]) + 1
    if (index < 1 || index > count)
        return 0
    return index
}

; 行内图标矩形（left/top/size）
LauncherRowIconRect(layout, index, hasGroup) {
    rowTop := LauncherRowY(layout, index, hasGroup)
    size := layout["iconSize"]
    return Map(
        "x", layout["iconX"],
        "y", rowTop + Round((layout["rowH"] - size) / 2),
        "size", size)
}

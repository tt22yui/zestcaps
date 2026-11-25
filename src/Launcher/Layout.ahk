; ==================================================================
; 启动器布局几何 —— 纯函数，不碰任何窗口句柄
;   三层信息架构：段(section) → 视觉行(row) → 单元(cell)
;     段有三种：grid（应用网格，6 列）/ list（文件列表，每项一行）/ row（引擎卡片并排）
;   为什么单独一层：绘制（Gdip）与命中测试（鼠标点击）用的是同一批矩形，
;   两边各写一遍必然漂移；抽成纯函数后可以单测「某个点落在哪一行哪一列」。
;   单位：逻辑像素。绘制前统一乘 scale（启动器的 LauncherScale，取**焦点屏幕**——
;   前台窗口所在显示器，见 LauncherAnchorPoint + Common\Monitor.ahk 的 DpiScaleAt），
;   交给 Gui 的所有坐标 / 尺寸也由 LauncherPx 乘成物理像素（窗口带 -DPIScale），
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
LAUNCHER_EDGE_PAD   := 8      ; 窗口与工作区边缘的最小留白（落位与高度上限共用）
; 落位纵向锚点（焦点屏幕工作区高度的百分比）。
; 0.30 = 「水平居中、纵向约三成高」：比 Alfred/Spotlight 的 0.18 略低一点，
; 但仍在视觉中线上方，给下方结果列表留出更多可用高度（矮屏上少截断几行）。
LAUNCHER_ANCHOR_Y_PCT := 0.30

; 网格（应用结果 / 常用）
LAUNCHER_COLS       := 6      ; 每行几个
LAUNCHER_CELL_H     := 104    ; 单元高度（背板 72 + 名称两行）
LAUNCHER_PAD_SIZE   := 72     ; 图标背板边长（选中时填色）
LAUNCHER_ICON_SIZE  := 40     ; 图标边长（逻辑像素；125% 屏即 50 物理像素，源图按 256 取，见 LauncherIconBitmap）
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
        "edgePad", LAUNCHER_EDGE_PAD,
        "anchorY", LAUNCHER_ANCHOR_Y_PCT,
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
;   maxH: 可用高度上限（逻辑像素）；0 = 不夹（老调用点与单测行为不变）
;   返回: Map("h", 窗口高,
;            "secs", [{y, headY, bodyY, bodyH, rows:[{y, h, count, kind, gi}]}])
;   gi（全局行号）用于导航：键盘只需要在 gi 上加减。
;   高度预算只有这一个口径：调用方要「装不下就少显示几条」，别另写「固定开销 + 行高」的手算
;   公式（第二份几何必然与这里漂移），把 maxH 传进来即可。
;   两级机制，别互相顶：
;     ① 行过滤（主机制）：放不下的行根本不生成 —— 它不存在，键盘也就选不到、Paint 也画不出来，
;        因此不会出现「回车执行了一个看不见的项」，「可见行数 == 结果条数」这条不变式天然成立；
;     ② 上界夹取（保险丝）：只剩「极端屏 + 已有最小行数仍放不下」时兜底，保证窗口绝不把
;        状态栏顶出工作区（行过滤之后通常已不可达）。
;   丢行顺序就是段的 y 顺序（段的先后本身就是产品优先级）：靠后的段先被牺牲。
;   各分支的最小可达高度（内容高）：
;     B（引擎 + 文件 n 条）= 225 + 39n；文件模式 = 135 + 39n；首页「常用」1 行 = 240（被 minH 夹到 250）、
;     2 行 = 344；首页空态 = 184（被 minH 夹到 250）；C（网格 + 引擎）= 330（1 行网格）/ 434（2 行）；
;     A（直达 + 引擎）= 294。常见档位实测（LauncherPlaceFit，工作区取 1366×728 / 800×440）：
;       1366×768@150% → y=146、maxH=331：2 行网格的 C（434）必定触发过滤（收成 1 行网格），
;         而 1 行网格的 C（330）差 1px 恰好不触发；
;       800×480@100% → y=132、maxH=300：首页「常用」两行 344 装不下 → 收起第 2 行、只显示 6 项
;         （落到 250），C 同样触发；
;       800×480@125% → y=106、maxH=238（见 test_unit_launcher 的落位用例）：首页同样只剩 1 行。
;     这几档都不是长尾，是常见分辨率 + 缩放组合。
; ------------------------------------------------------------------
LauncherFlow(layout, sections, maxH := 0) {
    padX := layout["padX"]
    padW := layout["w"] - padX * 2
    cols := layout["cols"]
    cellW := layout["cellW"]
    ; 可用内容底边：状态栏必须始终可见，且最后一行与状态栏之间要留住 bottomPad 那道呼吸间隙。
    ; ⚠️ 漏掉 bottomPad 会让 total = 最后一行底 + bottomPad + statusH 最多到 maxH + 10：
    ;    ① 末尾保险丝被无谓触发（"行过滤后通常不会触发"的契约不成立）；
    ;    ② 那 10px 留白被压成 0，最后一行紧贴状态栏。
    bodyLimit := (maxH > 0) ? maxH - layout["statusH"] - layout["bottomPad"] : 0x7FFFFFFF
    truncated := false

    y := layout["contentTop"]
    secs := []
    gi := 0

    for index, sec in sections {
        if truncated
            break                                   ; 已放不下：后面的段整段不显示
        ; ⚠️ 段间这 6px 在「本段随后被丢弃」时也已经加进 y 了（先加间距、再判放不下），
        ;    于是 total 会比「纯内容高」多 6px（例：两段夹具丢第二段 → 246 而不是 240）。
        ;    属既有行为，最终由下面的 minH 兜住，无可视影响 —— 别当成 bug 去「修」：
        ;    改成「先试算再提交间距」会动到所有分支的 total 口径，收益为零。
        if (index > 1)
            y += layout["secGap"]
        secY := y
        headH := sec["title"] != "" ? layout["secHeadH"] : 0
        bodyY := secY + headH
        if (maxH > 0 && bodyY > bodyLimit) {
            truncated := true
            break                                   ; 连这一段的第一行都放不下
        }
        rows := []

        if sec["empty"] {
            if (maxH > 0 && bodyY + layout["emptyH"] > bodyLimit) {
                truncated := true
                break
            }
            rows.Push(Map("y", bodyY, "h", layout["emptyH"], "count", 0, "kind", sec["kind"], "gi", 0))
        } else if (sec["type"] = "grid") {
            n := sec["count"]
            i := 0
            while (i < n) {
                rowY := bodyY + (i // cols) * layout["cellH"]
                if (maxH > 0 && rowY + layout["cellH"] > bodyLimit) {
                    truncated := true
                    break
                }
                rows.Push(Map("y", rowY, "h", layout["cellH"]
                    , "count", Min(cols, n - i), "kind", sec["kind"], "gi", gi))
                gi += 1
                i += cols
            }
        } else if (sec["type"] = "row") {
            if (maxH > 0 && bodyY + layout["engineH"] > bodyLimit) {
                truncated := true
                break
            }
            rows.Push(Map("y", bodyY, "h", layout["engineH"], "count", sec["count"], "kind", sec["kind"], "gi", gi))
            gi += 1
        } else {
            ; list：网页直达用大卡片高度，其余用列表行高
            isDirect := (sec["kind"] = "url")
            rowH := isDirect ? layout["directH"] : layout["rowH"]
            gap := isDirect ? 0 : layout["rowGap"]
            n := sec["count"]
            i := 0
            while (i < n) {
                rowY := bodyY + i * (rowH + gap)
                if (maxH > 0 && rowY + rowH > bodyLimit) {
                    truncated := true
                    break
                }
                rows.Push(Map("y", rowY, "h", rowH, "count", 1, "kind", sec["kind"], "gi", gi))
                gi += 1
                i += 1
            }
        }

        ; 整段一行都放不下（连第一行都被过滤掉）：整段丢弃，别留一个只有标题的空段头
        if !rows.Length {
            truncated := true
            break
        }

        ; 段高按「实际留下的行」算（不要再用段输入里的 n 推）：这样 h 与 rows 自洽，
        ; 窗口不会在最后一行与状态栏之间空一大截，调用方回写段条数也有依据
        bodyH := rows[rows.Length]["y"] + rows[rows.Length]["h"] - bodyY
        secs.Push(Map("y", secY, "headY", secY, "headH", headH, "bodyY", bodyY
            , "bodyH", bodyH, "rows", rows, "kind", sec["kind"], "type", sec["type"]
            , "title", sec["title"], "padW", padW, "cellW", cellW))
        y := bodyY + bodyH
    }

    total := y + layout["bottomPad"] + layout["statusH"]
    ; 保险丝：行过滤之后这里通常不会触发（内容高 ≤ maxH 是构造保证），只在「已有最小行数
    ; 仍放不下」的极端屏上兜底，确保窗口绝不把状态栏顶出工作区。
    if (maxH > 0 && total > maxH)
        total := maxH
    ; ⚠️ minH 也不能越过 maxH：只写 `total := minH` 时，矮屏 + 高缩放下（例如
    ; 800×480@125%：y=106、maxH=238 < minH=250）窗口会被抬到 250，底边 = 106+250 = 356
    ; 逻辑像素 > 工作区底 352，整条状态栏（「空格 搜文件」这个唯一入口）被任务栏压住。
    ; 阈值：maxH ≈ 0.7·L − 8（L = 工作区逻辑高），故 L < 357 就会命中；0.30 锚点把这段
    ; 危险区间比 0.18 时代（L < 305）扩大了一截，800×480@125%/150%、1024×600@175%、
    ; 1280×720@200% 都在里面。原则仍是「maxH 优先」：宁可窗口比最小高度矮，也不出工作区。
    if (total < layout["minH"])
        total := (maxH > 0) ? Min(layout["minH"], maxH) : layout["minH"]
    return Map("h", total, "secs", secs, "rows", gi)
}

; ------------------------------------------------------------------
; 落位与可用高度（纯几何：给定工作区与缩放，算 x / y / 可用高度上限）
;   为什么单独成函数：这层一旦掺进 CursorPos / WorkAreaAt 就没法单测数值，
;   而「异缩放副屏上落点是否对」正是这次要修的核心，必须能用固定夹具硬编码断言。
;   wl/wt/wr/wb: 工作区（物理像素）；scale: 该显示器那一档缩放
;   y 取工作区高度的 30%（锚点），maxH 是「y 到工作区底」扣掉底部留白后的逻辑高度。
;   说明：不做「装不下就把 y 上移换空间」的二级落位——30% 锚点是设计意图，
;   只在溢出时上移会让窗口位置不可预测；多换回的约 2 条结果由条数截断兜住。
; ------------------------------------------------------------------
LauncherPlaceFit(wl, wt, wr, wb, scale) {
    x := Round(((wl + wr) / 2) / scale - LAUNCHER_W / 2)
    y := Round(wt / scale + (wb - wt) * LAUNCHER_ANCHOR_Y_PCT / scale)
    maxH := Floor(wb / scale) - y - LAUNCHER_EDGE_PAD
    return Map("x", x, "y", y, "maxH", maxH)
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

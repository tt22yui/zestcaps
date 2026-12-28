; ==================================================================
; 工具栏通用 UI 组件（选区动作工具栏 / 编辑窗工具栏共用）
;   - 颜色色块：外框 + 内块，亮度自适应文字色，选中态 ✔ + 外框高亮
;   - 扁平文字按钮：Text 控件模拟，统一悬停高亮 / 选中态（窗口级鼠标消息统一处理）
; 依赖：Config.ahk（EDIT_TB_* / EDIT_COLORS 配色常量）、Monitor.ahk（MonitorIndexAt / WorkAreaAt）、
;       UiKit.ahk（CursorPos / TrackMouseLeave，与剪贴板浮窗共用）
; ==================================================================

#Include "..\..\Common\Monitor.ahk"
#Include "..\..\Common\UiKit.ahk"
#Include "VectorIcon.ahk"          ; 绘制类工具的矢量图标（自绘，替代图标字体）

; ------------------------------------------------------------------
; 工具栏 DPI 缩放
; 背景：-DPIScale 工具栏的字体（s11）由 AHK 按 DPI 自动放大（按物理点渲染），
;       而控件尺寸是硬编码物理像素不放大 → 高 DPI 下按钮偏小、文字拥挤/裁切。
;       因此只手动等比放大控件尺寸（ToolbarDpi），字体保持原样避免双重放大。
; 各工具栏创建时先 SetToolbarDpiScale 设置缩放因子，再按 ToolbarDpi() 建控件。
; ------------------------------------------------------------------
global ToolbarDpiScale := 1.0

; 物理像素 n 按当前 DPI 缩放因子换算（100% DPI 时 = n，行为不变）
ToolbarDpi(n) {
    global ToolbarDpiScale
    return Round(n * ToolbarDpiScale)
}

; 读取已显示窗口的 DPI（GetDpiForWindow，按窗口所在显示器）并设置全局缩放因子；
; API 取不到时回退 A_ScreenDPI。返回缩放因子。
; 注意：需在窗口 Show 后调用（未 Show 的窗口无有效 DPI/位置），且与工具栏同显示器。
SetToolbarDpiScale(hwnd) {
    global ToolbarDpiScale
    dpi := 96
    try dpi := DllCall("GetDpiForWindow", "Ptr", hwnd, "UInt")
    if !dpi
        dpi := A_ScreenDPI
    ToolbarDpiScale := dpi / 96
    return ToolbarDpiScale
}

; ------------------------------------------------------------------
; 统一分组分隔线 —— 规整工具栏内「组边界」节奏
; 前导 4px 透明留白 + 2px 竖分隔线，均与按钮等高(24)：在工具组/输出组/颜色组之间形成
; 清晰的组边界停顿，但又不喧宾夺主。选区工具栏与编辑窗两行共用，保证三处节奏一致。
; ------------------------------------------------------------------
ToolbarSeparator(tb, extraLead := 0) {
    global EDIT_TB_SEP
    ; 前导透明留白：拉大与上一组的间距，制造分组停顿（Text 默认透明透出工具栏底色）
    ; extraLead > 0：额外加宽这段留白（用于把「两行等宽」的余量摊进分组间距，而不是堆在末端）
    sp := tb.Add("Text", "x+m y0 w" ToolbarDpi(4 + extraLead) " h" ToolbarDpi(24) "", "")
    ; 2px 竖分隔线
    line := tb.Add("Text", "x+m y0 w" ToolbarDpi(2) " h" ToolbarDpi(24) " Background" EDIT_TB_SEP, "")
    return [sp, line]
}

; ------------------------------------------------------------------
; 颜色亮度 → 文字颜色（浅底黑字、深底白字）
; ------------------------------------------------------------------
SwatchMarker(color) {
    lum := ((color >> 16 & 0xFF) * 299 + (color >> 8 & 0xFF) * 587 + (color & 0xFF) * 114) / 1000
    return lum > 150 ? "cBlack" : "cWhite"
}

; 选中对勾字形：Segoe MDL2 Assets 的 CheckMark。
; 用图标字体而非 "✔"（U+2714）：后者字形随正文字体变化（微软雅黑 / 回退字体各不相同），
; 尺寸与基线不可控；MDL2 字形固定字宽、垂直居中，在 20px 内块里大小一致。
SWATCH_CHECK := Chr(0xE73E)

; ------------------------------------------------------------------
; 创建颜色色块（外框 + 内块），clickCb 为内块 Click 回调
; 返回 [f, sw]：f 外框控件（选中态高亮用），sw 内块控件
; ------------------------------------------------------------------
SwatchCreate(tb, color, clickCb) {
    global EDIT_TB_RING
    size := ToolbarDpi(24)      ; 色块外框尺寸（物理像素按 DPI 缩放）
    ring := Max(2, ToolbarDpi(2))  ; 外框环宽（最小 2px 保证可见）
    inner := size - 2 * ring    ; 内块尺寸（保证外框环两侧对称）
    rgb := Format("{:06X}", color & 0xFFFFFF)
    marker := SwatchMarker(color)
    ; 外框加 y0：x+m 会继承上一轮内块 sw（yp+2）的 y，导致后续外框顶端低 2px
    f := tb.Add("Text", "x+m y0 w" size " h" size " Background" EDIT_TB_RING, "")
    sw := tb.Add("Text", "xp+" ring " yp+" ring " w" inner " h" inner " Center 0x200 Background" rgb " " marker, "")
    sw.SetFont("s10", "Segoe MDL2 Assets")  ; 对勾用图标字体，字形大小/位置可控
    sw.OnEvent("Click", clickCb)
    return [f, sw]
}

; ------------------------------------------------------------------
; 刷新色块选中态：选中时外框高亮（EDIT_TB_RING_SEL）并显示 ✔
; 注意：Opt 仅修改背景色（不附带 c 文字色）时 AHK 不会自动重绘控件，
;       外框颜色变化必须显式 Redraw 才生效（按钮/内块因带 c 选项不受影响）
; ------------------------------------------------------------------
SwatchRefresh(sw, f, color, selected) {
    global EDIT_TB_RING, EDIT_TB_RING_SEL, SWATCH_CHECK
    rgb := Format("{:06X}", color & 0xFFFFFF)
    sw.Opt("Background" rgb " " SwatchMarker(color))
    sw.Text := selected ? SWATCH_CHECK : ""
    f.Opt("Background" (selected ? EDIT_TB_RING_SEL : EDIT_TB_RING))
    f.Redraw()
}

; ------------------------------------------------------------------
; 刷新图标外框选中态：选中时外框高亮（EDIT_TB_RING_SEL），未选中恢复默认
; 用于无内文变化的图标选择项（如粗细档位图标）；同上纯背景色 Opt 需显式 Redraw
; ------------------------------------------------------------------
RingRefresh(f, selected) {
    global EDIT_TB_RING, EDIT_TB_RING_SEL
    f.Opt("Background" (selected ? EDIT_TB_RING_SEL : EDIT_TB_RING))
    f.Redraw()
}

; ------------------------------------------------------------------
; 创建粗细档位图标（外框 + 内块 + 居中圆点），clickCb 为内块 Click 回调
; 返回 [f, b]：f 外框（选中态高亮用）、b 内块（含 ● 圆点）
; 结构同 SwatchCreate：外框 24×24 实心，内块 20×20 盖中心形成 2px 环；
; 内块中央用 ● 字符表示档位，字号 8/11/15 对应细/中/粗（EDIT_LINE_WIDTH_DOT）。
; 为什么用圆点而不是按真实线宽画的横条：横条如实反映 3/5/9px，但 9px 条塞进 20px 内块
; 会变成一块实心方砖，三档读起来是「小/中/大方块」而不是「笔尖粗细」；
; 圆点轮廓恒为圆、只变大小，读作笔触档位更自然（用户实测后选的这个）。
; 选中态由外框白环标识，圆点颜色不随选中变化。
; ------------------------------------------------------------------
PenWidthIconCreate(tb, dotSize, clickCb) {
    global EDIT_TB_RING, EDIT_TB_BTN_BG, EDIT_TB_BTN_TEXT
    size := ToolbarDpi(24)      ; 图标外框尺寸（物理像素按 DPI 缩放）
    ring := Max(2, ToolbarDpi(2))  ; 外框环宽（最小 2px 保证可见）
    inner := size - 2 * ring    ; 内块尺寸（保证外框环两侧对称）
    f := tb.Add("Text", "x+m y0 w" size " h" size " Background" EDIT_TB_RING, "")
    f.GetPos(&fx, &fy)
    b := tb.Add("Text", "x" (fx + ring) " y" (fy + ring) " w" inner " h" inner " Center 0x200 Background" EDIT_TB_BTN_BG " c" EDIT_TB_BTN_TEXT, "●")
    b.SetFont("s" dotSize, "Microsoft YaHei")  ; 字号随档位变（点值，随 DPI 自动放大）
    b.OnEvent("Click", clickCb)
    return [f, b]
}

; ------------------------------------------------------------------
; 悬停背景微渐变 —— 按钮非选中态在 普通 ↔ 悬停 之间柔和过渡（6 步 × 12ms ≈ 72ms）
; 切换时不瞬时跳变，而从上次底色经通道插值平滑过渡；选中态即时切换（动作更清晰）。
; 定时器以 WinExist + try 兜底，杜绝工具栏销毁后残留定时器报错。
; ------------------------------------------------------------------
global _HoverEase := Map()   ; 按钮控件 -> {timer, step, total, fromBg, toBg, toText}
global _HoverLast := Map()   ; 按钮控件 -> 最近应用的非虚拟底色（作为下一次渐变起点）

; 颜色插值：两个 6 位十六进制 RGB 间按比例 t(0-1) 取中间色，返回 6 位十六进制
HoverLerpColor(h1, h2, t) {
    c1 := Integer("0x" h1), c2 := Integer("0x" h2)
    r := Round(((c1 >> 16) & 0xFF) + (((c2 >> 16) & 0xFF) - ((c1 >> 16) & 0xFF)) * t)
    g := Round(((c1 >> 8) & 0xFF) + (((c2 >> 8) & 0xFF) - ((c1 >> 8) & 0xFF)) * t)
    b := Round((c1 & 0xFF) + ((c2 & 0xFF) - (c1 & 0xFF)) * t)
    return Format("{:02X}{:02X}{:02X}", r, g, b)
}

; 启动按钮背景渐变；toText 为渐变期间固定文字色（随 Background 一起 Opt 触发自动重绘，无需 Redraw）
HoverEaseStart(btn, fromBg, toBg, toText) {
    if _HoverEase.Has(btn) {
        SetTimer _HoverEase[btn].timer, 0
        _HoverEase.Delete(btn)
    }
    st := {btn: btn, fromBg: fromBg, toBg: toBg, toText: toText, step: 0, total: 6}
    st.timer := () => HoverEaseTick(st)
    SetTimer st.timer, 12
    _HoverEase[btn] := st
}

HoverEaseTick(st) {
    st.step++
    btn := st.btn
    ; 工具栏可能已被销毁：注意**取 btn.Hwnd 本身就会抛** "The control is destroyed"（AHK v2 已销毁控件对象），
    ; 所以存活判断必须整体 try 兜住，异常一律按"已销毁"处理：停定时器 + 清 Map，绝不向外抛
    ; （回归：原写法 `!WinExist("ahk_id " btn.Hwnd)` 在控件销毁后会抛错，安全网形同虚设）
    alive := false
    try alive := WinExist("ahk_id " btn.Hwnd) ? true : false
    if !alive {
        SetTimer st.timer, 0
        if _HoverEase.Has(btn) && _HoverEase[btn] = st
            _HoverEase.Delete(btn)
        return
    }
    if (st.step >= st.total) {
        SetTimer st.timer, 0
        if _HoverEase.Has(btn) && _HoverEase[btn] = st
            _HoverEase.Delete(btn)
        try btn.Opt("Background" st.toBg " c" st.toText)   ; 落定终值
        return
    }
    hex := HoverLerpColor(st.fromBg, st.toBg, st.step / st.total)
    try btn.Opt("Background" hex " c" st.toText)
}

; ------------------------------------------------------------------
; 扁平按钮悬停状态（每个工具栏一个实例，挂到工具栏 Gui 的 HoverState 属性）
; 窗口级 WM_MOUSEMOVE / WM_MOUSELEAVE 经 ToolbarHoverMove/Leave 转发到当前活跃实例
; ------------------------------------------------------------------
class ToolbarHoverState {
    ctrl := 0   ; 当前悬停的按钮控件
    btns := []  ; 全部扁平按钮控件
    bars := Map()  ; 按钮控件 -> 选中底条控件（仅工具按钮有；输出按钮不参与选中态）
    disabled := Map()  ; 按钮控件 -> true（禁用态：文字改用次要色，点击仍由回调自行判定）
    rects := [] ; 按钮在工具栏客户区坐标缓存（[x,y,w,h]，Show 后定稿）
    wx := 0, wy := 0, ww := 0, wh := 0  ; 工具栏窗口屏幕坐标/尺寸缓存
    hwnd := 0   ; 最近一次悬停消息的窗口句柄（预约 WM_MOUSELEAVE 用；⚠️ 不是 WM_SETCURSOR 的归属判据，见 ToolbarHoverSetCursor 注释）
    tipAbove := false  ; 提示条弹在按钮上方（下方还有一行工具栏时要置 true，否则提示压住第二行）
    selFn := 0  ; 选中判断回调 fn(ctrl) → bool（工具按钮用；输出按钮恒 false）
    tips := Map()  ; 按钮控件 -> 悬停工具提示文本（空串不显示）

    ; 创建扁平按钮：统一 24 高（与色块/分隔线对齐），文字垂直水平居中，登记到悬停列表
    ; 宽 74（图标+文字标签实测最宽 71px，留出居中边距不裁切；按 DPI 缩放）
    Add(tb, text, callback) {
        global EDIT_TB_BTN_BG, EDIT_TB_BTN_TEXT
        c := tb.Add("Text", "x+m y0 w" ToolbarDpi(74) " h" ToolbarDpi(24) " Center 0x200 Background" EDIT_TB_BTN_BG " c" EDIT_TB_BTN_TEXT, text)
        c.OnEvent("Click", callback)
        this.btns.Push(c)
        return c
    }

    ; 创建图标按钮（纯图标、无文字）：统一 24 高，垂直水平居中，登记到悬停列表。
    ; 用图标字体渲染字形并收窄宽度（Icon 宽 30）；选中/悬停仍走统一处理（背景+文字色，
    ; 与文字按钮一致），仅字形与宽度不同。tip 为悬停工具提示（可为空）。字体统一用
    ; "Segoe MDL2 Assets"：其字形共用固定字宽、字面高度与定位一致，混排在一条工具栏里
    ; 大小与基线天然对齐（图标字体在普通中西文字体下会缺字，故必须显式指定）。
    ; 字号 s15 与尺寸一样由工具栏 DPI 缩放（等比居中）。
    ; 显式 y0：x+m 会继承「上一个控件」的 y，若链上混入别的高度的控件（如选中底条）就会逐个下沉。
    ; size：字号档位，个别非图标字体的字形（如文本工具的「T」）需要微调补偿光学尺寸。
    AddIcon(tb, glyph, fontFace, callback, tip := "", size := 15) {
        global EDIT_TB_BTN_BG, EDIT_TB_BTN_TEXT
        c := tb.Add("Text", "x+m y0 w" ToolbarDpi(30) " h" ToolbarDpi(24) " Center 0x200 Background" EDIT_TB_BTN_BG " c" EDIT_TB_BTN_TEXT, glyph)
        c.SetFont("s" size, fontFace)
        c.OnEvent("Click", callback)
        this.btns.Push(c)
        this.tips[c] := tip
        return c
    }

    ; 同 AddIcon，但用**显式坐标**（不参与 x+m 布局链）。
    ; 用于「与已有按钮共用同一槽位、互斥显示」的按钮（如选区的滚动截图 ↔ 编辑的撤销）：
    ; 若走 x+m 会再推进一次布局、把工具栏撑宽，两个按钮就无法叠在同一位置。
    AddIconAt(tb, glyph, fontFace, callback, tip, x, y) {
        global EDIT_TB_BTN_BG, EDIT_TB_BTN_TEXT
        c := tb.Add("Text", "x" x " y" y " w" ToolbarDpi(30) " h" ToolbarDpi(24) " Center 0x200 Background" EDIT_TB_BTN_BG " c" EDIT_TB_BTN_TEXT, glyph)
        c.SetFont("s15", fontFace)
        c.OnEvent("Click", callback)
        this.btns.Push(c)
        this.tips[c] := tip
        return c
    }

    ; 创建**矢量图标**按钮（Common\VectorIcon.ahk 自绘）：尺寸、悬停/选中/禁用、点击、
    ; 工具提示全部复用上面的同一套（控件仍是 Text，只是 WndProc 上链一层叠图标）。
    ; name：VI_ICONS 的键；图标颜色由 Apply → VectorIconTint 同步，故这里给初始常态色。
    ; 为什么不用 AddIcon 的画法：见 VectorIcon.ahk 文件头（字形度量/线宽/透明度都不可控）。
    AddVectorIcon(tb, name, callback, tip := "") {
        global EDIT_TB_BTN_BG, EDIT_TB_BTN_TEXT
        c := tb.Add("Text", "x+m y0 w" ToolbarDpi(30) " h" ToolbarDpi(24) " Center 0x200 Background" EDIT_TB_BTN_BG " c" EDIT_TB_BTN_TEXT, "")
        c.OnEvent("Click", callback)
        this.btns.Push(c)
        this.tips[c] := tip
        VectorIconAttach(c, name, EDIT_TB_BTN_TEXT)
        return c
    }

    ; 给按钮叠一条「选中底条」（2px 强调色横条，置底居中，仅选中时显示）。
    ; 为什么需要：浅色板选中填色(D5E2FF)与按钮底(FFFFFF)只有 ~1.15:1，光靠填色认不出选中；
    ;   底条是形状信号，不依赖明度差，深浅两套板都成立（见 Common\Theme.ahk 的 accent）。
    ; 注意：底条是独立控件、盖住按钮底部 2px，故同样挂 clickCb —— 点到底条等同点按钮。
    AddSelBar(tb, btn, callback) {
        global EDIT_TB_ACCENT
        btn.GetPos(&bx, &by, &bw, &bh)
        barH := Max(2, ToolbarDpi(2))
        barW := bw - ToolbarDpi(10)
        bar := tb.Add("Text", "x" (bx + (bw - barW) // 2) " y" (by + bh - barH - ToolbarDpi(1))
            . " w" barW " h" barH " Background" EDIT_TB_ACCENT, "")
        bar.OnEvent("Click", callback)
        bar.Visible := false
        this.bars[btn] := bar
        return bar
    }

    ; 从悬停命中 / 提示列表移除一个已隐藏的图标按钮（如进入编辑后隐藏的「滚动截图」）。
    ; 隐藏的控件 AHK 仍保留其窗口与坐标，若不摘除，空白槽位会继续被命中而误亮 / 误弹 tooltip。
    ; 调用方随后需再调 CacheRects 刷新命中区域（本方法只改列表，不重算坐标）。
    RemoveIcon(btn) {
        if _HoverEase.Has(btn) {
            SetTimer _HoverEase[btn].timer, 0
            _HoverEase.Delete(btn)
        }
        ; 注意：AHK v2 的 Map.Delete(缺失键) 会抛「Item has no value.」，须先 Has 再删
        if _HoverLast.Has(btn)
            _HoverLast.Delete(btn)
        if this.tips.Has(btn)
            this.tips.Delete(btn)
        if this.bars.Has(btn) {
            try this.bars[btn].Destroy()  ; 底条是该按钮的附属控件，随按钮一起消失
            this.bars.Delete(btn)
        }
        if (this.ctrl = btn) {
            this.ctrl := 0
            ToolbarTipHide()  ; 悬停中就被摘除的图标：立刻收掉提示
        }
        for i, b in this.btns {
            if (b = btn) {
                this.btns.RemoveAt(i)
                break
            }
        }
    }

    ; 工具栏 Show 后缓存按钮客户区坐标（布局定稿后才有效，悬停命中测试用）
    CacheRects() {
        this.rects := []
        for b in this.btns {
            b.GetPos(&bx, &by, &bw, &bh)
            this.rects.Push([bx, by, bw, bh])
        }
    }

    ; 同步工具栏窗口屏幕坐标（Move 后调用，避免每帧 WinGetPos）
    SetWindowPos(x, y, w, h) {
        this.wx := x, this.wy := y, this.ww := w, this.wh := h
    }

    ; 显示/隐藏按钮悬停工具提示（自绘，与面板同族）。
    ;   不再用系统 ToolTip()：深色面板上弹浅色系统气泡，一眼像「另一个程序」；
    ;   自绘窗随主题取 EDIT_TB_BTN_HOVER/BTN_TEXT，深浅两套板都同族。
    SetTip(btn) {
        text := this.tips.Has(btn) ? this.tips[btn] : ""
        if (text = "") {
            ToolbarTipHide()
            return
        }
        r := 0
        for i, b in this.btns {
            if (b = btn) {
                r := (i <= this.rects.Length) ? this.rects[i] : 0
                break
            }
        }
        if !r {
            ToolbarTipHide()
            return
        }
        ; 定位：默认贴按钮下方；下方还有一行工具栏（tipAbove）时改弹上方，避免压住第二行按钮
        cx := this.wx + r[1] + r[3] // 2
        if this.tipAbove
            ToolbarTipShow(text, cx, this.wy + r[2] - 2, true)
        else
            ToolbarTipShow(text, cx, this.wy + r[2] + r[4] + 4, false)
    }
    ClearTip(btn) {
        ToolbarTipHide()
    }

    ; 悬停命中刷新（WM_MOUSEMOVE 分发）：命中按钮→高亮；光标离开窗口→复位
    HitTestAndRefresh(hwnd) {
        this.hwnd := hwnd  ; 记录消息来源窗口：MOUSELEAVE 要预约给「光标所在的那个窗口」（按钮子控件）
        ; 预约 WM_MOUSELEAVE + 取光标位置：底层手法与剪贴板浮窗共用（见 Common\UiKit.ahk 的说明）
        TrackMouseLeave(hwnd)
        CursorPos(&mx, &my)
        ; 光标不在工具栏范围内：复位悬停（兜底；正常路径由 WM_MOUSELEAVE 处理）
        if (mx < this.wx || my < this.wy || mx >= this.wx + this.ww || my >= this.wy + this.wh) {
            if this.ctrl {
                old := this.ctrl
                this.ctrl := 0  ; 先清悬停再刷新，避免误判为仍悬停
                this.Apply(old, this.IsSelected(old))
                this.ClearTip(old)
            }
            return
        }
        ; 命中测试：遍历扁平按钮的客户区坐标缓存
        c := 0
        for i, b in this.btns {
            r := this.rects[i]
            if (mx >= this.wx + r[1] && mx < this.wx + r[1] + r[3] && my >= this.wy + r[2] && my < this.wy + r[2] + r[4]) {
                c := b
                break
            }
        }
        if (c = this.ctrl) {
            ; 悬停未变：仍让提示协调器确认一次 —— 提示可能已被别的模块顶掉，需要重新显示。
            ;   HoverTipShow 内部按 owner+key 去重，正常情况下是空操作，不会引发闪烁 / 跟手。
            if c
                this.SetTip(c)
            return
        }
        ; 悬停变化：先清旧按钮提示并刷新状态，再进新按钮；c 一定 ≠ old（上面已提前返回）
        old := this.ctrl
        this.ctrl := c
        this.UpdateCursor(c)
        if old {
            this.Apply(old, this.IsSelected(old))
            this.ClearTip(old)
        }
        if c {
            this.Apply(c, this.IsSelected(c))
            this.SetTip(c)
        }
    }

    ; 悬停按钮 → 手型光标（IDC_HAND），空白处 → 箭头。
    ; 按钮是 Text 控件，系统不认识「可点击」，默认给箭头，可点击感很弱。
    UpdateCursor(c) {
        id := c ? 32649 : 32512  ; IDC_HAND / IDC_ARROW
        DllCall("SetCursor", "Ptr", DllCall("LoadCursor", "Ptr", 0, "Ptr", id))
    }

    ; WM_MOUSELEAVE：光标离开工具栏窗口，复位悬停高亮（避免悬停态"粘住"）
    Leave() {
        if this.ctrl {
            old := this.ctrl
            this.ctrl := 0
            this.Apply(old, this.IsSelected(old))
            this.ClearTip(old)
        }
    }

    ; 应用按钮状态（选中优先，其次悬停，否则普通背景）
    ; 选中态：靛蓝墨底 + 亮靛文字 + 底部强调色底条，即时切换并取消进行中的悬停渐变。
    ; 非选中态：普通 ↔ 悬停 间走微渐变(HoverEaseStart)，柔和过渡。
    Apply(btn, sel) {
        global EDIT_TB_BTN_BG, EDIT_TB_BTN_HOVER, EDIT_TB_BTN_SEL, EDIT_TB_BTN_SEL_TEXT, EDIT_TB_BTN_TEXT
        global EDIT_TB_TEXT_DIM
        this.SetBar(btn, sel)
        ; 禁用态（如「撤销」在没有标注时）：文字降到次要色，一眼看出点了没用
        txt := (this.disabled.Has(btn) && this.disabled[btn]) ? EDIT_TB_TEXT_DIM : EDIT_TB_BTN_TEXT
        ; 矢量图标按钮：图标颜色跟按钮「文字色」走同一条规则（选中亮靛 / 禁用次要色 / 常态），
        ; 不额外发明一套配色；非矢量按钮在 VectorIconTint 内部直接返回
        VectorIconTint(btn, (sel && txt = EDIT_TB_BTN_TEXT) ? EDIT_TB_BTN_SEL_TEXT : txt)
        if sel {
            if _HoverEase.Has(btn) {
                SetTimer _HoverEase[btn].timer, 0
                _HoverEase.Delete(btn)
            }
            btn.Opt("Background" EDIT_TB_BTN_SEL " c" (txt = EDIT_TB_BTN_TEXT ? EDIT_TB_BTN_SEL_TEXT : txt))
            _HoverLast[btn] := EDIT_TB_BTN_SEL
            return
        }
        target := (this.ctrl = btn) ? EDIT_TB_BTN_HOVER : EDIT_TB_BTN_BG
        from := _HoverLast.Has(btn) ? _HoverLast[btn] : EDIT_TB_BTN_BG
        _HoverLast[btn] := target
        if (from = target)
            btn.Opt("Background" target " c" txt)
        else
            HoverEaseStart(btn, from, target, txt)
    }

    ; 设置禁用态并立即重绘（禁用与否由调用方按业务状态判定，本类只管外观）
    SetDisabled(btn, on) {
        if on
            this.disabled[btn] := true
        else if this.disabled.Has(btn)
            this.disabled.Delete(btn)
        this.Apply(btn, this.IsSelected(btn))
    }

    ; 选中底条随选中态显隐（幂等；无底条的按钮直接跳过）
    SetBar(btn, sel) {
        if this.bars.Has(btn)
            try this.bars[btn].Visible := sel ? true : false
    }

    ; 工具栏销毁时清理本实例按钮的渐变/底色暂存，避免 Map 残存控件引用导致内存累积
    ClearTransient() {
        ToolbarTipHide()  ; 兜底清除可能残留的悬停提示（窗口销毁不再触发 WM_MOUSELEAVE）
        for b in this.btns {
            if _HoverEase.Has(b) {
                SetTimer _HoverEase[b].timer, 0
                _HoverEase.Delete(b)
            }
            if _HoverLast.Has(b)   ; 同上：缺失键 Delete 会抛错，须先 Has（未悬停/未应用过的按钮无此暂存）
                _HoverLast.Delete(b)
        }
        for b, bar in this.bars {
            try bar.Destroy()
        }
        this.bars := Map()
    }

    ; 按钮是否选中（未设置选中回调时恒 false，如输出按钮）
    IsSelected(btn) {
        if this.selFn
            return this.selFn.Call(btn)
        return false
    }

    ; 强制刷新指定按钮（选中态变化时调用，如切换工具）
    Refresh(btn, sel := "") {
        if (sel = "")
            sel := this.IsSelected(btn)
        this.Apply(btn, sel)
    }
}

; ------------------------------------------------------------------
; 悬停消息全局分发（常驻注册一次）：转发给当前活跃工具栏的悬停状态
; ToolbarHoverActive：选区工具栏 / 编辑窗工具栏（第一行）激活时指向对应 HoverState 实例，销毁时清 0
; ToolbarHoverAux：辅助实例（编辑窗第二行颜色行的"清除"按钮等），与主实例同时接收消息
; ------------------------------------------------------------------
global ToolbarHoverActive := 0
global ToolbarHoverAux := 0

ToolbarHoverMove(wParam, lParam, msg, hwnd) {
    global ToolbarHoverActive, ToolbarHoverAux
    if ToolbarHoverActive
        ToolbarHoverActive.HitTestAndRefresh(hwnd)
    if ToolbarHoverAux && ToolbarHoverAux != ToolbarHoverActive
        ToolbarHoverAux.HitTestAndRefresh(hwnd)
}

ToolbarHoverLeave(wParam, lParam, msg, hwnd) {
    global ToolbarHoverActive, ToolbarHoverAux
    if ToolbarHoverActive
        ToolbarHoverActive.Leave()
    if ToolbarHoverAux && ToolbarHoverAux != ToolbarHoverActive
        ToolbarHoverAux.Leave()
}

OnMessage(0x200, ToolbarHoverMove)
OnMessage(0x2A3, ToolbarHoverLeave)

; ------------------------------------------------------------------
; 悬停按钮时保持手型光标（WM_SETCURSOR 0x20）
;   WM_MOUSEMOVE 里 SetCursor 只在鼠标移动时生效；点击 / 窗口激活后系统会重新询问光标，
;   这里补一次应答，避免「悬停在按钮上突然变回箭头」。
;   ⚠️ 归属判定**不能比对 hwnd**：WM_MOUSEMOVE 的 hwnd 是按钮那个 Static 子控件，而 WM_SETCURSOR
;   经 DefWindowProc 转给父窗口后 hwnd 是工具栏 Gui —— 两者天然不相等，一旦照 hwnd 匹配就答不上来，
;   系统回落成箭头，下一拍移动又设回手形 = 光标抽搐。故改为「光标是否落在该工具栏窗口矩形内」。
;   返回空 = 不拦截（交默认处理）；不可写 return false，否则会吞掉后续默认处理。
; ------------------------------------------------------------------
OnMessage(0x20, ToolbarHoverSetCursor)

ToolbarHoverSetCursor(wParam, lParam, msg, hwnd) {
    global ToolbarHoverActive, ToolbarHoverAux
    for st in [ToolbarHoverActive, ToolbarHoverAux] {
        if !IsObject(st) || !st.ctrl || st.ww < 1 || st.wh < 1
            continue
        CursorPos(&mx, &my)
        if (mx >= st.wx && my >= st.wy && mx < st.wx + st.ww && my < st.wy + st.wh) {
            DllCall("SetCursor", "Ptr", DllCall("LoadCursor", "Ptr", 0, "Ptr", 32649))  ; IDC_HAND
            return true
        }
    }
    return
}

; ------------------------------------------------------------------
; 自绘悬停提示窗（工具/动作按钮的下方标签）
;   为什么不用 ToolTip()：系统气泡恒为浅色，深色面板上一眼像「另一个程序」；
;   且它不跟随工具栏 DPI/主题。这里用一个小 Gui 复刻面板配色，深浅两套板都同族。
;   +E0x08000000(WS_EX_NOACTIVATE)：不抢焦点；+E0x20(WS_EX_TRANSPARENT)：点击穿透，
;   提示条压在选区上也绝不会挡掉下方交互。
; ------------------------------------------------------------------
global _TbTipGui := 0
global _TbTipText := 0
global _TbTipStr := ""
global _TbTipW := 0, _TbTipH := 0          ; 自然尺寸缓存（重建时量一次，之后复用）
global _TbTipShown := false                ; 当前是否可见（Hide 后置 false，下次必须真正 Show）
global _TbTipPx := -99999, _TbTipPy := -99999  ; 上次落点（同点重复调用直接跳过）

; ⚠️ 本函数的调用频率是「每个 WM_MOUSEMOVE 一次」（ToolbarHoverState.HitTestAndRefresh 的
;   悬停未变分支也会调 SetTip）。早期写法每次都 `Show("AutoSize x-32000")` 再 `Move` 回来，
;   等于光标每移动 1px 就把提示窗从屏幕外搬一次：既是持续重绘，又会让系统在每次窗口位移后
;   重新向光标下窗口询问 WM_SETCURSOR —— 而那条应答（ToolbarHoverSetCursor）当时按 hwnd 匹配，
;   匹配失败就回落成箭头，下一拍 WM_MOUSEMOVE 又设回手形。实测表现就是「光标在手形/箭头间
;   高频抽搐」（2026-12-08 屏幕录像确认）。故这里做三件事：尺寸只量一次、位置未变不动窗口、
;   已显示状态下只 Move 不 Show（Show 会引发整窗重算）。
ToolbarTipShow(text, cx, cy, above := false) {
    global _TbTipGui, _TbTipText, _TbTipStr, _TbTipW, _TbTipH
    global _TbTipShown, _TbTipPx, _TbTipPy, EDIT_TB_BTN_HOVER, EDIT_TB_BTN_TEXT
    if (text = "")
        return ToolbarTipHide()
    ; 文案变化 → 整窗重建：AHK 的 Text 控件不会因 .Text 变化重新量宽高，
    ; 只改文字必然得到「按旧尺寸裁掉新文字」的效果；重建一个 Gui 才能拿到自然尺寸。
    ; 文案不变时复用现有窗口，只改位置（悬停移动场景不重复建窗）。
    if (text != _TbTipStr || !IsObject(_TbTipGui)) {
        if IsObject(_TbTipGui)
            try _TbTipGui.Destroy()
        g := Gui("-Caption +AlwaysOnTop -DPIScale ToolWindow +E0x08000000 +E0x20")
        g.SetFont("s9", "Microsoft YaHei")
        g.MarginX := 8, g.MarginY := 3   ; 紧凑小胶囊（默认边距会让提示条显得空）
        g.BackColor := EDIT_TB_BTN_HOVER
        _TbTipText := g.Add("Text", "Background" EDIT_TB_BTN_HOVER " c" EDIT_TB_BTN_TEXT, text)
        ; 离屏 AutoSize 量一次自然尺寸（只有这里需要量），量完记住，后续全用缓存
        try g.Show("NA AutoSize x-32000 y-32000")
        WinGetPos(, , &_TbTipW, &_TbTipH, g)
        _TbTipGui := g, _TbTipStr := text
        _TbTipShown := true, _TbTipPx := -99999, _TbTipPy := -99999
    }
    ; 以按钮中心对齐（cy 为按钮的上/下边缘，above 决定往哪边弹）→ 钳制在显示器工作区内
    WorkAreaAt(cx, cy, &ml, &mt, &mr, &mb)
    px := Min(Max(cx - _TbTipW // 2, ml + 4), mr - _TbTipW - 4)
    py := above ? cy - _TbTipH - 4 : cy + 4
    py := Min(Max(py, mt + 4), mb - _TbTipH - 4)
    ; 位置没变且已显示：一个窗口调用都不做（悬停期间绝大多数消息走这里）
    if (_TbTipShown && px = _TbTipPx && py = _TbTipPy)
        return
    if _TbTipShown
        _TbTipGui.Move(px, py, _TbTipW, _TbTipH)
    else
        _TbTipGui.Show("NA x" px " y" py " w" _TbTipW " h" _TbTipH)
    _TbTipShown := true, _TbTipPx := px, _TbTipPy := py
}

ToolbarTipHide() {
    global _TbTipGui, _TbTipShown, _TbTipPx, _TbTipPy
    ; 复位落点：Hide 之后再显示必须真正 Show 一次（Move 不会让隐藏窗口出现）
    _TbTipShown := false, _TbTipPx := -99999, _TbTipPy := -99999
    if IsObject(_TbTipGui)
        try _TbTipGui.Hide()
}

; ------------------------------------------------------------------
; 工具栏淡入：创建后从全透明渐变到不透明（约 13 帧 × 10ms ≈ 130ms）
; 避免工具栏"硬出现"的生硬感；完成时移除透明样式（WinSetTransparent Off）
; 窗口被销毁/异常时由 WinExist + try 兜底安全终止
; ------------------------------------------------------------------
ToolbarFadeIn(hwnd) {
    fade := {hwnd: hwnd, alpha: 0}
    fade.step := () => _ToolbarFadeTick(fade)
    try WinSetTransparent 0, "ahk_id " hwnd
    SetTimer fade.step, 10
}

_ToolbarFadeTick(fade) {
    ; 窗口可能已被销毁（如用户快速取消/切换）：安全终止，不弹错
    if !WinExist("ahk_id " fade.hwnd) {
        SetTimer fade.step, 0
        return
    }
    fade.alpha += 21
    if fade.alpha >= 255 {
        try WinSetTransparent "Off", "ahk_id " fade.hwnd
        SetTimer fade.step, 0
        return
    }
    try WinSetTransparent fade.alpha, "ahk_id " fade.hwnd
}

; ------------------------------------------------------------------
; 工具栏淡出后销毁（编辑 → 钉住过渡用）：由不透明渐隐到 0 再 Destroy，不阻塞调用方
; durationMs<=0 时等价于立即销毁；调用方须已把全局引用清 0（本函数只持有局部引用）
; 窗口被提前销毁/隐藏时静默停表，不弹错
; ------------------------------------------------------------------
ToolbarFadeOutDestroy(gui, durationMs := 0) {
    if !IsObject(gui)
        return
    hwnd := 0
    try hwnd := gui.Hwnd
    if !hwnd
        return
    if (durationMs <= 0) {
        try gui.Destroy()
        catch
            try WinClose("ahk_id " hwnd)
        return
    }
    fade := { gui: gui, hwnd: hwnd, start: A_TickCount, ms: durationMs }
    fade.step := () => _ToolbarFadeOutTick(fade)
    try WinSetTransparent 255, "ahk_id " hwnd
    SetTimer fade.step, 15
}

_ToolbarFadeOutTick(fade) {
    if !WinExist("ahk_id " fade.hwnd) {
        SetTimer fade.step, 0
        return
    }
    p := (A_TickCount - fade.start) / fade.ms
    if (p >= 1) {
        SetTimer fade.step, 0
        try fade.gui.Destroy()
        catch
            try WinClose("ahk_id " fade.hwnd)
        return
    }
    try WinSetTransparent Max(1, Round(255 * (1 - p))), "ahk_id " fade.hwnd
}

; ------------------------------------------------------------------
; 悬浮工具栏整体定位（选区动作工具栏 / 编辑窗两行工具栏共用）
; rows：每行一个元素 {hb: Gui, w, h}（工具栏对象 + AutoSize 缓存尺寸，可多行堆叠）
; anchor：锚定矩形 {l,t,r,b}（选区矩形或编辑窗矩形，决定居中基准与上下翻转边界）
; 策略：整体置于锚点下方 gap 处居中；下方放不下则整体翻到锚点上方；每行水平居中钳制在
;       锚点中心所在显示器的「工作区」内（排除任务栏、多显示器取锚点所在屏）。
;       边界一律用工作区，修复编辑窗曾用蒙版全屏并集导致的「跨屏 / 压任务栏」缺陷，
;       与选区工具栏原行为对齐。每行各自独立水平居中 + 工作区钳制，兼容选区单行/
;       编辑窗两行的差异。行内 HoverState 同步窗口坐标供悬停命中测试使用。
; ------------------------------------------------------------------
ToolbarPlaceUnder(rows, anchor) {
    gap := 8    ; 工具栏与锚点矩形的间距
    rowGap := 2 ; 行与行之间的间距
    centerX := (anchor.l + anchor.r) // 2
    centerY := (anchor.t + anchor.b) // 2
    ; 锚点中心所在显示器的工作区（命中逻辑走共享的 MonitorIndexAt，见 Common\Monitor.ahk）
    WorkAreaAt(centerX, centerY, &ml, &mt, &mr, &mb)
    ; 整体高度 = 各行之和高 + 行间距
    totalH := 0
    for r in rows
        totalH += r.h
    if rows.Length > 1
        totalH += rowGap * (rows.Length - 1)
    ; 垂直：先置于锚点下方，放不下整体翻到锚点上方；再钳制在工作区顶部
    baseY := anchor.b + gap
    if (baseY + totalH > mb)
        baseY := Max(anchor.t - gap - totalH, mt)
    y := Max(baseY, mt)
    ; 逐行定位：各自水平居中并钳制在工作区左右缘，垂直依次堆叠
    for r in rows {
        cx := Min(Max(centerX, ml + r.w // 2), mr - r.w // 2)
        px := cx - r.w // 2
        py := Max(y, mt)
        r.hb.Move(px, py, r.w, r.h)
        if IsObject(r.hb.HoverState)
            r.hb.HoverState.SetWindowPos(px, py, r.w, r.h)  ; 同步悬停命中测试的窗口坐标缓存
        y += r.h + rowGap
    }
}

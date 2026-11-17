; ==================================================================
; 工具栏矢量图标（自绘，替代图标字体）
;
; 为什么不用 Segoe MDL2 Assets 的字形：
;   1) 字形度量由字体决定，15px 下笔画被压到整像素，落不齐就发灰、边缘发毛；
;   2) 同一个字形里没法给不同笔画不同的线宽与透明度（箭头杆 vs 箭头头、马赛克的主次格）；
;   3) 字面大小/基线各字形不一，混排要逐个补偿（见 Editor\Toolbar.ahk 的历史注释）。
;   本文件把图标写成 20×20 网格上的矢量「程序」：每段自带线宽档与 alpha，按尺寸算出的
;   笔画宽度（含下限）用 GDI+ HighQuality 抗锯齿画进 32bpp 位图，再 1:1 贴到按钮上 ——
;   任意 DPI 下都是同一套光学比例，线宽与留白可控。
;   （手法参考 sniplite 的 draw_icons.inc，MIT；坐标按 18px 光学尺寸对过）
;
; 与既有状态机的接口：按钮仍是 Text 控件，只在它的 WndProc 上链一层，WM_PAINT 末尾叠加图标。
;   背景/文字色仍由 ToolbarHoverState.Apply 决定，图标颜色经 VectorIconTint() 同步
;   （常态=按钮文字色 / 选中=亮靛 / 禁用=次要色）。所以悬停渐变的那 6 帧只是复用缓存位图
;   重贴，不会每帧重画矢量。
;
; 依赖：GDI+ 已由调用方启动（Screenshot.ahk 的 Gdip_Startup）；这里直接 DllCall gdiplus，
;       不引用 Gdip_All_v2.ahk 的包装函数 —— 避免测试脚本单独 include ToolbarUI 时的依赖链。
; ==================================================================

; 图标坐标系：20×20 网格（与 sniplite 一致），渲染时按 px/20 缩放
global VI_GRID := 20
; 位图四周留白（像素）：抗锯齿的边渗出不会被裁掉
global VI_PAD := 2

; 图标定义：kind 决定绘制方式，其余为网格坐标
;   "pl" 折线：wk 线宽档 / ak alpha 档 / x1,y1,x2,y2,...
;   "cv" 实心多边形（凸）：同上
;   "el" 描边椭圆：cx,cy,rx,ry
;   "mg" 4×4 棋盘填充（马赛克，坐标在渲染里展开）
;   wk：0=sw(基准) 1=sw*1.15 2=sw*1.1 3=5u（粗笔画）
;   ak：0=255 不透明 1=110（次要笔画）
global VI_ICONS := Map(
    "rect", [["pl", 0, 0, 3, 4.5, 17, 4.5, 17, 15.5, 3, 15.5, 3, 4.5]]
  , "ellipse", [["el", 0, 0, 10, 10, 7, 5.5]]
  , "arrow", [["pl", 2, 0, 4.5, 15.5, 11.5, 8.5]
            , ["cv", 0, 0, 16.7, 3.3, 13.9, 10.9, 9.1, 6.1]]
  , "text", [["pl", 1, 0, 4.5, 4.4, 15.5, 4.4]
           , ["pl", 1, 0, 10, 4.4, 10, 16.4]]
  , "mosaic", [["mg", 0, 0, 3]]
  , "brush", [["pl", 2, 0, 3, 13, 5, 10.5, 7, 9.6, 9, 11, 11, 13, 13, 12.6, 15, 9.6, 17, 7]]
  ; 文字识别：取景框四角 + 两行文字 —— 读作「框住一块去认字」
  , "ocr", [["pl", 0, 0, 3, 7.5, 3, 3, 7.5, 3]
           , ["pl", 0, 0, 12.5, 3, 17, 3, 17, 7.5]
           , ["pl", 0, 0, 17, 12.5, 17, 17, 12.5, 17]
           , ["pl", 0, 0, 7.5, 17, 3, 17, 3, 12.5]
           , ["pl", 1, 0, 7, 8.5, 13, 8.5]
           , ["pl", 1, 0, 7, 12, 11.5, 12]]
)

; 运行态：按钮 hwnd -> {name, px, argb}（px = 图标像素边长）
global VI_Btns := Map()
; 按钮 hwnd -> 被我们替换掉的原 WndProc
global VI_Prev := Map()
; 位图缓存："名字|像素|ARGB" -> pBitmap（条目数有界：6 图标 × 几个色/尺寸，不主动释放）
global VI_Cache := Map()
; 共享的窗口过程回调（进程内只创建一次，不释放）
global VI_Cb := 0

; ------------------------------------------------------------------
; 把一个 Text 控件接管成矢量图标按钮（不改变控件本身的点击/悬停/选中行为）
; ctrl：已创建并登记到 HoverState 的 Text 控件；name：VI_ICONS 的键；colorOpt："cRRGGBB" 或 "RRGGBB"
; ------------------------------------------------------------------
VectorIconAttach(ctrl, name, colorOpt) {
    global VI_Btns, VI_Prev, VI_Cb, ToolbarDpiScale
    hwnd := ctrl.Hwnd
    if !VI_Cb
        VI_Cb := CallbackCreate(_VI_WndProc, "F", 4)
    ; 图标像素边长：18 是光学尺寸（与工具栏 24 高按钮、MDL2 15pt 的视觉重量对齐），随 DPI 放大
    VI_Btns[hwnd] := {name: name, px: Max(12, Round(18 * ToolbarDpiScale)), argb: VI_Argb(colorOpt)}
    prev := 0
    if (A_PtrSize = 8)
        prev := DllCall("SetWindowLongPtrW", "Ptr", hwnd, "Int", -4, "Ptr", VI_Cb, "Ptr")
    else
        prev := DllCall("SetWindowLongW", "Ptr", hwnd, "Int", -4, "Ptr", VI_Cb, "Ptr")
    VI_Prev[hwnd] := prev
}

; ------------------------------------------------------------------
; 同步图标颜色（由 ToolbarHoverState.Apply 调用；非矢量按钮直接忽略）
; 颜色变了才重绘：悬停渐变的 6 帧里颜色不变，只是背景在变 → 不产生额外失效
; ------------------------------------------------------------------
VectorIconTint(btn, colorOpt) {
    global VI_Btns
    hwnd := 0
    try hwnd := btn.Hwnd          ; 控件可能已销毁（AHK v2 取 .Hwnd 会抛）
    if !hwnd || !VI_Btns.Has(hwnd)
        return
    argb := VI_Argb(colorOpt)
    st := VI_Btns[hwnd]
    if (st.argb = argb)
        return
    st.argb := argb
    DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)
}

; ------------------------------------------------------------------
; 颜色参数 → ARGB。接受 "cRRGGBB" / "RRGGBB"；认不出时退回不透明黑
; ------------------------------------------------------------------
VI_Argb(colorOpt) {
    hex := colorOpt
    if (SubStr(hex, 1, 1) = "c")
        hex := SubStr(hex, 2)
    if (StrLen(hex) != 6)
        return 0xFF000000
    return 0xFF000000 | Integer("0x" hex)
}

; ------------------------------------------------------------------
; 控件窗口过程：先让原过程画背景/文字，再在 WM_PAINT 末尾叠图标
; ------------------------------------------------------------------
_VI_WndProc(hwnd, msg, wParam, lParam) {
    global VI_Prev, VI_Btns
    prev := VI_Prev.Has(hwnd) ? VI_Prev[hwnd] : 0
    if (msg = 0x0082) {          ; WM_NCDESTROY：窗口即将消失，摘登记（回调本身常驻复用）
        if VI_Btns.Has(hwnd)
            VI_Btns.Delete(hwnd)
        if VI_Prev.Has(hwnd)
            VI_Prev.Delete(hwnd)
    }
    if !prev
        return DllCall("DefWindowProcW", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam)
    r := DllCall("CallWindowProcW", "Ptr", prev, "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam)
    ; WM_PAINT 正常重绘；WM_PRINTCLIENT 是 PrintWindow/录屏那条路径 —— 两条都叠图标，
    ; 否则截图/录屏里按钮会是空的（背景有、图标没有）
    if (msg = 0x000F)
        _VI_Paint(hwnd, 0)
    else if (msg = 0x0318)
        _VI_Paint(hwnd, wParam)
    return r
}

; ------------------------------------------------------------------
; 把缓存位图贴到控件客户区正中（1:1，不做缩放，边缘保持锐利）
; hdcEx > 0：用调用方给的 DC（WM_PRINTCLIENT），否则自取窗口 DC
; ------------------------------------------------------------------
_VI_Paint(hwnd, hdcEx := 0) {
    global VI_Btns, VI_PAD
    if !VI_Btns.Has(hwnd)
        return
    st := VI_Btns[hwnd]
    pBmp := VI_Bitmap(st.name, st.px, st.argb)
    if !pBmp
        return
    rc := Buffer(16, 0)
    if !DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc.Ptr)
        return
    cw := NumGet(rc, 8, "Int"), ch := NumGet(rc, 12, "Int")
    if (cw < 1 || ch < 1)
        return
    side := st.px + 2 * VI_PAD
    ix := (cw - st.px) // 2 - VI_PAD
    iy := (ch - st.px) // 2 - VI_PAD
    hdc := hdcEx
    if hdc
        DllCall("SaveDC", "Ptr", hdc, "Ptr")     ; 保护调用方 DC 的状态（GDI+ 会改映射/裁剪）
    else
        hdc := DllCall("GetDC", "Ptr", hwnd, "Ptr")
    if !hdc
        return
    pG := 0
    if !DllCall("gdiplus\GdipCreateFromHDC", "ptr", hdc, "ptr*", &pG) && pG {
        ; srcRect 用整张位图（sx=sy=0, sw=sh=side），unit=2(像素)
        DllCall("gdiplus\GdipDrawImageRectRect", "ptr", pG, "ptr", pBmp
            , "float", ix, "float", iy, "float", side, "float", side
            , "float", 0, "float", 0, "float", side, "float", side
            , "int", 2, "ptr", 0, "ptr", 0, "ptr", 0)
        DllCall("gdiplus\GdipDeleteGraphics", "ptr", pG)
    }
    if hdcEx
        DllCall("RestoreDC", "Ptr", hdc, "Int", -1)
    else
        DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
}

; ------------------------------------------------------------------
; 取/建图标位图（按 名字|像素|ARGB 缓存）
; ------------------------------------------------------------------
VI_Bitmap(name, px, argb) {
    global VI_Cache, VI_ICONS, VI_GRID, VI_PAD
    key := name "|" px "|" argb
    if VI_Cache.Has(key)
        return VI_Cache[key]
    ops := VI_ICONS.Has(name) ? VI_ICONS[name] : 0
    if !ops
        return 0
    side := px + 2 * VI_PAD
    pBmp := 0
    if DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", side, "int", side, "int", 0
        , "int", 0x26200A, "ptr", 0, "ptr*", &pBmp) || !pBmp
        return 0
    pG := 0
    if DllCall("gdiplus\GdipGetImageGraphicsContext", "ptr", pBmp, "ptr*", &pG) || !pG {
        DllCall("gdiplus\GdipDisposeImage", "ptr", pBmp)
        return 0
    }
    DllCall("gdiplus\GdipSetSmoothingMode", "ptr", pG, "int", 4)   ; HighQuality：按覆盖率抗锯齿
    DllCall("gdiplus\GdipGraphicsClear", "ptr", pG, "uint", 0x00000000)
    u := px / VI_GRID
    sw := Max(1.25, 1.6 * u)      ; 笔画宽度：随尺寸缩放但设下限，小尺寸下不会细到消失
    for op in ops
        VI_DrawOp(pG, op, u, sw, argb, VI_PAD)
    DllCall("gdiplus\GdipDeleteGraphics", "ptr", pG)
    VI_Cache[key] := pBmp
    return pBmp
}

; ------------------------------------------------------------------
; 执行一条图标绘制指令
; ------------------------------------------------------------------
VI_DrawOp(pG, op, u, sw, argb, pad) {
    kind := op[1], wk := op[2], ak := op[3]
    base := argb & 0xFFFFFF
    col := ((ak = 1) ? 110 : 255) << 24 | base
    ; 马赛克：n×n 棋盘，只填 i+j 为偶的格（实心），空格留底 —— 靠「格」而不是靠第二种颜色
    ; 表达像素感。n 由指令给（18px 下 3 比 4 更干净：格子 4.7px vs 3.5px，后者糊成噪点）
    if (kind = "mg") {
        n := (op.Length >= 4) ? op[4] : 4
        step := 14.0 / n
        pBr := 0
        Loop n {
            i := A_Index - 1
            Loop n {
                j := A_Index - 1
                if ((i + j) & 1)
                    continue
                if DllCall("gdiplus\GdipCreateSolidFill", "uint", col, "ptr*", &pBr) || !pBr
                    continue
                DllCall("gdiplus\GdipFillRectangle", "ptr", pG, "ptr", pBr
                    , "float", pad + (3 + i * step) * u, "float", pad + (3 + j * step) * u
                    , "float", step * u, "float", step * u)
                DllCall("gdiplus\GdipDeleteBrush", "ptr", pBr)
            }
        }
        return
    }
    ; 椭圆：cx,cy,rx,ry
    if (kind = "el") {
        cx := op[4], cy := op[5], rx := op[6], ry := op[7]
        pPen := VI_Pen(col, VI_Width(wk, sw, u))
        if pPen {
            DllCall("gdiplus\GdipDrawEllipse", "ptr", pG, "ptr", pPen
                , "float", pad + (cx - rx) * u, "float", pad + (cy - ry) * u
                , "float", 2 * rx * u, "float", 2 * ry * u)
            DllCall("gdiplus\GdipDeletePen", "ptr", pPen)
        }
        return
    }
    ; 折线 / 凸多边形：网格坐标 → float 缓冲（GDI+ 要 REAL 数组，直接用 float 保住亚像素精度）
    n := (op.Length - 3) // 2
    buf := Buffer(8 * n, 0)
    Loop n {
        i := A_Index
        NumPut("float", pad + op[2 + 2 * i] * u, buf, 8 * (i - 1))
        NumPut("float", pad + op[3 + 2 * i] * u, buf, 8 * (i - 1) + 4)
    }
    if (kind = "cv") {
        pBr := 0
        if !DllCall("gdiplus\GdipCreateSolidFill", "uint", col, "ptr*", &pBr) && pBr {
            DllCall("gdiplus\GdipFillPolygon", "ptr", pG, "ptr", pBr, "ptr", buf.Ptr, "int", n, "int", 1)
            DllCall("gdiplus\GdipDeleteBrush", "ptr", pBr)
        }
        return
    }
    pPen := VI_Pen(col, VI_Width(wk, sw, u))
    if pPen {
        DllCall("gdiplus\GdipDrawLines", "ptr", pG, "ptr", pPen, "ptr", buf.Ptr, "int", n)
        DllCall("gdiplus\GdipDeletePen", "ptr", pPen)
    }
}

; 线宽档位 → 实际线宽（与 sniplite 的 kind 语义一致：1 略粗 15%，2 略粗 10%，3 = 5u）
VI_Width(wk, sw, u) {
    if (wk = 1)
        return sw * 1.15
    if (wk = 2)
        return sw * 1.1
    if (wk = 3)
        return 5 * u
    return sw
}

; 建一支圆头圆角画笔（圆接头让折线在拐角处不出现尖角缺口）
VI_Pen(argb, w) {
    pPen := 0
    if DllCall("gdiplus\GdipCreatePen1", "uint", argb, "float", w, "int", 2, "ptr*", &pPen) || !pPen
        return 0
    DllCall("gdiplus\GdipSetPenLineJoin", "ptr", pPen, "int", 2)    ; LineJoinRound
    DllCall("gdiplus\GdipSetPenStartCap", "ptr", pPen, "int", 2)    ; LineCapRound
    DllCall("gdiplus\GdipSetPenEndCap", "ptr", pPen, "int", 2)
    return pPen
}

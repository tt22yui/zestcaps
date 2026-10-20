; ==================================================================
; ListUI 子模块：Motion（由 ListUI.ahk 机械拆分，仅搬运、逻辑不变）
; ==================================================================
;
; 职责：浮窗的几何与运动——落位（光标锚定 + 下方放不下翻上 + 工作区夹取）、
;       进/出编辑态时的钉边、DPI 缩放换算，以及窗口形变补间（ClipTransition*）。
;
; ⚠️ 本文件只允许顶层函数定义：不得出现任何顶层可执行语句（赋值 / SetTimer / OnMessage 等），
;    否则会插进 ListUI.ahk 顶部的常量与会话状态初始化序列中间，改变加载顺序。
;
; 依赖的模块级常量与会话全局全部在 ListUI.ahk 中定义，函数内以 global 声明访问。

; ------------------------------------------------------------------
; 浮窗落位（纯几何，便于单测；所有参数必须同一坐标系下的像素）
;   落点就是**输入法指示器的位置**：光标右下方的 (offX, offY) 处（即 IND_OFFSET_X/Y），
;   指示器本来就在那儿出现。敢直接占它的位置，是因为浮窗打开期间指示器被抑制隐藏、
;   关掉浮窗再恢复（见 ClipSuppressIndicator）——两者不会同时出现，无需互相避让。
;   早期方案是「躲开、放到光标左下方」，绕行的代价是落点离光标很远，靠屏幕右侧时还得
;   整块翻到光标上方；改成「占位 + 让位」后规则只剩夹取：
;     ① 首选 (mx + offX, my + offY)；
;     ② 下方放不下 → 翻到光标上方（镜像留同样的缝：my - h - offY）；
;     ③ 最后夹进工作区（硬约束：宁可压住光标，也不能跑出屏幕）。
;   参数：mx,my 光标（调用方传的是「打开浮窗时的光标锚点」，见 ClipListPosition）；
;        w,h 浮窗；wa={l,t,r,b} 工作区；
;        offX,offY 相对光标的偏移，同时用作与工作区边缘的留缝
; ------------------------------------------------------------------
ClipPlacement(mx, my, w, h, wa, offX, offY) {
    yMin := wa.t + offY, yMax := wa.b - offY - h
    x := mx + offX
    y := my + offY                          ; ① 指示器位置（光标右下方）
    if (y > yMax)
        y := my - h - offY                  ; ② 下方放不下 → 翻到光标上方
    ; ③ 夹进工作区
    return {x: Round(Min(Max(x, wa.l + offX), wa.r - offX - w))
        , y: Round(Min(Max(y, yMin), yMax))}
}

; ------------------------------------------------------------------
; 定位：把浮窗搬到输入法指示器的位置（光标右下方），并让指示器在浮窗期间隐藏
; ⚠️ 坐标有两套，必须换算，否则高分屏上浮窗会甩到「光标坐标 × 缩放比」处：
;   · GetCursorPos / MonitorGetWorkArea 给的是**物理像素**；
;   · 本窗口没加 -DPIScale（见文件头），Gui.Move 的位置与尺寸都会被 AHK 按**所在显示器那一档**
;     缩放（`ClipDpiScale`），所以传进去的必须是**逻辑像素**。
;   实测 125% 屏上旧写法把浮窗放到光标坐标的 1.25 倍处（偏出约 290px），且夹取时混用
;   两套单位，右边会顶出屏幕。这里先统一换算成逻辑像素，再全部在逻辑像素下计算。
; ⚠️ 锚点用 GetCursorPos 取而不是 MouseGetPos：后者受全局 CoordMode 影响，而
;   CoordMode "Mouse","Screen" 是 Indicator 模块设的（本模块不该依赖别处的副作用）。
; 参数 mx/my 可选：传物理像素坐标（测试用）；默认 "auto" = 用**打开浮窗时记录的光标锚点**
;   （ClipAnchorX/Y，不是实时光标 —— 否则每次渲染都会重定位，点按钮时浮窗会跳）
;   不用内置 IsNumber() 判定（项目约定：见 lessons-learned，库曾同名覆盖过它）
; ⚠️ 进 / 退编辑态时**不重算落点**：ClipPlacement 会按新高度重新判断「放下 / 翻上」，
;   而两种状态高度不同（列表随条数、编辑态固定 10 行），高度一变就可能整窗翻面。此时改走
;   ClipPinnedY 钉住「靠锚点的那条边」从当前矩形派生，并把形变交给补间（见 ClipTransitionStart）
; ------------------------------------------------------------------
ClipListPosition(mx := "auto", my := "auto") {
    global ClipGui, ClipEditing, ClipAnchorX, ClipAnchorY
    global ClipLastRect, ClipTweenFrom, ClipTrans
    if !ClipGui
        return
    rowsShown := ClipEditing ? CLIP_VISIBLE_ROWS : Max(1, Min(CLIP_VISIBLE_ROWS, ClipItemCount()))
    h := rowsShown * CLIP_ROW_H
    if (mx = "auto" || my = "auto")
        mx := ClipAnchorX, my := ClipAnchorY
    WorkAreaAt(mx, my, &wl, &wt, &wr, &wb)
    ; 物理像素 → 逻辑像素（Gui.Move 与控件尺寸用的那套）；缩放比取**锚点所在显示器**那一档
    scale := ClipDpiScale(mx, my)
    lx := mx / scale, ly := my / scale
    wl /= scale, wt /= scale, wr /= scale, wb /= scale
    ; 指示器偏移是物理像素（它用 SetWindowPos 物理坐标定位），故换算到逻辑像素再套用
    offX := IND_OFFSET_X / scale, offY := IND_OFFSET_Y / scale
    p := ClipPlacement(lx, ly, CLIP_WIN_W, h, {l: wl, t: wt, r: wr, b: wb}, offX, offY)
    if ClipTweenFrom {
        ; 进 / 退编辑态：钉边派生上缘（不重算落点），形变交给补间
        from := ClipTweenFrom
        ClipTweenFrom := 0
        p.y := ClipPinnedY(from.y, from.h, h, ly, wt + offY, wb - offY - h)
        ClipTransitionStart(from, {x: p.x, y: p.y, w: CLIP_WIN_W, h: h})
        return
    }
    target := {x: p.x, y: p.y, w: CLIP_WIN_W, h: h}
    if ClipTrans {
        ; 过渡进行中又有渲染（数据层回调等）：只改目标，绝不中途硬跳 —— 否则动画白做还闪一下
        ClipTrans.to.x := target.x, ClipTrans.to.y := target.y
        ClipTrans.to.w := target.w, ClipTrans.to.h := target.h
    } else {
        ClipGui.Move(target.x, target.y, target.w, target.h)
        ClipFrameLayout(target.w, target.h)
        ClipLastRect := target
    }
}

; ------------------------------------------------------------------
; 进 / 退编辑态时浮窗的目标上缘（纯几何，便于单测）。
; 为什么不直接重算落点：ClipPlacement 的「下方放不下就翻到光标上方」按**新高度**重新判一次，
;   两种状态高度不等（列表 = 条数行，编辑态 = 10 行）时跨度一大就翻面 —— 整窗从光标下方
;   瞬移到上方（实测 300px 量级），看着像窗口被甩出去了。
; 这里改为钉住「靠锚点的那条边」：窗口在锚点下方就钉上缘（高度朝下长），在锚点上方就钉下缘
;   （朝上长），最后夹进工作区。空间不够时被夹取吸收（窗口会跨过光标，但绝不翻面）。
; ------------------------------------------------------------------
ClipPinnedY(fromY, fromH, h, ly, yMin, yMax) {
    y := (fromY >= ly) ? fromY : fromY + fromH - h
    return Round(Min(Max(y, yMin), yMax))
}

; ------------------------------------------------------------------
; 进出编辑态的过渡：窗口形变补间 + 新态淡入
; 为什么需要：两个状态高度不等（列表 = 条数行、编辑态 = 10 行），切换又是「同一帧内换掉整窗
;   内容」——硬切 + 突然长高看着就是「啪」一下。这里做两件事，把这次切换变成一段过渡：
;     ① 形变补间：从当前矩形插值到目标矩形（缓出、收尾软），顺带把「因工作区夹取而必须挪位」
;        的情况也变成滑动而非瞬移；
;     ② 淡入：换内容前先把窗口压暗到 CLIP_TRANS_ALPHA，再线性涨回不透明 —— 硬切发生在最暗的
;        那一帧，眼睛读到的是「淡入」而不是「换脸」。
; ⚠️ 只挂在「进 / 退编辑态」两个入口（ClipTweenFrom 只在那里置位）。滚动 / 改字数等高频渲染
;   必须保持瞬时定位，否则会拖成一串动画。
; ⚠️ 过渡中再次定位只在 ClipListPosition 里改目标；再切一次状态或关窗都会先收尾，
;   保证任何时刻只有一个定时器在跑。
; ------------------------------------------------------------------
ClipTransitionStart(from, to) {
    global ClipTrans, ClipLastRect, ClipGui
    global CLIP_TRANS_FRAMES, CLIP_TRANS_MS, CLIP_TRANS_ALPHA
    if !ClipGui
        return
    ClipTransitionAbort()           ; 上一段没跑完：直接接管
    ; 不能先「落到旧终态」再起新补间 —— 那一帧会把窗口弹到旧目标再拉回来，看着就是闪一下。
    ;   调用方给的 from 就是**当前在屏上**的矩形（ClipLastRect 逐帧更新），接着走即可。
    ClipTrans := {from: {x: from.x, y: from.y, w: from.w, h: from.h}
        , to: {x: to.x, y: to.y, w: to.w, h: to.h}}
    ClipLastRect := {x: from.x, y: from.y, w: from.w, h: from.h}
    ; 压暗到起始透明度：内容硬切就发生在这一帧上（先压暗、后换内容，用户看不到「切」本身）
    try WinSetTransparent CLIP_TRANS_ALPHA, "ahk_id " ClipGui.Hwnd
    ClipTrans.tween := AnimTweenNew({total: CLIP_TRANS_FRAMES, step: CLIP_TRANS_MS
        , ease: "outQuad", tick: ClipTransitionFrame, done: ClipTransitionFinish})
    AnimTweenRun(ClipTrans.tween)
}

; 每帧：几何走缓出（e）、透明度走线性（t）—— 两套曲线各管各的，观感是「先亮起来、再落定」
ClipTransitionFrame(tw, t, e) {
    global ClipTrans, ClipGui, ClipLastRect, CLIP_TRANS_ALPHA
    src := ClipTrans ? ClipTrans.from : 0
    dst := ClipTrans ? ClipTrans.to : 0
    if !src || !ClipGui {
        ClipTransitionFinish()
        return
    }
    x := Round(AnimLerp(src.x, dst.x, e)), y := Round(AnimLerp(src.y, dst.y, e))
    w := Round(AnimLerp(src.w, dst.w, e)), h := Round(AnimLerp(src.h, dst.h, e))
    a := Round(AnimLerp(CLIP_TRANS_ALPHA, 255, t))
    try {
        ClipGui.Move(x, y, w, h)
        ClipFrameLayout(w, h)
        WinSetTransparent a, "ahk_id " ClipGui.Hwnd
    } catch {
        ClipTransitionFinish()                ; 窗口被别的路径销毁：静默收尾，别让定时器反复报错
        return
    }
    ClipLastRect := {x: x, y: y, w: w, h: h}
}

; 收尾：撤定时器、落到终态、恢复不透明。幂等（没有过渡时是空操作），故关窗 / 再切换都能直接调
ClipTransitionFinish() {
    global ClipTrans, ClipGui, ClipLastRect
    t := ClipTrans
    ClipTrans := 0
    if t
        AnimTweenStop(t.tween)
    if !t
        return
    ClipLastRect := {x: t.to.x, y: t.to.y, w: t.to.w, h: t.to.h}
    if !ClipGui
        return
    ; 三步都吞异常：收尾路径可能在窗口刚被销毁 / 正在销毁时走到
    try ClipGui.Move(t.to.x, t.to.y, t.to.w, t.to.h)
    try ClipFrameLayout(t.to.w, t.to.h)
    try WinSetTransparent "Off", "ahk_id " ClipGui.Hwnd
}

; 关窗专用：只撤定时器与状态，**不动窗口**（窗口马上销毁，此时移动 / 改透明度只会闪一下）
; 也清 ClipTweenFrom：那是「已置位但还没轮到渲染」的待启动补间，跨会话残留会让下一次打开
;   的首次定位走补间（从 (0,0) 飞进来），必须在会话边界上一起清掉
ClipTransitionAbort() {
    global ClipTrans, ClipTweenFrom
    if ClipTrans
        AnimTweenStop(ClipTrans.tween)
    ClipTrans := 0
    ClipTweenFrom := 0
}

; 物理像素 → AHK 逻辑像素的缩放比（本进程 DPI 感知，Gui.Move / 控件尺寸都会被 AHK 再缩放一次）
; ⚠️ 不能直接用 A_ScreenDPI：多显示器各自设了不同缩放时它给的是主屏（系统）那一档，光标在副屏上
;   就会按错的因子换算 —— 落点整体偏移，夹取用的工作区边界也跟着错。取法：用锚点问「它落在哪个
;   显示器」（MonitorFromPoint）→ 取该显示器的有效 DPI（GetDpiForMonitor）。
;   单屏 / 锚点在主屏时结果与 A_ScreenDPI 完全一致；API 拿不到（老系统）时回退到 A_ScreenDPI。
ClipDpiScale(px, py) {
    static MONITOR_DEFAULTTONEAREST := 2
    static MDT_EFFECTIVE_DPI := 0
    ; POINT 结构按值传：8 字节 = x 在低 32 位、y 在高 32 位（负数坐标靠补码天然成立）
    pt := (py << 32) | (px & 0xFFFFFFFF)
    hMon := 0
    try
        hMon := DllCall("MonitorFromPoint", "int64", pt, "uint", MONITOR_DEFAULTTONEAREST, "ptr")
    if hMon {
        dpiX := 0, dpiY := 0
        try {
            hr := DllCall("Shcore\GetDpiForMonitor", "ptr", hMon, "int", MDT_EFFECTIVE_DPI
                , "uint*", &dpiX, "uint*", &dpiY, "int")
            if (hr = 0 && dpiX >= 96)
                return dpiX / 96
        }
    }
    return A_ScreenDPI / 96
}

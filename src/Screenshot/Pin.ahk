; ==================================================================
; 截图钉屏（支持多实例）
; 将截图（含标注）以置顶窗口显示，可拖动，右键关闭单个，Esc 从最顶层开始逐个关闭
;
; 多钉屏原理：每个钉屏窗口一个会话（PinSessions: hwnd → 状态对象），
; 拖动/关闭等消息钩子常驻注册，按 hwnd 查表分发，互不干扰。
; 来源：
;   就地钉屏（无感）：编辑窗点击「钉屏」后不关窗，仅移除工具栏/蒙版，
;   画面原地保留并注册为钉屏会话 —— 见 Editor.ahk 的 EditorPinInPlace()；
;   选区工具栏点「钉屏」则经 PinCreateAsync 直接建窗（见 Screenshot.ahk）
;
; 依赖：Gdip 库（src\Lib\Gdip_All_v2.ahk，由 Screenshot.ahk 先行引入）
; ==================================================================

; ------------------------------------------------------------------
; 钉屏全局状态（模块内维护）
; ------------------------------------------------------------------
global PinSessions := Map()  ; 活跃钉屏窗口：hwnd → { hwnd, gui, borders, winW, winH, drag, resize, src, work, imgW, imgH, scale, handle, hit, badge }
                              ; borders：覆盖层边框数组（Common\Overlay.ahk，就地从选区/编辑器接管或新建，关闭时释放）
                              ; drag：拖动状态；resize：四角缩放状态（previewed 标记拖动中是否已走轻量预览，松手据此触发全量精渲提交）
                              ; src：缩放源位图（原图分辨率，缩放重绘用；编辑器来源为原图+标注的合成图）
                              ; work：当前显示工作位图（窗口尺寸，关闭/替换时释放）
                              ; imgW/imgH：src 原始尺寸；scale：当前缩放系数（winW/imgW，等比）
                              ; handle：手柄基准视觉像素尺寸（按窗口 DPI 缩放；计算命中尺寸基准，画面本身不再绘制斜线）
                              ; hit：四角缩放手柄**命中区**边长（像素，≥ handle，随窗口尺寸变化重算，见 PinHitSize）
                              ; badge：右上角图钉徽章对象（独立分层小窗，见 PinBadgeCreate；可为 0）
global EscNeed := 0          ; Esc 热键需求计数（编辑主循环 / 钉屏会话各 +1，归零时注销热键）

; 钉屏交互消息钩子：模块加载时注册一次，按会话表分发（非钉屏窗口直接忽略）
OnMessage(0x201, PinLButtonDown)
OnMessage(0x200, PinMouseMove)
OnMessage(0x202, PinLButtonUp)
OnMessage(0x204, PinRButtonDown)
OnMessage(0x0005, PinSizeChanged)   ; WM_SIZE：最小化/还原时同步边框可见性（见函数注释）
OnMessage(0x0020, PinSetCursor)     ; WM_SETCURSOR：按会话状态统一答复「该用哪个光标」（见 PinSetCursor 注释）

; ------------------------------------------------------------------
; 钉屏窗口最小化 / 还原：同步 4 条边框的可见性
; 背景：边框是独立顶层窗口(+AlwaysOnTop)，不跟随宿主最小化——实测宿主 minmax=-1 时边框仍可见，
;       用户最小化钉屏后屏幕上会残留 4 条蓝边。
; WM_SIZE 的 wParam：1=SIZE_MINIMIZED，0=SIZE_RESTORED，2=SIZE_MAXIMIZED
; ------------------------------------------------------------------
PinSizeChanged(wParam, lParam, msg, hwnd) {
    global PinSessions
    s := PinSessions.Get(hwnd, 0)
    if !s
        return
    if (wParam = 1) {          ; 最小化：隐藏边框（还原时再显现）
        BorderStripsHide(s.borders)
        return
    }
    ; 还原/最大化：按缓存坐标重新显现（最小化不改窗口位置，无需再查询分层窗口位置）
    BorderStripsShow(s.borders)
    PinRaiseSession(s)   ; 边框 Show 可能改变置顶组顺序，按「窗口→边框→徽章」重新排好
}

; ------------------------------------------------------------------
; Esc 热键需求管理（编辑 / 钉屏流程间共享，统一分发）
; ------------------------------------------------------------------
; 需求 +1 并确保热键注册（回调固定为统一分发函数，按当前状态分流）
EscRegister() {
    global EscNeed
    EscNeed++
    Hotkey "Esc", EditorEscDispatch, "On"
}

; 需求 -1，归零时注销热键
EscUnregister() {
    global EscNeed
    if EscNeed > 0
        EscNeed--
    if EscNeed = 0
        Hotkey "Esc", "Off"
}

; Esc 是否仍被需要（跨模块只读入口，避免其它模块直接读 EscNeed；P1-1）
EscNeeded() {
    global EscNeed
    return EscNeed > 0
}

; 读取钉屏会话（跨模块访问入口，避免其它模块直接摸 PinSessions；P1-1）
; 返回会话对象；不存在返回 0
PinGetSession(hwnd) {
    global PinSessions
    return PinSessions.Get(hwnd, 0)
}

; 统一 Esc 分发（编辑 / 截图选区 / 钉屏 共享热键，按当前状态分流）：
;   0) OCR 结果窗 / 提示窗在册：活动则关它，非活动则吞掉，绝不落到下面的分流
;   1) 截图选区阶段：取消选区
;   2) 编辑窗存在：取消编辑
;   3) 否则：关闭最顶层的那个钉屏（一次只关一个，逐个退出）
EditorEscDispatch(*) {
    global EditorHwnd, ScreenshotEscCancel, OcrEscClose
    ; OCR 结果窗 / 提示窗在册：Esc 一律归它，不再往下分流。
    ; 前因：全局 Esc 热键会把键吞掉，窗口自己的 Escape 事件收不到，所以必须在这里接管
    ;   （这就是用户报的「在 OCR 结果窗按 Esc 没反应」，实际关掉的是整个编辑会话）。
    ; 为什么「在册」就拦截、而不是先判断活动窗口：这两件事必须解耦。若只在活动时才接管、
    ;   非活动就放手往下走，用户 Alt-Tab / 点别处再按 Esc 就会命中下面的 EditorEscClose ——
    ;   编辑会话被关掉、OCR 窗却留在屏幕上，正是用户最初报的那个坏组合（只多了一步「先切走」）。
    ;   所以：活动窗口才真的关窗，窗口在后台时**直接吞掉**这次 Esc（用户眼里的 Esc 是冲那个
    ;   置顶 OCR 窗来的，不该隔空关掉它，更不该顺手拆掉整个编辑会话）。
    ; IsSet 软调用：test\ 里只 #Include 部分模块时 Ocr.ahk 可能未载入，
    ;   不硬依赖（与 Screenshot.ahk 的 IndicatorCaptureSuppressFn 同一约定）。
    if IsSet(OcrEscClose) && IsObject(OcrEscClose) {
        if WinActive("ahk_id " OcrEscClose.hwnd)
            OcrEscClose.close.Call()
        return
    }
    if ScreenshotEscCancel {
        ScreenshotEscCancel.Call()   ; 截图选区：取消选区（Screenshot.ahk 设置）
        return
    }
    ; 文本输入会话进行中：Esc 先取消本次文本输入（而非关闭编辑窗）
    if EditorTextSessionActive() {
        EditorTextCancel()
        return
    }
    if WinExist("ahk_id " EditorHwnd) {
        EditorEscClose()             ; 编辑模式：取消当前编辑（Editor.ahk 定义）
        return
    }
    PinEscClose()                    ; 钉屏模式：关闭最顶层的那个钉屏
}

; ------------------------------------------------------------------
; 钉屏会话注册 / 注销
; ------------------------------------------------------------------
; handle：视觉手柄像素尺寸（绘制用，见 PinHandleSize）
; hit：命中区边长；传 0 时按视觉尺寸与窗口短边自动推导（见 PinHitSize），调用方一般不必关心
PinRegister(hwnd, gui, borders, winW, winH, srcBmp, work, imgW, imgH, handle, hit := 0) {
    global PinSessions
    if !hit
        hit := PinHitSize(handle, winW, winH)
    PinSessions[hwnd] := { hwnd: hwnd, gui: gui, borders: borders, winW: winW, winH: winH, drag: 0, resize: 0, src: srcBmp, work: work, imgW: imgW, imgH: imgH, scale: winW / imgW, handle: handle, hit: hit, badge: 0 }
    ; 边框属主改为钉屏窗口（就地钉屏时从编辑器接管过来也要改）：边框始终压在钉屏之上，Z 序随宿主
    BorderStripsSetOwner(borders, hwnd)
    EscRegister()
}

; 把某张钉屏的「窗口 → 4 条边框 → 图钉徽章」整体抬到置顶组最前（保持组内自下而上的顺序）
; 为什么要整体抬：图像、边框、徽章是三组独立顶层窗口，点击/新建/还原后若不按序重排，
;   会出现新钉屏的边框被旧钉屏图片盖住、或旧钉屏边框横穿新钉屏画面的 Z 序错乱。
; 统一用 SetWindowPos(HWND_TOPMOST=-1, SWP_NOSIZE|NOMOVE|NOACTIVATE=0x13) 不抢焦点。
PinRaiseSession(s) {
    if !IsObject(s)
        return
    if DllCall("IsWindow", "Ptr", s.hwnd)
        DllCall("SetWindowPos", "Ptr", s.hwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
    if IsObject(s.borders) {
        for b in s.borders {
            if DllCall("IsWindow", "Ptr", b.Hwnd)
                DllCall("SetWindowPos", "Ptr", b.Hwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
        }
    }
    if s.HasOwnProp("badge") && IsObject(s.badge) && DllCall("IsWindow", "Ptr", s.badge.hwnd)
        DllCall("SetWindowPos", "Ptr", s.badge.hwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
}
PinRemove(hwnd) {
    global PinSessions, PIN_CURSOR_ARROW
    ; 光标复位：窗口销毁后不再收到 WM_SETCURSOR，若光标正停在本窗口上，
    ; 最后一次设置的斜向缩放光标会一直留着直到用户移动鼠标（残留错误光标）。
    ; 放在注销入口而不是某个关闭回调里：钉屏有两条关闭路径（PinCleanupAsync / Editor 就地钉屏的
    ; PinCleanupSession），两条都要复位，才不会只修好一半。
    MouseGetPos &mpx, &mpy, &mpHwnd   ; 只在光标确实停在本钉屏上时复位，避免改掉别处（如文本框 I 形光标）
    if (mpHwnd = hwnd)
        PinSetCursorId(PIN_CURSOR_ARROW)
    ; 图钉徽章随会话一并释放（两条关闭路径都经过这里）
    s := PinSessions.Get(hwnd, 0)
    if IsObject(s)
        PinBadgeDestroy(s)
    PinSessions.Delete(hwnd)
    EscUnregister()
}

; ------------------------------------------------------------------
; 创建钉屏窗口并注册会话（不阻塞）
; pBitmap：待钉屏的 GDI+ bitmap（原图分辨率），由钉屏会话接管，窗口关闭时自动释放
; centerX/centerY：可选，定位锚点（屏幕坐标）；缺省时以鼠标所在显示器中心定位
; align："center"（默认）以锚点为窗口中心居中；"topleft" 以锚点为窗口左上角
;   （选区钉屏传选区左上角：窗口与选区视觉连续，无跳位；缩图时从选区左上角向右下展开，更符合直觉）
; inheritedBorders：可选，接管既有覆盖层边框（Common\Overlay.ahk 组件，选区/编辑器就地移交），
;   钉屏窗口与选区/编辑器共用同一套天蓝边框，视觉连续；缺省则新建
; 返回值：钉屏窗口 hwnd
; ------------------------------------------------------------------
PinCreateAsync(pBitmap, centerX := "", centerY := "", align := "center", inheritedBorders := 0) {
    global PIN_MAX_RATIO

    Gdip_GetImageDimensions(pBitmap, &imgW, &imgH)

    ; 定位显示器：优先用锚点，缺省用鼠标所在显示器
    if (centerX = "" || centerY = "") {
        MouseGetPos &mx, &my
        WorkAreaAt(mx, my, &wl, &wt, &wr, &wb)
        cx := wl + (wr - wl) // 2
        cy := wt + (wb - wt) // 2
    } else {
        WorkAreaAt(centerX, centerY, &wl, &wt, &wr, &wb)
        cx := centerX
        cy := centerY
    }
    ; 等比缩放适配目标显示器工作区（只缩小不放大，防止超屏）
    scale := Min(1.0, (wr - wl) * PIN_MAX_RATIO / imgW, (wb - wt) * PIN_MAX_RATIO / imgH)
    winW := Round(imgW * scale)
    winH := Round(imgH * scale)
    if (align = "topleft") {
        ; 左上角锚定：窗口左上角对准锚点（钳制在工作区内）
        x := Min(Max(cx, wl), wr - winW)
        y := Min(Max(cy, wt), wb - winH)
    } else {
        ; 中心锚定（默认）：以锚点居中，并钳制在工作区内（防止窗口超出屏幕）
        x := Min(Max(cx - winW // 2, wl), wr - winW)
        y := Min(Max(cy - winH // 2, wt), wb - winH)
    }

    ; 分层窗口：把图片渲染为窗口内容
    ; +E0x80(WS_EX_TOOLWINDOW)：钉屏不占任务栏图标、不出现在 Alt+Tab
    pinGui := Gui("-Caption +AlwaysOnTop -DPIScale +E0x80000 +E0x80")
    pinGui.MarginX := 0
    pinGui.MarginY := 0
    pinGui.Show("NA x" x " y" y " w" winW " h" winH)
    hwnd := pinGui.Hwnd
    handle := PinHandleSize(hwnd)   ; 手柄基准视觉像素尺寸（按窗口 DPI 缩放；用于命中区推导）

    pWork := Gdip_CreateBitmap(winW, winH)
    G := Gdip_GraphicsFromImage(pWork)
    Gdip_SetSmoothingMode(G, 4)
    Gdip_DrawImage(G, pBitmap, 0, 0, winW, winH, 0, 0, imgW, imgH)
    Gdip_DeleteGraphics(G)
    _PinUpdateLayer(hwnd, pWork)

    ; 覆盖层边框：优先接管既有（选区/编辑器就地移交，三阶段同一套天蓝框），否则新建；
    ; 围绕钉屏窗口，拖动/缩放时跟随、关闭时随会话释放
    borders := inheritedBorders
    if !IsObject(borders)
        borders := BorderStripsCreate()
    BorderStripsMove(borders, x, y, winW, winH)

    ; 注册为钉屏会话（消息钩子常驻，按 hwnd 分发；位图/尺寸随会话保存，缩放/关闭复用）
    PinRegister(hwnd, pinGui, borders, winW, winH, pBitmap, pWork, imgW, imgH, handle)
    ; 右上角图钉徽章 + 入场过渡（与编辑就地钉住同一套视觉）
    PinAttachBadge(PinSessions.Get(hwnd, 0), x, y)

    ; 不阻塞等待关闭：清理挂到窗口 Close 事件（右键 / Esc → WinClose → WM_CLOSE 触发），
    ; 调用方立即返回，可继续截/钉下一张图（多张钉屏）
    pinGui.OnEvent("Close", (*) => PinCleanupAsync(hwnd))
    return hwnd
}

; 钉屏会话关闭清理（Close 事件回调）：注销会话并释放位图资源与覆盖层边框
; 每步独立 try 保护：单项失败不阻断其余资源释放
PinCleanupAsync(hwnd) {
    s := PinSessions.Get(hwnd, 0)
    if s {
        BorderStripsDestroy(s.borders)  ; 释放钉屏会话持有的覆盖层边框
        try Gdip_DisposeImage(s.work)   ; 释放当前显示工作位图（缩放替换过的旧位图已即时释放）
        try Gdip_DisposeImage(s.src)    ; 释放缩放源位图
        try PinRemove(hwnd)
    }
    return 0
}

; 把工作 bitmap 渲染到钉屏分层窗口（通用实现见 Overlay.ahk 的 LayeredWindowFromBitmap）
; 返回 true=已更新；false=GDI 句柄创建失败（窗口保持上一帧内容，不崩不闪）
_PinUpdateLayer(hwnd, pBmp) {
    return LayeredWindowFromBitmap(hwnd, pBmp)
}

; ------------------------------------------------------------------
; 钉屏窗口外观与缩放手柄辅助
; ---- 视觉 vs 命中 ----
;   handle（基准视觉，按 DPI 缩放）：只用于推导命中区基准（历史字段，保留兼容）；
;   hit（命中）：每个角一个 hit×hit 方形热区，用户可在四角任意拖动缩放（对角锚点）。
; 右下角 4 条斜线视觉已移除，改为右上角图钉徽章（方案 A：强调蓝圆徽 + 白色图钉），
; 徽章是独立分层小窗（可点击穿透），由 PinBadge* / PinAttachBadge 管理。
; ------------------------------------------------------------------
; 手柄基准像素尺寸：按窗口 DPI 缩放（GetDpiForWindow，回退 A_ScreenDPI），最小 16px
PinHandleSize(hwnd) {
    dpi := 96
    try dpi := DllCall("GetDpiForWindow", "Ptr", hwnd, "UInt")
    if !dpi
        dpi := A_ScreenDPI
    return Max(16, Round(20 * dpi / 96))
}

; 手柄命中区边长（纯计算，无副作用，便于单测边界）
; handle：基准像素尺寸；winW/winH：当前窗口（图片）像素尺寸
; 规则：1) 至少 PIN_HIT_MIN，且不小于基准尺寸的 1.5 倍（DPI 抬高时同步放大）；
;       2) 不超过窗口短边的 1/PIN_HIT_SHORT_RATIO —— 小窗口若整块都算手柄就再也拖不动窗口了
PinHitSize(handle, winW, winH) {
    global PIN_HIT_MIN, PIN_HIT_SHORT_RATIO
    hit := Max(PIN_HIT_MIN, handle * 3 // 2)
    short := Min(winW, winH)                       ; 短边：取宽高里小的那个（横图看高、竖图看宽）
    limit := short // PIN_HIT_SHORT_RATIO
    if (limit < 1)
        limit := 1                                 ; 极端小窗口（短边 < 3px）也要保留 1px 命中区
    return Min(hit, limit)
}

; 移除任务栏入口：给窗口加 WS_EX_TOOLWINDOW 并去掉 WS_EX_APPWINDOW
; 用于编辑窗就地钉屏（编辑窗此前是普通窗口，会占任务栏图标 / Alt+Tab）
; 改完样式后强制刷新框架，并在同线程内隐藏→立即以不激活方式重现，让任务栏立刻移除按钮
PinStripTaskbar(hwnd) {
    if !hwnd || !DllCall("IsWindow", "Ptr", hwnd)
        return
    GWL_EXSTYLE := -20, WS_EX_TOOLWINDOW := 0x80, WS_EX_APPWINDOW := 0x40000
    if (A_PtrSize = 8) {
        ex := DllCall("GetWindowLongPtrW", "Ptr", hwnd, "Int", GWL_EXSTYLE, "Ptr")
        newEx := (ex | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW
        DllCall("SetWindowLongPtrW", "Ptr", hwnd, "Int", GWL_EXSTYLE, "Ptr", newEx)
    } else {
        ex := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", GWL_EXSTYLE, "Int")
        newEx := (ex | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW
        DllCall("SetWindowLongW", "Ptr", hwnd, "Int", GWL_EXSTYLE, "Ptr", newEx)
    }
    ; SWP_NOSIZE(1)|NOMOVE(2)|NOZORDER(4)|NOACTIVATE(0x10)|FRAMECHANGED(0x20)
    DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x37)
    ; 仅改扩展样式时任务栏按钮不一定会立刻消失：隐藏后立即以 SW_SHOWNA 重现（同一线程内完成，不抢焦点）
    DllCall("ShowWindow", "Ptr", hwnd, "Int", 0)   ; SW_HIDE
    DllCall("ShowWindow", "Ptr", hwnd, "Int", 8)   ; SW_SHOWNA
}

; 命中判定：mx/my 为窗口客户区坐标（像素），命中四角之一返回 "lt"/"rt"/"lb"/"rb"，否则返回 ""
; 四个边界都必须判，只判单侧等于「无限远都算手柄」：实测客户区坐标 (35807,32088) 曾判成命中；
; 下界 0 同样要判：缩放/拖动期间有 SetCapture，WM_MOUSEMOVE 坐标可为负或超窗，那些点绝不能算命中
; 上界用 <=（与 WM_SETCURSOR 边界点对齐）。小窗口 hit 会被 PinHitSize 限制，四个角不会连成一片。
PinHitCorner(s, mx, my) {
    hit := s.hit
    if !hit
        hit := s.handle                            ; 兜底：会话缺 hit 时退回基准尺寸，绝不因缺字段崩
    if (mx < 0 || my < 0 || mx > s.winW || my > s.winH)
        return ""
    onL := (mx <= hit)
    onR := (mx >= s.winW - hit)
    onT := (my <= hit)
    onB := (my >= s.winH - hit)
    if (onL && onT)
        return "lt"
    if (onR && onT)
        return "rt"
    if (onL && onB)
        return "lb"
    if (onR && onB)
        return "rb"
    return ""
}

; 兼容入口（历史命名）：原「右下角命中」布尔语义扩展为四角，返回角名（真值）或 ""（假值）
PinHitGrip(s, mx, my) {
    return PinHitCorner(s, mx, my)
}

; 命中角 → 系统光标资源 ID（左上/右下用 NWSE，右上/左下用 NESW，未命中用箭头）
PinCursorIdForHandle(handle) {
    global PIN_CURSOR_ARROW, PIN_CURSOR_SIZENWSE, PIN_CURSOR_SIZENESW
    if (handle = "lt" || handle = "rb")
        return PIN_CURSOR_SIZENWSE
    if (handle = "rt" || handle = "lb")
        return PIN_CURSOR_SIZENESW
    return PIN_CURSOR_ARROW
}

; ------------------------------------------------------------------
; 右上角图钉徽章（方案 A：强调蓝圆徽 + 白色图钉，白描边）
; 独立分层小窗（点击穿透、不抢焦点、无任务栏），属主设为钉屏窗口：
;   始终压在钉屏之上，钉屏最小化时随属主自动隐藏，关闭时随会话销毁。
; 自带入场过渡（淡入 + 0.72→1 轻回弹），只重绘 27px 小位图，不触碰大图分层刷新。
; ------------------------------------------------------------------
; 图钉剪影轮廓（自制，24×24 网格：圆帽 + 收腰钉身 + 喇叭底座 + 钉针；与原型方案 A 一致）
global PIN_BADGE_SHAPE := "8.5,4.8|8.8,8.4|9.4,11.2|7.8,12.6|5.4,13.7|4.8,14.7|4.8,15.9|10.7,15.9|11.4,21.6|12,23.1|12.6,21.6|13.3,15.9|19.2,15.9|19.2,14.7|18.6,13.7|16.2,12.6|14.6,11.2|15.2,8.4|15.5,4.8"

; 徽章直径（像素）：按窗口 DPI 缩放，最小 22px
PinBadgeDiameter(hwnd) {
    global PIN_BADGE_DIAMETER
    dpi := 96
    try dpi := DllCall("GetDpiForWindow", "Ptr", hwnd, "UInt")
    if !dpi
        dpi := A_ScreenDPI
    return Max(22, Round(PIN_BADGE_DIAMETER * dpi / 96))
}

; 绘制徽章底图（透明底、抗锯齿圆徽 + 白色图钉），返回 GDI+ 位图
PinBadgeDrawBitmap(size) {
    global PIN_BADGE_GLYPH, PIN_BADGE_SHAPE
    pBmp := Gdip_CreateBitmap(size, size)
    G := Gdip_GraphicsFromImage(pBmp)
    Gdip_SetSmoothingMode(G, 4)
    Gdip_GraphicsClear(G, 0x00000000)
    ; 白色外环（整个圆先铺白，再内缩画蓝圆 → 自然得到 2px 白描边）
    white := Gdip_BrushCreateSolid(0xFFFFFFFF)
    Gdip_FillEllipse(G, white, 0, 0, size, size)
    ring := Max(1, Round(size * 0.07))
    d := size - 2 * ring
    ; 强调蓝渐变内圆（与原型方案 A 同色：#709BFF → #4A79F4）
    grad := Gdip_CreateLineBrushFromRect(ring, ring, d, d, 0xFF709BFF, 0xFF4A79F4, 1)
    if grad {
        Gdip_FillEllipse(G, grad, ring, ring, d, d)
        Gdip_DeleteBrush(grad)
    } else
        Gdip_FillEllipse(G, white, ring, ring, d, d)
    ; 白色图钉：圆帽（两端半圆 + 中段矩形）
    cx := size / 2, cy := size / 2
    k := (size * PIN_BADGE_GLYPH) / 24
    tx := (gx) => cx + (gx - 12) * k
    ty := (gy) => cy + (gy - 12) * k
    capX1 := tx(5.3), capX2 := tx(18.7), capY1 := ty(1.6), capY2 := ty(5.4)
    capH := capY2 - capY1, capR := capH / 2
    Gdip_FillRectangle(G, white, capX1 + capR, capY1, capX2 - capX1 - 2 * capR, capH)
    Gdip_FillEllipse(G, white, capX1, capY1, capH, capH)
    Gdip_FillEllipse(G, white, capX2 - capH, capY1, capH, capH)
    ; 钉身 + 底座 + 钉针（多边形）：直接填 POINTF 缓冲调用 Gdiplus（Gdip_FillPolygon 包装在 v2 下有版本比较坑）
    pairs := StrSplit(PIN_BADGE_SHAPE, "|")
    n := pairs.Length
    ptf := Buffer(8 * n, 0)
    idx := 0
    for pair in pairs {
        c := StrSplit(pair, ",")
        gx := c[1] + 0, gy := c[2] + 0
        NumPut("Float", tx(gx), ptf, idx * 8)
        NumPut("Float", ty(gy), ptf, idx * 8 + 4)
        idx++
    }
    DllCall("gdiplus\GdipFillPolygon", "Ptr", G, "Ptr", white, "Ptr", ptf.Ptr, "Int", n, "Int", 0)
    Gdip_DeleteBrush(white)
    Gdip_DeleteGraphics(G)
    return pBmp
}

; 新建用于逐帧更新的透明画布位图
PinBadgeNewFrame(size) {
    p := Gdip_CreateBitmap(size, size)
    G := Gdip_GraphicsFromImage(p)
    Gdip_SetSmoothingMode(G, 4)
    Gdip_GraphicsClear(G, 0x00000000)
    Gdip_DeleteGraphics(G)
    return p
}

; 创建徽章窗口（初始隐藏位置由 PinBadgePlace 决定；不显示、不绘制，等 PinAttachBadge 驱动）
PinBadgeCreate(ownerHwnd) {
    size := PinBadgeDiameter(ownerHwnd)
    ; +E0x80000 分层 | +E0x80 工具窗(无任务栏) | +E0x20 点击穿透 | +E0x08000000 不抢焦点
    g := Gui("-Caption +AlwaysOnTop -DPIScale +E0x80000 +E0x80 +E0x20 +E0x08000000")
    hwnd := g.Hwnd
    ; 属主设为钉屏窗口（GWLP_HWNDPARENT=-8）：徽章始终在钉屏之上，并随钉屏最小化隐藏
    try {
        if (A_PtrSize = 8)
            DllCall("SetWindowLongPtrW", "Ptr", hwnd, "Int", -8, "Ptr", ownerHwnd)
        else
            DllCall("SetWindowLongW", "Ptr", hwnd, "Int", -8, "Int", ownerHwnd)
    }
    return { gui: g, hwnd: hwnd, size: size
        , bmpBase: PinBadgeDrawBitmap(size), bmpFrame: PinBadgeNewFrame(size)
        , shown: false, x: -99999, y: -99999, scale: 1.0, alpha: 255
        , startFn: 0, tickFn: 0, animStart: 0 }
}

; 把徽章摆到钉屏右上角：圆心压在窗口右上角 (x+w, y) 上（半外半内，与原型方案 A 一致）
PinBadgePlace(s, x, y, w, h) {
    if !IsObject(s) || !s.HasOwnProp("badge")
        return
    badge := s.badge
    if !IsObject(badge) || !DllCall("IsWindow", "Ptr", badge.hwnd)
        return
    bx := Round(x + w - badge.size / 2)
    by := Round(y - badge.size / 2)
    if badge.shown {
        if (badge.x = bx && badge.y = by)
            return
        ; SWP_NOSIZE(1)|NOZORDER(4)|NOACTIVATE(0x10)|NOSENDCHANGING(0x400)
        DllCall("SetWindowPos", "Ptr", badge.hwnd, "Ptr", 0, "Int", bx, "Int", by, "Int", 0, "Int", 0, "UInt", 0x415)
        badge.x := bx, badge.y := by
        return
    }
    badge.x := bx, badge.y := by
    try badge.gui.Show("NA x" bx " y" by " w" badge.size " h" badge.size)
    badge.shown := true
}

; 按 scale/alpha 重绘徽章并推送到分层窗口（帧画布复用 badge.bmpFrame）
PinBadgeUpdateLayer(badge, scale, alpha) {
    if !IsObject(badge) || !DllCall("IsWindow", "Ptr", badge.hwnd)
        return
    size := badge.size
    G := Gdip_GraphicsFromImage(badge.bmpFrame)
    Gdip_SetSmoothingMode(G, 4)
    Gdip_SetInterpolationMode(G, 7)   ; HighQualityBicubic
    Gdip_GraphicsClear(G, 0x00000000)
    if (scale > 0.01) {
        d := size * scale
        off := (size - d) / 2
        Gdip_DrawImage(G, badge.bmpBase, off, off, d, d, 0, 0, size, size)
    }
    Gdip_DeleteGraphics(G)
    ; 圆徽带透明像素：必须走逐像素 alpha 版本（普通版本会把透明区填成白底方块）
    LayeredWindowFromBitmapAlpha(badge.hwnd, badge.bmpFrame, alpha)
}

; 给钉屏会话挂上右上角图钉徽章并播放入场过渡（装饰性：失败不影响钉屏主流程）
PinAttachBadge(s, x, y) {
    global PIN_TRANSITION_BADGE_DELAY
    if !IsObject(s)
        return
    try {
        badge := PinBadgeCreate(s.hwnd)
        s.badge := badge
        badge.scale := 0.72, badge.alpha := 0
        PinBadgeUpdateLayer(badge, badge.scale, badge.alpha)   ; 先画透明起始帧再显示，避免闪现
        PinBadgePlace(s, x, y, s.winW, s.winH)
        badge.startFn := () => PinBadgeIntroStart(badge)
        SetTimer badge.startFn, -PIN_TRANSITION_BADGE_DELAY
    }
    ; 新钉屏（或就地钉住的编辑窗）整体抬到最前：窗口 → 边框 → 徽章 依次置顶
    PinRaiseSession(s)
}

; 入场动画起播（延迟到期后由定时器触发）
PinBadgeIntroStart(badge) {
    if !IsObject(badge) || !DllCall("IsWindow", "Ptr", badge.hwnd)
        return
    badge.animStart := A_TickCount
    badge.tickFn := () => PinBadgeIntroTick(badge)
    SetTimer badge.tickFn, 15
}

; 入场动画帧：淡入 + 0.72→1 轻回弹缩放（与原型时间轴一致，约 190ms 播完）
PinBadgeIntroTick(badge) {
    global PIN_TRANSITION_BADGE_MS
    if !IsObject(badge) || !DllCall("IsWindow", "Ptr", badge.hwnd) {
        if IsObject(badge) && badge.tickFn
            try SetTimer badge.tickFn, 0
        return
    }
    p := Min(1.0, (A_TickCount - badge.animStart) / PIN_TRANSITION_BADGE_MS)
    op := PinEaseOutCubic(Min(1.0, p * 1.15))
    sc := 0.72 + 0.28 * PinEaseOutBack(p)
    PinBadgeUpdateLayer(badge, sc, Round(255 * op))
    if (p >= 1.0) {
        try SetTimer badge.tickFn, 0
        PinBadgeUpdateLayer(badge, 1.0, 255)
    }
}

PinEaseOutCubic(p) {
    return 1 - (1 - p) ** 3
}

PinEaseOutBack(p) {
    c1 := 1.25, c3 := c1 + 1
    return 1 + c3 * (p - 1) ** 3 + c1 * (p - 1) ** 2
}

; 释放徽章（窗口、位图、动画定时器），幂等；由 PinRemove 在会话注销时调用
PinBadgeDestroy(s) {
    if !IsObject(s) || !s.HasOwnProp("badge")
        return
    badge := s.badge
    s.badge := 0
    if !IsObject(badge)
        return
    if badge.startFn
        try SetTimer badge.startFn, 0
    if badge.tickFn
        try SetTimer badge.tickFn, 0
    if badge.HasOwnProp("gui") && IsObject(badge.gui)
        try badge.gui.Destroy()
    if badge.HasOwnProp("bmpBase") && badge.bmpBase
        try Gdip_DisposeImage(badge.bmpBase)
    if badge.HasOwnProp("bmpFrame") && badge.bmpFrame
        try Gdip_DisposeImage(badge.bmpFrame)
}

; ------------------------------------------------------------------
; 光标管理
; ---- 为什么必须补这一块（根因修复）----
; 旧实现只注册 WM_MOUSEMOVE，且「命中手柄才 SetCursor(斜箭头)、不命中什么都不做」。
; SetCursor 设的是「当前光标」，它不会自己恢复 —— 用户把光标扫过一次四角后，移到窗口中间
; 仍然是斜箭头；看到斜箭头以为还在角落，按下去实际走的是整窗拖动分支，这就是「定位不准」的主因。
; 现在两处一起管（结论一致，重复设同一句柄不会闪烁，光标对象不会重建）：
;   1) WM_SETCURSOR(0x20)：系统在鼠标移动时向「光标下的窗口」要光标，这里按会话状态统一答复并
;      return 1 表示已处理（不再走 DefWindowProc 的类光标）。能覆盖「从别的窗口移入」「Alt-Tab 回来」
;      「拖动中经过角落」等 WM_MOUSEMOVE 覆盖不全的情形；
;   2) WM_MOUSEMOVE：命中判定手里已有客户区坐标（lParam），顺手同步一次，不依赖两个消息的到达顺序。
; ------------------------------------------------------------------
; 设置当前光标：id 为 IDC_* 常量（PIN_CURSOR_*）；句柄按 id 缓存（两个系统共享光标，永不释放）
PinSetCursorId(id) {
    static cache := Map()
    if !cache.Has(id)
        cache[id] := DllCall("LoadCursor", "Ptr", 0, "Ptr", id, "Ptr")
    hcur := cache[id]
    if hcur
        DllCall("SetCursor", "Ptr", hcur)
}

; 取光标在指定窗口客户区的坐标（WM_SETCURSOR 的 lParam 只有命中码，没有坐标，故走系统查询）
; 返回 true=取到；false=查询失败（调用方按「不在手柄上」处理）
;
; ---- 坐标口径已实测对齐，不要再当待办（2026-12-10）----
; 曾怀疑 ScreenToClient 在 DPI 虚拟化下与 PinHitGrip 的物理像素口径不一致（本进程 System DPI
;   aware、钉屏窗口用物理像素），若是则命中判定会整体偏移。实测对照：同一时刻算两份客户区坐标，
;   口径 A = GetCursorPos + ScreenToClient（本函数）；口径 B = GetCursorPos + GetWindowRect 反推
;   （不经过 ScreenToClient，GetCursorPos 与 GetWindowRect 同属一套虚拟化口径，相减自洽）。
;   100% DPI、窗口矩形 (200,200)-(600,500)、屏幕光标 (400,350) → **A = B = (200,150)**，逐像素相同。
; 结论：单屏无虚拟化时 A 必然等于 B，这条对照**证不了**混合 DPI 场景 —— 但也已经排除了
;   「ScreenToClient 改写了坐标」这个猜法（改写会在 A 上留下 k 倍误差，A≈B 就不成立）。
;   混合 DPI 仍待真机验证：若将来出现「命中区整体偏移」，先按改 GetWindowRect 自校准的方向查
;   （k := (winW - winL) / s.winW，命中区同乘 k），别再从「消息没派发」这条死路查起。
PinClientCursorPos(hwnd, &cx, &cy) {
    cx := 0, cy := 0
    pt := Buffer(8, 0)                                  ; POINT：两个 LONG（x, y）
    if !DllCall("GetCursorPos", "Ptr", pt, "Int")
        return false
    if !DllCall("ScreenToClient", "Ptr", hwnd, "Ptr", pt, "Int")
        return false
    cx := NumGet(pt, 0, "Int")
    cy := NumGet(pt, 4, "Int")
    return true
}

; WM_SETCURSOR：按会话状态答复光标（拖动/缩放优先于命中判定）
; 返回 1 = 已处理该消息（系统不再用类光标覆盖我们的设置）；非钉屏窗口不介入，交回默认处理
PinSetCursor(wParam, lParam, msg, hwnd) {
    global PinSessions, PIN_CURSOR_ARROW, PIN_CURSOR_SIZENWSE
    s := PinSessions.Get(hwnd, 0)
    if !s
        return
    if s.resize && s.resize.active {
        h := s.resize.HasOwnProp("handle") ? s.resize.handle : "rb"
        PinSetCursorId(PinCursorIdForHandle(h))   ; 缩放中：按所抓的角保持对应斜向光标
        return 1
    }
    if s.drag && s.drag.active {
        PinSetCursorId(PIN_CURSOR_ARROW)      ; 整窗拖动中：全程箭头（经过角落也不变斜箭头，免得误判）
        return 1
    }
    if !PinClientCursorPos(hwnd, &mx, &my) {
        PinSetCursorId(PIN_CURSOR_ARROW)
        return 1
    }
    PinSetCursorId(PinCursorIdForHandle(PinHitCorner(s, mx, my)))
    return 1
}

; 快速移动钉屏窗口：DllCall SetWindowPos 替代 WinMove
; 原因：AHK 的 WinMove 每次调用后会自动附带 A_WinDelay 延迟（默认 100ms，且每个新线程
;       都会重置为默认值），拖动时即使定时器周期调到 1ms 也仍被卡在 100ms 上；
;       此处用 SetWindowPos 异步移动（不重绘、不激活、不变 z-order），彻底绕开该延迟
; 标志组合：
;   0x0001 SWP_NOSIZE | 0x0004 SWP_NOZORDER | 0x0008 SWP_NOREDRAW | 0x0010 SWP_NOACTIVATE
;   | 0x0400 SWP_NOSENDCHANGING | 0x2000 SWP_DEFERERASE | 0x4000 SWP_ASYNCWINDOWPOS
PinMoveWindow(hwnd, x, y) {
    DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", x, "Int", y, "Int", 0, "Int", 0, "UInt", 0x641D)
}

; 左键按下：命中四角手柄之一则启动缩放（该角的对角为锚点），否则启动移动拖动
PinLButtonDown(wParam, lParam, msg, hwnd) {
    global PinSessions
    s := PinSessions.Get(hwnd, 0)
    if !s
        return
    PinRaiseSession(s)   ; 点击哪张钉屏就把「窗口+边框+徽章」整组抬到最前（多钉屏重叠时框不乱）
    SetWinDelay(-1)  ; 消除 WinGetPos 自带的 100ms 延迟（仅当前线程）
    mx := lParam << 48 >> 48   ; 客户区坐标 x（与编辑窗取法一致）
    my := lParam << 32 >> 48   ; 客户区坐标 y
    ; 四角缩放手柄命中：启动缩放（对角为锚点保持不动，抓的角随鼠标展开/收缩）
    ; 命中区用 s.hit（见 PinHitSize），不是 s.handle
    corner := PinHitCorner(s, mx, my)
    if corner {
        MouseGetPos &sx, &sy
        WinGetPos &wx, &wy, , , "ahk_id " hwnd
        ; 工作区快照：锚点所在显示器的工作区，缩放期间不变（缩放中不会跨屏），
        ; 存进会话后每帧封顶判断直接取用，不必反复查显示器
        WorkAreaAt(wx, wy, &wl, &wt, &wr, &wb)
        ; 角位约定：handle "lt"/"rt"/"lb"/"rb"；anchor 为对角点（固定不动），corner 为初始被抓角点
        onL := InStr(corner, "l") ? true : false
        onT := InStr(corner, "t") ? true : false
        cornerX := onL ? wx : wx + s.winW
        cornerY := onT ? wy : wy + s.winH
        anchorX := onL ? wx + s.winW : wx
        anchorY := onT ? wy + s.winH : wy
        s.resize := { handle: corner, mx: sx, my: sy, anchorX: anchorX, anchorY: anchorY
            , cornerX: cornerX, cornerY: cornerY
            , initScale: s.scale, txScale: s.scale, appliedScale: s.scale, active: true, previewed: false
            , wl: wl, wt: wt, wr: wr, wb: wb }
        DllCall("SetCapture", "Ptr", hwnd)
        SetTimer PinDragTick, 10
        return
    }
    ; 移动拖动：记录起点（屏幕坐标）与窗口位置
    MouseGetPos &mx2, &my2
    WinGetPos &wx, &wy, , , "ahk_id " hwnd
    ; tx/ty：拖动目标位置（鼠标移动只更新目标，由定时器合并应用）
    s.drag := { mx: mx2, my: my2, wx: wx, wy: wy, tx: wx, ty: wy, lastX: wx, lastY: wy, active: true }
    DllCall("SetCapture", "Ptr", hwnd)
    SetTimer PinDragTick, 10
}

; 鼠标移动：拖动时立刻落位（跟手），缩放只记录目标由 PinDragTick 定时器合并预览；
; 非拖动状态：光标必须与命中状态一致（命中手柄=斜箭头，否则=箭头）
PinMouseMove(wParam, lParam, msg, hwnd) {
    global PinSessions, PIN_CURSOR_ARROW, PIN_CURSOR_SIZENWSE
    s := PinSessions.Get(hwnd, 0)
    if !s
        return
    if s.resize && s.resize.active {
        ; 缩放：以对角锚点为基准，被抓的角跟手换算目标缩放系数（绝对系数，含起始缩放）
        ; 系数 = 新角点到锚点的距离 ÷ 原图尺寸 → 新窗口角点与鼠标 1:1 对齐；横向/纵向取鼠标位移大的那轴
        MouseGetPos &mx, &my
        dx := mx - s.resize.mx
        dy := my - s.resize.my
        handle := s.resize.HasOwnProp("handle") ? s.resize.handle : "rb"
        dirX := InStr(handle, "l") ? -1 : 1   ; 抓左角时窗口向左展开，宽度 = 锚点右边界 - 角点
        dirY := InStr(handle, "t") ? -1 : 1
        if (Abs(dx) >= Abs(dy))
            f := (dirX * (s.resize.cornerX + dx - s.resize.anchorX)) / s.imgW
        else
            f := (dirY * (s.resize.cornerY + dy - s.resize.anchorY)) / s.imgH
        ; 封顶：先按 1/4x~4x 钳制、再按目标角所在方向的工作区可用空间封顶。
        ; 不封顶则窗口能比工作区还大，角点会连手柄一起被推出屏幕，用户再也抓不到（只能 Esc 关掉钉屏）
        PinResizeWorkArea(s, &wl, &wt, &wr, &wb)
        availW := InStr(handle, "l") ? s.resize.anchorX - wl : wr - s.resize.anchorX
        availH := InStr(handle, "t") ? s.resize.anchorY - wt : wb - s.resize.anchorY
        maxScale := Min(Max(1, availW) / Max(1, s.imgW), Max(1, availH) / Max(1, s.imgH))
        s.resize.txScale := Min(PinClampScale(f), maxScale)
        PinSetCursorId(PinCursorIdForHandle(handle))
        return
    }
    if s.drag && s.drag.active {
        MouseGetPos &mx, &my
        s.drag.tx := s.drag.wx + (mx - s.drag.mx)
        s.drag.ty := s.drag.wy + (my - s.drag.my)
        ; 立刻落位，不等 PinDragTick：旧实现只记目标、由 10ms 定时器统一应用，
        ; 而 SetTimer 在 Windows 上实际粒度约 15.6ms，加上 DWM 合成一帧，
        ; 等于给「光标→窗口」人为加了 1~2 帧延迟 —— 这就是拖动发黏、不跟手的根因。
        ; WM_MOUSEMOVE 本身会被系统合并（队列里只留最新坐标），逐条即时应用不会堆积。
        PinDragApply(hwnd, s)
        return
    }
    ; 非拖动/缩放状态：命中四角之一给对应斜向缩放光标，**不命中必须复位为箭头**。
    ; SetCursor 设的是「当前光标」，不会自己恢复；旧实现「不命中什么都不做」，
    ; 于是斜箭头会长期残留在窗口中间，用户看到箭头以为还在手柄上，按下去却是拖动整窗
    mx := lParam << 48 >> 48   ; 客户区坐标 x（与 PinLButtonDown 同一取法）
    my := lParam << 32 >> 48   ; 客户区坐标 y
    PinSetCursorId(PinCursorIdForHandle(PinHitCorner(s, mx, my)))
}

; 拖动/缩放合并定时器：10ms 合并应用一次，目标未变化时跳过冗余操作；
; 无活动拖动/缩放时自动停止（避免窗口异常关闭后空转）
PinDragTick() {
    global PinSessions
    ; 自愈：左键已物理弹起却仍标记拖动/缩放中（WM_LBUTTONUP 丢失，如被其他程序抢走或系统卡顿）——
    ; 按「松开」收尾，否则窗口会一直黏着鼠标跟随、10ms 定时器持续空转到会话结束
    if !GetKeyState("LButton", "P") {
        healed := false
        for h, s in PinSessions {
            if (s.drag && s.drag.active) || (s.resize && s.resize.active) {
                PinFinishDrag(h, s)
                healed := true
            }
        }
        if healed {
            SetTimer PinDragTick, 0
            return
        }
    }
    active := false
    for h, s in PinSessions {
        if s.drag && s.drag.active {
            active := true
            PinDragApply(h, s)   ; 正常拖动已在 PinMouseMove 即时应用，这里只兜底补帧
        }
        if s.resize && s.resize.active {
            active := true
            if (s.resize.txScale != s.resize.appliedScale)
                PinApplyResizePreview(s, h, s.resize.txScale)  ; 拖动中走轻量预览，松手才全量精渲
        }
    }
    if !active
        SetTimer PinDragTick, 0  ; 无残留拖动/缩放会话时自停
}

; 缩放系数区间钳制（对齐 Snipaste 范围：1/4x ~ 4x，相对原图）
PinClampScale(x) {
    global PIN_SCALE_MIN, PIN_SCALE_MAX
    return Min(PIN_SCALE_MAX, Max(PIN_SCALE_MIN, x))
}

; 工作区内允许的最大缩放系数：窗口宽、高都不得超过工作区
; 意义：钉屏放大到「比工作区还大」时，角点连手柄会被推出屏幕，用户再也抓不到（只能 Esc 关）
; 纯计算（无副作用），便于单测边界：极小工作区 / 超宽屏放大 / 极端长宽比图片
PinMaxScaleInWork(imgW, imgH, wl, wt, wr, wb) {
    availW := Max(1, wr - wl)   ; 兜底 ≥1px，杜绝除零
    availH := Max(1, wb - wt)
    return Min(availW / Max(1, imgW), availH / Max(1, imgH))
}

; 缩放系数封顶：先按 1/4x~4x 钳制，再按锚点所在工作区封顶（交互路径与提交路径共用同一口径）
; 工作区封顶**优先于**区间下限：图极大时（如 8000px 宽塞进 1920 工作区）宁可小于 1/4x，
; 也不能让角点跑到屏幕外 —— 抓不到手柄等于钉屏只能关掉重来
PinCapScale(imgW, imgH, wl, wt, wr, wb, scale) {
    return Min(PinClampScale(scale), PinMaxScaleInWork(imgW, imgH, wl, wt, wr, wb))
}

; 取本次缩放的工作区：优先用启动缩放时缓存的快照（PinLButtonDown 存入，缩放中不会跨屏），
; 缺该字段的 resize 对象（外部构造）则按锚点现查 WorkAreaAt
PinResizeWorkArea(s, &wl, &wt, &wr, &wb) {
    if s.resize.HasOwnProp("wl") {
        wl := s.resize.wl, wt := s.resize.wt, wr := s.resize.wr, wb := s.resize.wb
        return
    }
    WorkAreaAt(s.resize.anchorX, s.resize.anchorY, &wl, &wt, &wr, &wb)
}

; 由目标系数推导「实际应用的几何量」：工作区封顶 → 取整（再夹一次）→ 左上角锚点 → 位置钳制
; 返回 { scale, w, h, x, y }；精渲与预览两条路径共用，避免两边算出不同的窗口尺寸/位置
; 顺序说明：旧实现先由锚点算出 nx/ny、之后才 WorkAreaAt（等于「先用后取」），
;   现在工作区一律先取，nx/ny 也用同一份工作区，逻辑上自洽
PinResizeGeom(s, scale) {
    PinResizeWorkArea(s, &wl, &wt, &wr, &wb)
    handle := (s.resize.HasOwnProp("handle") && s.resize.handle) ? s.resize.handle : "rb"
    if (handle = "rb") {
        ; 兼容旧口径（右下角手柄 / 历史测试）：按整个工作区封顶，再钳制位置
        scale := PinCapScale(s.imgW, s.imgH, wl, wt, wr, wb, scale)
    } else {
        ; 其余三角：按锚点朝展开方向到工作区边缘的可用空间封顶（对角锚点真正不动）
        availW := InStr(handle, "l") ? s.resize.anchorX - wl : wr - s.resize.anchorX
        availH := InStr(handle, "t") ? s.resize.anchorY - wt : wb - s.resize.anchorY
        maxScale := Min(Max(1, availW) / Max(1, s.imgW), Max(1, availH) / Max(1, s.imgH))
        scale := Min(PinClampScale(scale), maxScale)
    }
    newW := Max(1, Round(s.imgW * scale))
    newH := Max(1, Round(s.imgH * scale))
    ; 取整可能多出 1px（浮点误差），再按工作区夹一次，保证窗口绝不超出工作区
    maxW := Max(1, wr - wl)
    maxH := Max(1, wb - wt)
    if (newW > maxW)
        newW := maxW
    if (newH > maxH)
        newH := maxH
    ; 实际系数以夹取后的整数尺寸为准（会话里 scale 的语义就是 winW/imgW）
    appliedScale := Min(newW / s.imgW, newH / s.imgH)
    ; 对角锚点固定：抓左/上角时窗口向左/上展开，位置由锚点反推（无需 WinGetPos）；
    ; 再钳制在工作区内（左/上边不越界，右/下边由封顶保证不越界）
    nx := InStr(handle, "l") ? s.resize.anchorX - newW : s.resize.anchorX
    ny := InStr(handle, "t") ? s.resize.anchorY - newH : s.resize.anchorY
    nx := Min(Max(nx, wl), Max(wl, wr - newW))
    ny := Min(Max(ny, wt), Max(wt, wb - newH))
    return { scale: appliedScale, w: newW, h: newH, x: nx, y: ny }
}

; 应用缩放：以被抓角的对角为锚点等比缩放并更新窗口尺寸/位置/边框
; 1) 新尺寸 = 原图尺寸 × 系数（保持宽高比，且不超过工作区）；新位置由固定对角锚点推导并钳制在工作区
; 2) 重绘显示位图：缩放源（原图或编辑器合成图）等比缩放，替换旧工作位图并释放（右下角不再画斜线）
; 已知待验证项（DPI 上下文）：本函数由拖动定时器/消息线程调用，运行在进程默认 DPI 上下文；
;   而钉屏窗口是在截图线程临时切到 PMv2（SetThreadDpiAwarenessContext(-3)）时按物理像素建立的。
;   单显示器/100% 缩放下两者一致（当前实机表现正常）；多显示器 + 高缩放（如 150%）时
;   工作区/鼠标坐标可能被系统虚拟化而与本窗口坐标系不一致 → 需实机验证后再统一上下文，
;   未经实机确认不贸然改动坐标口径（改错会让本来正常的移动/缩放出现偏移）
PinApplyResize(s, hwnd, scale) {
    ; 几何推导（内含 1/4x~4x 钳制 + 工作区封顶 + 位置钳制）。交互路径已封顶，此处兜底防御
    geo := PinResizeGeom(s, scale)
    ; 封顶后的系数回写 txScale：否则松手（PinFinishDrag）会拿未封顶的值再提交一次，
    ; 窗口又被打回「比工作区还大、角点跑到屏幕外」
    s.resize.txScale := geo.scale
    ; 重绘显示位图（仅缩放源画面；图钉徽章是独立窗口，不画进位图）
    pNew := Gdip_CreateBitmap(geo.w, geo.h)
    G := Gdip_GraphicsFromImage(pNew)
    Gdip_SetSmoothingMode(G, 4)
    Gdip_DrawImage(G, s.src, 0, 0, geo.w, geo.h, 0, 0, s.imgW, s.imgH)
    Gdip_DeleteGraphics(G)
    ; 更新会话状态与窗口（尺寸由 UpdateLayeredWindow 设置，位置用 SetWindowPos 移动）
    old := s.work
    s.work := pNew
    s.winW := geo.w
    s.winH := geo.h
    s.hit := PinHitSize(s.handle, geo.w, geo.h)   ; 命中区随窗口尺寸重算（短边上限也跟着变）
    s.scale := geo.scale
    _PinUpdateLayer(hwnd, pNew)
    PinMoveWindow(hwnd, geo.x, geo.y)
    BorderStripsMove(s.borders, geo.x, geo.y, geo.w, geo.h)
    PinBadgePlace(s, geo.x, geo.y, geo.w, geo.h)  ; 图钉徽章跟随右上角
    if old
        Gdip_DisposeImage(old)
    s.resize.appliedScale := geo.scale
}

; 缩放预览（拖动中）：轻量重渲染，保证拖动手感流畅（参考 ShareX 钉屏思路：拖动按需轻量渲染、松手才精渲）
; 与 PinApplyResize（全量精渲）的区别：
;   1) 采样源用「当前工作位图 s.work」（显示分辨率）而非原图 s.src —— 源更小，重采样开销大幅降低
;   2) 插值/平滑降级（NearestNeighbor + HighSpeed）—— 预览期画面略糊可接受，
;      鼠标松开由 PinLButtonUp 触发 PinApplyResize 从 src 全量精渲覆盖，清晰度最终到位
; 位置/尺寸/边框更新逻辑与 PinApplyResize 一致（同一份 PinResizeGeom：对角锚点 + 工作区封顶 + 边框跟随）
PinApplyResizePreview(s, hwnd, scale) {
    ; 几何推导（封顶口径与精渲完全一致，否则松手提交时窗口会「跳一下」）
    geo := PinResizeGeom(s, scale)
    s.resize.txScale := geo.scale   ; 回写封顶后的系数，避免定时器每拍重复预览同一结果
    ; 轻量重绘：从当前工作位图快速拉伸（低质量插值）
    pNew := Gdip_CreateBitmap(geo.w, geo.h)
    G := Gdip_GraphicsFromImage(pNew)
    Gdip_SetSmoothingMode(G, 1)      ; HighSpeed：预览期低质量
    Gdip_SetInterpolationMode(G, 5)  ; NearestNeighbor：最快（大图时性能关键）
    Gdip_DrawImage(G, s.work, 0, 0, geo.w, geo.h, 0, 0, s.winW, s.winH)
    Gdip_DeleteGraphics(G)
    ; 更新会话状态与窗口（复用全量路径的层更新/移动/边框逻辑）
    old := s.work
    s.work := pNew
    s.winW := geo.w
    s.winH := geo.h
    s.hit := PinHitSize(s.handle, geo.w, geo.h)   ; 命中区随窗口尺寸重算
    _PinUpdateLayer(hwnd, pNew)
    PinMoveWindow(hwnd, geo.x, geo.y)
    BorderStripsMove(s.borders, geo.x, geo.y, geo.w, geo.h)
    PinBadgePlace(s, geo.x, geo.y, geo.w, geo.h)  ; 图钉徽章跟随右上角
    if old
        Gdip_DisposeImage(old)
    s.resize.appliedScale := geo.scale
    s.resize.previewed := true  ; 标记已预览，松手必须全量提交
}

; 左键松开：结束拖动/缩放，应用最后一帧（避免松开瞬间的滞后）
PinLButtonUp(wParam, lParam, msg, hwnd) {
    global PinSessions
    s := PinSessions.Get(hwnd, 0)
    if !s
        return
    PinFinishDrag(hwnd, s)
}

; 拖动落位：把当前目标位置应用到主窗口与 4 条边框（同一帧一起动），并记下已应用坐标
; 供两处调用：PinMouseMove（即时跟手）与 PinDragTick / PinFinishDrag（兜底补最后一帧）
PinDragApply(hwnd, s) {
    if !(s.drag && s.drag.active)
        return
    if (s.drag.tx = s.drag.lastX && s.drag.ty = s.drag.lastY)
        return   ; 目标没变：跳过冗余的 5 个窗口移动
    PinMoveWindow(hwnd, s.drag.tx, s.drag.ty)
    if IsObject(s.borders) && s.borders.Length >= 4   ; 测试夹具可能注册空 borders（只测光标），跳过
        BorderStripsMove(s.borders, s.drag.tx, s.drag.ty, s.winW, s.winH)  ; 边框跟随窗口（同一套天蓝框）
    PinBadgePlace(s, s.drag.tx, s.drag.ty, s.winW, s.winH)  ; 右上角图钉徽章跟随窗口
    s.drag.lastX := s.drag.tx
    s.drag.lastY := s.drag.ty
}

; 结束拖动/缩放：释放捕获并应用最后一帧（左键松开与「丢失松开消息」的自愈共用一套收尾）
PinFinishDrag(hwnd, s) {
    DllCall("ReleaseCapture")
    if s.drag && s.drag.active {
        PinDragApply(hwnd, s)
        s.drag.active := false
    }
    if s.resize && s.resize.active {
        s.resize.active := false
        ; 松手：发生过预览（或目标系数仍有变化）即从 src 全量精渲提交，清晰度到位
        if s.resize.previewed || (s.resize.txScale != s.resize.appliedScale)
            PinApplyResize(s, hwnd, s.resize.txScale)  ; 全量精渲提交
        s.resize.previewed := false
    }
}

; 右键：关闭单个钉屏窗口
; WinClose 包 try：窗口可能在收到消息与关窗之间销毁（AHK v2 对已销毁窗口抛 TargetError），
; 该回调是热键/消息入口，异常会被全局兜底吞掉但中断本次处理
PinRButtonDown(wParam, lParam, msg, hwnd) {
    global PinSessions
    if PinSessions.Has(hwnd)
        try WinClose("ahk_id " hwnd)
}

; Esc：从最顶层的钉屏开始，逐个关闭（按一次只退出一个）
; 「最顶层」按系统 Z 序取（GetTopWindow → GW_HWNDNEXT 自上而下找第一个在册会话）：
; 钉屏都是 AlwaysOnTop，Z 序最靠前的就是用户视觉上压在其它钉屏之上的那一张。
; 不按创建顺序或 Map 遍历顺序挑 —— 用户把某张拖到/点到前面后，先关的必须是眼前这张。
PinEscClose(*) {
    h := PinTopSessionHwnd()
    if h && WinExist("ahk_id " h)
        try WinClose("ahk_id " h)   ; 关窗与存在性检查之间销毁（TargetError）不应中断 Esc 流程
}

; Z 序最顶端（用户看到的最上面）的钉屏会话 hwnd；无钉屏返回 0
PinTopSessionHwnd() {
    global PinSessions
    if (PinSessions.Count = 0)
        return 0
    h := DllCall("GetTopWindow", "Ptr", 0, "Ptr")
    while h {
        if PinSessions.Has(h)
            return h
        h := DllCall("GetWindow", "Ptr", h, "UInt", 2, "Ptr")   ; GW_HWNDNEXT：下一个（更低层）窗口
    }
    ; 兜底：Z 序里没找到（例如会话建了但窗口尚未进入 Z 序）仍关一个，保证 Esc 不失效
    for h in PinSessions
        return h
    return 0
}

; 关闭全部钉屏（测试/收尾清理用；Esc 走上面的 PinEscClose 逐个关闭）
; 先收集句柄列表再逐个关闭：WinClose 同步触发会话删除（PinRemove），
; 避免遍历 PinSessions 时修改 Map 导致漏关
; 注：列表可能残留已销毁窗口，关窗前须先确认存在，否则 WinClose 会一直等待
PinCloseAll(*) {
    global PinSessions
    list := []
    for h in PinSessions
        list.Push(h)
    for h in list {
        ; 每个窗口独立 try：某个窗口在存在性检查与关窗之间销毁（TargetError）
        ; 不应中断「关闭全部钉屏」的循环，否则会漏关其余钉屏
        if WinExist("ahk_id " h)
            try WinClose("ahk_id " h)
    }
}

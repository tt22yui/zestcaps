; ==================================================================
; 启动器 —— 一个输入框 + 一个结果列表 + 底部状态行
; 交互：热键开关；输入即过滤；↑↓ 选择、Enter 运行、Esc / 失焦 / 空闲自动关闭
; 热键由 src\Hotkeys\Hotkeys.ahk 统一注册（默认 Ctrl+Shift+Space，设置窗口可改；
; 设置页「启用应用启动器」关闭时不注册）
; 能力：
;   - 索引：开始菜单 .lnk + config.ini [LauncherApps] 手写项 + AppsFolder 应用（UWP）
;   - 中文名支持拼音：全拼（weixin → 微信）与首字母（wx → 微信），纯英文名行为不变
;   - 空查询显示「最近使用」（frecency，见 Usage.ahk）；有查询时基础分 + 使用加权
;   - 文件搜索：输入以 ' 开头（或空输入时按空格）进入文件模式，搜文件名并给完整路径；
;     Everything 可用时优先并合并、不可用时用内置索引（见 FileIndex.ahk / FileSearch.ahk）
;   - 每项带应用图标（Image List；.lnk 直接取不到时解析 TargetPath 再取，失败只是没图标）
;   - 跟随系统深浅色：窗口底色 + ListView 三色 + 输入框（WM_CTLCOLOREDIT 自绘底色）
;   - 底部状态行：左侧「来源 · 路径」（按像素截断），右侧固定操作提示
; 仍未做（属下一阶段）：动作面板、打开即切英文输入法
; 依赖：Config.ahk（CONFIG_FILE）、DebugLog.ahk、Pinyin.ahk（拼音表与派生）、
;       PinyinData.ahk（拼音数据）、Match.ahk、Index.ahk、Usage.ahk、
;       FileIndex.ahk（内置文件索引）、FileSearch.ahk（Everything + 结果合并）、
;       Common\Theme.ahk（深浅色判定与调色板）、
;       Common\Monitor.ahk（按光标所在显示器工作区落位）、Common\UiKit.ahk（取光标）
; ==================================================================

#Include "..\Common\Theme.ahk"
#Include "..\Common\Monitor.ahk"
#Include "..\Common\UiKit.ahk"
#Include "Layout.ahk"      ; 几何纯函数（绘制与命中测试共用）
#Include "Paint.ahk"       ; Gdip 绘制层（可在离屏位图上跑）
#Include "Pinyin.ahk"      ; 必须先于 PinyinData.ahk：数据文件用顶层调用往它里面追加音节
#Include "PinyinData.ahk"
#Include "Match.ahk"
#Include "Index.ahk"
#Include "Usage.ahk"
#Include "FileIndex.ahk"   ; 内置文件索引（依赖 Match.ahk 的 LauncherInitials）
#Include "FileSearch.ahk"  ; Everything 探测/查询 + 两路结果合并（依赖 FileIndex.ahk 的打分）

; ----- 窗口与文案（几何常量在 Layout.ahk；这里只留输入框与文案）-----
LAUNCHER_IDLE_MS   := 15000   ; 无任何交互多久自动关闭（防「浮窗没拿到键、Esc 也进不来」）
LAUNCHER_FONT      := "Microsoft YaHei UI"
LAUNCHER_FONT_PT   := 11      ; 输入框字号（≈15px，与绘制层的标题 13.5px 拉开层次）
LAUNCHER_EDIT_X    := 44      ; 输入框左边（图标 18+16 之后）
LAUNCHER_EDIT_Y    := 15
LAUNCHER_EDIT_W    := 486
LAUNCHER_EDIT_H    := 22
LAUNCHER_ICON_LARGE := 22     ; IL_Create 第二个参数（本模块只用一套图标，取同值）
LAUNCHER_ICON_SIZE  := 22     ; 图标逻辑边长（Layout 也用它算行内矩形，两者必须一致）
LAUNCHER_HINT_TEXT  := "↑↓ 选择 · ↵ 运行 · esc 关闭"
LAUNCHER_EMPTY_TEXT := "没有匹配项"                                      ; 查询非空但没匹配
LAUNCHER_IDLE_TEXT  := "输入应用名开始搜索，用过的应用会出现在这里"      ; 查询为空且暂无最近使用
; 文件模式文案
LAUNCHER_FILE_HINT_TEXT     := "↑↓ 选择 · ↵ 打开 · esc 文件模式"
LAUNCHER_FILE_GUIDE_TEXT    := "文件搜索：有 Everything 搜全盘，否则桌面/开始菜单"
LAUNCHER_FILE_SCANNING_TEXT := "正在建立文件索引…"
LAUNCHER_FILE_SEARCHING_TEXT := "正在搜索…"   ; Everything 异步查询在途（通常几十毫秒）

; 消息常量（避免正文里出现魔数）
WM_CTLCOLOREDIT    := 0x0133
WM_GETFONT         := 0x0031
WM_KEYDOWN         := 0x0100
WM_CHAR            := 0x0102
WM_ACTIVATE        := 0x0006
WM_MOUSEMOVE       := 0x0200
WM_LBUTTONDOWN     := 0x0201
WM_MOUSELEAVE      := 0x02A3
WM_ERASEBKGND      := 0x0014
VK_BACK            := 0x08
VK_RETURN          := 0x0D
VK_ESCAPE          := 0x1B
VK_UP              := 0x26
VK_DOWN            := 0x28
VK_SPACE           := 0x20

; ----- 会话状态（初始化必须早于任何顶层调用，见 lessons-learned「全局初始化顺序」）-----
LauncherGui      := 0     ; 浮窗 Gui 对象（0 = 未打开）
LauncherEdit     := 0     ; 查询输入框（原生 Edit：IME 与光标必须靠它）
LauncherCanvas   := 0     ; 画布控件（Picture，SS_BITMAP：整窗自绘内容由它承载）
LauncherCanvasBitmap := 0 ; Gdip 位图（与画布同尺寸，物理像素）
LauncherCanvasHbm := 0    ; 最近一次交给画布的 HBITMAP（换新后删旧的）
LauncherScale    := 1     ; 本次会话的 DPI 缩放（A_ScreenDPI/96）
LauncherView     := Map() ; 当前视图模型（绘制与测试共用，见 LauncherBuildView）
LauncherHover    := 0     ; 悬停行（1 起；0 = 无）
LauncherStatusLeftText  := ""  ; 状态栏左侧正文（纯文本，测试断言用）
LauncherStatusRightText := ""  ; 状态栏右侧提示（纯文本，测试断言用）
LauncherItems    := []    ; 索引（首次打开时建；UWP 后台刷新成功后重建）
LauncherResults  := []    ; 当前匹配结果
LauncherSel      := 0     ; 当前选中行（1 起；0 = 无）
LauncherIdle     := 0     ; 最后一次交互的时刻（A_TickCount）
LauncherIcons    := 0     ; 图标列表（进程内复用；索引重建不重建它，图标序号才稳定）
LauncherIconCache := Map()  ; 图标缓存：path（小写）→ 图标序号（0 = 无图标）
LauncherShell    := 0     ; WScript.Shell（解析 .lnk 用，惰性创建）
LauncherPal      := Map() ; 本次打开时的调色板快照
LauncherEditBrush := 0    ; 输入框底色画刷（WM_CTLCOLOREDIT 返回它；关窗 DeleteObject）
LauncherEditBk   := 0     ; 输入框背景色（COLORREF）
LauncherEditFg   := 0     ; 输入框文字色（COLORREF）
LauncherBuilt    := false ; 控件是否已建好（窗口对象存在 ≠ 可以绘制，见 lessons 的 ClipBuilt 条）
LauncherFileModeFlag := false  ; 空查询按空格进入文件模式（没有 ' 前缀时靠它记住状态）
LauncherFileActive   := false  ; 本次刷新是否处于文件模式（渲染与状态行用）
LauncherFileQuery    := ""     ; 本次文件查询文本（状态行「查询为空」判定用）

; UWP 清单刷新完成后的回调：常驻挂上（不随开关窗增删）。
; 关键点：刷新是异步的，可能在窗口已关闭后才完成；那时也必须重建索引，
; 否则新缓存要等到下次重启才生效。
LauncherUwpDoneCallback := LauncherOnUwpRefreshed
; Everything 异步查询完成后的回调：结果到了就重刷列表（文件列表会多出 +5 的加速命中）
LauncherEverythingDoneCallback := LauncherOnEverythingDone

; 热键回调（注册在 src\Hotkeys\Hotkeys.ahk）：已开则关，未开则开
LauncherToggle() {
    global LauncherGui
    if LauncherGui
        LauncherClose()
    else
        LauncherOpen()
}

; ------------------------------------------------------------------
; 打开 / 关闭
; ------------------------------------------------------------------
LauncherOpen() {
    global LauncherGui, LauncherEdit, LauncherCanvas, LauncherCanvasBitmap, LauncherCanvasHbm
    global LauncherItems, LauncherSel, LauncherPal, LauncherIcons, LauncherIconCache
    global LauncherUsage, LauncherScale, LauncherBuilt, LauncherHover, LauncherView
    global LauncherFileModeFlag, LauncherFileActive, LauncherFileQuery, FileSearchEnabled
    global LAUNCHER_FONT, LAUNCHER_FONT_PT, LAUNCHER_EDIT_X, LAUNCHER_EDIT_Y
    global LAUNCHER_EDIT_W, LAUNCHER_EDIT_H
    global WM_KEYDOWN, WM_CHAR, WM_ACTIVATE, WM_CTLCOLOREDIT
    global WM_MOUSEMOVE, WM_LBUTTONDOWN, WM_MOUSELEAVE, WM_ERASEBKGND
    if LauncherGui
        return
    ; 最近使用：每次打开读一次盘（后续按键只查内存快照，不重复读文件）
    LauncherUsage := LauncherUsageLoad()
    ; 文件搜索状态复位：每次打开都从普通搜索开始；命中缩小状态一并清掉
    LauncherFileModeFlag := false
    LauncherFileActive := false
    LauncherFileQuery := ""
    ; 命中缩小状态一并清掉（FileSearch.ahk 与文件索引总是一起加载，这里仍用 try 兜一层）
    try LauncherFileSearchReset()
    ; 文件索引缓存惰性读一次：先有旧缓存，用户第一次按 ' 就能搜到东西；
    ; 缓存缺失/过期时由 FileIndex 的延迟定时器在后台重建（不占打开耗时）
    if FileSearchEnabled
        LauncherFileIndexEnsureLoaded()
    ; 索引惰性构建：放在首次打开，不占启动耗时（失败也要开窗，只是搜不到东西）
    if !LauncherItems.Length {
        started := A_TickCount
        try LauncherItems := LauncherBuildIndex()
        catch as err
            DebugLog("启动器: 建索引失败 - " err.Message)
        DebugLog("启动器: 索引 " LauncherItems.Length " 项，耗时 " (A_TickCount - started) " ms")
    }
    LauncherIconsEnsure()
    ; UWP 清单缺失/过期时后台刷新；本轮成功后会回调重建索引并刷新列表
    LauncherUwpRefreshEnsure()

    pal := ThemeClipPal()
    LauncherPal := pal
    LauncherScale := A_ScreenDPI / 96
    LauncherHover := 0
    LauncherBuilt := false

    g := Gui("+AlwaysOnTop -Caption +ToolWindow")
    g.BackColor := pal["bg"]
    g.MarginX := 0
    g.MarginY := 0
    g.SetFont("s" LAUNCHER_FONT_PT " c" pal["text"], LAUNCHER_FONT)
    g.OnEvent("Escape", (*) => LauncherClose())
    LauncherGui := g

    ; 画布先建：AHK v2 里**后建的控件在上层**，所以输入框必须后建才压得住画布
    LauncherCanvas := g.Add("Picture", "x0 y0 w" LAUNCHER_W " h" LAUNCHER_H, "")
    LauncherCanvasBitmap := LauncherCanvasCreate()
    if !LauncherCanvasBitmap
        DebugLog("启动器: 创建画布位图失败（会退化为纯色窗口）")

    ; 输入框：去掉 3D 边框与滚动条，底色由 WM_CTLCOLOREDIT 交给主题色
    LauncherEdit := g.Add("Edit", "x" LAUNCHER_EDIT_X " y" LAUNCHER_EDIT_Y
        . " w" LAUNCHER_EDIT_W " h" LAUNCHER_EDIT_H " -E0x200 -VScroll", "")
    try {
        ; EM_SETMARGINS(0xD3)：左右内边距归零，文字起点才与绘制层的布局对齐
        DllCall("SendMessage", "ptr", LauncherEdit.Hwnd, "uint", 0xD3, "ptr", 3, "ptr", 0)
    } catch as err {
        DebugLog("启动器: 设置输入框内边距失败 - " err.Message)
    }

    ; 输入变化即重排（程序设值不触发 Change，见 lessons-learned）
    LauncherEdit.OnEvent("Change", (*) => LauncherRefresh())

    LauncherPlace(&x, &y)
    g.Show("x" x " y" y " w" LAUNCHER_W " h" LAUNCHER_H)
    LauncherBuilt := true
    ; 首帧之前先把中日韩回退字体加载出来（否则开机后第一次绘制中文会卡几百毫秒、结果行空白）
    LauncherPaintWarmUp()
    LauncherApplyChrome()
    LauncherApplyTheme()
    LauncherEdit.Focus()

    ; 消息钩子在 Show 之后注册，并成对注销（见 LauncherClose）
    OnMessage(WM_KEYDOWN, LauncherOnKey)          ; ↑↓ / Enter / Esc / Backspace
    OnMessage(WM_CHAR, LauncherOnChar)            ; 空输入时按空格进入文件模式（吞掉这次空格）
    OnMessage(WM_ACTIVATE, LauncherOnActivate)    ; 失焦即关
    OnMessage(WM_CTLCOLOREDIT, LauncherOnCtlColor) ; 输入框底色（父窗口收，按 lParam 过滤）
    OnMessage(WM_MOUSEMOVE, LauncherOnMouseMove)   ; 悬停高亮
    OnMessage(WM_LBUTTONDOWN, LauncherOnMouseDown) ; 点行即运行
    OnMessage(WM_MOUSELEAVE, LauncherOnMouseLeave) ; 移出窗口清除悬停
    OnMessage(WM_ERASEBKGND, LauncherOnEraseBkgnd) ; 不再擦背景（自绘整窗，擦了会闪）
    LauncherSel := 0
    LauncherIdleTouch()
    SetTimer(LauncherIdleCheck, 1000)
    LauncherRefresh()
    ; 索引可能是上次打开时建的，而刚装的软件会在开始菜单新增 .lnk：
    ; 开窗后立刻检查一次，过期就重建并刷新列表（不阻塞首屏，重建约 60ms）
    SetTimer(LauncherIndexDeferredRefresh, -1)
}

; 开窗后的后台索引刷新（仅当开始菜单变过、或距上次构建超过 TTL）
LauncherIndexDeferredRefresh() {
    global LauncherGui, LauncherIndexAutoRefresh
    if !LauncherIndexAutoRefresh || !LauncherGui
        return
    if LauncherIndexMaybeRefresh()
        LauncherRefresh()
}

LauncherClose() {
    global LauncherGui, LauncherEdit, LauncherCanvas, LauncherCanvasBitmap, LauncherCanvasHbm
    global LauncherResults, LauncherSel, LauncherIdle, LauncherEditBrush, LauncherEditBk
    global LauncherEditFg, LauncherBuilt, LauncherHover, LauncherView
    global LauncherStatusLeftText, LauncherStatusRightText
    global LauncherFileModeFlag, LauncherFileActive, LauncherFileQuery
    global WM_KEYDOWN, WM_CHAR, WM_ACTIVATE, WM_CTLCOLOREDIT
    global WM_MOUSEMOVE, WM_LBUTTONDOWN, WM_MOUSELEAVE, WM_ERASEBKGND
    if !LauncherGui
        return
    SetTimer(LauncherIdleCheck, 0)
    ; 先注销再销毁，避免销毁过程中的消息回调摸到已失效的会话状态
    OnMessage(WM_KEYDOWN, LauncherOnKey, 0)
    OnMessage(WM_CHAR, LauncherOnChar, 0)
    OnMessage(WM_ACTIVATE, LauncherOnActivate, 0)
    OnMessage(WM_CTLCOLOREDIT, LauncherOnCtlColor, 0)
    OnMessage(WM_MOUSEMOVE, LauncherOnMouseMove, 0)
    OnMessage(WM_LBUTTONDOWN, LauncherOnMouseDown, 0)
    OnMessage(WM_MOUSELEAVE, LauncherOnMouseLeave, 0)
    OnMessage(WM_ERASEBKGND, LauncherOnEraseBkgnd, 0)
    LauncherBuilt := false
    ; 画刷是本会话创建的 GDI 对象，关窗必须释放（否则每次打开泄漏一个）
    if LauncherEditBrush {
        try DllCall("gdi32\DeleteObject", "ptr", LauncherEditBrush)
        LauncherEditBrush := 0
    }
    LauncherEditBk := 0
    LauncherEditFg := 0
    try LauncherGui.Destroy()
    LauncherGui := 0
    LauncherEdit := 0
    LauncherCanvas := 0
    LauncherCanvasRelease()
    LauncherPaintRelease()
    LauncherResults := []
    LauncherSel := 0
    LauncherIdle := 0
    LauncherHover := 0
    LauncherView := Map()
    LauncherStatusLeftText := ""
    LauncherStatusRightText := ""
    ; 文件模式状态与「命中缩小」都随会话结束清掉，下次打开从普通搜索开始
    LauncherFileModeFlag := false
    LauncherFileActive := false
    LauncherFileQuery := ""
    ; 命中缩小状态一并清掉（FileSearch.ahk 与文件索引总是一起加载，这里仍用 try 兜一层）
    try LauncherFileSearchReset()
}

; 落位：光标所在显示器工作区的水平居中、垂直约 18% 处（Alfred / Spotlight 的习惯位置）
; ⚠️ 工作区来自 MonitorGetWorkArea，是物理像素；Gui.Show 的坐标是逻辑像素，
;    未加 -DPIScale 时必须先除以 A_ScreenDPI/96（见 lessons-learned 的浮窗偏移条目）
LauncherPlace(&x, &y) {
    global LAUNCHER_W
    scale := A_ScreenDPI / 96
    cx := 0, cy := 0
    CursorPos(&cx, &cy)
    WorkAreaAt(cx, cy, &wl, &wt, &wr, &wb)
    x := Round(((wl + wr) / 2) / scale - LAUNCHER_W / 2)
    y := Round(wt / scale + (wb - wt) * 0.18 / scale)
}

; ------------------------------------------------------------------
; 主题：窗口底色 / ListView 三色 / 输入框自绘底色
; ------------------------------------------------------------------

; 6 位十六进制 RGB → COLORREF（0x00BBGGRR）
LauncherColorRef(hex) {
    if (StrLen(hex) != 6)
        return 0
    r := Integer("0x" SubStr(hex, 1, 2))
    g := Integer("0x" SubStr(hex, 3, 2))
    b := Integer("0x" SubStr(hex, 5, 2))
    return (b << 16) | (g << 8) | r
}

; 按当前主题上色。必须在 Show 之后调用（输入框句柄此时才存在）。
; 说明：
;   - 列表与状态栏都是 Gdip 自绘，颜色只来自 LauncherPal，这里不需要碰它们；
;   - 输入框是原生 Edit：底色靠父窗口的 WM_CTLCOLOREDIT 交给主题色（见 LauncherOnCtlColor），
;     画刷每次换主题重建、关窗释放 —— 否则「深色窗口配白输入框」。
LauncherApplyTheme() {
    global LauncherGui, LauncherPal, LauncherEditBrush, LauncherEditBk, LauncherEditFg
    if !LauncherGui
        return
    pal := LauncherPal
    LauncherGui.BackColor := pal["surface"]

    ; 输入框文字 = 主文字、底色 = 卡片表面（与绘制层窗口底同色，看不出接缝）
    LauncherEditBk := LauncherColorRef(pal["surface"])
    LauncherEditFg := LauncherColorRef(pal["text"])
    if LauncherEditBrush {
        try DllCall("gdi32\DeleteObject", "ptr", LauncherEditBrush)
        LauncherEditBrush := 0
    }
    try LauncherEditBrush := DllCall("gdi32\CreateSolidBrush", "uint", LauncherEditBk, "ptr")
    ; 立刻重画整窗，否则要先输入一个字才看到新配色
    LauncherPaintFrame()
}

; 圆角窗口：两条路，按系统能不能用决定走哪条。
;   1) Win11（22000+）：DWM 的 DWMWA_WINDOW_CORNER_PREFERENCE(=33) = DWMWCP_ROUND(=2)，
;      由 DWM 做抗锯齿，边缘最平滑；
;   2) Win10：没有上面那个属性（调用返回失败），改用窗口区域裁剪
;      （CreateRoundRectRgn + SetWindowRgn）。代价是边缘按整像素阶梯、没有抗锯齿，
;      所以绘制层还会在最外圈补一道同半径的描边把边缘压住（见 Paint.ahk）。
;   ⚠️ 区域坐标是**物理像素**，且必须用窗口真实尺寸（GetWindowRect），别拿逻辑尺寸乘缩放凑。
LauncherApplyChrome() {
    global LauncherGui, LauncherScale, LAUNCHER_CORNER_RADIUS
    if !LauncherGui
        return
    ; --- 优先 Win11 的 DWM 圆角 ---
    pref := Buffer(4, 0)
    NumPut("int", 2, pref, 0)          ; DWMWCP_ROUND
    if LauncherDwmRound(LauncherGui.Hwnd, pref)
        return
    ; --- Win10：区域裁剪 ---
    rect := Buffer(16, 0)
    DllCall("GetWindowRect", "ptr", LauncherGui.Hwnd, "ptr", rect)
    w := NumGet(rect, 8, "int") - NumGet(rect, 0, "int")
    h := NumGet(rect, 12, "int") - NumGet(rect, 4, "int")
    if (w <= 0 || h <= 0)
        return
    r := Max(2, Round(LAUNCHER_CORNER_RADIUS * LauncherScale))
    ; +1：CreateRoundRectRgn 的右/下边界是开区间，不加就会少一像素边
    hRgn := DllCall("gdi32\CreateRoundRectRgn", "int", 0, "int", 0
        , "int", w + 1, "int", h + 1, "int", r * 2, "int", r * 2, "ptr")
    if !hRgn
        return
    ; bRedraw=1：立刻重绘；成功后该区域归系统所有，不要再 DeleteObject
    if !DllCall("user32\SetWindowRgn", "ptr", LauncherGui.Hwnd, "ptr", hRgn, "int", 1)
        DllCall("gdi32\DeleteObject", "ptr", hRgn)
}

; 试一次 DWM 圆角，成功返回 true（Win11 才可能成功）
LauncherDwmRound(hwnd, pref) {
    try {
        hr := DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd
            , "int", 33, "ptr", pref.Ptr, "int", 4, "int")
        return (hr = 0)
    } catch {
        return false
    }
}

; ------------------------------------------------------------------
; 画布：Gdip 位图 → HBITMAP → Picture 控件
;   为什么不用 ListView：行高、选中色、两行文本都改不动（原生控件按系统主题画）。
;   为什么不用窗口 WM_PAINT：AHK 的 Gui 自己在 wndproc 里画背景，抢不过它反而更脆。
; ------------------------------------------------------------------
LauncherCanvasCreate() {
    global LauncherScale, LAUNCHER_W, LAUNCHER_H
    LauncherPaintEnsure()      ; GDI+ 必须先启动：否则 Gdip_CreateBitmap 静默返回 0，整窗空白
    pw := Round(LAUNCHER_W * LauncherScale)
    ph := Round(LAUNCHER_H * LauncherScale)
    bitmap := 0
    try bitmap := Gdip_CreateBitmap(pw, ph, 0x26200A)   ; PixelFormat32bppARGB
    catch as err {
        DebugLog("启动器: 建画布位图失败 - " err.Message)
        bitmap := 0
    }
    return bitmap
}

; 释放画布位图与最近一次交给控件的 HBITMAP（调用前窗口必须已销毁）
LauncherCanvasRelease() {
    global LauncherCanvasBitmap, LauncherCanvasHbm
    if LauncherCanvasBitmap {
        try Gdip_DisposeImage(LauncherCanvasBitmap)
        LauncherCanvasBitmap := 0
    }
    if LauncherCanvasHbm {
        try DllCall("gdi32\DeleteObject", "ptr", LauncherCanvasHbm)
        LauncherCanvasHbm := 0
    }
}

; 把当前 LauncherView 画到画布上。
; 每帧换一张 HBITMAP 交给 Picture 控件（Gdip_CreateHBITMAPFromBitmap 负责正确的格式转换），
; 比「共享 DIB 像素」稳：后者要自己处理 top-down 与 alpha 预乘，出错就是整块花屏。
; ⚠️ 整段用 Critical("On") 包住 —— 参考 ALTRun 的实测（GPL-3.0，只借思路）：
;    单帧绘制一旦超过 ~15ms（首次加载字体、机器忙），AHK 会放定时器插进来；插进来的
;    重绘请求在「正在绘制」时不会重入、只会留下一个待处理的重绘，于是 WM_PAINT 反复来，
;    表现为「结果行空白 + 定时器/热键全不响应，但窗口不算未响应」。不可中断时定时器会自动排队。
LauncherPaintFrame() {
    global LauncherCanvas, LauncherCanvasBitmap, LauncherCanvasHbm, LauncherView
    global LauncherPal, LauncherScale, LauncherIcons, LauncherBuilt
    if !LauncherBuilt || !IsObject(LauncherCanvas) || !LauncherCanvasBitmap
        return
    if !LauncherView.Count
        return
    Critical("On")
    try {
        g := Gdip_GraphicsFromImage(LauncherCanvasBitmap)
        if !g
            return
        try LauncherPaint(g, LauncherScale, LauncherView, LauncherPal, LauncherLayout(), LauncherIcons)
        Gdip_DeleteGraphics(g)
        hbm := Gdip_CreateHBITMAPFromBitmap(LauncherCanvasBitmap)
        if !hbm
            return
        old := LauncherCanvasHbm
        LauncherCanvasHbm := hbm
        try LauncherCanvas.Value := "HBITMAP:*" hbm
        if old
            try DllCall("gdi32\DeleteObject", "ptr", old)
    } finally {
        Critical("Off")
    }
}

; WM_CTLCOLOREDIT：父窗口在画子控件前问「用什么刷子」。返回 0 / 空串 = 不接管。
; ⚠️ OnMessage 是本线程全局的：必须按「目标窗口 + lParam 指向的控件」双重过滤，
;    否则设置窗口 / 截图工具栏里的输入框也会被套上启动器的颜色。
LauncherOnCtlColor(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherEdit, LauncherEditBrush, LauncherEditBk, LauncherEditFg
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    if !LauncherEdit || lParam != LauncherEdit.Hwnd
        return ""
    if !LauncherEditBrush
        return ""
    try {
        DllCall("gdi32\SetTextColor", "ptr", wParam, "uint", LauncherEditFg)
        DllCall("gdi32\SetBkColor", "ptr", wParam, "uint", LauncherEditBk)
    }
    return LauncherEditBrush
}

; ------------------------------------------------------------------
; 图标
; ------------------------------------------------------------------

; 惰性创建图标列表（进程内只建一次：图标序号绑定在这个列表上，重建会让缓存失效）
; ⚠️ IL_Create 的签名是 (InitialCount, GrowCount, LargeImageList)：**前两个是容量，第三个才决定尺寸**。
;    本机实测（125%）：
;      IL_Create(16, 16)     → 20×20（小图标 = SM_CXSMICON 16×1.25）
;      IL_Create(16, 16, 1)  → 40×40（大图标 = SM_CXICON 32×1.25）
;    这里必须用**大图标那套**：行内按 22 逻辑像素（≈28 物理）绘制，源图 40 是缩小、清晰；
;    拿 20 的小图标放大 1.4 倍会糊成一片。
LauncherIconsEnsure() {
    global LauncherIcons, LAUNCHER_ICON_SIZE, LAUNCHER_ICON_LARGE
    if LauncherIcons
        return LauncherIcons
    ; ⚠️ catch 必须成块：写成「catch as err」+ 两行无花括号的语句时，第二行会脱离 catch
    ;    变成无条件执行，于是 `err` 在没抛异常时是未赋值局部变量，
    ;    读 err.Message 直接抛「This local variable has not been assigned a value」
    try {
        LauncherIcons := IL_Create(LAUNCHER_ICON_SIZE, LAUNCHER_ICON_LARGE, true)
    } catch as err {
        LauncherIcons := 0
        DebugLog("启动器: 创建图标列表失败 - " err.Message)
    }
    return LauncherIcons
}

; 取某一项的图标序号（0 = 无图标）。任何一步失败都只降级，绝不抛错中断渲染。
; ⚠️ 实测：IL_Add 直接喂 .lnk 返回 0（它只认 exe/dll/ico 这类含图标资源的文件），
;    所以必须有「解析 .lnk 的 TargetPath 再取一次」这条降级路径。
LauncherIconIndex(item) {
    global LauncherIcons, LauncherIconCache
    if !LauncherIcons
        return 0
    cacheKey := StrLower(item.path)
    if LauncherIconCache.Has(cacheKey)
        return LauncherIconCache[cacheKey]
    index := 0
    try {
        if (item.kind = "app") {
            index := IL_Add(LauncherIcons, item.path)
            if !index
                index := LauncherIconIndexFromLink(item.path)
        } else if (item.kind = "manual" && FileExist(item.path)) {
            index := IL_Add(LauncherIcons, item.path)
        } else if (item.kind = "file" && !item.isDir) {
            ; 文件：IL_Add 只对 exe/dll/ico 这类含图标资源的文件有效，
            ; 其它类型返回 0 → 无图标（受 try 保护，取不到就是没图标，绝不抛错）
            index := IL_Add(LauncherIcons, item.path)
        }
        ; kind="uwp"（只有 AppID，拿不到文件）、kind="cmd" 与文件夹一律无图标
    } catch as err {
        index := 0
        DebugLog("启动器: 取图标失败 [" item.path "] - " err.Message)
    }
    LauncherIconCache[cacheKey] := index
    return index
}

; 降级路径：把 .lnk 解析成 TargetPath 再取图标
LauncherIconIndexFromLink(linkPath) {
    global LauncherIcons, LauncherShell
    index := 0
    try {
        if !IsObject(LauncherShell)
            LauncherShell := ComObject("WScript.Shell")
        target := LauncherShell.CreateShortcut(linkPath).TargetPath
        if (target != "" && FileExist(target))
            index := IL_Add(LauncherIcons, target)
    } catch as err {
        DebugLog("启动器: 解析快捷方式失败 [" linkPath "] - " err.Message)
    }
    return index
}

; ------------------------------------------------------------------
; 结果重排 / 选择 / 运行
; ------------------------------------------------------------------
LauncherRefresh() {
    global LauncherEdit, LauncherResults, LauncherSel, LauncherItems, LauncherView
    global LauncherFileModeFlag, LauncherFileActive, LauncherFileQuery, LauncherFileMaxResults
    global FileSearchEnabled, LAUNCHER_ROWS
    if !IsObject(LauncherEdit)
        return
    text := LauncherEdit.Value
    ; 文件模式由 FileSearch.ahk 的纯函数解析：' 前缀 或「空输入按空格」的标记
    parsed := LauncherFileParseQuery(text, LauncherFileModeFlag, FileSearchEnabled)
    LauncherFileActive := parsed.isFile
    LauncherFileQuery := parsed.query
    if parsed.isFile {
        ; 空查询只显示引导文案（不列文件）；非空才检索
        LauncherResults := (parsed.query = "") ? [] : LauncherFileSearch(parsed.query, LauncherFileMaxResults)
        ; Everything 加速：异步发起（不阻塞输入），结果到了由回调重刷列表
        if (parsed.query != "")
            LauncherEverythingQuery(parsed.query, LauncherFileMaxResults)
    } else {
        q := Trim(text)
        if q = "" {
            ; 空查询 = 最近使用（没有记录就是空列表，不展示全量索引）
            LauncherResults := LauncherRank(LauncherItems, "", LAUNCHER_ROWS, LauncherItemBoost)
        } else if SubStr(q, 1, 1) = ">" {
            cmd := Trim(SubStr(q, 2))
            LauncherResults := (cmd = "") ? [] : [LauncherCommandItem(cmd)]
        } else {
            LauncherResults := LauncherRank(LauncherItems, LauncherNormalizeQuery(q), LAUNCHER_ROWS, LauncherItemBoost)
        }
    }

    ; 选中项复位到第一行；悬停高亮不跟随刷新（鼠标可能正好停在某行上，交给下一次移动修正）
    LauncherSel := LauncherResults.Length ? 1 : 0
    LauncherBuildView()
    LauncherPaintFrame()
}

; 文件结果的「位置」列：父目录（根目录下的条目就显示根本身）
LauncherFileSubtitle(item) {
    SplitPath(item.path, , &dir)
    dir := LauncherFileTrimDir(dir)
    return (dir = "") ? item.path : dir
}

; Everything 异步结果到了：窗口还在就重刷一次（当前不是文件模式时刷新也无副作用）
LauncherOnEverythingDone() {
    global LauncherGui
    if LauncherGui
        LauncherRefresh()
}

; 使用习惯加权：把 boost 计算包成具名函数再交给 Match.ahk
; （箭头函数里读模块全局会被当成未赋值的局部变量，见 lessons-learned）
LauncherItemBoost(item) {
    return LauncherUsageBoost(item.name)
}

; ">" 前缀的伪条目：直接交给 cmd 执行整条命令
; 拼音字段置空：命令是用户手打的，不该被拼音档位命中（它本身就是原文精确匹配）
LauncherCommandItem(cmd) {
    item := {name: "运行命令：" cmd, path: cmd, kind: "cmd"}
    item.key := ""
    item.initials := ""
    item.pyFull := ""
    item.pyInitials := ""
    return item
}

LauncherSelect(delta) {
    global LauncherSel, LauncherResults
    if !LauncherResults.Length
        return
    next := LauncherSel + delta
    if next < 1
        next := 1
    if next > LauncherResults.Length
        next := LauncherResults.Length
    if next = LauncherSel
        return
    LauncherSel := next
    LauncherHover := 0        ; 键盘一动就把鼠标悬停态让位给键盘选中
    LauncherBuildView()
    LauncherPaintFrame()
    LauncherIdleTouch()
}

; ------------------------------------------------------------------
; 视图模型：把「结果 + 状态」压成一份绘制层能直接吃的结构
;   抽出来是为了让 GUI 测试可以断言内容（自绘后没有控件文本可读了）。
; ------------------------------------------------------------------
LauncherBuildView() {
    global LauncherView, LauncherResults, LauncherSel, LauncherHover, LauncherEdit
    global LauncherFileActive, LauncherFileQuery
    global LauncherStatusLeftText, LauncherStatusRightText
    global LAUNCHER_EMPTY_TEXT, LAUNCHER_IDLE_TEXT, LAUNCHER_FILE_GUIDE_TEXT
    global LAUNCHER_FILE_SCANNING_TEXT, LAUNCHER_FILE_SEARCHING_TEXT
    global LauncherEverythingPending, LauncherEverythingPendingText

    ; 模式：文件模式优先，其次 ">" 命令前缀，其余当应用搜索
    mode := "app"
    if LauncherFileActive
        mode := "file"
    else if IsObject(LauncherEdit) && SubStr(Trim(LauncherEdit.Value), 1, 1) = ">"
        mode := "cmd"

    rows := []
    for item in LauncherResults {
        sub := ""
        if (mode = "file")
            sub := LauncherFileSubtitle(item)          ; 父目录
        else if (mode = "cmd")
            sub := "cmd /c " item.path
        rows.Push(Map(
            "name", item.name,
            "sub", sub,
            "icon", LauncherIconIndex(item),           ; 0 = 无图标，绘制层画占位
            "kind", item.kind))
    }

    ; 分组标题：空查询的最近使用才有；文件/命令只有一条也不加标题（徽章已表明）
    group := ""
    if (mode = "app" && rows.Length && Trim(LauncherEdit.Value) = "")
        group := "最近使用"
    else if (mode = "file" && rows.Length)
        group := "文件"

    ; 空状态：查询非空没命中 → 「没有匹配项」；首次打开无记录 → 引导
    empty := 0
    if !rows.Length {
        if (mode = "file") {
            if (LauncherFileQuery = "") {
                empty := Map("t1", "文件搜索", "t2", LAUNCHER_FILE_GUIDE_TEXT)
            } else if (LauncherEverythingPending && LauncherEverythingPendingText = LauncherFileQuery) {
                empty := Map("t1", LAUNCHER_FILE_SEARCHING_TEXT, "t2", "Everything 正在返回结果")
            } else if (LauncherFileIndexScanning() && !LauncherFileIndexReady()) {
                empty := Map("t1", LAUNCHER_FILE_SCANNING_TEXT, "t2", "首次建立索引，通常几十秒")
            } else {
                empty := Map("t1", LAUNCHER_EMPTY_TEXT, "t2", "换个关键词试试")
            }
        } else if (mode = "cmd") {
            empty := Map("t1", "输入命令后回车执行", "t2", "以 > 开头，整条交给 cmd 执行")
        } else if (Trim(LauncherEdit.Value) = "") {
            empty := Map("t1", "还没有使用记录", "t2", LAUNCHER_IDLE_TEXT)
        } else {
            empty := Map("t1", LAUNCHER_EMPTY_TEXT, "t2", "试试更短的关键词，或按 ' 搜索文件")
        }
    }

    ; 选中项：越界时回落到第一行（LauncherSel 可能来自上一次刷新）
    index := LauncherSel
    if (rows.Length && (index < 1 || index > rows.Length))
        index := 1
    if !rows.Length
        index := 0

    ; 状态栏：徽章 = 来源；正文 = 路径（文件模式给完整路径）
    badge := ""
    statusLeft := ""
    if index {
        item := LauncherResults[index]
        badge := LauncherSourceLabel(item.kind)
        statusLeft := item.path
    }
    ; 提示：文件模式即使没结果也要提示「esc 文件模式」（否则用户不知道自己在文件模式里）
    hintKind := "none"
    if index
        hintKind := (mode = "file") ? "file" : "app"
    else if (mode = "file")
        hintKind := "file"
    LauncherStatusLeftText := statusLeft
    LauncherStatusRightText := LauncherHintText(hintKind)

    LauncherView := Map(
        "mode", mode,
        "group", group,
        "rows", rows,
        "sel", index,
        "hover", LauncherHover,
        "empty", empty,
        "badge", badge,
        "statusLeft", statusLeft,
        "hint", LauncherHintTokens(hintKind))
}

; 提示文案的单一来源：绘制用的 token 与测试断言的文本都由这里派生
;   每组 {keys:[...], label:"..."}，组之间用 " · " 连接
LauncherHintSpec(kind) {
    if (kind = "file")
        return [Map("keys", ["↑", "↓"], "label", "选择"), Map("keys", ["↵"], "label", "打开")
            , Map("keys", ["esc"], "label", "文件模式")]
    if (kind = "none")
        return [Map("keys", ["esc"], "label", "关闭")]
    return [Map("keys", ["↑", "↓"], "label", "选择"), Map("keys", ["↵"], "label", "运行")
        , Map("keys", ["esc"], "label", "关闭")]
}

LauncherHintTokens(kind) {
    tokens := []
    spec := LauncherHintSpec(kind)
    for gi, group in spec {
        if (gi > 1)
            tokens.Push(Map("t", " · "))
        for key in group["keys"]
            tokens.Push(Map("k", key))
        tokens.Push(Map("t", " " group["label"]))
    }
    return tokens
}

LauncherHintText(kind) {
    text := ""
    spec := LauncherHintSpec(kind)
    for gi, group in spec {
        if (gi > 1)
            text .= " · "
        for key in group["keys"]
            text .= key
        text .= " " group["label"]
    }
    return text
}

; 来源标签（状态行与测试共用）：开始菜单 / 手写 / UWP / 命令 / 文件
LauncherSourceLabel(kind) {
    switch kind {
        case "app":
            return "开始菜单"
        case "manual":
            return "手写"
        case "uwp":
            return "UWP"
        case "cmd":
            return "命令"
        case "file":
            return "文件"
    }
    return "其他"
}

; 注：状态行的像素级截断已交给绘制层（Gdip 的 StringTrimming 省略号，见 Paint.ahk）；
; 原来的 LauncherTruncateToPx / LauncherTextWidthPx 依赖「控件字体 + 控件句柄」，自绘后没有控件可量，已删。

LauncherRun() {
    global LauncherResults, LauncherSel
    if !LauncherSel || LauncherSel > LauncherResults.Length
        return
    item := LauncherResults[LauncherSel]
    ; 先关窗再启动：避免新程序被置顶浮窗挡在后面
    LauncherClose()
    succeeded := false
    try {
        if item.kind = "app"
            Run("`"" item.path "`"")                  ; .lnk 交给 ShellExecute
        else if item.kind = "uwp"
            LauncherRunUwp(item.path)                 ; shell:AppsFolder\<AppID>
        else if item.kind = "cmd"
            Run("`"" A_ComSpec "`" /c " item.path)
        else if item.kind = "file"
            LauncherRunFile(item)                     ; 文件夹直接打开，文件交给关联程序
        else
            Run(item.path)                            ; 手写项：整条命令行 / 网址
        succeeded := true
    } catch as err {
        DebugLog("启动器: 运行失败 [" item.path "] - " err.Message)
        ToolTip("启动失败：" err.Message)
        SetTimer(() => ToolTip(), -3000)
    }
    ; 只有真的启动成功才计入「最近使用」（命令条目不算，它不是「应用」）
    if succeeded && item.kind != "cmd" && item.kind != "file"
        LauncherUsageRecord(item.name)
}

; 打开文件 / 文件夹：文件夹直接 Run(path)，文件用引号包住交给 ShellExecute
LauncherRunFile(item) {
    if item.isDir
        Run(item.path)
    else
        Run("`"" item.path "`"")
}

; Ctrl+Enter：在资源管理器中定位（文件用 /select；文件夹直接打开）
LauncherReveal() {
    global LauncherResults, LauncherSel
    if !LauncherSel || LauncherSel > LauncherResults.Length
        return
    item := LauncherResults[LauncherSel]
    if (item.kind != "file") {
        LauncherRun()                                 ; 非文件项：按普通回车处理
        return
    }
    LauncherClose()
    try {
        if item.isDir
            Run("explorer.exe `"" item.path "`"")
        else
            Run("explorer.exe /select,`"" item.path "`"")
    } catch as err {
        DebugLog("启动器: 定位失败 [" item.path "] - " err.Message)
        ToolTip("定位失败：" err.Message)
        SetTimer(() => ToolTip(), -3000)
    }
}

; 启动 UWP / 应用商店应用：先走 shell:AppsFolder（实测可用），失败再让 explorer 转一手。
; 两次都失败就把异常抛给调用方去记日志（调用方统一处理提示）。
LauncherRunUwp(appid) {
    try {
        Run("shell:AppsFolder\" appid)
        return
    } catch as err {
        DebugLog("启动器: shell:AppsFolder 启动失败，改用 explorer 兜底 [" appid "] - " err.Message)
    }
    Run("explorer.exe shell:AppsFolder\" appid)
}

; UWP 清单刷新完成：重建索引并刷新当前列表（窗口已关则只重建索引）
LauncherOnUwpRefreshed() {
    global LauncherItems, LauncherGui
    try {
        LauncherItems := LauncherBuildIndex()
        DebugLog("启动器: UWP 刷新后重建索引 " LauncherItems.Length " 项")
    } catch as err {
        DebugLog("启动器: UWP 刷新后重建索引失败 - " err.Message)
        return
    }
    if LauncherGui
        LauncherRefresh()
}

; ------------------------------------------------------------------
; 事件
; ------------------------------------------------------------------
; OnMessage 回调是本线程全局的：必须按消息目标窗口过滤，否则别的窗口按键也会进来
LauncherOnKey(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherEdit, LauncherFileActive
    global VK_UP, VK_DOWN, VK_RETURN, VK_ESCAPE, VK_BACK
    if !LauncherGui || !LauncherEdit || hwnd != LauncherEdit.Hwnd
        return ""
    LauncherIdleTouch()
    switch wParam {
        case VK_UP:
            LauncherSelect(-1)
            return 1
        case VK_DOWN:
            LauncherSelect(1)
            return 1
        case VK_RETURN:
            ; Ctrl+Enter：在资源管理器中定位（文件项）；其余按普通打开
            if GetKeyState("Ctrl", "P")
                LauncherReveal()
            else
                LauncherRun()
            return 1
        case VK_ESCAPE:
            ; 文件模式下的 Esc 只退出模式，不关窗（再按一次才关）
            if LauncherFileActive {
                LauncherExitFileMode()
                return 1
            }
            LauncherClose()
            return 1
        case VK_BACK:
            ; 文件模式且输入已空：再按退格退出文件模式（否则用户会以为键坏了）
            if LauncherFileActive && LauncherEdit.Value = "" {
                LauncherExitFileMode()
                return 1
            }
    }
    return ""
}

; WM_CHAR：空输入时按空格进入文件模式，并吞掉这次空格（Edit 保持空）
; 为什么拦 WM_CHAR 而不是 WM_KEYDOWN：空格字符是在消息循环的翻译阶段生成 WM_CHAR 后
; 才插进 Edit 的，拦 WM_KEYDOWN 挡不住那次插入；拦 WM_CHAR 返回 1 才能真正吞掉。
LauncherOnChar(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherEdit, LauncherFileModeFlag, LauncherFileActive, FileSearchEnabled
    global VK_SPACE
    if !FileSearchEnabled
        return ""
    if !LauncherGui || !LauncherEdit || hwnd != LauncherEdit.Hwnd
        return ""
    if (wParam != VK_SPACE)
        return ""
    if (LauncherFileModeFlag || LauncherFileActive)
        return ""
    if (LauncherEdit.Value != "")
        return ""
    LauncherFileModeFlag := true
    LauncherRefresh()
    LauncherIdleTouch()
    return 1
}

; 退出文件模式（不关窗）：去掉 ' 前缀、清掉标记，回到普通搜索
LauncherExitFileMode() {
    global LauncherEdit, LauncherFileModeFlag
    LauncherFileModeFlag := false
    if IsObject(LauncherEdit) {
        text := LauncherEdit.Value
        if (SubStr(text, 1, 1) = "'")
            LauncherEdit.Value := SubStr(text, 2)   ; 去掉开头的 '，剩余文本继续当应用查询
    }
    LauncherRefresh()
    LauncherIdleTouch()
    if IsObject(LauncherEdit)
        LauncherEdit.Focus()
}

; 失焦即关：用顶层窗口的 WM_ACTIVATE(WA_INACTIVE)，与「焦点落在哪个子控件」无关
LauncherOnActivate(wParam, lParam, msg, hwnd) {
    global LauncherGui
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    if wParam = 0
        LauncherClose()
    return ""
}

; ------------------------------------------------------------------
; 鼠标：自绘之后没有控件承载「行」，命中测试直接算几何（与绘制同一套矩形）
;   WM_LBUTTONDOWN 才投给父窗口：画布是静态控件，默认对命中测试透明；
;   落在输入框上的点击会被 Edit 自己吃掉，不会走到这里。
; ------------------------------------------------------------------
LauncherOnMouseMove(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherHover, LauncherView, LauncherScale
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    if !LauncherView.Count
        return ""
    LauncherMouseHit(lParam, &row)
    if (row != LauncherHover) {
        LauncherHover := row
        LauncherView["hover"] := row
        LauncherPaintFrame()
    }
    LauncherTrackLeave()
    return ""
}

LauncherOnMouseDown(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherView, LauncherSel
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    if !LauncherView.Count
        return ""
    LauncherMouseHit(lParam, &row)
    if !row
        return ""
    LauncherSel := row
    LauncherRun()          ; 点行即运行（Alfred 同款）
    return 1
}

; 鼠标移出窗口：清掉悬停，否则行上会留一块高亮
LauncherOnMouseLeave(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherHover, LauncherView
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    if (LauncherHover = 0)
        return ""
    LauncherHover := 0
    LauncherView["hover"] := 0
    LauncherPaintFrame()
    return ""
}

; 自绘整窗：不再让系统擦背景（擦了会先闪一下底色再被画布盖住）
LauncherOnEraseBkgnd(wParam, lParam, msg, hwnd) {
    global LauncherGui
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    return 1
}

; lParam 高低字 → 客户区物理坐标 → 逻辑坐标 → 行号（0 = 不在任何行上）
LauncherMouseHit(lParam, &row) {
    global LauncherView, LauncherScale
    row := 0
    x := lParam & 0xFFFF
    y := (lParam >> 16) & 0xFFFF
    if (x = 0 && y = 0)
        return
    if !LauncherView.Count
        return
    rows := LauncherView["rows"]
    row := LauncherRowAtPoint(LauncherLayout(), x / LauncherScale, y / LauncherScale
        , LauncherView["group"] != "", rows.Length)
}

; 让系统在鼠标离开窗口时补一条 WM_MOUSELEAVE（TME_LEAVE 是一次性的，每次移动都要重挂）
LauncherTrackLeave() {
    global LauncherGui
    if !LauncherGui
        return
    tme := Buffer(16, 0)
    NumPut("uint", 16, tme, 0)
    NumPut("uint", 0x2, tme, 4)                 ; TME_LEAVE
    NumPut("ptr", LauncherGui.Hwnd, tme, 8)
    try DllCall("TrackMouseEvent", "ptr", tme)
}

; ------------------------------------------------------------------
; 空闲兜底：窗口可能根本没拿到键盘焦点（热键被抢 / 前台程序拒绝让出），
; WM_ACTIVATE 也就不会来；没有这道兜底，无边框置顶窗会一直压在屏幕上
; ------------------------------------------------------------------
LauncherIdleTouch() {
    global LauncherIdle
    LauncherIdle := A_TickCount
}

LauncherIdleCheck() {
    global LauncherGui, LauncherIdle, LAUNCHER_IDLE_MS
    if !LauncherGui
        return
    if A_TickCount - LauncherIdle >= LAUNCHER_IDLE_MS
        LauncherClose()
}

; ==================================================================
; 启动器 —— 横版浮窗：搜索框 + 分段内容（应用网格 / 文件列表 / 引擎磁贴）+ 状态栏
; 三步流程（2026-11 改版）：
;   ① 解析关键字：网址（URL/URI/本地路径）→ 关键词（' 文件 / > 命令 / 普通搜索）
;   ② 分流：
;        A 网址      → 「网页直达」大卡片 + 两个引擎磁贴（想搜这个词也随时能搜）
;        B 应用无结果 → 两个引擎磁贴并排一行在上、文件结果列表在下（最多 10 条，且受一屏高度约束）
;        C 应用有结果 → 应用网格（**两个引擎磁贴**并排垫在同一段的末尾）
;   ③ 执行：↵ 运行/打开/搜索；Ctrl+↵ 文件定位；Alt+1/2 用第 1/2 格的引擎搜（并记住上次用的）；
;          右键 = 项菜单
;   引擎（Bing / Google）**两个磁贴并排显示**，点哪个就用哪个搜：默认引擎排最左，其余按引擎表
;   顺序；`Alt+1 / Alt+2` 的下标 = 屏幕上从左到右的第 N 格（见 LauncherEnginesOrdered）。
;   引擎与 app 用**同一套磁贴**渲染（72 背板 + 40 图标 + 两行名称），区别只在数据的
;   type 字段（app | engine | file | url | cmd，见 LauncherItemType）；图标取官网 favicon，
;   由 WebIcon.ahk 后台缓存到 Data\launcher_icons\，取不到才退回「品牌色块 + 首字母」
; 交互：热键开关；输入即过滤；←→↑↓ 二维导航；右键菜单（打开/用管理员打开/打开目录/打开目标）；
;       Esc / 失焦 / 空闲自动关闭
; 热键由 src\Hotkeys\Hotkeys.ahk 统一注册（默认 Alt+空格，设置窗口可改）
; 能力：
;   - 索引：任务栏固定项 / 桌面 / 快速启动 / 开始菜单的 .lnk（按此优先级去重）
;           + config.ini [LauncherApps] 手写项 + AppsFolder 应用（UWP）
;   - 中文名支持拼音：全拼（weixin → 微信）与首字母（wx → 微信）
;   - 空查询首页：单段「常用」网格（只收应用；按使用次数降序，门槛 = 用过 ≥2 次）
;   - 文件搜索：空输入按空格进入文件模式（唯一入口）；普通搜索在应用无结果时自动带出文件结果
;     （Everything 可用时优先，否则用内置索引，见 FileIndex.ahk / FileSearch.ahk）
;   - 窗口内容全部 Gdip 自绘（Layout.ahk 几何 + Paint.ahk 绘制）；输入框是原生 Edit（IME 必需）
;   - 窗口宽固定、高度随内容（少结果就矮），但不超过**焦点屏幕**的工作区（见 LauncherMaxH）；
;     圆角 Win11 走 DWM、Win10 走区域裁剪
;   - DPI：本窗口单独走「线程级 PMv2 + Gui -DPIScale」，所有 Gui 坐标 / 尺寸都是物理像素
;     （见 LauncherPx / LauncherAnchorPoint 的注释；其它模块仍保持进程的 System aware 不变）
; 依赖：Config.ahk、DebugLog.ahk、WebSearch.ahk（网址判定/引擎）、WebIcon.ahk（引擎图标缓存）、
;       Pinyin(.ahk/Data)、Match.ahk、Index.ahk、Usage.ahk、FileIndex.ahk、FileSearch.ahk、
;       Common\Theme.ahk、Common\Monitor.ahk、Common\UiKit.ahk、Layout.ahk（几何）、Paint.ahk（绘制）
; ==================================================================

#Include "..\Common\Theme.ahk"
#Include "..\Common\Monitor.ahk"
#Include "..\Common\UiKit.ahk"
#Include "..\Common\Anim.ahk"   ; 补间/缓动：开窗淡入（与剪贴板浮窗、截图工具栏同一来源）
#Include "Layout.ahk"      ; 几何纯函数（绘制与命中测试共用）
#Include "Paint.ahk"       ; Gdip 绘制层（可在离屏位图上跑）
#Include "WebSearch.ahk"   ; 网址判定 / 归一化 / UTF-8 编码 / 引擎表（纯函数）
#Include "WebIcon.ahk"     ; 引擎图标后台缓存（走 PowerShell 拉官网 favicon；不放进纯函数模块）
#Include "Pinyin.ahk"      ; 必须先于 PinyinData.ahk：数据文件用顶层调用往它里面追加音节
#Include "PinyinData.ahk"
#Include "Match.ahk"
#Include "Index.ahk"
#Include "Usage.ahk"
#Include "FileIndex.ahk"   ; 内置文件索引（依赖 Match.ahk 的 LauncherInitials）
#Include "FileSearch.ahk"  ; Everything 探测/查询 + 两路结果合并（依赖 FileIndex.ahk 的打分）

; ----- 输入框与文案（几何常量在 Layout.ahk）-----
LAUNCHER_IDLE_MS   := 15000   ; 无任何交互多久自动关闭（防「浮窗没拿到键、Esc 也进不来」）
LAUNCHER_FONT      := "Microsoft YaHei UI"
LAUNCHER_FONT_PT   := 12.5    ; 输入框字号（≈17px，与原型一致）
LAUNCHER_EDIT_X    := 50      ; 输入框左边（图标 22+18 之后）
LAUNCHER_EDIT_Y    := 21
LAUNCHER_EDIT_W    := 566
LAUNCHER_EDIT_H    := 22
; 网格图标边长（LAUNCHER_ICON_SIZE）只在 Layout.ahk 里定义一次，这里不再重复声明
LAUNCHER_GRID_MAX   := LAUNCHER_COLS * 2   ; 网格最多展示几项（按列数派生：首页「常用」最多 2 行）
LAUNCHER_FILE_LIST_MAX := 10  ; 文件结果列表最多几条
LAUNCHER_HINT_TEXT  := "←→↑↓ 选择 · ↵ 运行 · esc 关闭"
LAUNCHER_EMPTY_TEXT := "没有匹配项"
; 首页「常用」段的空态引导（一段两行：t1「还没有常用应用」+ t2 这句）。
; 措辞必须点明门槛：用过 1 次不进来，用户否则会疑惑「我明明用过」。
LAUNCHER_IDLE_TEXT  := "输入应用名开始搜索，用过 2 次以上的应用会出现在这里"
; 文件模式文案
LAUNCHER_FILE_HINT_TEXT     := "↑↓ 选择 · ↵ 打开 · esc 文件模式"
LAUNCHER_FILE_GUIDE_TEXT    := "文件搜索：有 Everything 搜全盘，否则桌面与下载"
LAUNCHER_FILE_SCANNING_TEXT := "正在建立文件索引…"

; ----- 开窗淡入（见 LauncherFadeInStart）-----
; 8 帧 × 15ms ≈ 125ms：SetTimer 的真实节拍就是 ≈15.6ms，写 15 才不会被凑成 23ms（见 Common\Anim.ahk）。
LAUNCHER_FADE_FRAMES := 8
LAUNCHER_FADE_STEP   := 15

; 消息常量（避免正文里出现魔数）
WM_CTLCOLOREDIT    := 0x0133
WM_GETFONT         := 0x0031
WM_KEYDOWN         := 0x0100
WM_CHAR            := 0x0102
WM_SYSKEYDOWN      := 0x0104
WM_ACTIVATE        := 0x0006
WM_MOUSEMOVE       := 0x0200
WM_LBUTTONDOWN     := 0x0201
WM_RBUTTONUP       := 0x0205
WM_MOUSELEAVE      := 0x02A3
WM_ERASEBKGND      := 0x0014
VK_BACK            := 0x08
VK_RETURN          := 0x0D
VK_ESCAPE          := 0x1B
VK_LEFT            := 0x25
VK_UP              := 0x26
VK_RIGHT           := 0x27
VK_DOWN            := 0x28
VK_SPACE           := 0x20
VK_1               := 0x31
VK_2               := 0x32

; ----- 会话状态（初始化必须早于任何顶层调用，见 lessons-learned「全局初始化顺序」）-----
LauncherGui      := 0     ; 浮窗 Gui 对象（0 = 未打开）
LauncherEdit     := 0     ; 查询输入框（原生 Edit：IME 与光标必须靠它）
LauncherCanvas   := 0     ; 画布控件（Picture，SS_BITMAP：整窗自绘内容由它承载）
LauncherCanvasBitmap := 0 ; Gdip 位图（与画布同尺寸，物理像素）
LauncherCanvasScale := 1  ; 建上面那张位图时用的缩放（LauncherApplySize 判断「要不要重建」用）
LauncherCanvasHbm := 0    ; 最近一次交给画布的 HBITMAP（换新后删旧的）
LauncherScale    := 1     ; 本次会话的 DPI 缩放（**焦点屏幕**那一档，见 LauncherAnchorPoint + DpiScaleAt）
LauncherDpiCtx   := 0     ; 切 PMv2 之前的线程 DPI 上下文（0 = 没切过；关窗时成对恢复，见 LauncherOpen）
LauncherView     := Map() ; 当前视图模型（绘制与测试共用，见 LauncherBuildView）
LauncherWinH     := 0     ; 当前窗口逻辑高度（随内容变）
LauncherMaxH     := 0     ; 本次会话可用高度上限（逻辑像素；0 = 不限），由 LauncherPlace 写入
; 测试/诊断开关：0 = 用真实工作区算出的上限；非 0 = 强制该逻辑高度。
; 与 LauncherIndexAutoRefresh / LauncherFileAutoStart / LauncherUwpAutoRefresh 同风格，不进 config.ini
LauncherMaxHOverride := 0
LauncherLastQuery := ""  ; 上一次的查询文本（变化时才重置选中位置）
LauncherSelRow   := 0     ; 选中行（LauncherRows 的下标，0 起）
LauncherSelCol   := 0     ; 选中列（该行内第几个，0 起）
LauncherHoverR   := -1    ; 悬停行（-1 = 无）
LauncherHoverC   := -1    ; 悬停列
LauncherStatusLeftText  := ""  ; 状态栏左侧正文（纯文本，测试断言用）
LauncherStatusRightText := ""  ; 状态栏右侧提示（纯文本，测试断言用）
LauncherItems    := []    ; 索引（首次打开时建；UWP 后台刷新成功后重建）
LauncherSections := []    ; 当前段模型（BuildView 产出；测试断言用）
LauncherRows     := []    ; 扁平视觉行（导航用：每行 { type, si, items }）
LauncherResults  := []    ; 当前所有可执行项（扁平，供 Run / Reveal 按下标取）
LauncherSel      := 0     ; 当前项在 LauncherResults 里的下标（1 起；0 = 无）
LauncherIdle     := 0     ; 最后一次交互的时刻（A_TickCount）
LauncherShell    := 0     ; WScript.Shell（解析 .lnk 用，惰性创建）
; 图标位图缓存：`StrLower(path 或 AUMID) "|" px` → **正好 px×px** 的 Gdip 位图（0 = 取不到图）
; 只在真正要画某一项时才提取（惰性），窗口关闭时由 LauncherIconCacheRelease() 整体释放。
LauncherIconBitmaps := Map()
LauncherPal      := Map() ; 本次打开时的调色板快照
LauncherEditBrush := 0    ; 输入框底色画刷（WM_CTLCOLOREDIT 返回它；关窗 DeleteObject）
LauncherEditBk   := 0     ; 输入框背景色（COLORREF）
LauncherEditFg   := 0     ; 输入框文字色（COLORREF）
LauncherBuilt    := false ; 控件是否已建好（窗口对象存在 ≠ 可以绘制）
LauncherFileModeFlag := false  ; 空输入按空格进入文件模式（唯一入口，靠它记住状态）
LauncherFileActive   := false  ; 本次刷新是否处于文件模式
; 右键菜单打开中：菜单弹出会让窗口失活，若不屏蔽，WM_ACTIVATE 会立刻把启动器关掉
; （关掉后菜单还停在屏幕上，选完就找不到窗口了）。同时跳过 15s 空闲兜底关闭。
LauncherMenuOpen     := false
LauncherFileQuery    := ""     ; 本次文件查询文本
LauncherActiveEngineId := ""   ; 当前搜索引擎 id（"" = 还没读过偏好；见 LauncherEngineActive）
LauncherFadeTw   := 0     ; 开窗淡入的补间对象（0 = 没有进行中的淡入；关窗时停表，见 LauncherClose）
LauncherAnchorSource := "" ; 本次落位用的锚点来源（诊断日志用，见 LauncherAnchorPoint）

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
    global LauncherItems, LauncherSel, LauncherPal
    global LauncherUsage, LauncherScale, LauncherBuilt, LauncherView, LauncherWinH
    global LauncherDpiCtx
    global LauncherSelRow, LauncherSelCol, LauncherHoverR, LauncherHoverC, LauncherLastQuery
    global LauncherFileModeFlag, LauncherFileActive, LauncherFileQuery, FileSearchEnabled
    global LAUNCHER_FONT, LAUNCHER_FONT_PT, LAUNCHER_EDIT_X, LAUNCHER_EDIT_Y
    global LAUNCHER_EDIT_W, LAUNCHER_EDIT_H, LAUNCHER_W, LAUNCHER_MIN_H
    global WM_KEYDOWN, WM_CHAR, WM_SYSKEYDOWN, WM_ACTIVATE, WM_CTLCOLOREDIT
    global WM_MOUSEMOVE, WM_LBUTTONDOWN, WM_MOUSELEAVE, WM_ERASEBKGND
    if LauncherGui
        return
    ; 常用（使用记录）：每次打开读一次盘（后续按键只查内存快照，不重复读文件）
    LauncherUsage := LauncherUsageLoad()
    ; 文件搜索状态复位：每次打开都从普通搜索开始；命中缩小状态一并清掉
    LauncherFileModeFlag := false
    LauncherFileActive := false
    LauncherFileQuery := ""
    ; 命中缩小状态一并清掉（FileSearch.ahk 与文件索引总是一起加载，这里仍用 try 兜一层）
    try LauncherFileSearchReset()
    catch as err {
        DebugLog("启动器: 重置文件搜索状态失败 - " err.Message)
    }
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
    ; UWP 清单缺失/过期时后台刷新；本轮成功后会回调重建索引并刷新列表
    LauncherUwpRefreshEnsure()

    pal := ThemeClipPal()
    LauncherPal := pal
    ; ---- 线程 DPI 上下文：只为本窗口切到 PMv2（-4 = PER_MONITOR_AWARE_V2），关窗成对恢复 ----
    ; 为什么只改启动器、不动全局进程 DPI 感知（进程仍是 GetProcessDpiAwareness=1，System aware）：
    ;   · 全局改 PMv2 会把剪贴板浮窗 / 截图 / 设置窗的坐标口径一起改掉，而那些模块是按
    ;     System aware 的虚拟化行为调好的（见 lessons-learned「窗口没加 -DPIScale 时坐标会被
    ;     再缩放一次」），一起改等于把它们的回归面全部重开；
    ;   · 启动器要的是「一屏一个口径」：画布位图已经按目标屏 scale 建（LauncherCanvasCreate），
    ;     窗口本身若仍被系统按系统 DPI 位图拉伸，就会「位图清晰、窗口发虚」，且 Gui.Show 的
    ;     宽高还要再乘一次 A_ScreenDPI/96 —— 尺寸与鼠标命中变成两套单位。
    ; SetThreadDpiAwarenessContext 是**线程级**的：本线程整个会话（含 OnMessage 回调、定时器）
    ; 都按物理像素工作，于是 GetWindowRect（圆角裁剪）、鼠标消息 lParam、GetCursorPos 同源。
    ; 代价：会话期内本线程里别的模块若也用「逻辑坐标 × A_ScreenDPI/96」摆窗口，在非系统 DPI
    ; 的显示器上会偏移 —— 启动器是模态式短会话（几秒），且这些模块自身也会重算落位，风险可接受。
    ; 兜底：上一次会话若在切到 PMv2 之后、开窗完成之前抛了异常（LauncherGui 还没赋值），
    ; LauncherClose 会因「没窗口」提前返回而漏掉恢复 —— 这里先把残留的上下文还回去，
    ; 保证「切一次、恢复一次」始终成对。
    if LauncherDpiCtx {
        try DllCall("SetThreadDpiAwarenessContext", "ptr", LauncherDpiCtx, "ptr")
        LauncherDpiCtx := 0
    }
    try LauncherDpiCtx := DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    catch as err {
        LauncherDpiCtx := 0
        DebugLog("启动器: 切换线程 DPI 上下文失败（退回系统感知，窗口会按系统 DPI 缩放）- " err.Message)
    }
    ; DPI 口径必须与落位同一来源：先按**焦点屏幕**取锚点（前台窗口中心，取不到退回光标），
    ; 再按锚点所在显示器取缩放。分开取（scale 按光标、工作区按焦点屏）就是两套口径 ——
    ; 混缩放多屏上正是这条错会表现为「窗口跑到另一块屏」。
    ; 顺序要求：这里先定好 LauncherScale，后面的 LauncherPlace 直接用它。
    ax := 0, ay := 0
    LauncherAnchorPoint(&ax, &ay)
    LauncherScale := DpiScaleAt(ax, ay)
    LauncherSelRow := 0
    LauncherSelCol := 0
    LauncherHoverR := -1
    LauncherHoverC := -1
    LauncherLastQuery := ""
    LauncherBuilt := false
    LauncherWinH := LAUNCHER_MIN_H

    ; -DPIScale：从此 Gui 的 x/y/w/h 选项与 Gui.Move 都是**物理像素**，AHK 不再按
    ; A_ScreenDPI/96 二次缩放；所有几何一律经 LauncherPx 换算（见该函数注释）。
    g := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale")
    g.BackColor := pal["surface"]
    g.MarginX := 0
    g.MarginY := 0
    ; 字号按目标屏缩放补偿（AHK 的字体始终按 A_ScreenDPI 放大，与 -DPIScale 无关，见 LauncherFontPt）
    g.SetFont("s" Format("{:.2f}", LauncherFontPt()) " c" pal["text"], LAUNCHER_FONT)
    g.OnEvent("Escape", (*) => LauncherClose())
    LauncherGui := g

    ; 画布先建：AHK v2 里**后建的控件在上层**，所以输入框必须后建才压得住画布
    LauncherCanvas := g.Add("Picture"
        , "x0 y0 w" LauncherPx(LAUNCHER_W) " h" LauncherPx(LAUNCHER_MIN_H), "")
    LauncherCanvasBitmap := LauncherCanvasCreate(LAUNCHER_MIN_H)
    if !LauncherCanvasBitmap
        DebugLog("启动器: 创建画布位图失败（会退化为纯色窗口）")

    ; 输入框：去掉 3D 边框与滚动条，底色由 WM_CTLCOLOREDIT 交给主题色
    LauncherEdit := g.Add("Edit", "x" LauncherPx(LAUNCHER_EDIT_X) " y" LauncherPx(LAUNCHER_EDIT_Y)
        . " w" LauncherPx(LAUNCHER_EDIT_W) " h" LauncherPx(LAUNCHER_EDIT_H) " -E0x200 -VScroll", "")
    try {
        ; EM_SETMARGINS(0xD3)：左右内边距归零，文字起点才与绘制层的布局对齐
        DllCall("SendMessage", "ptr", LauncherEdit.Hwnd, "uint", 0xD3, "ptr", 3, "ptr", 0)
    } catch as err {
        DebugLog("启动器: 设置输入框内边距失败 - " err.Message)
    }

    ; 输入变化即重排（程序设值不触发 Change，见 lessons-learned）
    LauncherEdit.OnEvent("Change", (*) => LauncherRefresh())

    LauncherPlace(&x, &y, ax, ay)
    ; 落位函数返回**逻辑**坐标（纯函数、可单测），窗口是物理像素：乘 scale 再交给 -DPIScale 的窗口。
    ; ⚠️ 这里必须先 Move 一次（下面的首帧绘制与圆角要用「真实窗口尺寸」，隐藏窗口的
    ;    GetWindowRect 此时才是最终值）；但位置仍然要在 Show 里显式给 —— AHK v2 的 Gui.Show
    ;    在**首次显示**且选项里没有 x/y 时会自己把窗口居中，把 Move 的位置覆盖掉。
    ;    症状就是「不管焦点在哪块屏，启动器永远出现在主屏正中」（实测 1920 主屏 →
    ;    x = (1920-950)/2 = 485，与锚点算出的 2405 无关）。
    g.Move(LauncherPx(x), LauncherPx(y), LauncherPx(LAUNCHER_W), LauncherPx(LAUNCHER_MIN_H))

    ; ---- 首帧前置：Show 之前把窗口做成「成品」，用户看到的第一帧就是最终画面 ----
    ; 之前「打开时一条白色横框闪一下」有三个来源，都是「Show 之后才做」造成的：
    ;   ① 输入框是原生 Edit，默认白底。WM_CTLCOLOREDIT 原先在 Show 之后注册、画刷也在 Show 之后
    ;      才建，于是 Show 触发的第一次绘制只能用系统白底 —— 深色主题下就是一条白色横条；
    ;   ② 画布若在 Show 之后才画，窗口会先以 BackColor 露一帧（浅色主题 = 纯白）再被位图盖住；
    ;   ③ 内容高度与圆角也在 Show 之后才应用，观感是「先出直角小框，再长高、变圆」。
    ; 隐藏窗口同样能 GDI+ 绘制、Gui.Move、SetWindowRgn、DwmSetWindowAttribute，所以全部前置。
    LauncherBuilt := true
    ; 首帧之前先把中日韩回退字体加载出来（否则开机后第一次绘制中文会卡几百毫秒、结果行空白）
    LauncherPaintWarmUp()
    LauncherApplyEditColors()     ; Edit 底色画刷必须先于第一次绘制
    ; 消息钩子同样提到 Show 之前注册：WM_CTLCOLOREDIT 要靠它把 Edit 涂成主题色（成对注销见 LauncherClose）
    OnMessage(WM_KEYDOWN, LauncherOnKey)          ; ←→↑↓ / Enter / Esc / Backspace
    OnMessage(WM_SYSKEYDOWN, LauncherOnSysKey)    ; Alt+1 / Alt+2 用第 N 格的引擎搜
    OnMessage(WM_CHAR, LauncherOnChar)            ; 空输入时按空格进入文件模式（吞掉这次空格）
    OnMessage(WM_ACTIVATE, LauncherOnActivate)    ; 失焦即关
    OnMessage(WM_CTLCOLOREDIT, LauncherOnCtlColor) ; 输入框底色（父窗口收，按 lParam 过滤）
    OnMessage(WM_MOUSEMOVE, LauncherOnMouseMove)   ; 悬停高亮
    OnMessage(WM_LBUTTONDOWN, LauncherOnMouseDown) ; 点项即执行
    OnMessage(WM_RBUTTONUP, LauncherOnMouseRightUp) ; 右键项菜单（打开 / 管理员 / 目录）
    OnMessage(WM_MOUSELEAVE, LauncherOnMouseLeave) ; 移出窗口清除悬停
    OnMessage(WM_ERASEBKGND, LauncherOnEraseBkgnd) ; 不再擦背景（自绘整窗，擦了会闪）
    LauncherRefresh()             ; 算内容高度 + 画首帧（窗口此时还没显示）
    LauncherApplyChrome()         ; 高度恰好等于 MIN_H 时 LauncherApplySize 会早退，这里补一次圆角/区域
    ; 淡入起点：Show 之前先上分层把 alpha 置 0，第一帧用户看不到，随后 LauncherFadeInStart 推到 255。
    ; 若这句失败（极少数系统/策略限制）就退化成「无淡入直接显示」——首帧已经是成品，观感仍可接受。
    try WinSetTransparent(0, LauncherGui)
    ; 位置 + 尺寸都显式给：位置不能省（见上面 Move 处的注释），尺寸用首帧算出的 LauncherWinH
    g.Show("x" LauncherPx(x) " y" LauncherPx(y)
        . " w" LauncherPx(LAUNCHER_W) " h" LauncherPx(LauncherWinH))
    LauncherFadeInStart()
    LauncherEdit.Focus()
    ; 实际窗口矩形（与上面「逻辑落点」对比）：算对了却没落在那块屏时，问题就在 Show/Move 这一层
    try {
        wr := Buffer(16, 0)
        DllCall("GetWindowRect", "ptr", LauncherGui.Hwnd, "ptr", wr)
        actualX := NumGet(wr, 0, "int")
        actualY := NumGet(wr, 4, "int")
        actualIdx := MonitorIndexAt(actualX + 8, actualY + 8)
        expectIdx := MonitorIndexAt(LauncherPx(x) + 8, LauncherPx(y) + 8)
        DebugLog("启动器: 实际窗口=" actualX "," actualY
            "," NumGet(wr, 8, "int") "," NumGet(wr, 12, "int") " 所在屏=" actualIdx)
        ; 只在实际落错屏时才打各屏明细（正常一次开窗只写两行日志）
        if (actualIdx != expectIdx) {
            DebugLog("启动器: 落错屏！应在 " expectIdx "，实际在 " actualIdx)
            LauncherLogMonitors()
        }
    }

    LauncherSel := 0
    LauncherIdleTouch()
    SetTimer(LauncherIdleCheck, 1000)
    ; 索引可能是上次打开时建的，而刚装的软件会在开始菜单新增 .lnk：
    ; 开窗后立刻检查一次，过期就重建并刷新列表（不阻塞首屏，重建约 60ms）
    SetTimer(LauncherIndexDeferredRefresh, -1)
}

; ------------------------------------------------------------------
; 开窗淡入
;   alpha 0 由 LauncherOpen 在 Show 之前设好，这里只推帧（Show 那一帧本身就不可见）。
;   outQuad：起步快、收尾软，观感是「浮上来」而不是「弹出来」。
;   ⚠️ 淡入结束必须 WinSetTransparent("Off") 还原普通窗口：分层窗口里的文本不走 ClearType，
;      输入框的字会发虚（与 Indicator.ahk 同一手法、同一理由）。
; ------------------------------------------------------------------
LauncherFadeInStart() {
    global LauncherGui, LauncherFadeTw, LAUNCHER_FADE_FRAMES, LAUNCHER_FADE_STEP
    if !LauncherGui
        return
    LauncherFadeTw := AnimTweenNew({total: LAUNCHER_FADE_FRAMES, step: LAUNCHER_FADE_STEP
        , ease: "outQuad", tick: LauncherFadeTick, done: LauncherFadeDone})
    AnimTweenRun(LauncherFadeTw)
}

LauncherFadeTick(tw, t, e) {
    global LauncherGui
    if !LauncherGui
        return
    try WinSetTransparent(Round(255 * e), LauncherGui)
}

LauncherFadeDone() {
    global LauncherGui, LauncherFadeTw
    LauncherFadeTw := 0
    if !LauncherGui
        return
    try WinSetTransparent("Off", LauncherGui)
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
    global LauncherEditFg, LauncherBuilt, LauncherView, LauncherSections, LauncherRows
    global LauncherSelRow, LauncherSelCol, LauncherHoverR, LauncherHoverC, LauncherWinH
    global LauncherStatusLeftText, LauncherStatusRightText, LauncherLastQuery, LauncherMaxH
    global LauncherFileModeFlag, LauncherFileActive, LauncherFileQuery, LauncherDpiCtx
    global LauncherFadeTw, LauncherMenuOpen
    global WM_KEYDOWN, WM_CHAR, WM_SYSKEYDOWN, WM_ACTIVATE, WM_CTLCOLOREDIT
    global WM_MOUSEMOVE, WM_LBUTTONDOWN, WM_MOUSELEAVE, WM_ERASEBKGND, WM_RBUTTONUP
    if !LauncherGui
        return
    SetTimer(LauncherIdleCheck, 0)
    ; 先注销再销毁，避免销毁过程中的消息回调摸到已失效的会话状态
    OnMessage(WM_KEYDOWN, LauncherOnKey, 0)
    OnMessage(WM_SYSKEYDOWN, LauncherOnSysKey, 0)
    OnMessage(WM_CHAR, LauncherOnChar, 0)
    OnMessage(WM_ACTIVATE, LauncherOnActivate, 0)
    OnMessage(WM_CTLCOLOREDIT, LauncherOnCtlColor, 0)
    OnMessage(WM_MOUSEMOVE, LauncherOnMouseMove, 0)
    OnMessage(WM_LBUTTONDOWN, LauncherOnMouseDown, 0)
    OnMessage(WM_RBUTTONUP, LauncherOnMouseRightUp, 0)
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
    ; 淡入可能还在跑：先停表。否则定时器会在窗口销毁后继续 WinSetTransparent，
    ; 万一 HWND 被系统复用，就会把不透明度打到别的窗口上。
    if IsObject(LauncherFadeTw) {
        AnimTweenStop(LauncherFadeTw)
        LauncherFadeTw := 0
    }
    try LauncherGui.Destroy()
    LauncherGui := 0
    LauncherEdit := 0
    LauncherCanvas := 0
    LauncherCanvasRelease()
    LauncherPaintRelease()
    LauncherResults := []
    LauncherSections := []
    LauncherRows := []
    LauncherSel := 0
    LauncherSelRow := 0
    LauncherSelCol := 0
    LauncherHoverR := -1
    LauncherHoverC := -1
    LauncherLastQuery := ""
    LauncherIdle := 0
    LauncherWinH := 0
    LauncherMaxH := 0        ; 可用高度上限只在一次会话内有效，关窗即复位
    LauncherView := Map()
    LauncherStatusLeftText := ""
    LauncherStatusRightText := ""
    ; 文件模式状态与「命中缩小」都随会话结束清掉，下次打开从普通搜索开始
    LauncherFileModeFlag := false
    LauncherFileActive := false
    LauncherFileQuery := ""
    ; 右键菜单状态一并复位（窗口被强关时菜单已随窗口消失，标记不能留着）
    LauncherMenuOpen := false
    ; 命中缩小状态一并清掉（FileSearch.ahk 与文件索引总是一起加载，这里仍用 try 兜一层）
    try LauncherFileSearchReset()
    catch as err {
        DebugLog("启动器: 重置文件搜索状态失败 - " err.Message)
    }
    ; 成对恢复线程 DPI 上下文（从 LauncherOpen 切到 PMv2 起，整个窗口生命周期都属于本会话）。
    ; 放在最后：窗口已销毁、消息钩子已注销，恢复后本线程重新回到进程的 System aware 口径，
    ; 别的模块（剪贴板浮窗 / 截图 / 设置窗）不会继承这次临时切换。
    if LauncherDpiCtx {
        try DllCall("SetThreadDpiAwarenessContext", "ptr", LauncherDpiCtx, "ptr")
        LauncherDpiCtx := 0
    }
}

; ------------------------------------------------------------------
; DPI 换算：逻辑像素 ↔ 物理像素 / 字号补偿
;   为什么集中成函数：窗口带 -DPIScale，所有交给 Gui 的坐标与尺寸都必须乘 scale；
;   散着写 20 处 `* LauncherScale` 迟早漏一处（漏掉就是那条边按逻辑像素给、整窗错位）。
; ------------------------------------------------------------------

; 逻辑像素 → 物理像素（Gui 的 x/y/w/h、Gui.Move、控件尺寸、Show 的 w/h 全部走这里）
LauncherPx(n) {
    global LauncherScale
    return Round(n * LauncherScale)
}

; 输入框字号（点，浮点，供 "s" 选项用）。
; 探针实测（本机 125% 系统 DPI，A_ScreenDPI=120）：
;   · 同一个 s12.5，无论 Gui 是否 -DPIScale、线程是 System aware 还是 PMv2，
;     LOGFONT.lfHeight 都是 -22、TEXTMETRIC.tmHeight 都是 30 **物理像素** ——
;     即 AHK 的 Gui 字体**始终**按 A_ScreenDPI/96 放大，`-DPIScale` 只关掉坐标/尺寸的缩放，
;     管不到字号。
;   · 因此在混合缩放下，「按目标屏 scale 建的画布」会配上一个按**系统** DPI 放大的字号：
;     系统 125% + 目标屏 100% 时字会大 25%，系统 100% + 目标屏 150% 时字会小三分之一。
; 补偿方式（实测验证过线性有效：ratio=0.8 时 s10 → lfHeight -17 ≈ 17.6 物理像素）：
;   物理字高 = 设计字高 × A_ScreenDPI/96 × (pt / LAUNCHER_FONT_PT)
;   令物理字高 = 设计字高 × LauncherScale ⇒ pt = LAUNCHER_FONT_PT × LauncherScale / (A_ScreenDPI/96)
; 取整误差：字号换算回 lfHeight 只有整像素精度，150% 档实测会差 1px 左右（s15 → -25，理想 26）。
;   视觉上不可见（正文字号每档差 3~4px），故不做二次微调，避免引入「猜字号」的魔数。
LauncherFontPt() {
    global LAUNCHER_FONT_PT, LauncherScale
    ratio := A_ScreenDPI / 96
    if (ratio <= 0)
        return LAUNCHER_FONT_PT
    return LAUNCHER_FONT_PT * LauncherScale / ratio
}

; ------------------------------------------------------------------
; 落位锚点：优先「用户正在看的那块屏」= 前台窗口中心，取不到才退回光标
; ------------------------------------------------------------------

; 纯函数（可单测）：fgUsable 为真用前台窗口中心 (fgX, fgY)，否则用光标点 (cursorX, cursorY)
LauncherAnchorPointPure(fgUsable, fgX, fgY, cursorX, cursorY) {
    if fgUsable
        return Map("x", fgX, "y", fgY)
    return Map("x", cursorX, "y", cursorY)
}

; 取落位锚点（物理像素）：前台窗口中心；窗口不可用时退回光标位置。
; 为什么不用光标：多屏下用户常常「在 A 屏看着程序、光标停在 B 屏」（甚至停在另一块屏的
;   任务栏/自动隐藏区），启动器就开在了 B 屏；用前台窗口中心才等于「开在我正在看的屏」。
; 排除这些「等于没有前台窗口」的情形：
;   · 0 / 最小化（IsIconic）：没有可见区域，中心坐标无意义；
;   · 桌面（Progman / WorkerW）与任务栏（Shell_TrayWnd / Shell_SecondaryTrayWnd）：
;     它们的矩形可能铺满整屏或只占一条，中心点会给出「屏幕正中」或「任务栏正中」这种假锚点；
;   · 宽高 ≤ 0 或坐标 ≤ -30000：最小化窗口 / 隐藏窗口的经典标记值（-32000）。
; 全程 try：任何一步失败都退回光标，绝不让取锚点把开窗流程打断。
LauncherAnchorPoint(&x, &y) {
    global LauncherAnchorSource
    cx := 0, cy := 0
    CursorPos(&cx, &cy)                 ; 物理像素；取不到就保持 (0,0)（与旧行为一致）
    fgUsable := false
    fgX := 0, fgY := 0
    LauncherAnchorSource := "cursor"
    try {
        hwnd := DllCall("GetForegroundWindow", "ptr")
        if !hwnd
            LauncherAnchorSource := "cursor(无前台窗口)"
        else if DllCall("IsIconic", "ptr", hwnd, "int")
            LauncherAnchorSource := "cursor(前台最小化)"
        else {
            cls := WinGetClass("ahk_id " hwnd)
            if (cls = "Progman" || cls = "WorkerW"
                || cls = "Shell_TrayWnd" || cls = "Shell_SecondaryTrayWnd") {
                LauncherAnchorSource := "cursor(前台=" cls ")"
            } else {
                rect := Buffer(16, 0)
                if !DllCall("GetWindowRect", "ptr", hwnd, "ptr", rect) {
                    LauncherAnchorSource := "cursor(GetWindowRect 失败)"
                } else {
                    l := NumGet(rect, 0, "int")
                    t := NumGet(rect, 4, "int")
                    r := NumGet(rect, 8, "int")
                    b := NumGet(rect, 12, "int")
                    if (r - l > 0 && b - t > 0 && l > -30000 && t > -30000) {
                        fgX := (l + r) // 2
                        fgY := (t + b) // 2
                        fgUsable := true
                        LauncherAnchorSource := "fg(" cls ")"
                    } else {
                        LauncherAnchorSource := "cursor(前台矩形无效)"
                    }
                }
            }
        }
    } catch as err {
        fgUsable := false
        LauncherAnchorSource := "cursor(异常:" err.Message ")"
    }
    anchor := LauncherAnchorPointPure(fgUsable, fgX, fgY, cx, cy)
    x := anchor["x"]
    y := anchor["y"]
}

; 落位：焦点屏幕工作区的水平居中、纵向约 30% 处（LAUNCHER_ANCHOR_Y_PCT）。
; ⚠️ 工作区来自 MonitorGetWorkArea，是**物理像素**；LauncherPlaceFit 返回的是**逻辑**坐标
;    （便于单测），落位 / 画布尺寸 / 鼠标命中换算统一用全局 LauncherScale —— 它由 LauncherOpen
;    按**同一个** LauncherAnchorPoint 先算好（见 DpiScaleAt）。
; ⚠️ 因此锚点必须由调用方传进来复用（ax/ay）：LauncherOpen 先用它算 LauncherScale，若这里再取一次，
;    两次之间前台窗口一切换就会「scale 取自 A 屏、工作区取自 B 屏」—— 又变成双源，
;    与上面那条「按同一锚点取工作区」的约束正好相反。省略（测试等场景）时才自己取一次。
; 几何本身在 Layout.ahk 的 LauncherPlaceFit（纯函数，可单测）；
; 这里只负责「取锚点 → 取工作区 → 落位」这三步，并写本次会话的可用高度上限 LauncherMaxH
; （窗口高度随内容无限增长时，1366×768 这类屏幕上底边会被任务栏压住，连「空格 搜文件」
; 这条唯一入口都看不见）。
LauncherPlace(&x, &y, ax := "", ay := "") {
    global LAUNCHER_W, LauncherScale, LauncherMaxH, LauncherMaxHOverride
    if (ax = "" || ay = "") {
        ax := 0, ay := 0
        LauncherAnchorPoint(&ax, &ay)
    }
    WorkAreaAt(ax, ay, &wl, &wt, &wr, &wb)
    plan := LauncherPlaceFit(wl, wt, wr, wb, LauncherScale)
    x := plan["x"]
    y := plan["y"]
    LauncherMaxH := (LauncherMaxHOverride > 0) ? LauncherMaxHOverride : plan["maxH"]
    LauncherLogPlacement(ax, ay, LauncherScale, wl, wt, wr, wb, x, y)
}

; 落位诊断日志（多屏落错时才看得出「锚点是谁、命中哪块屏、DPI 口径是否同源」）。
; 只在 DEBUG_LOG_ENABLED 打开时落盘（DebugLog 内部判断），正式使用零额外文件写入。
; 只写一行：每块屏的矩形明细见 LauncherLogMonitors（仅在实际落错屏时才打，否则日志涨得太快）。
LauncherLogPlacement(ax, ay, scale, wl, wt, wr, wb, lx, ly) {
    global LauncherAnchorSource, LauncherDpiCtx
    DebugLog("启动器: 落位 锚点=" LauncherAnchorSource "(" ax "," ay ")"
        " 命中屏=" MonitorIndexAt(ax, ay) "/" MonitorGetCount()
        " PMv2=" (LauncherDpiCtx ? 1 : 0)
        " scale=" Format("{:.3f}", scale)
        " 工作区=" wl "," wt "," wr "," wb
        " 逻辑落点=" lx "," ly)
}

; 各显示器全屏/工作区矩形（落错屏时才调用）
LauncherLogMonitors() {
    Loop MonitorGetCount() {
        MonitorGet(A_Index, &ml, &mt, &mr, &mb)
        MonitorGetWorkArea(A_Index, &al, &at, &ar, &ab)
        DebugLog("启动器: 显示器 " A_Index " 全屏=" ml "," mt "," mr "," mb
            " 工作区=" al "," at "," ar "," ab)
    }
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
    global LauncherGui, LauncherPal
    if !LauncherGui
        return
    LauncherGui.BackColor := LauncherPal["surface"]
    LauncherApplyEditColors()
    ; 立刻重画整窗，否则要先输入一个字才看到新配色
    LauncherPaintFrame()
}

; 输入框配色（底色画刷 + 文字色）。单独成函数是因为它必须能早于 Show 调用：
; Edit 是原生控件、默认白底，画刷不先备好，窗口第一次绘制就会看到一条白色横条。
LauncherApplyEditColors() {
    global LauncherPal, LauncherEditBrush, LauncherEditBk, LauncherEditFg
    pal := LauncherPal
    ; 输入框文字 = 主文字、底色 = 卡片表面（与绘制层窗口底同色，看不出接缝）
    LauncherEditBk := LauncherColorRef(pal["surface"])
    LauncherEditFg := LauncherColorRef(pal["text"])
    if LauncherEditBrush {
        try DllCall("gdi32\DeleteObject", "ptr", LauncherEditBrush)
        LauncherEditBrush := 0
    }
    try LauncherEditBrush := DllCall("gdi32\CreateSolidBrush", "uint", LauncherEditBk, "ptr")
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
LauncherCanvasCreate(hLogical) {
    global LauncherScale, LauncherCanvasScale, LAUNCHER_W
    LauncherPaintEnsure()      ; GDI+ 必须先启动：否则 Gdip_CreateBitmap 静默返回 0，整窗空白
    pw := Round(LAUNCHER_W * LauncherScale)
    ph := Round(hLogical * LauncherScale)
    bitmap := 0
    try bitmap := Gdip_CreateBitmap(pw, ph, 0x26200A)   ; PixelFormat32bppARGB
    catch as err {
        DebugLog("启动器: 建画布位图失败 - " err.Message)
        bitmap := 0
    }
    ; 记下建这张位图时用的缩放：LauncherApplySize 的早退要靠它判断「尺寸是否真的同源」
    LauncherCanvasScale := LauncherScale
    return bitmap
}

; 窗口高度随内容变：先挪窗口与画布，再重建同尺寸位图。
;   hLogical 与 LauncherWinH 都是**逻辑**像素（与 Layout.ahk 的几何同单位），
;   交给窗口 / 控件时经 LauncherPx 换成物理像素；位图尺寸则由 LauncherCanvasCreate 乘 scale。
;   ⚠️ 旧位图可以立刻释放，但**旧 HBITMAP 不能**：控件此刻仍引用它，
;      等 PaintFrame 换上新图后由它删旧的（见 PaintFrame 末尾）。
LauncherApplySize(hLogical) {
    global LauncherGui, LauncherCanvas, LauncherCanvasBitmap, LauncherWinH, LAUNCHER_W
    global LauncherScale, LauncherCanvasScale
    if !LauncherGui || !hLogical
        return false
    ; 早退必须同时比「高度」与「建图时的缩放」：新机器空首页算出的高度恰好等于
    ; LAUNCHER_MIN_H（也就是开窗时的 LauncherWinH），只比高度就会早退，位图整场会话
    ; 按旧缩放用（125% 屏上右下大片空白且零日志）。加上 scale 比较后，顺序类错误会自愈。
    if (hLogical = LauncherWinH && LauncherCanvasBitmap && LauncherCanvasScale = LauncherScale)
        return false
    LauncherWinH := hLogical
    try LauncherGui.Move(, , LauncherPx(LAUNCHER_W), LauncherPx(hLogical))
    if IsObject(LauncherCanvas)
        try LauncherCanvas.Move(0, 0, LauncherPx(LAUNCHER_W), LauncherPx(hLogical))
    oldBmp := LauncherCanvasBitmap
    LauncherCanvasBitmap := LauncherCanvasCreate(hLogical)
    if oldBmp
        try Gdip_DisposeImage(oldBmp)
    ; 高度变了，圆角区域也要按新尺寸重设
    LauncherApplyChrome()
    return true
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
    global LauncherPal, LauncherScale, LauncherBuilt
    if !LauncherBuilt || !IsObject(LauncherCanvas) || !LauncherCanvasBitmap
        return
    if !LauncherView.Count
        return
    Critical("On")
    try {
        g := Gdip_GraphicsFromImage(LauncherCanvasBitmap)
        if !g
            return
        try LauncherPaint(g, LauncherScale, LauncherView, LauncherPal, LauncherLayout())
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
;   目标：按「绘制时真正的像素尺寸」取图，一次取好、一次缩放，绝不二次重采样。
;   旧方案的糊点：ImageList 只给 40×40（= 32 逻辑 × 125%），网格却按 50 物理像素画，
;   40→50 这一次重采样由 GDI+ 默认的双线性完成 —— 看起来就是「图标发虚」。
;   现在源图按 256 取、直接缩到目标像素（50），源：目标 ≈ 5:1 的高质量下采样。
;
;   探针实测（tmp/_tmp_icon_*.ahk，AutoHotkey64 v2.0.26，本机 125% DPI）：
;     ① PrivateExtractIconsW **不能**直接喂 .lnk：本机 6 个开始菜单 .lnk 在 256/128/48/32
;        四档全部 cnt=0、无 HICON；先解析 TargetPath 再喂同一个 exe 则四档全中。
;        ⇒ .lnk 必须先经 WScript.Shell 解析 TargetPath（约 1.3 ms/次），这条路径必须保留。
;     ② 256 档拿到的是**真 256**，不是小图放大：拉普拉斯高频能量 vs「48 双三次放大到 256」
;        实测 5 个 exe 的比值为 2.0 / 2.2 / 2.9 / 3.7 / 4.2（比值≈1 才是纯放大）。
;     ③ UWP（shell:AppsFolder\<AUMID>）走 IShellItemImageFactory 可用：GetImage 单次仅
;        0.17 ms，但 SHCreateItemFromParsingName 建工厂要 6~15 ms（首个 47 ms）——所以必须
;        惰性取、取完缓存，不能让首屏为它排队。⚠️ 该接口对 UWP 有上限：本机请求 100/256
;        最多也只得到 44~55 px。请求 50 时 Terminal/设置给 55、PowerShell/安全中心只给 44，
;        后者由 LauncherIconScale 放大到 50（1.14×）——这是全链路**唯一**的放大环节，
;        属平台资产限制，不是没接对；能接受的底线是「别再拿 40 放大 1.25 倍」。
;     ④ 单次「提取 + 缩放到 50」总耗时（10 次平均）：普通 exe 2.2~2.5 ms，UWP 6~15 ms；
;        缓存命中时 0（只是一次 Map 查表）。
; ------------------------------------------------------------------

; 取图尺寸阶梯：从大到小试，拿第一个非 0 的 HICON。
; 先 256 是因为「256 缩到 50」远比「48 缩到 50」清晰；128 兜住只带中图的程序，
; 48/32 是最后兜底（很老的程序只带小图，总比没有强）。
LAUNCHER_ICON_SIZES := [256, 128, 48, 32]

; 统一入口：返回**正好 px×px** 的 Gdip 位图（0 = 取不到图，绘制侧退回「色块 + 首字」）。
;   px 是**物理像素**（绘制侧已乘过 scale）；「源图 → px」在这一处只采样一次：
;   普通项是 256→50 / 256→28 的下采样；UWP 若只给 44 则是 44→50 的 1.14×（平台上限，见上）。
;   惰性 + 进程内缓存：同一项同一尺寸只提取一次；窗口关闭时由 LauncherIconCacheRelease() 释放。
;   ⚠️ 返回的位图**归缓存所有**：调用方只能拿它去画，不得 Gdip_DisposeImage / 改像素；
;      要释放只能整批走 LauncherIconCacheRelease()（否则缓存里会留下野指针，下一帧直接崩）。
LauncherIconBitmap(item, px) {
    global LauncherIconBitmaps
    px := Round(px)
    if (px < 8 || !IsObject(item))
        return 0
    desc := LauncherIconDesc(item)
    if !LauncherIconEligible(desc)
        return 0
    key := StrLower(desc.path) "|" px
    if LauncherIconBitmaps.Has(key)
        return LauncherIconBitmaps[key]
    ; Gdip 必须已启动；本函数也可能被单测直接调用（不经 Paint），故在此兜一层
    LauncherPaintEnsure()
    bmp := 0
    try bmp := LauncherIconRender(desc, px)
    catch as err {
        bmp := 0
        DebugLog("启动器: 取图标失败 [" desc.path "] - " err.Message)
    }
    LauncherIconBitmaps[key] := bmp
    return bmp
}

; 取图需要的三元组 {kind, path, isDir}：
;   显示项（LauncherDisplayItem）只带 kind 等展示字段，path / isDir 在 src 指向的原始索引项里；
;   文件项反过来 —— kind 在显示项（"file"）、src 里的文件对象没有 kind。
;   两边都可能各缺一半，所以在这里合并成一份，别让调用方各自猜。
LauncherIconDesc(item) {
    desc := {kind: LauncherItemProp(item, "kind")
        , path: LauncherItemProp(item, "path")
        , isDir: LauncherItemProp(item, "isDir", false)}
    if (desc.path = "") {
        src := LauncherItemProp(item, "src", 0)
        if IsObject(src) {
            desc.path := LauncherItemProp(src, "path")
            if (desc.kind = "")
                desc.kind := LauncherItemProp(src, "kind")
            if !desc.isDir
                desc.isDir := LauncherItemProp(src, "isDir", false)
        }
    }
    return desc
}

; 该项有没有「真图标」可取：判据是**展示类别**（type），不是 kind ——
;   引擎项 kind="web" 却真的有一个 .ico 缓存文件，只判 kind 就永远吃不到图标。
;   cmd / 网址 / 文件夹 / 空路径 一律没有：它们的 path 不是文件，FileExist 自然为假。
LauncherIconEligible(desc) {
    if !IsObject(desc) || desc.path = ""
        return false
    if (desc.kind = "uwp")
        return true                 ; 只有 AUMID，不判文件存在
    itype := LauncherKindToType(desc.kind)
    if (itype = "file") {
        if (desc.isDir || DirExist(desc.path))
            return false            ; 文件夹照旧无图标
        return FileExist(desc.path) ? true : false
    }
    ; app / manual：指向 exe / .lnk；engine：指向缓存下来的 favicon.ico
    ; url / cmd：path 是地址或命令文本，FileExist 为假 ⇒ 没有图标（行为与之前一致）
    return FileExist(desc.path) ? true : false
}

; 提取 + 缩放的完整链路：HICON（或 UWP 位图）→ Gdip 源位图 → px×px
LauncherIconRender(desc, px) {
    hIcon := 0
    hbm := 0
    if (desc.kind = "uwp") {
        hbm := LauncherUwpImageBitmap(desc.path, px)
        if !hbm
            return 0
    } else {
        target := LauncherIconSourcePath(desc.path)
        if (target = "")
            return 0
        hIcon := LauncherIconHicon(target)
        if !hIcon
            return 0
    }
    src := 0
    if hIcon {
        try src := Gdip_CreateBitmapFromHICON(hIcon)
        DllCall("DestroyIcon", "ptr", hIcon)        ; HICON 归我们所有，转换完即删
    } else {
        try src := Gdip_CreateBitmapFromHBITMAP(hbm)
        DllCall("gdi32\DeleteObject", "ptr", hbm)   ; HBITMAP 同样转换完即删
    }
    if !src
        return 0
    out := LauncherIconScale(src, px)
    Gdip_DisposeImage(src)
    return out
}

; 提取用的真实文件路径：返回 "" 表示「这一项没有可取图的目标」，调用方退回「色块 + 首字」。
;   .lnk 必须先解析成 TargetPath（实测 PrivateExtractIconsW 对 .lnk 返回 0，它不跟随快捷方式；
;   ExtractIconExW 同样返回 0），非 .lnk 则要求文件本身存在。
;   ⚠️ SubStr(s, -4) 才是「末尾四个字符，含点」（".lnk"）；写 -3 只拿到 "lnk"，
;      那个判断就恒为真 → 所有 .lnk 应用项都退回色块（真踩过：任务栏/桌面/开始菜单主体全无图标，
;      而 app 项在索引里几乎全是 .lnk，等于功能倒退，不只是画质没提升）。
LauncherIconSourcePath(path) {
    lower := StrLower(path)
    if (StrLen(lower) < 4 || SubStr(lower, -4) != ".lnk")
        return FileExist(path) ? path : ""
    return LauncherLinkTarget(path)
}

; .lnk → TargetPath（WScript.Shell 约 1.3 ms/次，只在缓存未命中时调用）
;   三条降级都返回 ""（→ 无图标，绝不抛错，也不会拿 .lnk 自己去撞 PrivateExtractIconsW）：
;     · TargetPath 为空（手工建的快捷方式 / 指向 AppUserModelID 的「应用快捷方式」）；
;     · 指向目录（FileExist 对目录也返回属性串，所以必须单独 DirExist 判掉，
;       否则会把目录喂给 PrivateExtractIconsW —— 结果虽然是 0，但白跑一轮 DllCall）；
;     · 指向不存在的目标（软件已卸载，快捷方式还留着）。
LauncherLinkTarget(linkPath) {
    global LauncherShell
    target := ""
    try {
        if !IsObject(LauncherShell)
            LauncherShell := ComObject("WScript.Shell")
        target := LauncherShell.CreateShortcut(linkPath).TargetPath
    } catch as err {
        DebugLog("启动器: 解析快捷方式失败 [" linkPath "] - " err.Message)
        return ""
    }
    if (target = "")
        return ""
    if DirExist(target)
        return ""
    return FileExist(target) ? target : ""
}

; 按 LAUNCHER_ICON_SIZES 依次 PrivateExtractIconsW，返回第一个非 0 的 HICON（0 = 都没有）
;   参数顺序：路径 / 图标序号 / 宽 / 高 / HICON 输出 / 图标 ID 输出 / 取几个 / flags；
;   末尾的 "uint" 是**返回类型**（取到的图标个数），不是第九个参数。
LauncherIconHicon(path) {
    global LAUNCHER_ICON_SIZES
    for px in LAUNCHER_ICON_SIZES {
        hIcon := 0
        iconId := 0
        try DllCall("PrivateExtractIconsW", "wstr", path, "int", 0, "int", px, "int", px
            , "ptr*", &hIcon, "uint*", &iconId, "uint", 1, "uint", 0, "uint")
        if hIcon
            return hIcon
    }
    return 0
}

; 源位图 → 正好 px×px（HighQualityBicubic）；返回新位图，源位图由调用方释放
;   常态是下采样（256→50、256→28）；只有 UWP 拿到的 44 档资产会比 px 小，这里就成放大 ——
;   宁可放大一档，也不要为了「理论纯洁」把 44 档 UWP 图标丢掉退回色块。
LauncherIconScale(src, px) {
    dst := Gdip_CreateBitmap(px, px)
    if !dst
        return 0
    g := Gdip_GraphicsFromImage(dst)
    if !g {
        Gdip_DisposeImage(dst)
        return 0
    }
    Gdip_SetInterpolationMode(g, 7)                                 ; HighQualityBicubic
    DllCall("gdiplus\GdipSetPixelOffsetMode", "ptr", g, "int", 2)    ; HighQuality：避免边缘半像素偏移
    Gdip_DrawImage(g, src, 0, 0, px, px)
    Gdip_DeleteGraphics(g)
    return dst
}

; UWP：只有 AUMID，走 IShellItemImageFactory::GetImage 直接拿目标尺寸的位图
;   SIIGBF_ICONONLY = 0x8（要图标而不是缩略图）。实测该 flag 对 UWP 有效，
;   但对普通文件（.exe/.lnk）返回 0x8004B200，所以本函数只给 kind="uwp" 用。
LauncherUwpImageBitmap(aumid, px) {
    pFactory := LauncherUwpImageFactory(aumid)
    if !pFactory
        return 0
    hbm := 0
    ; SIZE{cx, cy} 是两个 LONG，x64 按 8 字节值传递（高 4 字节 cy、低 4 字节 cx）
    sizeVal := ((px & 0xFFFFFFFF) << 32) | (px & 0xFFFFFFFF)
    try ComCall(3, pFactory, "int64", sizeVal, "int", 0x8, "ptr*", &hbm, "int")
    try ComCall(2, pFactory)      ; Release：工厂用完即还（COM 引用不能漏）
    return hbm
}

; SHCreateItemFromParsingName("shell:AppsFolder\<AUMID>", 0, IID_IShellItemImageFactory, &pFactory)
LauncherUwpImageFactory(aumid) {
    static iidBuf := 0
    if !iidBuf {
        iidBuf := Buffer(16, 0)
        DllCall("ole32\CLSIDFromString", "wstr"
            , "{bcc18b79-ba16-442f-80c4-8a59c30c463b}", "ptr", iidBuf, "int")
    }
    p := 0
    try DllCall("shell32\SHCreateItemFromParsingName", "wstr", "shell:AppsFolder\" aumid
        , "ptr", 0, "ptr", iidBuf.Ptr, "ptr*", &p, "int")
    return p
}

; 释放全部缓存的图标位图（窗口关闭时由 Paint.ahk 的 LauncherPaintRelease 调用）
LauncherIconCacheRelease() {
    global LauncherIconBitmaps
    for key, bmp in LauncherIconBitmaps
        if bmp
            try Gdip_DisposeImage(bmp)
    LauncherIconBitmaps := Map()
}

; 取显示项/索引项的字段：显示项是 Map，索引项是对象字面量，两种都要认
LauncherItemProp(item, name, def := "") {
    if !IsObject(item)
        return def
    if (Type(item) = "Map")
        return item.Has(name) ? item[name] : def
    if item.HasProp(name)
        return item.%name%
    return def
}

; ------------------------------------------------------------------
; 结果重排 / 选择 / 运行
; ------------------------------------------------------------------
LauncherRefresh() {
    global LauncherEdit, LauncherView
    if !IsObject(LauncherEdit)
        return
    LauncherBuildView(LauncherEdit.Value)
    LauncherApplySize(LauncherView["h"])
    LauncherPaintFrame()
}

; 文件结果的副标题：父目录（根目录下的条目就显示根本身）
LauncherFileSubtitle(item) {
    SplitPath(item.path, , &dir)
    dir := LauncherFileTrimDir(dir)
    return (dir = "") ? item.path : dir
}

; 首页单段「常用」的组装：按使用次数降序（门槛 2 次），最多 gridMax 项
; gridMax = 最多几项（两行 = LAUNCHER_GRID_MAX，一行 = layout["cols"]）。
; 单独成函数是因为「两行放不下就收成一行」要按同一份代码重建一次：
; 能不能装下由 LauncherFlow 试算，不在这里手写「固定开销 + 行高」的估算公式。
; 任务栏固定项不再单独成段（用户口径：首页只留「常用」）：它们照旧进索引、能搜到、能启动，
; 启动后照样计入使用次数 —— 攒够次数才会出现在首页，钉过但不怎么用的项不再白占位置。
LauncherBlankBuild(gridMax) {
    global LauncherItems, LAUNCHER_IDLE_TEXT, LAUNCHER_USAGE_MIN_COUNT
    secs := []
    secItems := []
    ; 常用 = 纯次数排序（门槛 LAUNCHER_USAGE_MIN_COUNT 次，同次数按最近一次使用降序，
    ; 再按索引原序）；首页只有这一段，没有别的段可撞名，故满额取 gridMax 条、无需去重
    frequent := LauncherRankFrequent(LauncherItems, gridMax
        , LauncherItemUsageStat, LAUNCHER_USAGE_MIN_COUNT)
    items := LauncherItemsFromApps(frequent)
    empty := items.Length ? 0 : Map("t1", "还没有常用应用", "t2", LAUNCHER_IDLE_TEXT)
    secs.Push(Map("type", "grid", "title", "常用", "kind", "app", "count", items.Length, "empty", empty))
    secItems.Push(items)
    return Map("secs", secs, "items", secItems)
}

; Everything 异步结果到了：窗口还在就重刷（当前不是该分支时刷新也无副作用）
LauncherOnEverythingDone() {
    global LauncherGui
    if LauncherGui
        LauncherRefresh()
}

; 使用习惯加权：把 boost 计算包成具名函数再交给 Match.ahk
; （boost 只做同档位加权；「常用」段的排序另有 LauncherItemUsageStat，见 LauncherBlankBuild）
LauncherItemBoost(item) {
    return LauncherUsageBoost(item.name)
}

; 用量统计（次数 + 最后使用时刻）：交给 LauncherRankFrequent 做「常用」排序
LauncherItemUsageStat(item) {
    return LauncherUsageStat(item.name)
}

; ">" 前缀的伪条目：直接交给 cmd 执行整条命令
LauncherCommandItem(cmd) {
    item := {name: "运行命令：" cmd, path: cmd, kind: "cmd"}
    item.key := ""
    item.initials := ""
    item.pyFull := ""
    item.pyInitials := ""
    return item
}

; ------------------------------------------------------------------
; 第 1 步：解析关键字
;   返回 Map("kind", "blank"|"file"|"cmd"|"url"|"text", "q", ..., "url", ...)
; ------------------------------------------------------------------
LauncherParse(text) {
    global LauncherFileModeFlag, FileSearchEnabled
    t := Trim(text)
    ; 文件模式是「模式」不是「前缀」：空输入也要返回 file，
    ; 否则按空格后界面与首页毫无区别，LauncherFileActive 也会是 false（Esc 退化成关窗）
    if (LauncherFileModeFlag && FileSearchEnabled)
        return Map("kind", "file", "q", t)
    if (t = "")
        return Map("kind", "blank", "q", "")
    if (SubStr(t, 1, 1) = ">")
        return Map("kind", "cmd", "q", Trim(SubStr(t, 2)))
    if LauncherIsUrl(t)
        return Map("kind", "url", "q", t, "url", LauncherNormalizeUrl(t))
    return Map("kind", "text", "q", t)
}

; ------------------------------------------------------------------
; 展示项：绘制层与执行层共用的数据结构（字段齐全，避免到处判空）
;   kind: app / manual / uwp / file / cmd / web / url —— 「来源 / 启动通道」
;   type: app / engine / file / url / cmd ——      「展示与行为类别」（见 LauncherItemType）
;   src : 原始条目（app/file/cmd）；web 项存关键词；url 项为 0
;   图标不再在这里预先取（旧方案在此存 ImageList 序号）：绘制层按目标像素尺寸
;   惰性取图并缓存，见 LauncherIconBitmap。
;
; 为什么 kind 与 type 要分开：kind 决定「怎么启动、算不算常用、能不能提权」，
;   而「画成什么样、右键第一项叫什么、要不要去吃图标」只看展示类别。两件事混在一个
;   字段里，就会出现「引擎和网址都要 URL 启动，但引擎要像 app 一样排成磁贴」这种
;   无法用一个 kind 表达的诉求（本次需求的由来）。type 显式给了就用它，没给按 kind 派生，
;   老调用点一个都不用改。
; ------------------------------------------------------------------
LauncherDisplayItem(name, sub, kind, color, tag, alt, url, src, type := "") {
    return Map("name", name, "sub", sub, "kind", kind
        , "color", color, "tag", tag, "alt", alt, "url", url, "src", src, "flat", 0
        , "type", type)
}

; kind → 展示类别（显式 type 缺省时的派生规则）
;   web 是「网页搜索」这个**行为**的 kind 名，展示上它是引擎磁贴，故派生成 engine
LauncherKindToType(kind) {
    switch kind {
        case "file":
            return "file"
        case "cmd":
            return "cmd"
        case "url":
            return "url"
        case "web":
            return "engine"
    }
    return "app"        ; app / taskbar / desktop / quicklaunch / manual / uwp / 其它
}

; 展示与行为类别：一律走这个函数，别在各处再散着判 kind
;   显式 type 优先（引擎项就是这样把 kind="web" 与「像 app 一样画」分开的）；
;   否则按 kind 派生（老数据 / 索引项 / 单测夹具都只有 kind）。
LauncherItemType(item) {
    if !IsObject(item)
        return ""
    t := LauncherItemProp(item, "type")
    if (t != "")
        return t
    return LauncherKindToType(LauncherItemProp(item, "kind"))
}

LauncherItemsFromApps(apps) {
    items := []
    for a in apps
        items.Push(LauncherDisplayItem(a.name, "", a.kind, "", SubStr(a.name, 1, 1), "", "", a))
    return items
}

LauncherItemsFromFiles(files) {
    items := []
    for f in files {
        ; 内置文件搜索会把开始菜单应用一起返回（FileSearch.LauncherAppMatches），
        ; 应用项没有 isDir：按原 kind 走，执行时才进得对通道（.lnk / uwp / 手写命令）
        kind := (IsObject(f) && f.HasProp("kind")) ? f.kind : "file"
        isDir := IsObject(f) && (kind = "file") && f.HasProp("isDir") && f.isDir
        tag := isDir ? "DIR" : LauncherFileExtTag(f.path)
        item := LauncherDisplayItem(f.name, LauncherFileSubtitle(f), kind
            , LauncherFileColor(tag), tag, "", "", f)
        item["isDir"] := isDir      ; 文件夹不吃图标（见 LauncherIconEligible）
        items.Push(item)
    }
    return items
}

; 引擎的展示顺序：**默认引擎排第一**，其余按引擎表顺序
;   为什么这么排（2026-11 用户拍板「两个引擎磁贴并排」）：Alt+1 / Alt+2 的下标 =
;   屏幕上从左到右的第 N 格。视觉与快捷键因此天然对齐，用户不必先记住「默认引擎算第几个」；
;   代价是换过默认引擎之后两家在网格里的位置会互换 —— 但那正是「默认引擎排最左」这条
;   视觉约定本身，所以两处口径永远一致。
;   ⚠️ 展示顺序的**唯一来源**就是这个函数：LauncherItemsFromEngines 与 LauncherPickEngine
;      都必须用它，否则「Alt+N 打中的是屏幕上第 N 格」这条契约会在某一条路径上悄悄失配。
LauncherEnginesOrdered() {
    engines := LauncherWebEngines()
    activeId := LauncherEngineActive()
    ordered := []
    first := LauncherWebEngineById(activeId)
    if IsObject(first)
        ordered.Push(first)              ; 默认引擎排最左
    for e in engines
        if (e["id"] != activeId)
            ordered.Push(e)              ; 其余按引擎表顺序（当前只有一家）
    return ordered
}

; 出**全部**引擎各一项：两个磁贴并排显示，点哪个就用哪个搜（默认引擎在最左）
;   引擎项 = kind 仍为 "web"（「不进常用」「不给提权/定位」「Run 走 url」全部保持原状）
;            + type 为 "engine"（绘制按 app 同款磁贴、右键第一项写「搜索」）
;            + path 指向缓存 favicon（LauncherIconDesc 从 Map 里读 path，图标管线不用改）
;            + alt 留空：界面上不再有键帽，键帽语义改由「Alt+N 对应从左到右第 N 格」接管
;              （两家的磁贴都在眼前，把其中一家收进键帽只会让人少看见一个入口）
LauncherItemsFromEngines(keyword) {
    ; 顺带拉一次后台下载：不缺图标 / 本会话已试过时立刻返回，成本只有几次 FileExist
    try LauncherWebIconEnsure()
    catch as err
        DebugLog("启动器: 检查引擎图标缓存失败 - " err.Message)
    items := []
    for e in LauncherEnginesOrdered() {
        item := LauncherDisplayItem(e["name"], "「" keyword "」· " e["host"], "web"
            , e["color"], e["short"], "", LauncherWebSearchUrl(e, keyword), keyword, "engine")
        item["path"] := LauncherWebIconFile(e["id"])   ; 官网 favicon 的本地缓存路径（可能还没下载）
        items.Push(item)
    }
    return items
}

; 当前引擎（首次调用读一次偏好；文件丢了就回退第一个）
LauncherEngineActive() {
    global LauncherActiveEngineId, LAUNCHER_PREFS_FILE
    if (LauncherActiveEngineId != "")
        return LauncherActiveEngineId
    saved := ""
    try saved := LauncherWebEngineLoad(LAUNCHER_PREFS_FILE)
    engines := LauncherWebEngines()
    LauncherActiveEngineId := IsObject(LauncherWebEngineById(saved)) ? saved : engines[1]["id"]
    return LauncherActiveEngineId
}

; 切换并记住（写失败也不影响本次使用）
LauncherEngineSet(id) {
    global LauncherActiveEngineId, LAUNCHER_PREFS_FILE
    LauncherActiveEngineId := id
    try LauncherWebEngineSave(id, LAUNCHER_PREFS_FILE)
}

LauncherItemsFromUrl(url) {
    return [LauncherDisplayItem(LauncherUrlHost(url), url, "url", "", "", "", url, 0)]
}

; 文件类型标签（图标色块里显示）：扩展名去点、取前 3 位大写
LauncherFileExtTag(path) {
    SplitPath(path, , , &ext)
    ext := StrUpper(ext)
    if (ext = "")
        return "FILE"
    return SubStr(ext, 1, 3)
}

; 文件图标底色：按常见类型给色，其余中性灰
LauncherFileColor(tag) {
    switch tag {
        case "DOC", "RTF":
            return "2B579A"
        case "XLS", "CSV":
            return "217346"
        case "PPT":
            return "D24726"
        case "PDF":
            return "C0392B"
        case "TXT", "LOG":
            return "5B6670"
        case "MD":
            return "6B7280"
        case "PNG", "JPG", "GIF", "BMP":
            return "8E44AD"
        case "ZIP", "RAR", "7Z":
            return "B7791F"
        case "EXE", "MSI", "BAT", "CMD", "AHK":
            return "3A7BD5"
        case "HTM", "HTX":
            return "E44D26"
        case "DIR":
            return "E0A526"
    }
    return "7A7F87"
}

; ------------------------------------------------------------------
; 第 2 步：组装分段（三条分支在这一个函数里看全）
; ------------------------------------------------------------------
LauncherBuildView(text) {
    global LauncherItems, LauncherSections, LauncherRows, LauncherView, LauncherResults
    global LauncherSel, LauncherSelRow, LauncherSelCol, LauncherHoverR, LauncherHoverC
    global LauncherFileActive, LauncherFileQuery, LauncherLastQuery, LauncherMaxH
    global FileSearchEnabled
    global LAUNCHER_GRID_MAX, LAUNCHER_FILE_LIST_MAX, LAUNCHER_EMPTY_TEXT, LAUNCHER_IDLE_TEXT
    global LAUNCHER_FILE_GUIDE_TEXT, LAUNCHER_FILE_SCANNING_TEXT

    layout := LauncherLayout()
    ; 查询文本变了就把选中重置到第一项；异步刷新（Everything / 索引重建）不重置，
    ; 否则用户正在用方向键挑文件时会被后台刷新打断
    if (text != LauncherLastQuery) {
        LauncherLastQuery := text
        LauncherSelRow := 0
        LauncherSelCol := 0
    }
    p := LauncherParse(text)
    mode := p["kind"]
    LauncherFileActive := (mode = "file")
    LauncherFileQuery := (mode = "file") ? p["q"] : ""

    secs := []
    secItems := []

    if (mode = "blank") {
        ; 首页单段「常用」的组装见 LauncherBlankBuild；能不能放两行由 LauncherFlow 试算决定
        ; （窗口高度有上限时，两行网格会让底部的「空格 搜文件」被任务栏压住 —— 那是文件搜索唯一入口）
        blank := LauncherBlankBuild(LAUNCHER_GRID_MAX)
        if (LauncherMaxH > 0 && LauncherFlow(layout, blank["secs"])["h"] > LauncherMaxH)
            blank := LauncherBlankBuild(layout["cols"])
        secs := blank["secs"]
        secItems := blank["items"]
    } else if (mode = "file") {
        if (p["q"] = "") {
            items := []
            empty := Map("t1", "文件搜索", "t2", LAUNCHER_FILE_GUIDE_TEXT)
        } else {
            ; ⚠️ 查询范围永远取满 LAUNCHER_FILE_LIST_MAX：LauncherFileSearch 会把「本次 limit 内的
            ;    结果」写进 LauncherFileSearchLastPaths，那份集合是下一次按键「命中缩小」的输入
            ;    （FileSearch.ahk 的 restrictMap）。在这里按屏幕高度缩小 limit，会让「多打一个字
            ;    结果反而变少」。显示条数由下面统一的高度预算截断。
            files := LauncherFileSearch(p["q"], LAUNCHER_FILE_LIST_MAX)
            try LauncherEverythingQuery(p["q"], LAUNCHER_FILE_LIST_MAX)
            items := LauncherItemsFromFiles(files)
            if items.Length
                empty := 0
            else {
                ; 首次扫盘还没建好索引时，空态要说「正在建立索引」，别让用户以为真的没有
                emptyText := LauncherFileIndexScanning() ? LAUNCHER_FILE_SCANNING_TEXT : "换个关键词试试"
                empty := Map("t1", LAUNCHER_EMPTY_TEXT, "t2", emptyText)
            }
        }
        secs.Push(Map("type", "list", "title", items.Length ? "文件" : "文件搜索", "kind", "file"
            , "count", items.Length, "empty", empty))
        secItems.Push(items)
    } else if (mode = "cmd") {
        items := []
        if (p["q"] != "") {
            items := LauncherItemsFromApps([LauncherCommandItem(p["q"])])
            items[1]["name"] := p["q"]
            items[1]["sub"] := "cmd /c " p["q"]
        }
        empty := items.Length ? 0 : Map("t1", "输入命令后回车执行", "t2", "以 > 开头，整条交给 cmd 执行")
        secs.Push(Map("type", "list", "title", "命令", "kind", "cmd", "count", items.Length, "empty", empty))
        secItems.Push(items)
    } else if (mode = "url") {
        secs.Push(Map("type", "list", "title", "网页直达", "kind", "url", "count", 1, "empty", 0))
        secItems.Push(LauncherItemsFromUrl(p["url"]))
        engines := LauncherItemsFromEngines(p["q"])
        ; 引擎段是 app 同款 grid 磁贴（两个引擎同一行并排）：以前是并排宽卡片的 "row" 段，
        ; 而 LauncherFlowHit 的 row 分支要读 sec["padW"]（view 段没有这个键）→ 引擎上右键
        ; 直接抛 "Item has no value"。改走 grid 分支后命中恢复，不需要任何补丁式修法。
        secs.Push(Map("type", "grid", "title", "网页搜索", "kind", "web", "count", engines.Length, "empty", 0))
        secItems.Push(engines)
    } else {
        q := p["q"]
        apps := LauncherRank(LauncherItems, LauncherNormalizeQuery(q), LAUNCHER_GRID_MAX, LauncherItemBoost)
        if apps.Length {
            ; C：应用与引擎**同一段**网格 —— 两个引擎磁贴并排垫在应用项之后
            ;   为什么合并（2026-11 用户拍板）：单独成段时引擎要多占一个段头（26px）+ 段间（6px），
            ;   1366×768@150% 那档可用高度只有 331，两段要 376 装不下 → 引擎被高度过滤掉，
            ;   「换引擎入口」在界面上直接消失。并进同一段后 1 行只要 240，装得下。
            ;   顺序：应用在前、引擎垫底 —— 默认选中第一格仍是匹配最好的应用，回车不会变成搜索；
            ;   两个引擎（默认引擎在前，见 LauncherEnginesOrdered）永远成对出现、永远垫底。
            appItems := LauncherItemsFromApps(apps)
            engineItems := LauncherItemsFromEngines(q)
            cols := layout["cols"]
            ; 合并后总数按「两行」封顶（cols×2）：网格的设计上限本来就是两行（LAUNCHER_GRID_MAX），
            ; 而 14 项（12 应用 + 2 引擎）会多出一个只放引擎的第 3 行 —— 那一行既白占 104px，
            ; 又会让「两行本来装得下」的屏误判成装不下，把应用砍到只剩 5 个。
            ; **封顶只砍应用，绝不砍引擎**：keepApps 恒等于「两行格数 − 引擎占的格数」（现在 = 10）。
            maxItems := cols * 2
            keepApps := Min(appItems.Length, maxItems - engineItems.Length)
            if (keepApps < 0)
                keepApps := 0
            if (keepApps < appItems.Length) {
                capped := []
                Loop keepApps
                    capped.Push(appItems[A_Index])
                appItems := capped
            }
            mergedItems := []
            for it in appItems
                mergedItems.Push(it)
            for it in engineItems
                mergedItems.Push(it)
            gridSec := Map("type", "grid", "title", "应用", "kind", "app"
                , "count", mergedItems.Length, "empty", 0)
            ; 项数超过一行时先试算「这段能不能一条不少地显示」：
            ;   ⚠️ 判据必须是「一条都不能少」，不能只数行数 —— 少一条时被丢的恰好可能是引擎。
            if (LauncherMaxH > 0 && mergedItems.Length > cols) {
                cTrial := LauncherFlow(layout, [gridSec], LauncherMaxH)
                kept := 0
                if cTrial["secs"].Length
                    for rowGeo in cTrial["secs"][1]["rows"]
                        kept += rowGeo["count"]
                if (kept < mergedItems.Length) {
                    ; 两行装不下 → 收成一行：**牺牲应用格也要留住两个引擎** —— 引擎是唯一的搜索入口
                    ; （界面上没有第二个地方能点到它），少显示一个应用只是「靠后的那名看不见」，
                    ; 而且继续打字缩小范围就能找回来。收行后 = (cols − 引擎占格数) 应用 + 2 引擎，
                    ; 现在即 4 应用 + 2 引擎（引擎占的格数由 engineItems.Length 决定，别写死）。
                    keep := Min(Max(cols - engineItems.Length, 0), appItems.Length)
                    trimmed := []
                    Loop keep
                        trimmed.Push(appItems[A_Index])
                    for it in engineItems
                        trimmed.Push(it)
                    mergedItems := trimmed
                    gridSec["count"] := mergedItems.Length
                }
            }
            secs.Push(gridSec)
            secItems.Push(mergedItems)
        } else {
            ; B：两个引擎磁贴并排一行在上、文件列表在下（引擎必须保住：没有任何应用结果时它就是主入口）
            engines := LauncherItemsFromEngines(q)
            secs.Push(Map("type", "grid", "title", "网页搜索", "kind", "web", "count", engines.Length, "empty", 0))
            secItems.Push(engines)
            ; 文件段只在「启用文件搜索」时出现：设置页承诺「关闭只影响文件模式」，
            ; 这里若照样渲染文件段（还照发 Everything 查询）就与承诺不符
            if FileSearchEnabled {
                ; 查询范围取满（理由同文件模式分支：limit 会进「命中缩小」的 restrictMap）
                files := LauncherFileSearch(q, LAUNCHER_FILE_LIST_MAX)
                try LauncherEverythingQuery(q, LAUNCHER_FILE_LIST_MAX)
                fileItems := LauncherItemsFromFiles(files)
                empty := fileItems.Length ? 0
                    : Map("t1", "没有匹配的文件", "t2", "按 ↵ 直接搜索「" q "」，或换个关键词")
                secs.Push(Map("type", "list", "title", fileItems.Length ? "文件" : "文件搜索", "kind", "file"
                    , "count", fileItems.Length, "empty", empty))
                secItems.Push(fileItems)
            }
        }
    }

    ; 高度预算：几何只有 LauncherFlow 一个口径 —— 放不下的行由它直接不生成（行过滤是主机制），
    ; 这里只把「实际留下的条数」回写到段与 items，让 countText / 结果条数 / flat 顺序三者一致
    ; （否则段标题会写「12 项」而只显示 6 行，比不截断更误导）。
    ; ⚠️ 搜索调用已按 LAUNCHER_FILE_LIST_MAX 取满：把 limit 交回 LauncherFileSearch 会污染
    ;    下一次输入的「命中缩小」集合（FileSearch 会把本次 limit 内的结果记成 restrictMap）。
    geom := LauncherFlow(layout, secs, LauncherMaxH)
    if (LauncherMaxH > 0) {
        ; 被截断的尾部段：LauncherFlow 不会为它生成任何行，段整体丢弃（免得剩一个空标题）
        while (secs.Length > geom["secs"].Length) {
            secs.Pop()
            secItems.Pop()
        }
        for i, g in geom["secs"] {
            kept := 0
            for rowGeo in g["rows"]
                kept += rowGeo["count"]
            if (secs[i]["count"] = kept && secItems[i].Length = kept)
                continue
            if (secItems[i].Length > kept) {
                DebugLog(Format("启动器: 结果按可用高度截断，显示 {} 条（搜到 {} 条，可用高度 {}）"
                    , kept, secItems[i].Length, LauncherMaxH))
                secItems[i].RemoveAt(kept + 1, secItems[i].Length - kept)
            }
            secs[i]["count"] := kept
        }
        ; 条数变少后用真实段列表重算一次：h 变紧凑，view.h 与 sections 自洽
        ; （此时内容不会再被丢掉，所以不会反复）
        geom := LauncherFlow(layout, secs, LauncherMaxH)
    }

    ; 扁平全部项（Run / Reveal 按 flat 下标取）
    all := []
    for pairItems in secItems {
        for it in pairItems {
            all.Push(it)
            it["flat"] := all.Length
        }
    }
    LauncherResults := all

    ; 把 items 切成视觉行
    viewSecs := []
    rowItems := []
    for i, g in geom["secs"] {
        items := secItems[i]
        secEmpty := secs[i]["empty"]
        rows := []
        cursor := 0
        for rowGeo in g["rows"] {
            if secEmpty {
                rows.Push(Map("y", rowGeo["y"], "h", rowGeo["h"], "gi", -1, "count", 0, "items", [], "empty", secEmpty))
                continue
            }
            count := rowGeo["count"]
            chunk := []
            Loop count {
                chunk.Push(items[cursor + A_Index])
            }
            rows.Push(Map("y", rowGeo["y"], "h", rowGeo["h"], "gi", rowGeo["gi"], "count", chunk.Length, "items", chunk, "empty", 0))
            rowItems.Push(Map("type", secs[i]["type"], "si", i, "kind", secs[i]["kind"], "items", chunk))
            cursor += count
        }
        viewSecs.Push(Map("type", secs[i]["type"], "title", secs[i]["title"], "kind", secs[i]["kind"]
            , "countText", secs[i]["count"] ? secs[i]["count"] " 项" : ""
            , "headY", g["headY"], "headH", g["headH"], "rows", rows))
    }

    LauncherSections := viewSecs
    LauncherRows := rowItems

    ; 选中位置收敛到合法范围
    if (rowItems.Length = 0) {
        LauncherSelRow := 0
        LauncherSelCol := 0
    } else {
        if (LauncherSelRow >= rowItems.Length) {
            LauncherSelRow := 0
            LauncherSelCol := 0
        }
        if (LauncherSelCol >= rowItems[LauncherSelRow + 1]["items"].Length)
            LauncherSelCol := 0
    }
    LauncherHoverR := -1
    LauncherHoverC := -1

    LauncherView := Map(
        "mode", (mode = "url" || mode = "file" || mode = "cmd") ? mode : "app",
        "secs", viewSecs,
        "h", geom["h"],
        "selR", LauncherSelRow,
        "selC", LauncherSelCol,
        "hoverR", -1,
        "hoverC", -1,
        "badge", "",
        "statusLeft", "",
        "hint", LauncherHintTokens("none"))

    LauncherUpdateStatus(LauncherCurItem())
}

; ------------------------------------------------------------------
; 第 3 步：选中项 / 状态栏
; ------------------------------------------------------------------
LauncherCurRow() {
    global LauncherRows, LauncherSelRow
    if (LauncherSelRow < 0 || LauncherSelRow >= LauncherRows.Length)
        return 0
    return LauncherRows[LauncherSelRow + 1]
}

LauncherCurItem() {
    global LauncherSelCol
    row := LauncherCurRow()
    if !row
        return 0
    if (LauncherSelCol < 0 || LauncherSelCol >= row["items"].Length)
        return 0
    return row["items"][LauncherSelCol + 1]
}

; 更新状态栏（徽章 / 正文 / 键位提示），BuildView 与导航后共用
LauncherUpdateStatus(cur) {
    global LauncherStatusLeftText, LauncherStatusRightText, LauncherView
    global FileSearchEnabled, LauncherEdit
    badge := ""
    text := ""
    hintKind := "none"
    if IsObject(cur) {
        switch cur["kind"] {
            case "url":
                badge := "直达"
                text := cur["url"]
                hintKind := "url"
            case "web":
                badge := "网页"
                text := "用 " cur["name"] " 搜索：" cur["src"]
                hintKind := "web"
            case "file":
                badge := "文件"
                text := cur["src"].path
                hintKind := "file"
            case "cmd":
                badge := "命令"
                text := cur["src"].path
                hintKind := "file"
            default:
                badge := LauncherSourceLabel(cur["kind"])
                text := cur["src"].path
                hintKind := "app"
                ; 空输入首页：补一句「空格 搜文件」（文件模式唯一的入口）
                if FileSearchEnabled && IsObject(LauncherEdit) && LauncherEdit.Value = ""
                    hintKind := "appblank"
        }
    }
    ; 没有任何结果可选中（初始的「还没有使用记录」）：只提示空格入口
    if (!IsObject(cur) && FileSearchEnabled && IsObject(LauncherEdit) && LauncherEdit.Value = "")
        hintKind := "bspace"
    LauncherStatusLeftText := text
    LauncherStatusRightText := LauncherHintText(hintKind, cur)
    if LauncherView.Count {
        LauncherView["badge"] := badge
        LauncherView["statusLeft"] := text
        LauncherView["hint"] := LauncherHintTokens(hintKind, cur)
    }
}

; 二维导航：dx 同行内移动、dy 换行（跨段时列号夹取）
LauncherSelectMove(dx, dy) {
    global LauncherRows, LauncherSelRow, LauncherSelCol, LauncherHoverR, LauncherHoverC
    global LauncherSel, LauncherView
    if !LauncherRows.Length
        return
    moved := false
    if (dx) {
        count := LauncherRows[LauncherSelRow + 1]["items"].Length
        col := LauncherSelCol + dx
        if (col < 0)
            col := 0
        if (col > count - 1)
            col := count - 1
        if (col != LauncherSelCol) {
            LauncherSelCol := col
            moved := true
        }
    }
    if (dy) {
        row := LauncherSelRow + dy
        if (row < 0)
            row := 0
        if (row > LauncherRows.Length - 1)
            row := LauncherRows.Length - 1
        if (row != LauncherSelRow) {
            LauncherSelRow := row
            count := LauncherRows[row + 1]["items"].Length
            if (LauncherSelCol > count - 1)
                LauncherSelCol := count - 1
            moved := true
        }
    }
    if !moved
        return
    LauncherHoverR := -1
    LauncherHoverC := -1
    cur := LauncherCurItem()
    LauncherSel := IsObject(cur) ? cur["flat"] : 0
    LauncherView["selR"] := LauncherSelRow
    LauncherView["selC"] := LauncherSelCol
    LauncherView["hoverR"] := -1
    LauncherView["hoverC"] := -1
    LauncherUpdateStatus(cur)
    LauncherPaintFrame()
    LauncherIdleTouch()
}

; 键位提示的单一来源（绘制 token 与测试断言的文本都由这里派生）
LauncherHintSpec(kind, item := 0) {
    if (kind = "url")
        return [Map("keys", ["↵"], "label", "打开网页"), Map("keys", ["esc"], "label", "关闭")]
    if (kind = "web") {
        ; 两个引擎磁贴都在眼前（并排一行），点哪个就用哪个搜 —— 不再需要「换引擎」提示；
        ; 键帽语义改由「Alt+N 对应从左到右第 N 格」接管，故这里也不读 item["alt"]。
        return [Map("keys", ["↵"], "label", "搜索"), Map("keys", ["esc"], "label", "关闭")]
    }
    if (kind = "file")
        return [Map("keys", ["↑", "↓"], "label", "选择"), Map("keys", ["↵"], "label", "打开")
            , Map("keys", ["esc"], "label", "关闭")]
    if (kind = "none")
        return [Map("keys", ["esc"], "label", "关闭")]
    if (kind = "bspace")
        ; 一条结果都没有时也别把入口藏起来：只剩两条提示
        return [Map("keys", ["空格"], "label", "搜文件"), Map("keys", ["esc"], "label", "关闭")]
    if (kind = "appblank")
        ; 空输入首页：文件搜索唯一的入口就是空格，不提示等于没人知道
        return [Map("keys", ["←", "→", "↑", "↓"], "label", "选择"), Map("keys", ["↵"], "label", "运行")
            , Map("keys", ["空格"], "label", "搜文件"), Map("keys", ["esc"], "label", "关闭")]
    return [Map("keys", ["←", "→", "↑", "↓"], "label", "选择"), Map("keys", ["↵"], "label", "运行")
        , Map("keys", ["esc"], "label", "关闭")]
}

LauncherHintTokens(kind, item := 0) {
    tokens := []
    spec := LauncherHintSpec(kind, item)
    for gi, group in spec {
        if (gi > 1)
            tokens.Push(Map("t", " · "))
        for key in group["keys"]
            tokens.Push(Map("k", key))
        tokens.Push(Map("t", " " group["label"]))
    }
    return tokens
}

LauncherHintText(kind, item := 0) {
    text := ""
    spec := LauncherHintSpec(kind, item)
    for gi, group in spec {
        if (gi > 1)
            text .= " · "
        for key in group["keys"]
            text .= key
        text .= " " group["label"]
    }
    return text
}

LauncherSourceLabel(kind) {
    switch kind {
        case "taskbar":
            return "任务栏"
        case "desktop":
            return "桌面"
        case "quicklaunch":
            return "快速启动"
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

; 执行当前/指定项
; item：要执行的展示项（0 = 取当前选中项）；asAdmin：是否以管理员身份启动（右键菜单第二项）
LauncherRun(item := 0, asAdmin := false) {
    if !IsObject(item)
        item := LauncherCurItem()
    if !IsObject(item)
        return
    kind := item["kind"]
    src := item["src"]
    ; 提权动词：AHK Run 的 *RunAs 会走 ShellExecute 的 runas，弹 UAC 由系统负责
    verb := asAdmin ? "*RunAs " : ""
    ; 先关窗再启动：避免新程序被置顶浮窗挡在后面
    LauncherClose()
    succeeded := false
    try {
        if (kind = "url" || kind = "web")
            Run(verb item["url"])                           ; 浏览器打开（含引擎搜索）
        else if (kind = "cmd")
            Run(verb "`"" A_ComSpec "`" /c " item["src"].path)
        else if (kind = "file")
            LauncherRunFile(src, verb)                      ; 文件夹直接打开，文件交给关联程序
        else if (kind = "uwp")
            LauncherRunUwp(src.path)                        ; shell:AppsFolder\<AppID>（UWP 不支持提权）
        else
            Run(verb "`"" src.path "`"")                    ; .lnk / 手写命令行 / 网址
        succeeded := true
    } catch as err {
        DebugLog("启动器: 运行失败 [" item["name"] "] asAdmin=" (asAdmin ? 1 : 0) " - " err.Message)
        ; UAC 被取消时系统报的就是这句用户话术，别再叠加一层「启动失败」的惊慌
        hint := asAdmin ? "未以管理员身份启动：" : "启动失败："
        ToolTip(hint err.Message)
        SetTimer(() => ToolTip(), -3000)
    }
    ; 使用记录（「常用」）只收「应用」：文件、命令、网页搜索都不算
    ; 任务栏 / 桌面 / 快速启动 的快捷方式同样是应用，一并计入 —— 任务栏固定项不再单独成段，
    ; 只有在「常用」里攒够次数（≥2 次）才会出现在首页
    if succeeded && (LauncherKindIsApp(kind) || kind = "uwp")
        LauncherUsageRecord(item["name"])
}

; 打开文件 / 文件夹：文件夹直接 Run(path)，文件用引号包住交给 ShellExecute
; ⚠️ isDir 只有内置文件索引 / Everything 给的条目才有（开始菜单应用项没有这个字段），
;    直接读会抛「no property named isDir」，故先判 HasProp
LauncherRunFile(item, verb := "") {
    if (item.HasProp("isDir") && item.isDir)
        Run(verb item.path)
    else
        Run(verb "`"" item.path "`"")
}

; 项菜单是否支持「用管理员打开」：文件夹 / 网址 / UWP 都不成立
;   文件夹提权等于再起一个 explorer 进程，语义上不是用户要的「以管理员身份打开这个目录」；
;   网址由浏览器承接，提权没有意义；UWP 走 AppsFolder 激活，不接受 runas。
; 其余（.lnk / exe / 手写命令 / 普通文件）走 ShellExecute 的 runas，由系统弹 UAC。
LauncherCanRunAsAdmin(item) {
    if !IsObject(item)
        return false
    kind := item["kind"]
    if (kind = "url" || kind = "web" || kind = "uwp")
        return false
    ; 文件夹判定看原始条目（src 是 FileIndex 造的对象字面量，isDir 在它身上；
    ; 展示项是 Map，isDir 只是键，HasProp 读不到，别在展示项上判）
    src := item["src"]
    if (kind = "file" && IsObject(src) && src.HasProp("isDir") && src.isDir)
        return false
    return true
}

; 项对应的原始文件路径（path 可能挂在展示项本身，也可能挂在 src 指向的索引项上）
;   展示项（LauncherDisplayItem）把 path 放在 src 里，单测/索引项则直接挂在项上；
;   src 还可能是 0（网址项）或字符串（引擎项的查询词），故先判 IsObject 再读。
LauncherItemPath(item) {
    path := LauncherItemProp(item, "path")
    if (path != "")
        return path
    src := LauncherItemProp(item, "src", 0)
    return IsObject(src) ? LauncherItemProp(src, "path") : ""
}

; 项路径以 .lnk 结尾时解析出它**指向的目标程序**；其余一律返回 ""
;   判据用**路径后缀**而不是 kind：这样手写项、文件结果里的 .lnk 也自然支持，
;   而 UWP / 网址 / 引擎磁贴 / 文件夹 / exe 等本来就没有 .lnk 路径，全部落到 ""（不加特例）。
;   解析本身完全复用 LauncherLinkTarget：「目标为空 / 指向目录 / 目标不存在」三种降级都在那里，
;   绝不再写第二套 WScript.Shell 解析（两套口径迟早会走偏）。
LauncherLinkTargetOf(item) {
    if !IsObject(item)
        return ""
    path := LauncherItemPath(item)
    ; ⚠️ SubStr(s, -4) 才是「末尾四个字符，含点」；写 -3 只拿到 "lnk"，判据会恒假（踩过）
    if (StrLen(path) < 4 || StrLower(SubStr(path, -4)) != ".lnk")
        return ""
    return LauncherLinkTarget(path)
}

; 项菜单是否支持「打开目标」：必须是 .lnk，且目标能解析成真实存在的文件（非目录）
LauncherCanRevealTarget(item) {
    return LauncherLinkTargetOf(item) != ""
}

; Ctrl+Enter / 右键「打开目录」：定位快捷方式文件 / 文件本身；应用打开所在文件夹
;   定位对象是**条目自己的路径** —— .lnk 应用定位到的就是那个 .lnk 文件；
;   要定位快捷方式指向的目标程序，用 LauncherRevealTarget（菜单里的「打开目标」）。
; 网页类 / UWP 退化为普通打开（没有可定位的路径）
LauncherReveal(item := 0) {
    if !IsObject(item)
        item := LauncherCurItem()
    if !IsObject(item) {
        LauncherRun()
        return
    }
    kind := item["kind"]
    if (kind = "url" || kind = "web" || kind = "uwp") {
        LauncherRun(item)
        return
    }
    src := item["src"]
    ; src 只对 app / file / cmd 是对象；网址项是 0、引擎项存的是查询词，直接读 .path 会抛
    path := IsObject(src) ? src.path : ""
    LauncherClose()
    try {
        if IsObject(src) && src.HasProp("isDir") && src.isDir
            Run("explorer.exe `"" path "`"")
        else
            Run("explorer.exe /select,`"" path "`"")
    } catch as err {
        DebugLog("启动器: 定位失败 [" path "] - " err.Message)
        ToolTip("定位失败：" err.Message)
        SetTimer(() => ToolTip(), -3000)
    }
}

; 右键「打开目标」：定位 .lnk **指向的目标程序**（打开它所在目录并选中该 exe）
;   与「打开目录」的区别：那个定位的是快捷方式文件本身，这个定位的是它指向的 exe；
;   用 /select 而不是只开目录，是因为多一个高亮，用户能一眼看到是哪个程序。
;   解析不到目标时退化成 LauncherReveal（不弹空提示，用户至少还能看到 .lnk 所在的目录）。
LauncherRevealTarget(item := 0) {
    if !IsObject(item)
        item := LauncherCurItem()
    if !IsObject(item) {
        LauncherReveal()
        return
    }
    target := LauncherLinkTargetOf(item)
    if (target = "") {
        LauncherReveal(item)
        return
    }
    LauncherClose()
    try {
        Run("explorer.exe /select,`"" target "`"")
    } catch as err {
        DebugLog("启动器: 定位目标失败 [" target "] - " err.Message)
        ToolTip("定位失败：" err.Message)
        SetTimer(() => ToolTip(), -3000)
    }
}

; ------------------------------------------------------------------
; 右键菜单：打开 / 用管理员打开 / 打开目录 / 打开目标
; 「打开目录」定位**快捷方式文件或文件本身**（应用打开所在文件夹）；
; 「打开目标」定位**快捷方式指向的目标程序**（打开 exe 所在目录并选中它），非 .lnk 置灰。
; 用原生 Menu：键盘可达、跟随系统主题与 DPI，不需要自绘一套菜单控件。
; ⚠️ 菜单弹出期间窗口会失活，LauncherMenuOpen 用来屏蔽「失焦即关」与空闲关闭；
;    选择结果先记进 choice，等 Show() 返回、标记复位之后再执行 ——
;    菜单回调执行时机早于 Show 返回，若在回调里直接关窗，回到这里就摸到已销毁的 Gui。
; ------------------------------------------------------------------
LauncherContextMenu(item) {
    global LauncherMenuOpen, LauncherGui, LauncherEdit
    if !IsObject(item)
        return
    canAdmin := LauncherCanRunAsAdmin(item)
    ; 网址 / 网页搜索 / UWP 没有可定位的路径：「打开目录」同样置灰（置灰而不是点了没反应）
    kind := item["kind"]
    canReveal := !(kind = "url" || kind = "web" || kind = "uwp")
    ; 「打开目标」只对「.lnk 且目标可解析」成立（判据在 LauncherLinkTargetOf 里，按路径后缀走）
    canRevealTarget := LauncherCanRevealTarget(item)
    ; 第一项的文案按**展示类别**走：引擎磁贴长着 app 的样子，但点它是「搜索」而不是「打开」
    ; （菜单其余各项照旧按 kind / 路径置灰，见上面 canAdmin / canReveal / canRevealTarget）
    openLabel := (LauncherItemType(item) = "engine") ? "搜索" : "打开"
    choice := ""

    m := Menu()
    m.Add(openLabel, (*) => (choice := "open"))
    m.Add("用管理员打开", (*) => (choice := "admin"))
    if !canAdmin
        m.Disable("用管理员打开")
    m.Add()
    m.Add("打开目录", (*) => (choice := "reveal"))
    if !canReveal
        m.Disable("打开目录")
    ; 紧跟在「打开目录」下面：两项都叫「打开…」，放一起才好对比「定位 .lnk / 定位目标 exe」
    m.Add("打开目标", (*) => (choice := "revealTarget"))
    if !canRevealTarget
        m.Disable("打开目标")
    ; 菜单项默认（加粗）落在最常用的第一项上
    try m.Default := openLabel

    LauncherMenuOpen := true
    try m.Show()
    finally LauncherMenuOpen := false

    ; 窗口可能在菜单打开期间被别的路径关掉（例如热键再按一次），此时什么都不做
    if !LauncherGui
        return
    if (choice = "") {
        ; 取消：把焦点还给输入框，别让用户以为窗口废了
        try {
            WinActivate("ahk_id " LauncherGui.Hwnd)
            LauncherEdit.Focus()
        }
        LauncherIdleTouch()
        return
    }
    if (choice = "open")
        LauncherRun(item)
    else if (choice = "admin")
        LauncherRun(item, true)
    else if (choice = "reveal")
        LauncherReveal(item)
    else if (choice = "revealTarget")
        LauncherRevealTarget(item)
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
    global VK_LEFT, VK_RIGHT, VK_UP, VK_DOWN, VK_RETURN, VK_ESCAPE, VK_BACK
    if !LauncherGui || !LauncherEdit || hwnd != LauncherEdit.Hwnd
        return ""
    LauncherIdleTouch()
    switch wParam {
        case VK_LEFT:
            LauncherSelectMove(-1, 0)
            return 1
        case VK_RIGHT:
            LauncherSelectMove(1, 0)
            return 1
        case VK_UP:
            LauncherSelectMove(0, -1)
            return 1
        case VK_DOWN:
            LauncherSelectMove(0, 1)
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

; WM_SYSKEYDOWN：Alt+1 / Alt+2 用第 1 / 第 2 格的引擎搜当前关键词（不用先移动选中）
;   下标 = 屏幕上从左到右的第 N 格（见 LauncherPickEngine / LauncherEnginesOrdered）。
;   Alt 组合走的是 SYSKEYDOWN，WM_KEYDOWN 收不到；同样必须按目标窗口过滤。
LauncherOnSysKey(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherEdit, VK_1, VK_2
    if !LauncherGui || !LauncherEdit || hwnd != LauncherEdit.Hwnd
        return ""
    if (wParam != VK_1 && wParam != VK_2)
        return ""
    LauncherIdleTouch()
    LauncherPickEngine(wParam = VK_1 ? 1 : 2)
    return 1
}

; Alt+N：把第 index 个引擎设为默认并记住；有关键词就立刻用它搜（保留原来的一步走）
;   下标口径 = **屏幕上从左到右的第 N 格**（顺序取自 LauncherEnginesOrdered，默认引擎排第一），
;   所以 Alt+1 永远打中第一格、Alt+2 打中第二格，跟眼睛看到的一致。
;   没有关键词时只切默认引擎 —— 但**必须重刷视图**：默认引擎换了以后两家磁贴会互换位置
;   （默认引擎排最左），不刷新的话界面还停在旧顺序上，用户会以为按键没生效（实测踩过）。
LauncherPickEngine(index) {
    global LauncherEdit
    engines := LauncherEnginesOrdered()
    if (index < 1 || index > engines.Length)
        return
    e := engines[index]
    LauncherEngineSet(e["id"])
    q := IsObject(LauncherEdit) ? Trim(LauncherEdit.Value) : ""
    if (q = "") {
        LauncherRefresh()
        LauncherIdleTouch()
        return
    }
    LauncherClose()
    try Run(LauncherWebSearchUrl(e, q))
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

; 退出文件模式（不关窗）：清掉标记回到普通搜索，框里已有文字继续当应用查询
LauncherExitFileMode() {
    global LauncherFileModeFlag, LauncherEdit
    LauncherFileModeFlag := false
    LauncherRefresh()
    LauncherIdleTouch()
    if IsObject(LauncherEdit)
        LauncherEdit.Focus()
}

; 失焦即关：用顶层窗口的 WM_ACTIVATE(WA_INACTIVE)，与「焦点落在哪个子控件」无关
LauncherOnActivate(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherMenuOpen
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    ; 右键菜单弹出会让本窗口失活：此时不能关，否则菜单还挂在屏幕上、窗口已经没了
    if (wParam = 0 && !LauncherMenuOpen)
        LauncherClose()
    return ""
}

; ------------------------------------------------------------------
; 鼠标：自绘之后没有控件承载「行」，命中测试直接算几何（与绘制同一套矩形）
;   WM_LBUTTONDOWN 才投给父窗口：画布是静态控件，默认对命中测试透明；
;   落在输入框上的点击会被 Edit 自己吃掉，不会走到这里。
; ------------------------------------------------------------------
LauncherOnMouseMove(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherHoverR, LauncherHoverC, LauncherView
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    ; 纯鼠标浏览也算交互：不续命的话 15 秒到点窗口会自己消失
    LauncherIdleTouch()
    if !LauncherView.Count
        return ""
    LauncherMouseHit(lParam, &hit)
    r := IsObject(hit) ? hit["gi"] : -1
    c := IsObject(hit) ? hit["c"] : -1
    if (r != LauncherHoverR || c != LauncherHoverC) {
        LauncherHoverR := r
        LauncherHoverC := c
        LauncherView["hoverR"] := r
        LauncherView["hoverC"] := c
        LauncherPaintFrame()
    }
    LauncherTrackLeave()
    return ""
}

LauncherOnMouseDown(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherView, LauncherSelRow, LauncherSelCol
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    ; 点击同样是交互：续命一次，避免「点完刚好到空闲上限，窗口在执行前就关掉」
    LauncherIdleTouch()
    if !LauncherView.Count
        return ""
    LauncherMouseHit(lParam, &hit)
    if !IsObject(hit)
        return ""                    ; 点在标题或留白上：不执行，也不抢焦点
    LauncherSelRow := hit["gi"]
    LauncherSelCol := hit["c"]
    LauncherView["selR"] := LauncherSelRow
    LauncherView["selC"] := LauncherSelCol
    LauncherRun()                    ; 点哪项就执行哪项
    return 1
}

; 右键项：先把命中行选中，再弹「打开 / 用管理员打开 / 打开目录 / 打开目标」
; 只处理落在具体项上的右键；标题与留白区放行默认行为（不弹菜单）
LauncherOnMouseRightUp(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherView, LauncherSelRow, LauncherSelCol
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    LauncherIdleTouch()
    if !LauncherView.Count
        return ""
    LauncherMouseHit(lParam, &hit)
    if !IsObject(hit)
        return ""
    ; 右键也要把选中态落到该项上：菜单里选「打开目录」时用的是当前项
    LauncherSelRow := hit["gi"]
    LauncherSelCol := hit["c"]
    LauncherView["selR"] := LauncherSelRow
    LauncherView["selC"] := LauncherSelCol
    LauncherPaintFrame()
    item := LauncherCurItem()
    if !IsObject(item)
        return ""
    LauncherContextMenu(item)
    return 1
}

; 鼠标移出窗口：清掉悬停，否则行上会留一块高亮
LauncherOnMouseLeave(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherHoverR, LauncherHoverC, LauncherView
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    if (LauncherHoverR = -1 && LauncherHoverC = -1)
        return ""
    LauncherHoverR := -1
    LauncherHoverC := -1
    LauncherView["hoverR"] := -1
    LauncherView["hoverC"] := -1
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
; lParam 高低字 → 客户区物理坐标 → 逻辑坐标 → (行, 列)
;   命中计算交给 Layout.LauncherFlowHit，与绘制共用同一套矩形
LauncherMouseHit(lParam, &hit) {
    global LauncherView, LauncherScale
    hit := 0
    x := lParam & 0xFFFF
    y := (lParam >> 16) & 0xFFFF
    if (x = 0 && y = 0)
        return
    if !LauncherView.Count
        return
    flow := Map("secs", LauncherView["secs"])
    ; 物理像素 → 逻辑像素：必须取整后再交给命中计算（那边是整数除法）
    hit := LauncherFlowHit(LauncherLayout(), flow, Round(x / LauncherScale), Round(y / LauncherScale))
}

; 让系统在鼠标离开窗口时补一条 WM_MOUSELEAVE（TME_LEAVE 是一次性的，每次移动都要重挂）
; ⚠️ 统一走 Common\UiKit.ahk 的 TrackMouseLeave，不要在这里自建结构体：
;    TRACKMOUSEEVENT 在 x64 是 **24 字节**（DWORD 之后有 4 字节对齐填充），x86 才是 16。
;    本文件曾自建 Buffer(16) + cbSize=16，结构大小给错会被系统直接拒绝（TrackMouseEvent 返回 0），
;    症状是「预约了却永远收不到 WM_MOUSELEAVE」—— 鼠标移出启动器后最后划过的那一行高亮残留。
LauncherTrackLeave() {
    global LauncherGui
    if !LauncherGui
        return
    TrackMouseLeave(LauncherGui.Hwnd)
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
    global LauncherGui, LauncherIdle, LAUNCHER_IDLE_MS, LauncherMenuOpen
    if !LauncherGui
        return
    ; 菜单打开期间不按空闲计时关窗（用户正在菜单里挑动作）
    if LauncherMenuOpen
        return
    if A_TickCount - LauncherIdle >= LAUNCHER_IDLE_MS
        LauncherClose()
}

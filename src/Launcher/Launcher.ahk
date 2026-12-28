; ==================================================================
; 启动器 —— 横版浮窗：搜索框 + 分段内容（应用网格 / 命令行 / 引擎磁贴）+ 状态栏
; 三步流程：
;   ① 解析关键字：网址（URL/URI/本地路径）→ > 命令 → 普通搜索
;   ② 分流：
;        A 网址      → 「网页直达」单项 + 两个引擎磁贴（想搜这个词也随时能搜）
;        B 应用无结果 → 两个引擎磁贴并排一行（回车直接用它搜）
;        C 应用有结果 → 应用网格（**两个引擎磁贴**并排垫在同一段的末尾）
;   ③ 执行：↵ 运行/打开/搜索；Ctrl+↵ 在资源管理器定位；Alt+1/2 用第 1/2 格的引擎搜（并记住上次用的）；
;          右键 = 项菜单
;   引擎（Bing / Google）**两个磁贴并排显示**，点哪个就用哪个搜：默认引擎排最左，其余按引擎表
;   顺序；`Alt+1 / Alt+2` 的下标 = 屏幕上从左到右的第 N 格（见 LauncherEnginesOrdered）。
;   引擎与 app 用**同一套磁贴**渲染（72 背板 + 40 图标 + 两行名称），区别只在数据的
;   type 字段（app | engine | url | cmd，见 LauncherItemType）；引擎图标由绘制层
;   **内置矢量绘制**（Bing b / Google G，见 Paint.ahk 的 LauncherDrawEngineLogo），
;   不读文件也不联网，任何 DPI 下都是锐边
; 交互：热键开关；输入即过滤；←→↑↓ 二维导航；右键菜单（打开/用管理员打开/打开目录/打开目标）；
;       Esc / 失焦 / 空闲自动关闭
; 热键由 src\Hotkeys\Hotkeys.ahk 统一注册（默认 Alt+空格，设置窗口可改）
; 能力：
;   - 索引：任务栏固定项 / 桌面 / 快速启动 / 开始菜单的 .lnk（按此优先级去重）
;           + config.ini [LauncherApps] 手写项 + AppsFolder 应用（UWP）
;   - 中文名支持拼音：全拼（weixin → 微信）与首字母（wx → 微信）
;   - 空查询首页：单段「常用」网格（只收应用）。三档排序：真实用过的（半衰期衰减）→
;     Windows 系统用量先验（冷启动铺满 12 格）→ 硬编码默认清单补齐；见 LauncherBlankBuild
;   - 窗口内容全部 Gdip 自绘（Layout.ahk 几何 + Paint.ahk 绘制）；输入框是原生 Edit（IME 必需）
;   - 窗口宽固定、高度随内容（少结果就矮），但不超过**光标所在屏幕**的工作区（见 LauncherMaxH）；
;     圆角 Win11 走 DWM、Win10 走区域裁剪
;   - DPI：本窗口单独走「线程级 PMv2 + Gui -DPIScale」，所有 Gui 坐标 / 尺寸都是物理像素
;     （见 LauncherPx / LauncherAnchorPoint 的注释；其它模块仍保持进程的 System aware 不变）
; 依赖：Config.ahk、DebugLog.ahk、WebSearch.ahk（网址判定/引擎）、
;       Pinyin(.ahk/Data)、Match.ahk、Index.ahk、Usage.ahk、
;       Common\Theme.ahk、Common\Monitor.ahk、Common\UiKit.ahk、Layout.ahk（几何）、Paint.ahk（绘制）
; ==================================================================

#Include "..\Common\Theme.ahk"
#Include "..\Common\Monitor.ahk"
#Include "..\Common\UiKit.ahk"
#Include "..\Common\Anim.ahk"   ; 补间/缓动：开窗淡入（与剪贴板浮窗、截图工具栏同一来源）
#Include "Layout.ahk"      ; 几何纯函数（绘制与命中测试共用）
#Include "Paint.ahk"       ; Gdip 绘制层（可在离屏位图上跑）
#Include "EngineIcons.ahk" ; 引擎磁贴的官方 logo（内嵌 PNG，无网络 / 无外部文件）
#Include "WebSearch.ahk"   ; 网址判定 / 归一化 / UTF-8 编码 / 引擎表（纯函数）
#Include "Pinyin.ahk"      ; 必须先于 PinyinData.ahk：数据文件用顶层调用往它里面追加音节
#Include "PinyinData.ahk"
#Include "Match.ahk"
#Include "Index.ahk"
#Include "Usage.ahk"
#Include "Prior.ahk"       ; Windows 系统用量先验（冷启动铺满首页）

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
LAUNCHER_HINT_TEXT  := "←→↑↓ 选择 · ↵ 运行 · esc 关闭"
; 首页「常用」段的空态引导（一段两行：t1「还没有常用应用」+ t2 这句）。
; 措辞不再提「用过 2 次」：现在首屏由系统用量先验铺满，空态只在**候选池里一个应用都匹配不到**
; 时出现（索引为空 / 全部是卸载器），此时提示用户直接搜索即可。
LAUNCHER_IDLE_TEXT  := "输入应用名开始搜索；常用应用会按使用习惯自动排到这里"

; ----- 开窗淡入（见 LauncherFadeInStart）-----
; 8 帧 × 15ms ≈ 125ms：SetTimer 的真实节拍就是 ≈15.6ms，写 15 才不会被凑成 23ms（见 Common\Anim.ahk）。
LAUNCHER_FADE_FRAMES := 8
LAUNCHER_FADE_STEP   := 15

; ----- 开窗后的失焦宽限 -----
; Gui.Show() 会**泵消息**：这段时间里「刚被 LauncherRun 启动、正在初始化的程序窗口」或
; 「刚切过来的别的窗口」可能抢先完成激活，于是启动器立刻收到 WA_INACTIVE，
; 被 LauncherOnActivate 的「失焦即关」关掉 —— 用户体感是「启动器一闪就没」。
; 典型复现：在启动器里点一项 → 程序还在启动 → 马上再按热键开启动器 → 新窗口一闪即消失。
; 这段时间内的失焦不算数。400ms 足够覆盖 Show 泵消息 + 程序首帧激活；
; 人也不可能在 400ms 内完成「开窗 → 决定不用 → 切走」，所以对真实操作零影响。
LAUNCHER_FOCUS_GRACE_MS := 400

; 消息常量（避免正文里出现魔数）
WM_CTLCOLOREDIT    := 0x0133
WM_GETFONT         := 0x0031
WM_KEYDOWN         := 0x0100
WM_SYSKEYDOWN      := 0x0104
WM_ACTIVATE        := 0x0006
WM_MOUSEMOVE       := 0x0200
WM_LBUTTONDOWN     := 0x0201
WM_RBUTTONUP       := 0x0205
WM_MOUSELEAVE      := 0x02A3
WM_ERASEBKGND      := 0x0014
VK_RETURN          := 0x0D
VK_ESCAPE          := 0x1B
VK_LEFT            := 0x25
VK_UP              := 0x26
VK_RIGHT           := 0x27
VK_DOWN            := 0x28
VK_1               := 0x31
VK_2               := 0x32

; ----- 会话状态（初始化必须早于任何顶层调用，见 lessons-learned「全局初始化顺序」）-----
LauncherGui      := 0     ; 浮窗 Gui 对象（0 = 未打开）
LauncherEdit     := 0     ; 查询输入框（原生 Edit：IME 与光标必须靠它）
LauncherCanvas   := 0     ; 画布控件（Picture，SS_BITMAP：整窗自绘内容由它承载）
LauncherCanvasBitmap := 0 ; Gdip 位图（与画布同尺寸，物理像素）
LauncherCanvasScale := 1  ; 建上面那张位图时用的缩放（LauncherApplySize 判断「要不要重建」用）
LauncherCanvasHbm := 0    ; 最近一次交给画布的 HBITMAP（换新后删旧的）
; 半透明底片：开场截取的窗口背后画面 + 88% 主题色混合结果（见 LauncherBackdropBuild）。
; 0 = 没有（离屏绘制 / 截屏失败），此时绘制层退回不透明底色。
LauncherBackdropBitmap := 0
LauncherBackdropW := 0
LauncherBackdropH := 0
LauncherScale    := 1     ; 本次会话的 DPI 缩放（**光标所在屏幕**那一档，见 LauncherAnchorPoint + DpiScaleAt）
LauncherDpiCtx   := 0     ; 切 PMv2 之前的线程 DPI 上下文（0 = 没切过；关窗时成对恢复，见 LauncherOpen）
LauncherView     := Map() ; 当前视图模型（绘制与测试共用，见 LauncherBuildView）
LauncherWinH     := 0     ; 当前窗口逻辑高度（随内容变）
LauncherShownAt  := 0     ; 本次会话开始 Show 的时刻（在 Show **之前**取，见 LAUNCHER_FOCUS_GRACE_MS）
LauncherMaxH     := 0     ; 本次会话可用高度上限（逻辑像素；0 = 不限），由 LauncherPlace 写入
; 测试/诊断开关：0 = 用真实工作区算出的上限；非 0 = 强制该逻辑高度。
; 与 LauncherIndexAutoRefresh / LauncherUwpAutoRefresh 同风格，不进 config.ini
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
LauncherEditPatternBmp := 0 ; 图案刷源位图（底片在输入框位置的裁片；关窗 DeleteObject）
LauncherEditBk   := 0     ; 输入框背景色（COLORREF；无底片时作实心刷色）
LauncherEditFg   := 0     ; 输入框文字色（COLORREF）
LauncherBuilt    := false ; 控件是否已建好（窗口对象存在 ≠ 可以绘制）
; 右键菜单打开中：菜单弹出会让窗口失活，若不屏蔽，WM_ACTIVATE 会立刻把启动器关掉
; （关掉后菜单还停在屏幕上，选完就找不到窗口了）。同时跳过 15s 空闲兜底关闭。
LauncherMenuOpen     := false
LauncherActiveEngineId := ""   ; 当前搜索引擎 id（"" = 还没读过偏好；见 LauncherEngineActive）
LauncherFadeTw   := 0     ; 开窗淡入的补间对象（0 = 没有进行中的淡入；关窗时停表，见 LauncherClose）
LauncherAnchorSource := "" ; 本次落位用的锚点来源（诊断日志用，见 LauncherAnchorPoint）

; UWP 清单刷新完成后的回调：常驻挂上（不随开关窗增删）。
; 关键点：刷新是异步的，可能在窗口已关闭后才完成；那时也必须重建索引，
; 否则新缓存要等到下次重启才生效。
LauncherUwpDoneCallback := LauncherOnUwpRefreshed

; 热键回调（注册在 src\Hotkeys\Hotkeys.ahk）：已开则关，未开则开
LauncherToggle() {
    global LauncherGui
    if LauncherGui
        LauncherClose()
    else
        LauncherOpen()
}

; 运行期启停（设置页即时生效用）：关闭时把已经打开的浮窗一并收掉，
; 否则用户关掉功能后窗口还留在屏幕上，看起来像没生效
LauncherSetEnabled(on) {
    global LauncherEnabled, LauncherGui
    LauncherEnabled := on
    if (!on && LauncherGui)
        LauncherClose()
}

; ------------------------------------------------------------------
; 打开 / 关闭
; ------------------------------------------------------------------
LauncherOpen() {
    global LauncherGui, LauncherEdit, LauncherCanvas, LauncherCanvasBitmap, LauncherCanvasHbm
    global LauncherItems, LauncherSel, LauncherPal
    global LauncherUsage, LauncherScale, LauncherBuilt, LauncherView, LauncherWinH, LauncherShownAt
    global LauncherDpiCtx, LauncherPriorBuilt
    global LauncherSelRow, LauncherSelCol, LauncherHoverR, LauncherHoverC, LauncherLastQuery
    global LAUNCHER_FONT, LAUNCHER_FONT_PT, LAUNCHER_EDIT_X, LAUNCHER_EDIT_Y
    global LAUNCHER_EDIT_W, LAUNCHER_EDIT_H, LAUNCHER_W, LAUNCHER_MIN_H
    global WM_KEYDOWN, WM_SYSKEYDOWN, WM_ACTIVATE, WM_CTLCOLOREDIT
    global WM_MOUSEMOVE, WM_LBUTTONDOWN, WM_MOUSELEAVE, WM_ERASEBKGND
    if LauncherGui
        return
    ; 常用（使用记录）：每次打开读一次盘（后续按键只查内存快照，不重复读文件）
    LauncherUsage := LauncherUsageLoad()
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
    ; 系统用量先验（冷启动铺满首页用）：本会话只建一次 —— 重读 400 条注册表约 16ms，
    ; 而它只影响「空位里放谁」，索引重建（含 UWP 刷新回调）时才需要重算，见 LauncherOnUwpRefreshed
    ; `LauncherItems.Length` 那个条件是保险：万一本轮建索引抛错（索引为空），别把空先验表钉成
    ;   「已建」，否则下次索引重建成功也补不回来（LauncherPriorBuilt 一旦为真就不再重算）
    if (LauncherItems.Length && !LauncherPriorBuilt)
        LauncherPriorEnsure(LauncherItems)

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
    ; DPI 口径必须与落位同一来源：先按**光标所在屏幕**取锚点（就是光标点），
    ; 再按锚点所在显示器取缩放。分开取（scale 与工作区取自不同点）就是两套口径 ——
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

    ; 输入框：去掉 3D 边框与滚动条，背景由 WM_CTLCOLOREDIT 换成与底片同纹的图案刷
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
    ; 半透明底片要在 Show 之前截（窗口此刻还不可见，截到的才是「背后」）；失败则退回不透明底
    LauncherBackdropBuild(x, y)

    ; ---- 首帧前置：Show 之前把窗口做成「成品」，用户看到的第一帧就是最终画面 ----
    ; 之前「打开时一条白色横框闪一下」有三个来源，都是「Show 之后才做」造成的：
    ;   ① 输入框是原生 Edit，默认白底。WM_CTLCOLOREDIT 原先在 Show 之后注册、画刷也在 Show 之后
    ;      才备好，于是 Show 触发的第一次绘制只能用系统白底 —— 深色主题下就是一条白色横条；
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
    ; ⚠️ 时刻必须在 Show **之前**取：Show 本身就会泵消息，而「刚启动的程序抢先激活」这条
    ;    正是发生在 Show 里面。放到 Show 之后，那一刻 LauncherOnActivate 已经因
    ;    LauncherShownAt=0 算不出宽限、先把窗口关掉了（见 LAUNCHER_FOCUS_GRACE_MS）。
    LauncherShownAt := A_TickCount
    g.Show("x" LauncherPx(x) " y" LauncherPx(y)
        . " w" LauncherPx(LAUNCHER_W) " h" LauncherPx(LauncherWinH))
    ; ⚠️ Show 会**泵消息**，期间可能走到 LauncherClose（它把 LauncherGui 与 LauncherEdit
    ;    一起置 0）。此后本函数还要用 LauncherEdit.Focus()、LauncherGui.Hwnd 取窗口矩形、
    ;    末尾还要 SetTimer(LauncherIdleCheck, 1000) —— 前两个立刻抛
    ;    「Integer has no method/property」，最后一个更坏：会给一个已经关掉的会话重新点火。
    ;    这是**兜底**：主修是 LauncherOnActivate 里的开窗宽限（LAUNCHER_FOCUS_GRACE_MS），
    ;    它负责让「Show 期间被别的窗口抢先激活」不再误关；但 Close 还有别的调用点
    ;    （Esc / 点项执行 / 空闲超时），任何一个撞进 Show 的泵消息都会走到这里，所以必须判。
    ;    判两个变量而不是只判 LauncherGui：Close 目前两者同时置 0，但只判一个的话，将来
    ;    任何一条只清其中一个的路径都会把这条 bug 变回「偶发、看运气」。
    ;    早退是安全的：此时 Close 已经销毁窗口、注销消息钩子、并恢复了线程 DPI 上下文。
    if (!LauncherGui || !LauncherEdit)
        return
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
    global LauncherEditPatternBmp
    global LauncherEditFg, LauncherBuilt, LauncherView, LauncherSections, LauncherRows
    global LauncherSelRow, LauncherSelCol, LauncherHoverR, LauncherHoverC, LauncherWinH
    global LauncherStatusLeftText, LauncherStatusRightText, LauncherLastQuery, LauncherMaxH
    global LauncherDpiCtx
    global LauncherFadeTw, LauncherMenuOpen, LauncherShownAt
    global WM_KEYDOWN, WM_SYSKEYDOWN, WM_ACTIVATE, WM_CTLCOLOREDIT
    global WM_MOUSEMOVE, WM_LBUTTONDOWN, WM_MOUSELEAVE, WM_ERASEBKGND, WM_RBUTTONUP
    if !LauncherGui
        return
    SetTimer(LauncherIdleCheck, 0)
    ; 先注销再销毁，避免销毁过程中的消息回调摸到已失效的会话状态
    OnMessage(WM_KEYDOWN, LauncherOnKey, 0)
    OnMessage(WM_SYSKEYDOWN, LauncherOnSysKey, 0)
    OnMessage(WM_ACTIVATE, LauncherOnActivate, 0)
    OnMessage(WM_CTLCOLOREDIT, LauncherOnCtlColor, 0)
    OnMessage(WM_MOUSEMOVE, LauncherOnMouseMove, 0)
    OnMessage(WM_LBUTTONDOWN, LauncherOnMouseDown, 0)
    OnMessage(WM_RBUTTONUP, LauncherOnMouseRightUp, 0)
    OnMessage(WM_MOUSELEAVE, LauncherOnMouseLeave, 0)
    OnMessage(WM_ERASEBKGND, LauncherOnEraseBkgnd, 0)
    LauncherBuilt := false
    ; 画刷与图案刷位图是本会话创建的 GDI 对象，关窗必须释放（否则每次打开泄漏一个）
    if LauncherEditBrush {
        try DllCall("gdi32\DeleteObject", "ptr", LauncherEditBrush)
        LauncherEditBrush := 0
    }
    if LauncherEditPatternBmp {
        try DllCall("gdi32\DeleteObject", "ptr", LauncherEditPatternBmp)
        LauncherEditPatternBmp := 0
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
    LauncherBackdropRelease()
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
    LauncherShownAt := 0     ; 会话结束，清掉宽限起点（下次 Show 前会重新取）
    LauncherMaxH := 0        ; 可用高度上限只在一次会话内有效，关窗即复位
    LauncherView := Map()
    LauncherStatusLeftText := ""
    LauncherStatusRightText := ""
    ; 右键菜单状态一并复位（窗口被强关时菜单已随窗口消失，标记不能留着）
    LauncherMenuOpen := false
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
; 落位锚点：光标所在屏幕
; ------------------------------------------------------------------

; 纯函数（可单测）：光标点有效就用它，否则退回后备点 (fbX, fbY)
LauncherAnchorPointPure(cursorValid, cursorX, cursorY, fbX, fbY) {
    if cursorValid
        return Map("x", cursorX, "y", cursorY)
    return Map("x", fbX, "y", fbY)
}

; 取落位锚点（物理像素）：当前光标位置。
; 为什么用光标、而不是前台窗口中心：热键唤出启动器时，用户的心智是「鼠标在哪块屏，就在哪块屏开」；
;   多屏下前台窗口经常不在光标那块屏上（在 A 屏看文档、鼠标划到 B 屏操作），
;   按前台窗口中心落位会把窗口开到用户没在看、鼠标也不在那里的屏幕上。
; 兜底：GetCursorPos 失败（几乎不可达：无输入桌面 / 服务会话）时退回主屏中心，
;   绝不因为取锚点把开窗流程打断。全程 try 包裹。
LauncherAnchorPoint(&x, &y) {
    global LauncherAnchorSource
    cx := 0, cy := 0
    try {
        if CursorPos(&cx, &cy) {
            LauncherAnchorSource := "cursor"
            x := cx, y := cy
            return
        }
        LauncherAnchorSource := "cursor(GetCursorPos 失败→主屏中心)"
    } catch as err {
        LauncherAnchorSource := "cursor(异常→主屏中心:" err.Message ")"
    }
    ; 主屏全屏矩形的中心（物理像素；主屏左上角不一定是 (0,0)，但中心取法不受影响）
    ml := 0, mt := 0, mr := 0, mb := 0
    try MonitorGet(1, &ml, &mt, &mr, &mb)
    x := (ml + mr) // 2
    y := (mt + mb) // 2
}

; 落位：光标所在屏幕工作区的水平居中、纵向约 30% 处（LAUNCHER_ANCHOR_Y_PCT）。
; ⚠️ 工作区来自 MonitorGetWorkArea，是**物理像素**；LauncherPlaceFit 返回的是**逻辑**坐标
;    （便于单测），落位 / 画布尺寸 / 鼠标命中换算统一用全局 LauncherScale —— 它由 LauncherOpen
;    按**同一个** LauncherAnchorPoint 先算好（见 DpiScaleAt）。
; ⚠️ 因此锚点必须由调用方传进来复用（ax/ay）：LauncherOpen 先用它算 LauncherScale，若这里再取一次，
;    两次之间光标若恰好跨屏移动就会「scale 取自 A 屏、工作区取自 B 屏」—— 又变成双源，
;    与上面那条「按同一锚点取工作区」的约束正好相反。省略（测试等场景）时才自己取一次。
; 几何本身在 Layout.ahk 的 LauncherPlaceFit（纯函数，可单测）；
; 这里只负责「取锚点 → 取工作区 → 落位」这三步，并写本次会话的可用高度上限 LauncherMaxH
; （窗口高度随内容无限增长时，1366×768 这类屏幕上底边会被任务栏压住，连状态行都看不见）。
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

; 输入框配色（背景画刷 + 文字色）。单独成函数是因为它必须能早于 Show 调用：
; Edit 是原生控件、默认白底，画刷不先备好，窗口第一次绘制就会看到一条白色横条。
;
; 背景为什么用「图案刷」而不是实心刷 / 透明刷：
;   · 实心刷：搜索区会是一条约 566×22 的不透明色块，压在半透明底片上明显更实；
;   · 空心刷（NULL_BRUSH）：Edit 不擦除背景，但 Win32 子控件的透明洞露出的是空白表面
;     （实测整块黑），并不会露出下层 Picture 控件；
;   · 图案刷（CreatePatternBrush）：把半透明底片在输入框位置的裁片做成刷子，
;     Edit 的 566×22 客户区就被刷成与周围完全一致的 88% 底 —— 无缝、无黑块，
;     同时保留原生 Edit（IME、光标、ClearType）不换实现。
; 底片不存在（截屏失败）时退回实心主题色刷，行为与旧版一致。
LauncherApplyEditColors() {
    global LauncherPal, LauncherEditBrush, LauncherEditBk, LauncherEditFg
    global LauncherEditPatternBmp, LauncherBackdropBitmap, LauncherBackdropW, LauncherBackdropH
    global LAUNCHER_EDIT_X, LAUNCHER_EDIT_Y, LAUNCHER_EDIT_W, LAUNCHER_EDIT_H
    pal := LauncherPal
    LauncherEditBk := LauncherColorRef(pal["surface"])
    LauncherEditFg := LauncherColorRef(pal["text"])
    if LauncherEditBrush {
        try DllCall("gdi32\DeleteObject", "ptr", LauncherEditBrush)
        LauncherEditBrush := 0
    }
    if LauncherEditPatternBmp {
        try DllCall("gdi32\DeleteObject", "ptr", LauncherEditPatternBmp)
        LauncherEditPatternBmp := 0
    }
    ; 优先：底片在输入框位置的裁片 → 图案刷
    if LauncherBackdropBitmap {
        ex := LauncherPx(LAUNCHER_EDIT_X), ey := LauncherPx(LAUNCHER_EDIT_Y)
        ew := LauncherPx(LAUNCHER_EDIT_W), eh := LauncherPx(LAUNCHER_EDIT_H)
        if (ex >= 0 && ey >= 0 && ew > 0 && eh > 0
            && ex + ew <= LauncherBackdropW && ey + eh <= LauncherBackdropH) {
            crop := 0, hbm := 0
            try {
                crop := Gdip_CloneBitmapArea(LauncherBackdropBitmap, ex, ey, ew, eh, 0x26200A)
                if crop
                    hbm := Gdip_CreateHBITMAPFromBitmap(crop, 0)
            } catch as err
                DebugLog("启动器: 输入框背景裁片失败 - " err.Message)
            if crop
                try Gdip_DisposeImage(crop)
            if hbm {
                brush := 0
                try brush := DllCall("gdi32\CreatePatternBrush", "ptr", hbm, "ptr")
                if brush {
                    LauncherEditPatternBmp := hbm
                    LauncherEditBrush := brush
                    return
                }
                try DllCall("gdi32\DeleteObject", "ptr", hbm)
            }
        }
    }
    ; 退路：实心主题色刷（截屏失败 / 离屏场景）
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
; 半透明底片（窗口底 88% 不透明度，见 Paint.ahk 的 LAUNCHER_BG_ALPHA）
;   为什么不用分层窗口 / UpdateLayeredWindow 做真透明：
;     · 顶层 WinSetTransparent 会把整个窗口（含原生输入框文字）一起变半透明，
;       失去 ClearType 发虚（淡入结束后必须 Off 的同一原因）；
;     · UpdateLayeredWindow 是逐像素真透明，但不渲染子控件，原生 Edit 会整个消失。
;   启动器打开后拦在前台、失焦即关，背后画面在会话内基本静止 —— 所以开场（Show 之前）
;   按「可用高度上限」截一次背后画面，把 88% 主题色叠上去存成底片；绘制时直接贴底片。
;   显示后再长高/变矮只需从底片取上面一段，不能也不需要在显示后再截（会截到自己）。
;   截取失败（锁屏 / 无桌面会话等）返回 false，绘制层自动退回不透明底色。
; ------------------------------------------------------------------
LauncherBackdropBuild(x, y) {
    global LauncherBackdropBitmap, LauncherBackdropW, LauncherBackdropH
    global LauncherPal, LauncherMaxH, LauncherWinH
    global LAUNCHER_W, LAUNCHER_MIN_H, LAUNCHER_BG_ALPHA
    LauncherBackdropRelease()
    if (!IsObject(LauncherPal) || !LauncherPal.Count)
        return false
    pw := LauncherPx(LAUNCHER_W)
    capLogical := (LauncherMaxH > 0) ? Max(LauncherMaxH, LAUNCHER_MIN_H) : Max(LauncherWinH, LAUNCHER_MIN_H)
    capLogical := Min(capLogical, 4000)       ; 上限保险丝：异常大的上限不截整屏
    ph := LauncherPx(capLogical)
    if (pw < 1 || ph < 1)
        return false
    px := LauncherPx(x), py := LauncherPx(y)
    snap := 0
    try snap := Gdip_BitmapFromScreen(px "|" py "|" pw "|" ph, 0x40CC0020)
    catch as err
        DebugLog("启动器: 背景截屏失败 - " err.Message)
    if (!snap || snap = -1 || snap = -2) {
        if IsNumber(snap) && snap > 0
            try Gdip_DisposeImage(snap)
        return false
    }
    LauncherPaintEnsure()
    bmp := 0, g := 0, ok := false
    try {
        bmp := Gdip_CreateBitmap(pw, ph, 0x26200A)
        if bmp
            g := Gdip_GraphicsFromImage(bmp)
        if g {
            Gdip_DrawImage(g, snap, 0, 0, pw, ph, 0, 0, pw, ph)
            brush := Gdip_BrushCreateSolid(LauncherArgbA(LauncherPal["surface"], LAUNCHER_BG_ALPHA))
            if brush {
                Gdip_FillRectangle(g, brush, 0, 0, pw, ph)
                Gdip_DeleteBrush(brush)
                ok := true
            }
        }
    } catch as err {
        DebugLog("启动器: 背景预混失败 - " err.Message)
    }
    if g
        try Gdip_DeleteGraphics(g)
    try Gdip_DisposeImage(snap)
    if !ok {
        if bmp
            try Gdip_DisposeImage(bmp)
        return false
    }
    LauncherBackdropBitmap := bmp
    LauncherBackdropW := pw
    LauncherBackdropH := ph
    return true
}

LauncherBackdropRelease() {
    global LauncherBackdropBitmap, LauncherBackdropW, LauncherBackdropH
    if LauncherBackdropBitmap {
        try Gdip_DisposeImage(LauncherBackdropBitmap)
        LauncherBackdropBitmap := 0
    }
    LauncherBackdropW := 0
    LauncherBackdropH := 0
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
        ; TRANSPARENT(1)：字形底下不填实心主题色，让图案刷的底连续透出来
        DllCall("gdi32\SetBkMode", "ptr", wParam, "int", 1)
        ; 图案刷原点对齐客户区左上角，裁片与画布逐像素对齐
        DllCall("gdi32\SetBrushOrgEx", "ptr", wParam, "int", 0, "int", 0, "ptr", 0)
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

; 取图需要的三元组 {kind, path}：
;   显示项（LauncherDisplayItem）只带 kind 等展示字段，path 在 src 指向的原始索引项里，
;   两边都可能各缺一半，所以在这里合并成一份，别让调用方各自猜。
LauncherIconDesc(item) {
    desc := {kind: LauncherItemProp(item, "kind")
        , path: LauncherItemProp(item, "path")}
    if (desc.path = "") {
        src := LauncherItemProp(item, "src", 0)
        if IsObject(src) {
            desc.path := LauncherItemProp(src, "path")
            if (desc.kind = "")
                desc.kind := LauncherItemProp(src, "kind")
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
    if (desc.kind = "setting")
        return true                 ; 设置项的 path 是 ms-settings: / ::{GUID}，不是文件，
                                    ;   取图目标由 LauncherSettingIconSource 按「一类一图」映射（见下）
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
    } else if (desc.kind = "setting") {
        ; 设置项：path 不是文件（ms-settings: URI / ::{GUID} 解析名），先按「一类一图」映射到
        ;   承载图标的本体程序，再走下面同一条 PrivateExtractIconsW 链路 —— 不新增任何 DllCall。
        ;   实测 SystemSettings.exe 与 control.exe 都能取到 256px 图标，故清晰度与普通应用同档。
        srcPath := LauncherSettingIconSource(desc.path)
        if (srcPath = "")
            return 0
        hIcon := LauncherIconHicon(srcPath)
        if !hIcon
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

; 设置项（控制面板项 / Windows 设置页）的取图目标：**一类一图**，不是逐项真图标。
;   为什么不做逐项真图标（照两家主流开源实现的口径）：
;     · PowerToys Run：所有设置项共用一张齿轮图 WindowsSettings.light/dark.png，
;       显示名走 Resources.resx 的本地化字符串；
;     · Flow Launcher：设置项用 WindowsSettings.light.png、控制面板项用 ControlPanel_Small.png，
;       显示名走 Resources.zh-cn.resx。
;   两家都没做「逐项取真图标」——设置项的诉求只是「别跟旁边应用的真图标摆一起显得突兀」，
;   一类一图已经解决；而逐项取图要啃 IShellFolder / PIDL（还要分 32/64 位、ms-settings: 根本
;   没有自己的图标资源），收益为零、风险不小。**别自己加 DllCall 去啃 PIDL。**
;   ms-settings: → SystemSettings.exe（设置应用本体）；
;   ::{GUID} 解析名 → control.exe（控制面板本体）。
;   返回 "" = 本项没有可取图的目标（调用方退回「色块 + 首字」）；文件不存在同样降级。
LauncherSettingIconSource(target) {
    if (SubStr(target, 1, 12) = "ms-settings:")
        srcPath := A_WinDir "\ImmersiveControlPanel\SystemSettings.exe"
    else if (SubStr(target, 1, 2) = "::")
        srcPath := A_WinDir "\System32\control.exe"
    else
        return ""
    return FileExist(srcPath) ? srcPath : ""
}

; 设置项的目标 → 人话标签（「Windows 设置」/「控制面板」），"::{GUID}" 原样露出来非常难看。
;   状态栏正文（LauncherUpdateStatus）与列表副标题（LauncherItemsFromApps）共用这一处：
;   阈值 12 只写一次，否则两处各写一遍 SubStr，长度写错时必然一处对、一处错。
LauncherSettingLabel(target) {
    return (SubStr(target, 1, 12) = "ms-settings:") ? "Windows 设置" : "控制面板"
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
    LauncherEngineIconRelease()      ; 引擎磁贴的内嵌 logo 位图一并释放（EngineIcons.ahk）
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

; 首页单段「常用」的组装：真实用过的（半衰期衰减）→ 系统用量先验 → 默认清单补齐
; gridMax = 最多几项（两行 = LAUNCHER_GRID_MAX，一行 = layout["cols"]）。
; 单独成函数是因为「两行放不下就收成一行」要按同一份代码重建一次：
; 能不能装下由 LauncherFlow 试算，不在这里手写「固定开销 + 行高」的估算公式。
; 任务栏固定项不再单独成段（用户口径：首页只留「常用」）：它们照旧进索引、能搜到、能启动，
; 启动后照样计入使用次数 —— 攒够次数才会出现在首页，钉过但不怎么用的项不再白占位置。
LauncherBlankBuild(gridMax) {
    global LauncherItems, LAUNCHER_IDLE_TEXT
    secs := []
    secItems := []
    ; 候选池：只收「应用」。setting（控制面板项 / Windows 设置页）是系统设置入口，
    ; 用户口径里不算应用，不能因为系统先验命中就占掉首页格子（见 Index.ahk 的 LauncherKindIsApp）
    pool := []
    for item in LauncherItems {
        if LauncherHomeEligible(item)
            pool.Push(item)
    }
    picked := LauncherHomePick(pool, gridMax)
    items := LauncherItemsFromApps(picked)
    empty := items.Length ? 0 : Map("t1", "还没有常用应用", "t2", LAUNCHER_IDLE_TEXT)
    secs.Push(Map("type", "grid", "title", "常用", "kind", "app", "count", items.Length, "empty", empty))
    secItems.Push(items)
    return Map("secs", secs, "items", secItems)
}

; 能不能进首页「常用」：.lnk 类应用 / UWP / 手写项；setting 与其它（命令、引擎）一律不进。
; 额外排除「系统设置入口」的 .lnk 形态：开始菜单里确实存在 Control Panel.lnk 这类快捷方式，
; 它会被当成普通 app 扫进来（kind=app），但口径与 shell 缓存里的 setting 项一致 ——
; 用户明确要求设置不算应用，不能因为它被点过一次就占掉首页格子。
LauncherHomeEligible(item) {
    kind := LauncherItemProp(item, "kind")
    if !(LauncherKindIsApp(kind) || kind = "uwp" || kind = "manual")
        return false
    return !LauncherHomeIsSettingsName(LauncherItemProp(item, "name"))
}

LauncherHomeIsSettingsName(name) {
    return RegExMatch(name, "(?i)^(control panel|all control panel items|settings|控制面板|所有控制面板项|设置)$")
}

; 首页选品：先按「用过的在前、先验补位」排序（LauncherRankHome），**不够格数才用默认清单补**。
;   为什么允许补默认清单（用户 2026-12-11 拍板）：全新机器上系统先验可能只命中三五个，
;   空着的格子看着像坏了；默认清单是「多数人装着就会用」的常识兜底，宁可塞进一个用户
;   暂时不用的应用，也不要让首页首屏出现大片空白。
;   补位顺序永远在「先验」之后：默认清单只是垫底的，不会挤掉 Windows 记录里更常用的项。
LauncherHomePick(pool, limit) {
    out := LauncherRankHome(pool, limit, LauncherItemUsageStat, LauncherItemPrior)
    if (out.Length >= limit)
        return out
    taken := Map()
    for item in out
        taken[LauncherItemProp(item, "key")] := true
    for group in LauncherHomeDefaults() {
        if (out.Length >= limit)
            break
        item := LauncherHomeDefaultFind(pool, group, taken)
        if !item
            continue
        taken[LauncherItemProp(item, "key")] := true
        out.Push(item)
    }
    return out
}

; 在一组候选名里找第一个「池子里有、且还没选过」的项；整组都没有就返回 0（跳过这一组）
LauncherHomeDefaultFind(pool, names, taken) {
    for want in names {
        for item in pool {
            if taken.Has(LauncherItemProp(item, "key"))
                continue
            if LauncherHomeNameMatches(item, want)
                return item
        }
    }
    return 0
}

; 默认清单的匹配口径：**全名相等**（显示名或中文别名），不做包含匹配 ——
;   包含匹配会把「Visual Studio Code」误配到「Visual Studio Installer」这类名字上。
LauncherHomeNameMatches(item, want) {
    target := StrLower(Trim(want))
    if (target = "")
        return false
    if (StrLower(Trim(LauncherItemProp(item, "name"))) = target)
        return true
    alias := LauncherItemProp(item, "alias", 0)
    return IsObject(alias) && StrLower(Trim(LauncherItemProp(alias, "name"))) = target
}

; 默认清单：每组 = 同一个应用可能的几种名字（英文系统 / 中文系统 / 别名）。
;   顺序即优先级；只在「先验 + 历史都不够格数」时按序补位（见 LauncherHomePick）。
;   只列**随 Windows 或常见装机必备**、且几乎人人都会用的：浏览器 → 文件管理器 → 终端 →
;   记事本 → 计算器 → 画图 → 命令行 → 截图 → 任务管理器 ……（后几组多数机器上匹配不到，
;   匹配不到就跳过，不影响结果）
LauncherHomeDefaults() {
    return [
        ["microsoft edge", "edge"],
        ["google chrome", "chrome"],
        ["文件资源管理器", "windows 资源管理器", "file explorer", "explorer"],
        ["windows terminal", "terminal", "终端"],
        ["记事本", "notepad"],
        ["计算器", "calculator"],
        ["画图", "paint"],
        ["命令提示符", "command prompt"],
        ["截图工具", "snipping tool"],
        ["任务管理器", "task manager"],
        ["写字板", "wordpad"],
        ["照片", "photos"],
        ["媒体播放器", "media player", "windows media player"],
        ["时钟", "clock"],
        ["相机", "camera"]
    ]
}

; 使用习惯加权：把 boost 计算包成具名函数再交给 Match.ahk
; （boost 只做同档位加权；「常用」段的排序另有 LauncherItemUsageStat，见 LauncherBlankBuild）
LauncherItemBoost(item) {
    return LauncherUsageBoost(item.name)
}

; 用量统计（次数 + 最后使用时刻）：交给 LauncherRankHome 做半衰期衰减与排序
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
;   返回 Map("kind", "blank"|"cmd"|"url"|"text", "q", ..., "url", ...)
; ------------------------------------------------------------------
LauncherParse(text) {
    t := Trim(text)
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
    for a in apps {
        ; 标题 / 副标题的分工（**只影响展示，不碰真名**）：
        ;   · 挂了中文别名（Index.ahk 的 LauncherApplyAlias，如 Notepad → 记事本）：
        ;       标题 = 中文别名，副标题 = 英文原名 —— 中文名本来就是给用户看的，标题才是视线落点，
        ;       英文原名降为副标题，用户按英文名搜索时仍能对上号；
        ;   · 没别名但是设置项（控制面板 / Windows 设置页）：标题 = 原名，
        ;       副标题 = 它指向哪里（「控制面板」/「Windows 设置」，见 LauncherSettingLabel）；
        ;   · 其余：标题 = 原名，副标题留空串。
        ; ⚠️ 用 HasProp 兜底：历史索引项 / 测试夹具都没有 aliasName 字段，直接读会抛错。
        ; ⚠️ 这里改的只是 name/sub 两个**展示字段**：索引项本体、去重键、匹配打分全都还用真名，
        ;    所以「Calculator」绝不会因为改标题而挤掉 UWP 的「计算器」（去重与打分都不看别名）。
        title := a.name
        sub := ""
        alias := IsObject(a) && a.HasProp("aliasName") ? a.aliasName : ""
        if (alias != "") {
            title := alias
            sub := a.name
        } else if (a.kind = "setting") {
            sub := LauncherSettingLabel(a.path)
        }
        ; 色块首字跟着**标题**走：图标取不到时退回「色块 + 首字」，那块色块上写的该是用户看到的名字
        items.Push(LauncherDisplayItem(title, sub, a.kind, "", SubStr(title, 1, 1), "", "", a))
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
;            + id 给绘制层选内嵌 logo（LauncherDrawEngineLogo，见 EngineIcons.ahk）
;            + alt 留空：界面上不再有键帽，键帽语义改由「Alt+N 对应从左到右第 N 格」接管
;              （两家的磁贴都在眼前，把其中一家收进键帽只会让人少看见一个入口）
LauncherItemsFromEngines(keyword) {
    items := []
    for e in LauncherEnginesOrdered() {
        item := LauncherDisplayItem(e["name"], "「" keyword "」· " e["host"], "web"
            , e["color"], e["short"], "", LauncherWebSearchUrl(e, keyword), keyword, "engine")
        item["id"] := e["id"]          ; 绘制层据此取内嵌的官方 logo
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

; ------------------------------------------------------------------
; 第 2 步：组装分段（三条分支在这一个函数里看全）
; ------------------------------------------------------------------
LauncherBuildView(text) {
    global LauncherItems, LauncherSections, LauncherRows, LauncherView, LauncherResults
    global LauncherSel, LauncherSelRow, LauncherSelCol, LauncherHoverR, LauncherHoverC
    global LauncherLastQuery, LauncherMaxH
    global LAUNCHER_GRID_MAX, LAUNCHER_IDLE_TEXT

    layout := LauncherLayout()
    ; 查询文本变了就把选中重置到第一项；异步刷新（索引重建）不重置，
    ; 否则用户正在用方向键挑应用时会被后台刷新打断
    if (text != LauncherLastQuery) {
        LauncherLastQuery := text
        LauncherSelRow := 0
        LauncherSelCol := 0
    }
    p := LauncherParse(text)
    mode := p["kind"]

    secs := []
    secItems := []

    if (mode = "blank") {
        ; 首页单段「常用」的组装见 LauncherBlankBuild；能不能放两行由 LauncherFlow 试算决定
        blank := LauncherBlankBuild(LAUNCHER_GRID_MAX)
        if (LauncherMaxH > 0 && LauncherFlow(layout, blank["secs"])["h"] > LauncherMaxH)
            blank := LauncherBlankBuild(layout["cols"])
        secs := blank["secs"]
        secItems := blank["items"]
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
            ;   为什么合并（2026-11 用户拍板）：单独成段时引擎要多占一个段头（当时 26px）+ 段间（6px），
            ;   1366×768@150% 那档可用高度只有 331，两段要 376 装不下 → 引擎被高度过滤掉，
            ;   「换引擎入口」在界面上直接消失。并进同一段后 1 行只要 240（现段头已隐藏为 214），装得下。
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
            ; B：没有任何应用命中 → 只剩两个引擎磁贴（它们就是主入口：回车直接用它搜）
            engines := LauncherItemsFromEngines(q)
            secs.Push(Map("type", "grid", "title", "网页搜索", "kind", "web", "count", engines.Length, "empty", 0))
            secItems.Push(engines)
        }
    }

    ; 高度预算：几何只有 LauncherFlow 一个口径 —— 放不下的行由它直接不生成（行过滤是主机制），
    ; 这里只把「实际留下的条数」回写到段与 items，让 countText / 结果条数 / flat 顺序三者一致
    ; （段标题行已隐藏不绘制，但 countText 仍是段模型/单测的数据口径，保持一致）。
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
        "mode", (mode = "url" || mode = "cmd") ? mode : "app",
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
            case "cmd":
                badge := "命令"
                text := cur["src"].path
                hintKind := "cmd"
            case "setting":
                ; 不能落到 default（那个分支直接显示 src.path）：控制面板项的 path 是
                ; ::{21EC2020-...}\::{GUID} 这种解析名，状态栏显示出来非常难看
                badge := "设置"
                text := LauncherSettingLabel(cur["src"].path)   ; 与列表副标题同源（阈值只写一处）
                hintKind := "app"
            default:
                badge := LauncherSourceLabel(cur["kind"])
                text := cur["src"].path
                hintKind := "app"
        }
    }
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
    if (kind = "cmd")
        return [Map("keys", ["↵"], "label", "执行"), Map("keys", ["esc"], "label", "关闭")]
    if (kind = "none")
        return [Map("keys", ["esc"], "label", "关闭")]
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
        case "setting":
            return "设置"
        case "cmd":
            return "命令"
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
        else if (kind = "uwp")
            LauncherRunUwp(src.path)                        ; shell:AppsFolder\<AppID>（UWP 不支持提权）
        else if (kind = "setting" && SubStr(src.path, 1, 12) = "ms-settings:")
            ; Windows 设置页：ms-settings: 是协议，交给 ShellExecute 按协议打开（与「设置」应用同一条路）
            Run(verb src.path)
        else if (kind = "setting")
            ; 控制面板项（::{GUID} 解析名）：**统一走 explorer 中转**，与上面「管理员态用 explorer 启动」
            ; 同一个理由 —— 本程序提权时 Run 出来的进程会继承管理员权限，而 shell 命名空间项只有
            ; 普通权限的 explorer 能正确解析。这类目标也不该弹 UAC，故忽略 asAdmin。
            Run("explorer.exe `"" src.path "`"")
        else if (A_IsAdmin && !asAdmin)
            ; 本程序以管理员身份运行时，Run 出来的子进程会继承管理员权限（网络驱动器不可见、拖放被拒）。
            ; 交给 explorer 走 shell（普通权限）启动，效果与在资源管理器里双击一致
            Run("explorer.exe `"" src.path "`"")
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
    ; 使用记录（「常用」）只收「应用」：命令、网页搜索都不算
    ; 任务栏 / 桌面 / 快速启动 的快捷方式同样是应用，一并计入 —— 任务栏固定项不再单独成段，
    ; 只有在「常用」里攒够次数（≥2 次）才会出现在首页
    ; ⚠️ setting（控制面板项 / Windows 设置页）**刻意不在**这里的条件里：它不是应用，
    ;    用户明确要求设置项不计入「常用」（口径见 Index.ahk 的 LauncherKindIsApp 注释）。
    ; ⚠️ 记的是 item["name"] —— 即**展示名**。挂了中文别名的项（Notepad）展示名是「记事本」，
    ;    于是「常用」记录的键也从 Notepad 变成「记事本」。这是预期行为：同一个应用只记一份，
    ;    改名后旧键自然弃用（历史计数会归零一次，可接受），故不改 Usage 的接口、也不做键迁移。
    if succeeded && (LauncherKindIsApp(kind) || kind = "uwp")
        LauncherUsageRecord(item["name"])
}

; 项菜单是否支持「用管理员打开」：网址 / 引擎 / UWP / 设置项 都不成立
;   网址由浏览器承接，提权没有意义；UWP 走 AppsFolder 激活，不接受 runas；
;   设置项（ms-settings: URI / ::{GUID} 解析名）既不是可执行文件也不是文件路径，
;   拼出 *RunAs 只会弹「找不到关联程序」，故一并置灰。
; 其余（.lnk / exe / 手写命令）走 ShellExecute 的 runas，由系统弹 UAC。
LauncherCanRunAsAdmin(item) {
    if !IsObject(item)
        return false
    kind := item["kind"]
    if (kind = "url" || kind = "web" || kind = "uwp" || kind = "setting")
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
; setting（控制面板项 / Windows 设置页）显式判掉：它的 target 是 ::{GUID} 解析名或
; ms-settings: URI，既不是文件也没有「指向的目标」，与「用管理员打开 / 打开目录」同一口径
; 一并置灰。（.lnk 后缀规则本来也会让它落到 ""，这里是显式的第二道保险，别删。）
LauncherCanRevealTarget(item) {
    if !IsObject(item)
        return false
    if (LauncherItemProp(item, "kind") = "setting")
        return false
    return LauncherLinkTargetOf(item) != ""
}

; Ctrl+Enter / 右键「打开目录」：定位快捷方式文件 / 文件本身；应用打开所在文件夹
;   定位对象是**条目自己的路径** —— .lnk 应用定位到的就是那个 .lnk 文件；
;   要定位快捷方式指向的目标程序，用 LauncherRevealTarget（菜单里的「打开目标」）。
; 网页类 / UWP / 设置项 退化为普通打开（没有可定位的路径）
LauncherReveal(item := 0) {
    if !IsObject(item)
        item := LauncherCurItem()
    if !IsObject(item) {
        LauncherRun()
        return
    }
    kind := item["kind"]
    ; setting 的 path 是 ::{GUID} / ms-settings: ——源管理器 /select 会直接弹错误框，
    ; 故与网址 / UWP 一样退化成「普通打开」
    if (kind = "url" || kind = "web" || kind = "uwp" || kind = "setting") {
        LauncherRun(item)
        return
    }
    src := item["src"]
    ; src 只对 app / cmd 是对象；网址项是 0、引擎项存的是查询词，直接读 .path 会抛
    path := IsObject(src) ? src.path : ""
    LauncherClose()
    try {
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
    ; 网址 / 网页搜索 / UWP / 设置项 没有可定位的路径：「打开目录」同样置灰（置灰而不是点了没反应）
    kind := item["kind"]
    canReveal := !(kind = "url" || kind = "web" || kind = "uwp" || kind = "setting")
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

    ; 窗口可能在菜单打开期间被别的路径关掉（例如热键再按一次），此时什么都不做。
    ; 两个变量一起判：LauncherClose 把它们同时置 0，只判 LauncherGui 的话，一旦出现
    ; 「窗口还在、输入框已清」的中间态，下面的 LauncherEdit.Focus() 会在 try 里静默失败
    ; （不崩但焦点回不去，用户以为窗口废了）—— 与 LauncherOpen 里 Show 之后那处同一口径。
    if (!LauncherGui || !LauncherEdit)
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
    ; 索引换了 → 先验表的键也跟着换（新建的 UWP 项才有机会命中系统记录）
    LauncherPriorEnsure(LauncherItems)
    if LauncherGui
        LauncherRefresh()
}

; ------------------------------------------------------------------
; 事件
; ------------------------------------------------------------------
; OnMessage 回调是本线程全局的：必须按消息目标窗口过滤，否则别的窗口按键也会进来
LauncherOnKey(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherEdit
    global VK_LEFT, VK_RIGHT, VK_UP, VK_DOWN, VK_RETURN, VK_ESCAPE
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
            ; Ctrl+Enter：在资源管理器中定位（.lnk 项）；其余按普通打开
            if GetKeyState("Ctrl", "P")
                LauncherReveal()
            else
                LauncherRun()
            return 1
        case VK_ESCAPE:
            LauncherClose()
            return 1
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

; 失焦即关：用顶层窗口的 WM_ACTIVATE(WA_INACTIVE)，与「焦点落在哪个子控件」无关
LauncherOnActivate(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherMenuOpen, LauncherShownAt, LAUNCHER_FOCUS_GRACE_MS
    if !LauncherGui || hwnd != LauncherGui.Hwnd
        return ""
    ; 右键菜单弹出会让本窗口失活：此时不能关，否则菜单还挂在屏幕上、窗口已经没了
    if (wParam != 0 || LauncherMenuOpen)
        return ""
    ; 开窗宽限：Show 的泵消息期间以及刚显示的头几百毫秒里，别的窗口（典型是刚被 LauncherRun
    ; 启动、还在初始化的程序）可能抢先完成激活，于是我们立刻收到 WA_INACTIVE。
    ; 那不是「用户切走了」，而是「本窗口还没真正拿到过焦点」——照关就是「启动器一闪就没」。
    ; 这也是回归套件里 test_launcher_gui 偶发「关窗后 LauncherEdit 已是 0」的根因：
    ; 该用例在 LauncherRun 之后 250ms 就重开窗，正好撞上被启动程序的激活。
    if (LauncherShownAt && A_TickCount - LauncherShownAt < LAUNCHER_FOCUS_GRACE_MS)
        return ""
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

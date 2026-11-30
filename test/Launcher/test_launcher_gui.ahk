; ==================================================================
; GUI 回归测试：应用启动器浮窗（三步流程版）
; 覆盖（只有真窗口里才看得见 / 只有真实消息链才走得通的部分）：
;   1) 打开后窗口 / 输入框 / 画布 / 位图 / 视图模型都已就绪
;   2) 主题调色板、图标源尺寸、窗口圆角
;   3) 第 1 步解析：空白 / 网址 / 关键词 / ' 文件 / > 命令
;   4) 第 2 步分流：C（应用网格，两个引擎磁贴并排垫在**末尾**）、B（引擎磁贴 + 文件列表）、
;      A（网址直达 + 引擎磁贴）
;   5) 第 3 步导航：←→↑↓ 二维移动，跨段时列号夹取
;   6) 命中测试：LauncherFlowHit 把点映射到 (行, 列)——含「点引擎磁贴要命中」（旧 row 段在这里
;      读 sec["padW"] 抛 "Item has no value"，右键/悬停/点击全废）
;   7) 首页只有一段「常用」：只收应用（文件/命令/网页不进网格），且只收用过 ≥2 次的
;   8) 窗口高度随内容变化，且不超出工作区（窗口太高会被任务栏压住状态栏）
;   9) Esc 关窗（走 WM_KEYDOWN → OnMessage，必须是排队消息）
;  10) 文件模式：空输入仍在文件模式、退出模式只退模式不关窗、应用项混入文件结果不崩
;  11) 画布位图与落位共用同一个 DPI 缩放比（断言紧跟开窗、任何输入之前）
;  12) 可用高度上限：真实工作区下窗口不出界 + 注入上限后行过滤（首页单段多行只剩前 6 项、
;      文件段只剩 2 条）+ 键盘选不到被丢掉的行
;  13) 窗口是物理像素：会话内线程 DPI 上下文为「每显示器感知」、窗口矩形 = 逻辑尺寸 × scale，
;      关窗后上下文回到进入前的值（需求「启动器按目标屏原生渲染」的两条钉子）
; 带看门狗（15 秒强制关窗退出），结果写入 %TEMP%\_tmp_launcher_gui.txt
; ⚠️ 本用例会创建可见窗口，只能在 Windows 沙箱里跑（test\sandbox\run_tests_in_sandbox.ps1）
; 命名约定：本文件顶层的变量都是脚本级全局（与 src 下所有模块同处一个作用域），
; 统一加 lg 前缀，避免 #Warn All 的 LocalSameAsGlobal 告警。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

lgResultFile := A_Temp "\_tmp_launcher_gui.txt"
if FileExist(lgResultFile)
    try FileDelete(lgResultFile)

#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Launcher\Launcher.ahk"

; ---- 测试隔离：不碰用户真实数据，也不在测试期拉 PowerShell 改缓存 ----
LAUNCHER_USAGE_FILE := A_Temp "\_tmp_launcher_usage_gui.ini"
LAUNCHER_UWP_CACHE := A_Temp "\_tmp_launcher_uwp_gui.txt"
LauncherUwpAutoRefresh := false
LAUNCHER_FILE_CACHE := A_Temp "\_tmp_launcher_files_gui.txt"
LauncherFileAutoStart := false
LauncherIndexAutoRefresh := false
LauncherEverythingEnabled := false
; 引擎图标：目录指到临时目录 + 关掉自动下载 —— 测试既不许联网，也不许碰用户真实 Data\launcher_icons
LAUNCHER_WEBICON_DIR := A_Temp "\_tmp_launcher_icons_gui"
LauncherWebIconAutoRefresh := false
; 「启用文件搜索」现在同时管「B 分支要不要出文件段」：测试必须显式打开，
; 否则结果会随用户 config.ini 里的开关而变（用例不该依赖本机配置）
FileSearchEnabled := true
if FileExist(LAUNCHER_USAGE_FILE)
    try FileDelete(LAUNCHER_USAGE_FILE)
LAUNCHER_PREFS_FILE := A_Temp "\_tmp_launcher_prefs_gui.ini"   ; 引擎偏好也隔离，别改用户真实选择
if FileExist(LAUNCHER_PREFS_FILE)
    try FileDelete(LAUNCHER_PREFS_FILE)

GuiTestFail(Thrown, Mode) {
    global lgResultFile, lgStep
    lgMsg := Thrown is Error ? Thrown.Message " | what=" Thrown.What " | extra=" Thrown.Extra " | file=" Thrown.File " | line=" Thrown.Line : String(Thrown)
    try FileAppend "FAIL: 未捕获异常[" Mode "] 在步骤 " lgStep "：" lgMsg "`n", lgResultFile
    try FileAppend "FAIL: 未捕获异常[" Mode "] 在步骤 " lgStep "：" lgMsg "`n", "*"
    ExitApp 1
}
OnError(GuiTestFail)

; 进入启动器会话之前的线程 DPI 感知级别（0 未感知 / 1 系统感知 / 2 每显示器感知）。
; 启动器开窗期间会临时切到 PMv2（2），关窗必须回到这个值 —— 否则别的模块会继承切换结果。
lgBaseAwareness := DllCall("GetAwarenessFromDpiAwarenessContext"
    , "ptr", DllCall("GetThreadDpiAwarenessContext", "ptr"), "int")

lgStep := "start"
Step(name) {
    global lgStep, lgResultFile
    lgStep := name
    try FileAppend "STEP " name "`n", lgResultFile
}

SetTimer(Watchdog, -15000)
Watchdog() {
    global lgResultFile, LauncherGui
    try {
        if IsObject(LauncherGui) && LauncherGui
            LauncherClose()
        FileAppend "TIMEOUT 看门狗触发`n", lgResultFile
        try FileAppend "TIMEOUT 看门狗触发`n", "*"
    }
    ExitApp 1
}

lgFailCount := 0
Check(cond, label) {
    global lgFailCount, lgResultFile
    if cond
        FileAppend "PASS " label "`n", lgResultFile
    else {
        FileAppend "FAIL " label "`n", lgResultFile
        lgFailCount++
    }
}

TextWidthPx(text, role) {
    global LauncherCanvasBitmap, LauncherScale
    if !LauncherCanvasBitmap
        return 0
    g := Gdip_GraphicsFromImage(LauncherCanvasBitmap)
    if !g
        return 0
    w := LauncherMeasureW(g, text, LauncherPaintFont(role, LauncherScale))
    Gdip_DeleteGraphics(g)
    return w
}

; 取当前视图里第 si 段的类型 / 标题 / kind
SecType(si) {
    global LauncherSections
    return (si >= 1 && si <= LauncherSections.Length) ? LauncherSections[si]["type"] : ""
}
SecTitle(si) {
    global LauncherSections
    return (si >= 1 && si <= LauncherSections.Length) ? LauncherSections[si]["title"] : ""
}
SecKind(si) {
    global LauncherSections
    return (si >= 1 && si <= LauncherSections.Length) ? LauncherSections[si]["kind"] : ""
}
; 第 si 段里的项目总数
SecItemCount(si) {
    global LauncherSections
    if (si < 1 || si > LauncherSections.Length)
        return 0
    n := 0
    for row in LauncherSections[si]["rows"]
        n += row["items"].Length
    return n
}

; 把「可用高度上限」钉成固定值，让与高度有关的断言不依赖沙箱分辨率。
; ⚠️ LauncherMaxH 是 LauncherPlace 的末行写入的，而每个 LauncherOpen() 都走 Place，
;    且 Open 末尾自己还会 LauncherRefresh() —— 所以必须「每次 Open / 每次显式 Place 之后」
;    重新钉一次，只在文件开头设一次会被当场覆盖（看着修了 flaky，其实一点没消除）。
PinMaxH(h := 10000) {
    global LauncherMaxH
    LauncherMaxH := h
    LauncherRefresh()
    Sleep 60
}

; ------------------------------------------------------------------
; 预置可控数据
; ------------------------------------------------------------------
Step("注入合成数据")
AddFakeItem(name, target, kind) {
    global LauncherItems
    fake := {name: name, path: target, kind: kind}
    fake.key := StrLower(name)
    fake.initials := LauncherInitials(name)
    LauncherApplyPinyin(fake)
    LauncherItems.Push(fake)
}

; 写入一条用量记录（次数 + 时刻）并让**会话快照**重读一次。
; 生产里快照只在 LauncherOpen 时读一次盘，所以开窗之后改夹具必须显式重读。
; 时刻给固定字面量：同次数项的次序因此不随真实时钟漂移（详见下面的夹具注释）。
PutUsage(name, count, last := "20260101120000") {
    global LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION, LauncherUsage
    value := LauncherUsageFormatValue(count, last)
    IniWrite value, LAUNCHER_USAGE_FILE, LAUNCHER_USAGE_SECTION, LauncherUsageKey(name)
    LauncherUsage := LauncherUsageLoad()
}

AddFakeItem("记事本 Test", A_WinDir "\System32\notepad.exe", "app")
AddFakeItem("手写样例", "https://example.com", "manual")
AddFakeItem("UWP 样例", "Microsoft.WindowsCalculator_8wekyb3d8bbwe!App", "uwp")
AddFakeItem("微信 测试", A_WinDir "\System32\notepad.exe", "app")
; 任务栏固定项：首页**不再**为它单独成段，但 Index.ahk 的 kind 口径没变（照样能搜到、能启动、
; 启动照样计入次数），所以它靠「次数」进「常用」—— 下面把它的用量写到刚好达到门槛 2 次
AddFakeItem("任务栏应用", A_WinDir "\System32\notepad.exe", "taskbar")

; 用量夹具：直接按「次数|时刻」写盘（LauncherOpen 时会话快照会重读一次）。
; 不用 LauncherUsageRecord 累加的原因：它每记一次只 +1，而同次数项之间的先后只能靠 A_Now
; 的**秒级**时刻决定，跨秒就翻转 —— 断言会偶发红。这里次数互不相同，顺序与时间无关。
;   记事本 Test 3 次 → 排第 1；任务栏应用 2 次 → 刚好达到门槛（≥2 才进）；
;   手写样例 1 次 → 不进（门槛钉子）
PutUsage("记事本 Test", 3)
PutUsage("任务栏应用", 2)
PutUsage("手写样例", 1)

; 文件索引：10 个含「报告」的假路径 + notepad.exe（不扫真盘）
lgFiles := []
Loop 10
    lgFiles.Push("D:\工作\报告\第" A_Index "份报告.pdf")
lgFiles.Push(A_WinDir "\System32\notepad.exe")

Step("打开窗口")
LauncherOpen()
; 开窗即进入淡入：alpha 0 在 Show 之前设好，首帧用户看不到（这是「白色横框闪一下」的根治手段），
; 随后按帧推到 255。这里只钉「淡入确实开始了」，不钉当前 alpha（调度抖动会让帧序与墙钟不同步）。
Check(IsObject(LauncherFadeTw), "开窗后应立刻开始淡入（首帧 alpha=0）")
Sleep 300
PinMaxH()          ; 与高度有关的断言不依赖沙箱分辨率（Open 会走 Place 写回真实上限）

Check(IsObject(LauncherGui) && WinExist("ahk_id " LauncherGui.Hwnd), "启动器窗口已打开")
; 淡入结束后必须摘掉 WS_EX_LAYERED：分层窗口的文本不走 ClearType，输入框里的字会一直发虚
; （Off 由 LauncherFadeDone 完成，见 Launcher.ahk）
lgFadeEx := DllCall("GetWindowLongPtr", "ptr", LauncherGui.Hwnd, "int", -20, "ptr")
Check(!(lgFadeEx & 0x80000), "淡入结束后应移除 WS_EX_LAYERED，实际样式 0x" Format("{:X}", lgFadeEx))
Check(IsObject(LauncherEdit) && IsObject(LauncherCanvas), "输入框与画布控件已创建")
Check(LauncherCanvasBitmap != 0, "画布位图已创建")
Check(LauncherCanvasHbm != 0, "画布已输出过一帧")
Check(LauncherWinH > 0, "窗口高度已按内容算出，实际 " LauncherWinH)
Check(IsObject(LauncherView) && LauncherView.Count > 0, "视图模型已构建")

; 位图尺寸与缩放必须同源：位图是物理像素（逻辑尺寸 × scale）、落位也用同一个 scale；
; 两处口径一旦分叉（例如画布还按主屏 DPI、落位按光标所在屏），混合缩放下整窗会错位
lgBmpW := 0
lgBmpH := 0
Gdip_GetImageDimensions(LauncherCanvasBitmap, &lgBmpW, &lgBmpH)
Check(lgBmpW = Round(LAUNCHER_W * LauncherScale)
    , "画布位图宽应为 LAUNCHER_W × scale = " Round(LAUNCHER_W * LauncherScale) "，实际 " lgBmpW)
Check(lgBmpH = Round(LauncherWinH * LauncherScale)
    , "画布位图高应为窗口高 × scale = " Round(LauncherWinH * LauncherScale) "，实际 " lgBmpH)

; 窗口本身也必须是物理像素（Gui 带 -DPIScale）：125% 屏上 w760 应是 950，不是 760。
; 这条同时守住「忘了给 Gui 加 -DPIScale」与「LauncherPx 漏乘」两种写法 ——
; 两者都会让窗口按逻辑像素出现，于是画布（物理像素）与窗口尺寸对不上、右下留白。
lgWinRect := Buffer(16, 0)
DllCall("GetWindowRect", "ptr", LauncherGui.Hwnd, "ptr", lgWinRect)
lgWinPhysW := NumGet(lgWinRect, 8, "int") - NumGet(lgWinRect, 0, "int")
lgWinPhysH := NumGet(lgWinRect, 12, "int") - NumGet(lgWinRect, 4, "int")
Check(lgWinPhysW = Round(LAUNCHER_W * LauncherScale)
    , "窗口物理宽应为 LAUNCHER_W × scale = " Round(LAUNCHER_W * LauncherScale) "，实际 " lgWinPhysW)
Check(lgWinPhysH = Round(LauncherWinH * LauncherScale)
    , "窗口物理高应为窗口高 × scale = " Round(LauncherWinH * LauncherScale) "，实际 " lgWinPhysH)
; 落位纵向必须是工作区的 30% 锚点，不能是「垂直居中」。
; 钉住一个真实故障：Gui.Show 首次显示时若选项里没有 x/y，AHK 会自己把窗口居中，
; 覆盖掉之前 Gui.Move 的位置 —— 多屏下的症状就是「不管焦点在哪块屏，启动器永远开在主屏正中」。
lgWaL := 0, lgWaT := 0, lgWaR := 0, lgWaB := 0
WorkAreaAt((NumGet(lgWinRect, 0, "int") + NumGet(lgWinRect, 8, "int")) // 2
    , (NumGet(lgWinRect, 4, "int") + NumGet(lgWinRect, 12, "int")) // 2
    , &lgWaL, &lgWaT, &lgWaR, &lgWaB)
lgExpectTop := Round(lgWaT / LauncherScale + (lgWaB - lgWaT) * LAUNCHER_ANCHOR_Y_PCT / LauncherScale)
Check(Abs(NumGet(lgWinRect, 4, "int") - LauncherPx(lgExpectTop)) <= 1
    , "窗口顶边应落在工作区 " Round(LAUNCHER_ANCHOR_Y_PCT * 100) "% 处（"
    . LauncherPx(lgExpectTop) "），实际 " NumGet(lgWinRect, 4, "int"))
; 会话内线程 DPI 感知必须是「每显示器感知」（DPI_AWARENESS_PER_MONITOR_AWARE = 2）：
; 仍是系统感知时窗口会被 Windows 位图拉伸，字符发虚、坐标还要再乘一次 A_ScreenDPI/96
lgCtxAwareness := DllCall("GetAwarenessFromDpiAwarenessContext"
    , "ptr", DllCall("GetThreadDpiAwarenessContext", "ptr"), "int")
Check(lgCtxAwareness = 2
    , "启动器会话内线程应为每显示器感知（2），实际 " lgCtxAwareness "（进入前 " lgBaseAwareness "）")

Step("主题与图标断言")
lgPal := ThemeClipPal()
Check(LauncherPal["surface"] = lgPal["surface"], "调色板应为当前主题")
Check(LauncherGui.BackColor = lgPal["surface"], "窗口底色应与卡片表面一致")
Check(LauncherEditBrush != 0, "输入框底色画刷已创建")
Check(LauncherEditBk = LauncherColorRef(lgPal["surface"]), "输入框底色应与卡片表面一致")

; 图标：新方案不再有 ImageList，改为「按目标像素尺寸取图 + 惰性缓存」。
; 这里钉两条不依赖真实图标资源的性质（图形栈本身可离线验证）：
;   ① 返回值必须是**正好 px×px** 的位图 —— 这是「不再二次放大」的硬约束；
;   ② 同一项同一尺寸第二次调用命中缓存（返回同一个指针）—— 惰性方案不能每帧重新提取。
; 夹具用 A_AhkPath（当前解释器）：任何机器都存在且必然带图标资源，比 notepad.exe 稳。
lgIconPx := Round(LAUNCHER_ICON_SIZE * LauncherScale)
Check(lgIconPx > 0, "网格图标目标像素应为正数，实际 " lgIconPx)
lgIconItem := Map("kind", "app", "path", A_AhkPath, "name", "AutoHotkey")
lgIconBmp1 := LauncherIconBitmap(lgIconItem, lgIconPx)
Check(lgIconBmp1 != 0, "应用项应能取到图标位图（px=" lgIconPx "）")
if lgIconBmp1 {
    lgIconW := 0
    lgIconH := 0
    Gdip_GetImageDimensions(lgIconBmp1, &lgIconW, &lgIconH)
    Check(lgIconW = lgIconPx && lgIconH = lgIconPx
        , "图标位图应正好 px×px（" lgIconPx "×" lgIconPx "），实际 " lgIconW "×" lgIconH)
    lgIconBmp2 := LauncherIconBitmap(lgIconItem, lgIconPx)
    Check(lgIconBmp2 = lgIconBmp1, "同一项同一尺寸第二次调用应命中缓存（返回同一指针）")
}
; 取不到图只能降级：不存在的路径必须返回 0 而不是抛错
Check(LauncherIconBitmap(Map("kind", "file", "path", "C:\__nope__\x.exe"), 50) = 0
    , "不存在的路径应返回 0（降级为色块 + 首字）")
Check(LauncherIconBitmap(Map("kind", "cmd", "path", ">whoami"), 50) = 0
    , "cmd 项不该有图标")

; 圆角：Win10 必须真的裁出区域；Win11 由 DWM 接管
lgRgn := DllCall("gdi32\CreateRectRgn", "int", 0, "int", 0, "int", 1, "int", 1, "ptr")
lgRgnType := DllCall("user32\GetWindowRgn", "ptr", LauncherGui.Hwnd, "ptr", lgRgn, "int")
DllCall("gdi32\DeleteObject", "ptr", lgRgn)
if (A_OSVersion = "WIN_10")
    Check(lgRgnType = 3, "Win10 下窗口应有圆角区域（COMPLEXREGION），实际 " lgRgnType)
else
    Check(lgRgnType = 0 || lgRgnType = 3, "Win11 下圆角由 DWM 接管，区域类型 " lgRgnType)

; ------------------------------------------------------------------
; 空查询 → 只有一段「常用」网格（只收应用；门槛 = 用过 2 次）
; ------------------------------------------------------------------
Step("首页单段断言")
Sleep 100
Check(LauncherSections.Length = 1, "空查询应只有 1 段（常驻段已去掉），实际 " LauncherSections.Length)
Check(SecType(1) = "grid" && SecTitle(1) = "常用", "唯一的一段应是「常用」网格，实际 [" SecTitle(1) "]")
; 用量夹具：记事本 Test 3 次、任务栏应用 2 次（刚好达到门槛）、手写样例 1 次（应被排除）。
; 任务栏固定项不再单独成段，但 kind 照旧参与索引 —— 它靠次数进「常用」，因此这里是 2 项。
Check(SecItemCount(1) = 2
    , "常用段只收用过 ≥2 次的项（手写样例只有 1 次）应得 2 项，实际 " SecItemCount(1))
Check(LauncherSections[1]["rows"].Length = 1
    , "2 项应排成 1 行（每行 6 列），实际 " LauncherSections[1]["rows"].Length " 行")
Check(LauncherSections[1]["rows"][1]["items"][1]["name"] = "记事本 Test"
    , "常用段第 1 项应是次数最多（3 次）的「记事本 Test」，实际 ["
    . LauncherSections[1]["rows"][1]["items"][1]["name"] "]")
Check(LauncherSections[1]["rows"][1]["items"][2]["name"] = "任务栏应用"
    , "第 2 项应是刚好达到门槛 2 次的「任务栏应用」（taskbar 种类照旧计入次数），实际 ["
    . LauncherSections[1]["rows"][1]["items"][2]["name"] "]")
lgHomeNames := ""
for lgHomeIt in LauncherResults
    lgHomeNames .= "[" lgHomeIt["name"] "]"
Check(InStr(lgHomeNames, "手写样例") = 0
    , "只用过 1 次的项不该进首页（门槛 ≥2 次），实际 " lgHomeNames)
lgAllApp := true
for lgIt in LauncherResults {
    if (lgIt["kind"] != "app" && lgIt["kind"] != "uwp" && lgIt["kind"] != "manual" && lgIt["kind"] != "taskbar")
        lgAllApp := false
}
Check(lgAllApp, "首页里不应出现文件/命令/网页项")
Check(LauncherStatusLeftText != "", "状态栏应显示选中项路径")
; 期望文案写字面量：用 LauncherHintText(...) 自证等于「实现改了、测试跟着改」，钉不住任何东西
Check(LauncherStatusRightText = "←→↑↓ 选择 · ↵ 运行 · 空格 搜文件 · esc 关闭"
    , "空输入提示应带「空格 搜文件」，实际 [" LauncherStatusRightText "]")
Check(InStr(LauncherStatusRightText, "空格") > 0, "空输入提示应露出文件搜索入口")

; ------------------------------------------------------------------
; C 分支：应用有结果 → 应用与**两个**引擎磁贴**同一段**网格（引擎并排垫在末尾）
; ------------------------------------------------------------------
Step("C 分支断言")
LauncherEdit.Value := "记事"
LauncherRefresh()
Sleep 120
Check(LauncherSections.Length = 1, "C 分支应只有 1 段（引擎并入应用网格），实际 " LauncherSections.Length)
Check(SecType(1) = "grid" && SecKind(1) = "app", "唯一一段应为应用网格（grid/app）")
Check(SecTitle(1) = "应用", "段标题应仍是「应用」，实际 [" SecTitle(1) "]")
Check(SecItemCount(1) = 3, "「记事」命中 1 个应用 + 2 个引擎，应共 3 项，实际 " SecItemCount(1))
Check(LauncherSections[1]["countText"] = SecItemCount(1) " 项"
    , "段标题条数应含引擎磁贴，实际 [" LauncherSections[1]["countText"] "]")
Check(LauncherRows.Length = 1, "3 项应排成 1 行（每行 6 列），实际 " LauncherRows.Length " 行")
Check(LauncherSelRow = 0 && LauncherSelCol = 0, "默认应选中第一行第一列")
lgCHeight := LauncherWinH
; 单段 1 行 = contentTop 66 + 段头 26 + 单元 104 + bottomPad 10 + statusH 34 = 240，被 minH 夹到 250
; （引擎从 1 项变成并排 2 项后仍是 1 行，所以这条几何不动）
Check(lgCHeight = LAUNCHER_MIN_H
    , "C 分支 1 行应落到最小高度 " LAUNCHER_MIN_H "（内容 240 < minH），实际 " lgCHeight)

; 两个引擎必须是**末尾两格**：默认选中第一格仍是匹配最好的应用，回车不会变成搜索
lgLastItem := LauncherResults[LauncherResults.Length]
lgFirstEngine := LauncherResults[LauncherResults.Length - 1]
Check(lgFirstEngine["name"] = "Bing", "倒数第 2 项应是默认引擎 Bing（第一个引擎格），实际 ["
    . lgFirstEngine["name"] "]")
Check(lgLastItem["name"] = "Google", "末项应是另一家引擎 Google（第二个引擎格），实际 ["
    . lgLastItem["name"] "]")
Check(LauncherResults[1]["type"] != "engine"
    , "第一项不许是引擎（否则默认回车就变成搜索），实际 type=[" LauncherResults[1]["type"] "]")
Check(LauncherItemType(LauncherResults[1]) = "app", "第一项应是应用磁贴")

; 两个引擎项都要满足「双字段」契约：kind 仍是 web（启动/提权/常用都按它走，行为不变），
; type 是 engine（只影响展示与右键文案）；alt 已置空（键帽语义改由「Alt+N 对应第 N 格」接管）。
for lgEng in [lgFirstEngine, lgLastItem] {
    Check(lgEng["kind"] = "web", "引擎项 kind 应保持 web，实际 [" lgEng["kind"] "]")
    Check(lgEng["type"] = "engine", "引擎项 type 应为 engine，实际 [" lgEng["type"] "]")
    Check(LauncherItemType(lgEng) = "engine", "LauncherItemType 应认显式 type=engine")
    Check(lgEng["alt"] = "", "引擎项不该再带键帽（alt 应为空），实际 [" lgEng["alt"] "]")
    Check(LauncherCanRunAsAdmin(lgEng) = false, "引擎项不应支持「用管理员打开」")
}
Check(InStr(lgFirstEngine["url"], "bing.com/search?q=") > 0, "第一格的 Bing URL 应指向搜索接口")
Check(InStr(lgLastItem["url"], "google.com/search?q=") > 0, "第二格的 Google URL 应指向搜索接口")
Check(InStr(lgLastItem["url"], "%E8%AE%B0%E4%BA%8B") > 0
    , "关键词应按 UTF-8 编码进 URL，实际 " lgLastItem["url"])
; 图标管线从 Map 的 path 取图（LauncherIconDesc）：必须指向隔离目录，绝不许落到用户真实 Data
Check(lgFirstEngine["path"] = LAUNCHER_WEBICON_DIR "\bing.ico"
    , "第一格引擎 path 应指向隔离目录的 bing.ico，实际 [" lgFirstEngine["path"] "]")
Check(lgLastItem["path"] = LAUNCHER_WEBICON_DIR "\google.ico"
    , "第二格引擎 path 应指向隔离目录的 google.ico，实际 [" lgLastItem["path"] "]")
Check(LauncherItemType(Map("name", "x", "kind", "web")) = "engine", "未显式给 type 时 web 应派生为 engine")
Check(LauncherItemType(Map("name", "x", "kind", "file")) = "file", "file kind 应派生为 file")
Check(LauncherItemType(Map("name", "x", "kind", "cmd")) = "cmd", "cmd kind 应派生为 cmd")
Check(LauncherItemType(Map("name", "x", "kind", "url")) = "url", "url kind 应派生为 url")
Check(LauncherItemType(Map("name", "x", "kind", "app")) = "app", "app kind 应派生为 app")

; ------------------------------------------------------------------
; 引擎磁贴命中（右键可达性的钉子）
;   旧实现把 LauncherView["secs"]（view 段，没有 padW 键）喂给 LauncherFlowHit，
;   而 FlowHit 的 "row" 分支要读 sec["padW"] → 在引擎卡片上悬停/点击/右键一律抛
;   "Item has no value"。现在引擎是普通 grid 单元，命中走 layout["cellW"] 分支。
;   这里直接调「鼠标路径用的那个函数」，点合并段的**末尾两格**（两个引擎并排）。
;   末格 = 第二个引擎（Google），倒数第 2 格 = 默认引擎（Bing）。
; ------------------------------------------------------------------
lgLayoutE := LauncherLayout()
lgFlowE := Map("secs", LauncherView["secs"])
lgEngineGeo := LauncherSections[1]["rows"][1]
lgEngineGi := lgEngineGeo["gi"]
lgEngineCol := SecItemCount(1) - 1
lgEngineHitErr := ""
lgEngineHit := 0
try
    lgEngineHit := LauncherFlowHit(lgLayoutE, lgFlowE
        , lgLayoutE["padX"] + lgLayoutE["cellW"] * lgEngineCol + 10, lgEngineGeo["y"] + 10)
catch as lgEngineCatchErr
    lgEngineHitErr := lgEngineCatchErr.Message
Check(lgEngineHitErr = "", "在引擎磁贴上做命中测试不应抛异常，实际 [" lgEngineHitErr "]")
Check(IsObject(lgEngineHit) && lgEngineHit["gi"] = lgEngineGi && lgEngineHit["c"] = lgEngineCol
    , "点引擎磁贴应命中该行第 " lgEngineCol " 列（gi=" lgEngineGi "），实际 "
    . (IsObject(lgEngineHit) ? lgEngineHit["gi"] "," lgEngineHit["c"] : "<未命中>"))
; 命中结果必须真的能取到引擎项（右键菜单拿的就是这一项）
lgHitItem := 0
if IsObject(lgEngineHit)
    lgHitItem := LauncherRows[lgEngineHit["gi"] + 1]["items"][lgEngineHit["c"] + 1]
Check(IsObject(lgHitItem) && lgHitItem["type"] = "engine"
    , "命中结果应指向引擎项（右键菜单据此弹「搜索」），实际 type=["
    . (IsObject(lgHitItem) ? lgHitItem["type"] : "<取不到项>") "]")
Check(IsObject(lgHitItem) && lgHitItem["name"] = "Google"
    , "末格应是第二个引擎 Google，实际 [" (IsObject(lgHitItem) ? lgHitItem["name"] : "") "]")
; 倒数第 2 格同样必须命中引擎项（默认引擎那格，右键也要能弹「搜索」）
lgEngineCol2 := SecItemCount(1) - 2
lgEngineHitFirst := LauncherFlowHit(lgLayoutE, lgFlowE
    , lgLayoutE["padX"] + lgLayoutE["cellW"] * lgEngineCol2 + 10, lgEngineGeo["y"] + 10)
lgHitItem2 := 0
if IsObject(lgEngineHitFirst)
    lgHitItem2 := LauncherRows[lgEngineHitFirst["gi"] + 1]["items"][lgEngineHitFirst["c"] + 1]
Check(IsObject(lgHitItem2) && LauncherItemType(lgHitItem2) = "engine"
    , "倒数第 2 格（默认引擎）也应命中引擎项，实际 type=["
    . (IsObject(lgHitItem2) ? LauncherItemType(lgHitItem2) : "<取不到项>") "]")
Check(IsObject(lgHitItem2) && lgHitItem2["name"] = "Bing"
    , "倒数第 2 格应是默认引擎 Bing，实际 [" (IsObject(lgHitItem2) ? lgHitItem2["name"] : "") "]")
; 列的夹取：点最右一格之外仍应落在本行内（列号夹到 count-1），不许返回越界列
lgEngineHit2 := LauncherFlowHit(lgLayoutE, lgFlowE
    , lgLayoutE["padX"] + lgLayoutE["cellW"] * (lgLayoutE["cols"] - 1) + 10, lgEngineGeo["y"] + 10)
Check(IsObject(lgEngineHit2) && lgEngineHit2["c"] = SecItemCount(1) - 1
    , "点超出项数的格应把列号夹到 " (SecItemCount(1) - 1) "，实际 "
    . (IsObject(lgEngineHit2) ? lgEngineHit2["c"] : -1))

; ------------------------------------------------------------------
; 二维导航：单段单行（应用 + 两个引擎同一行）
;   ↓ 不越界；→ 依次走到两个引擎格（提示换成「↵ 搜索」）；再 → 夹在最后一列；←← 回应用格
; ------------------------------------------------------------------
Step("导航断言")
LauncherSelectMove(0, 1)
Check(LauncherSelRow = 0, "单段单行时 ↓ 不应越界，实际 " LauncherSelRow)
Check(LauncherSelCol = 0, "↓ 后列应保持 0，实际 " LauncherSelCol)
; ⚠️ 这里不能断言全局 LauncherSel：LauncherSelectMove 在「没有真的移动」时会提前 return
;   （`if !moved return`，早于 `LauncherSel := cur["flat"]`），所以单行布局下的 ↓ 之后它仍是
;   上一次的值（Open 时置 0）。旧用例能断言它，是因为当时 ↓ 真能移到引擎行、把 LauncherSel 写成 1。
;   改判「当前项」本身（更强）：↓ 之后选中的必须仍是第 1 个扁平项（flat 从 1 起）。
Check(IsObject(LauncherCurItem()) && LauncherCurItem()["flat"] = 1
    , "↓ 后仍应选中第 1 个扁平项，实际 ["
    . (IsObject(LauncherCurItem()) ? LauncherCurItem()["flat"] : "<无选中>") "]")
LauncherSelectMove(1, 0)
Check(LauncherSelCol = 1, "→ 应移到第 1 个引擎格（第 2 列），实际 " LauncherSelCol)
Check(IsObject(LauncherCurItem()) && LauncherCurItem()["name"] = "Bing"
    , "第 2 列应是默认引擎 Bing，实际 ["
    . (IsObject(LauncherCurItem()) ? LauncherCurItem()["name"] : "<无选中>") "]")
; 两个引擎都在眼前，提示里不再有「Alt+N 换引擎」这一项（键帽语义由 Alt+N 对应第 N 格接管）
Check(LauncherStatusRightText = "↵ 搜索 · esc 关闭"
    , "选中引擎后提示应为引擎版，实际 [" LauncherStatusRightText "]")
Check(InStr(LauncherStatusRightText, "换引擎") = 0
    , "两个磁贴都在眼前，不该再有「换引擎」提示，实际 [" LauncherStatusRightText "]")
LauncherSelectMove(1, 0)
Check(LauncherSelCol = 2, "再 → 应移到第 2 个引擎格（第 3 列），实际 " LauncherSelCol)
Check(IsObject(LauncherCurItem()) && LauncherCurItem()["name"] = "Google"
    , "第 3 列应是另一家引擎 Google，实际 ["
    . (IsObject(LauncherCurItem()) ? LauncherCurItem()["name"] : "<无选中>") "]")
Check(LauncherStatusRightText = "↵ 搜索 · esc 关闭"
    , "第二个引擎格的提示应与第一个一致，实际 [" LauncherStatusRightText "]")
LauncherSelectMove(1, 0)
Check(LauncherSelCol = 2, "已是最后一列，再 → 应夹住不动，实际 " LauncherSelCol)
LauncherSelectMove(-1, 0)
LauncherSelectMove(-1, 0)
Check(LauncherSelCol = 0, "←← 应回到应用格，实际 " LauncherSelCol)
Check(LauncherSel = 1, "选中项应回到第 1 个扁平项，实际 " LauncherSel)

; ------------------------------------------------------------------
; 默认引擎排最左：Alt+1 / Alt+2 的下标 = 屏幕上从左到右的第 N 格
;   把偏好写成 google 并清掉会话缓存，重刷后第一格必须是 Google、第二格 Bing，
;   且第一格 url 真的指向 google.com（顺序换了，快捷键语义才跟着对齐）。
;   测完恢复 Bing + 复位会话缓存，避免污染后面所有用例。
; ------------------------------------------------------------------
Step("默认引擎排最左")
LauncherWebEngineSave("google", LAUNCHER_PREFS_FILE)
LauncherActiveEngineId := ""                 ; 清缓存 → 下次 LauncherEngineActive() 重读偏好
LauncherEdit.Value := "记事"
LauncherRefresh()
Sleep 150
Check(SecItemCount(1) = 3, "换默认引擎后仍应是 1 应用 + 2 引擎共 3 项，实际 " SecItemCount(1))
lgOrderEngine1 := LauncherRows[1]["items"][2]        ; 第 1 个引擎格
lgOrderEngine2 := LauncherRows[1]["items"][3]        ; 第 2 个引擎格
Check(lgOrderEngine1["name"] = "Google", "默认引擎换了以后第一格应是 Google，实际 ["
    . lgOrderEngine1["name"] "]")
Check(lgOrderEngine2["name"] = "Bing", "第二格应是另一家引擎 Bing，实际 ["
    . lgOrderEngine2["name"] "]")
Check(InStr(lgOrderEngine1["url"], "google.com/search?q=") > 0
    , "第一格的 url 应指向 google.com，实际 " lgOrderEngine1["url"])
Check(InStr(lgOrderEngine1["url"], "%E8%AE%B0%E4%BA%8B") > 0
    , "第一格也要带上当前关键词（Alt+1 就是用它搜），实际 " lgOrderEngine1["url"])
; 顺序函数的返回值与屏幕上看到的顺序必须一致（Alt+N 打中的是第 N 格）
Check(LauncherEnginesOrdered()[1]["id"] = "google"
    , "LauncherEnginesOrdered 的第 1 个应是新默认引擎 google，实际 ["
    . LauncherEnginesOrdered()[1]["id"] "]")
Check(LauncherItemType(lgOrderEngine1) = "engine" && LauncherItemType(lgOrderEngine2) = "engine"
    , "两个引擎格都应是 engine 磁贴")
; 复位：把偏好与会话缓存都还回 Bing
LauncherWebEngineSave("bing", LAUNCHER_PREFS_FILE)
LauncherActiveEngineId := "bing"
LauncherRefresh()
Sleep 150
Check(LauncherRows[1]["items"][2]["name"] = "Bing", "复原后第一格应回到 Bing，实际 ["
    . LauncherRows[1]["items"][2]["name"] "]")

; 选中必须只落在「一个单元格」上：早先只判行号，一行 6 个图标全高亮，
; ←→ 移动看不出变化（用户以为方向键没有焦点框）
; 「记事」只有 1 个应用（单列），换成能命中 2 项的「样」才有第二列可测
LauncherEdit.Value := "样"
LauncherRefresh()
Sleep 150
Check(SecItemCount(1) = 4, "「样」应命中 2 个应用 + 2 个引擎共 4 项，实际 " SecItemCount(1))
Check(LauncherSelCol = 0, "换查询后列应重置为 0，实际 " LauncherSelCol)
Check(LauncherCellSelected(0, 0, LauncherView), "同行同列（第 1 项）应判为选中")
Check(!LauncherCellSelected(0, 1, LauncherView), "同行第 2 列不应判为选中（那是整行高亮的 bug）")
Check(!LauncherCellSelected(1, 0, LauncherView), "其它行第 1 列不应判为选中")
LauncherSelectMove(1, 0)
Check(LauncherSelCol = 1, "→ 后应到第 2 列，实际 " LauncherSelCol)
Check(LauncherCellSelected(0, 1, LauncherView), "→ 后选中应转移到第 2 列")
Check(!LauncherCellSelected(0, 0, LauncherView), "→ 后第 1 列应取消选中")
LauncherSelectMove(-1, 0)
Check(LauncherSelCol = 0, "← 后应回到第 1 列，实际 " LauncherSelCol)

; ------------------------------------------------------------------
; 命中测试：点映射到 (行, 列)
; ------------------------------------------------------------------
Step("命中测试断言")
; 用「样」同时命中手写样例与 UWP 样例，网格才有第二列可点（+ 2 个引擎共 4 项）
LauncherEdit.Value := "样"
LauncherRefresh()
Sleep 120
Check(SecItemCount(1) = 4, "「样」应命中 2 个应用 + 2 个引擎共 4 项，实际 " SecItemCount(1))
lgLayout := LauncherLayout()
lgFlow := Map("secs", LauncherView["secs"])
lgRowY := LauncherSections[1]["rows"][1]["y"]
lgHit := LauncherFlowHit(lgLayout, lgFlow, lgLayout["padX"] + 10, lgRowY + 10)
Check(IsObject(lgHit) && lgHit["gi"] = 0 && lgHit["c"] = 0, "左上角应命中第 1 行第 1 列")
lgHit2 := LauncherFlowHit(lgLayout, lgFlow, lgLayout["padX"] + lgLayout["cellW"] + 10, lgRowY + 10)
Check(IsObject(lgHit2) && lgHit2["c"] = 1, "第二列位置应命中第 1 行第 2 列")
lgHit3 := LauncherFlowHit(lgLayout, lgFlow, 4, 4)
Check(!IsObject(lgHit3), "窗口左上角外边距不应命中任何项")
; 回归：DPI 缩放后物理坐标除回来是浮点（10.4 这种），命中计算是整数除法，
; 不取整会抛 "Expected an Integer but got a Float"，鼠标悬停与点击全部失效
lgHitF := LauncherFlowHit(lgLayout, lgFlow, lgLayout["padX"] + 10.4, lgRowY + 3.7)
Check(IsObject(lgHitF) && lgHitF["gi"] = 0 && lgHitF["c"] = 0, "浮点坐标也应正常命中（不能被类型卡住）")

; ------------------------------------------------------------------
; B 分支：应用无结果 → 两个引擎磁贴并排 + 文件列表（10 条）
; ------------------------------------------------------------------
Step("B 分支断言")
LauncherFileIndexReset(lgFiles)
Check(LauncherFileIndexCount() = 11, "注入的文件索引应有 11 项，实际 " LauncherFileIndexCount())
LauncherEdit.Value := "报告"
LauncherRefresh()
Sleep 150
Check(LauncherSections.Length = 2, "B 分支应有两段，实际 " LauncherSections.Length)
Check(SecType(1) = "grid" && SecKind(1) = "web", "第一段应为引擎磁贴（grid 段）")
Check(SecType(2) = "list" && SecKind(2) = "file", "第二段应为文件列表")
; 引擎段现在是**并排 2 项**（同一行），段标题仍是「网页搜索」
Check(SecItemCount(1) = 2, "引擎段应并排 2 个磁贴，实际 " SecItemCount(1))
Check(LauncherSections[1]["title"] = "网页搜索"
    , "引擎段标题应仍是「网页搜索」，实际 [" LauncherSections[1]["title"] "]")
Check(LauncherSections[1]["rows"].Length = 1
    , "两个引擎磁贴应排在同一行，实际 " LauncherSections[1]["rows"].Length " 行")
Check(LauncherSections[1]["rows"][1]["items"][1]["name"] = "Bing"
    , "引擎段第 1 格应是默认引擎 Bing，实际 ["
    . LauncherSections[1]["rows"][1]["items"][1]["name"] "]")
Check(LauncherSections[1]["rows"][1]["items"][2]["name"] = "Google"
    , "引擎段第 2 格应是另一家引擎 Google，实际 ["
    . LauncherSections[1]["rows"][1]["items"][2]["name"] "]")
; 本节把可用高度上限钉成 10000（见顶部 PinMaxH），故条数应是满额的 10 条；
; 「矮屏按高度截断」由后面「高度上限截断断言」小节专门验，两者分开、都不依赖真实屏幕
Check(SecItemCount(2) = 10, "文件段应显示满额 10 条，实际 " SecItemCount(2))
Check(LauncherSelRow = 0 && LauncherSelCol = 0, "默认应选中第一个引擎")
Check(LauncherWinH > lgCHeight, "B 分支（文件列表）应比 C 分支更高，实际 " LauncherWinH " vs " lgCHeight)
Check(LauncherStatusRightText = "↵ 搜索 · esc 关闭", "选中引擎时提示应为引擎版")

; 文件行内容：文件名 + 父目录
lgFileRow := LauncherRows[2]
Check(lgFileRow["type"] = "list", "第二行应是文件行")
Check(lgFileRow["items"][1]["kind"] = "file", "文件项 kind 应为 file")
Check(lgFileRow["items"][1]["sub"] != "", "文件项应带父目录副标题")
Check(lgFileRow["items"][1]["tag"] = "PDF", "PDF 文件类型标签应为 PDF，实际 " lgFileRow["items"][1]["tag"])

; 下移到文件段后提示切换为文件版
LauncherSelectMove(0, 1)
Check(LauncherSelRow = 1, "↓ 后应到第一行文件，实际 " LauncherSelRow)
Check(LauncherStatusRightText = "↑↓ 选择 · ↵ 打开 · esc 关闭"
    , "选中文件后提示应为文件版，实际 [" LauncherStatusRightText "]")
Check(InStr(LauncherStatusLeftText, "第1份报告.pdf") > 0, "状态栏应显示文件路径")

; 窗口不得超出工作区：底边一旦被任务栏压住，状态栏（「空格 搜文件」这唯一入口的提示）就看不见
; ⚠️ 本节必须用**真实工作区**算出的上限（其余小节都钉了 10000），否则夹取根本没发生，断言是空的
Step("窗口高度不出工作区")
lgCurX := 0
lgCurY := 0
CursorPos(&lgCurX, &lgCurY)
WorkAreaAt(lgCurX, lgCurY, &lgWaL, &lgWaT, &lgWaR, &lgWaB)
lgPlaceX := 0
lgPlaceY := 0
LauncherMaxHOverride := 0                    ; 摘掉测试开关，回到真实几何
LauncherPlace(&lgPlaceX, &lgPlaceY)          ; 复算落位，并按真实工作区写回 LauncherMaxH
LauncherRefresh()                            ; 让窗口真的按这个上限重排（Place 本身不刷界面）
Sleep 150
lgPlan := LauncherPlaceFit(lgWaL, lgWaT, lgWaR, lgWaB, LauncherScale)
Check(LauncherMaxH > 0, "开窗后应有可用高度上限，实际 " LauncherMaxH)
Check(LauncherMaxH = lgPlan["maxH"]
    , "可用高度上限应等于纯几何口径 " lgPlan["maxH"] "，实际 " LauncherMaxH)
Check(lgPlaceY = lgPlan["y"], "落位 y 应与纯几何口径一致，实际 " lgPlaceY " vs " lgPlan["y"])
lgBottomPhys := Round((lgPlaceY + LauncherWinH) * LauncherScale)
Check(lgBottomPhys <= lgWaB
    , "窗口底边（物理 " lgBottomPhys "）不应超过工作区底边 " lgWaB "，实际窗口高 " LauncherWinH)
; 极端矮屏（工作区逻辑高 < 357，如 800×480@125%）上「比最小高度还矮」才是**修好之后**的正确
; 行为：Layout.ahk 的 minH 现在让位于 maxH，宁可窗口矮也不把状态栏顶进任务栏。故这里放过
; 「已经被上限夹住」的那一档 —— 原意「窗口别塌成一条」在正常屏幕上仍由前一个分支钉住。
Check(LauncherWinH >= LAUNCHER_MIN_H || (LauncherMaxH > 0 && LauncherWinH >= LauncherMaxH)
    , "窗口高度不应低于最小高度 " LAUNCHER_MIN_H "（除非已被上限 " LauncherMaxH " 夹住），实际 " LauncherWinH)
PinMaxH()                                    ; 恢复固定上限，后面的断言继续不依赖屏幕

; 注入小上限：必须按可用高度截断（确定性回归钉子，任何分辨率都能红/绿）
Step("高度上限截断断言")
LauncherMaxHOverride := 320                  ; 顺带验「测试开关本身被消费」
lgTruncX := 0
lgTruncY := 0
LauncherPlace(&lgTruncX, &lgTruncY)
Check(LauncherMaxH = 320, "高度上限开关应生效（期望 320），实际 " LauncherMaxH)
LauncherRefresh()
Sleep 150
; B 分支高度 = 271 + 39n（引擎磁贴占一格 104；旧并排卡片只有 58，故比 225+39n 高 46）：
;   引擎从 1 项变成并排 2 项仍只占 1 行，几何不变。
;   bodyLimit = 320 − 状态栏 34 − 留白 10 = 276；引擎磁贴那行底 196 ≤ 276 留下；
;   文件第 1 行底 228+38 = 266 ≤ 276 留下，第 2 行底 305 > 276 丢掉 ⇒ 只剩 1 条，h = 310
Check(SecItemCount(2) = 1, "注入上限 320 后文件段应剩 1 条，实际 " SecItemCount(2))
Check(LauncherWinH = 310, "上限 320 下应剩 1 条文件（271+39×1），窗口高应为 310，实际 " LauncherWinH)
; 段标题的条数必须跟着截断改写：变异「去掉 secs[i]["count"] := kept」时 rows 仍是 1 条、
;   LauncherWinH 也不变，只有标题会写成截断前的「10 项」—— 只用 LauncherRows / SecItemCount 守不住。
Check(LauncherSections[2]["countText"] = SecItemCount(2) " 项"
    , "段标题条数必须等于实际可见条数，实际 [" LauncherSections[2]["countText"] "] vs " SecItemCount(2))
Check(SecKind(1) = "web" && SecItemCount(1) = 2, "截断时不许牺牲引擎磁贴（两个都要在），实际 "
    . SecItemCount(1))
Check(LauncherStatusRightText != "", "截断后状态栏文字不应为空，实际 [" LauncherStatusRightText "]")
Check(LauncherWinH >= LAUNCHER_MIN_H && LauncherWinH <= Max(320, LAUNCHER_MIN_H)
    , "截断后窗口高度应落在 [minH, 上限] 内，实际 " LauncherWinH)
LauncherMaxHOverride := 0
PinMaxH()                                    ; 复原：固定上限 + 重刷回 10 条

; 行过滤：放不下的行必须「根本不生成」（不是画在状态栏底下、更不许键盘选中）
;   首页现在是**单段多行**（只有「常用」）：注入 12 条各用过 ≥2 次的假应用 → 满额时正好排满 2 行
;   （6 列 × 2）。几何：contentTop 66 + 段头 26 = bodyY 92 → 第 1 行底 196、第 2 行底 300，
;   两行内容的窗口高 = 300 + bottomPad 10 + 状态栏 34 = 344。
;   注入上限 340（< 344）→ 首页必须收起第 2 行（LauncherBlankBuild 的「两行放不下就重建一行」
;   与 LauncherFlow 的行过滤任一条生效都得到同一结果），窗口高落到 240 再被 minH 夹成 250。
;   ⚠️ 「bodyLimit 漏 bottomPad」这个变异**已无法由首页的几何咬住**（单段两行时 344 ≤ maxH
;   等价于第二行必然装得下，见 Layout.ahk 的 LauncherFlow 注释），那条钉子放在
;   test_unit_launcher.ahk 的 test_高度上限行过滤（maxH=370 + 两段夹具）里，别在此处假装有。
Step("行过滤断言")
LauncherEdit.Value := ""
lgSavedItemCount := LauncherItems.Length
Loop 12
    AddFakeItem(Format("过滤应用{:02d}", A_Index), A_WinDir "\System32\notepad.exe", "app")
; 用量夹具整体重写：12 条次数互不相同（13 → 2，全部 ≥ 门槛 2），排序因此与时刻无关；
; 前面那两条记录（3 次 / 2 次）次数更低，进不了前 12 名，不会掺进来
if FileExist(LAUNCHER_USAGE_FILE)
    try FileDelete(LAUNCHER_USAGE_FILE)
Loop 12
    PutUsage(Format("过滤应用{:02d}", A_Index), 14 - A_Index)
LauncherMaxHOverride := 0
PinMaxH()                                    ; 先钉住「满额 = 两行」这个前提（上限不参与）
Check(LauncherSections.Length = 1, "首页仍应是单段，实际 " LauncherSections.Length)
Check(SecItemCount(1) = 12, "上限宽裕时 12 条都应在「常用」段里，实际 " SecItemCount(1))
Check(LauncherSections[1]["rows"].Length = 2
    , "12 条应排满 2 行（每行 6 项），实际 " LauncherSections[1]["rows"].Length " 行")
PinMaxH(340)                                 ; 收缩到装不下两行
Check(LauncherWinH <= 340, "注入 340 后窗口高不应超过上限，实际 " LauncherWinH)
Check(LauncherWinH = LAUNCHER_MIN_H
    , "收起第 2 行后内容高 240 < minH，窗口应停在最小高 " LAUNCHER_MIN_H "（实际 " LauncherWinH
    . "；若为 340，说明第 2 行仍被排出来、只靠上界夹取兜住了）")
; ① 不许留下「只有标题、没有行」的空段（整段放不下时应整段丢弃）
lgEmptySec := 0
for lgSec in LauncherSections
    if !lgSec["rows"].Length
        lgEmptySec += 1
Check(lgEmptySec = 0, "不应留下只有标题没有行的空段（实际 " lgEmptySec " 段）")
; ② LauncherRows 只含完整可见行（把过滤删掉这条会红）
lgVisRows := 0
for lgSec in LauncherSections
    for lgRow in lgSec["rows"]
        if (lgRow["y"] + lgRow["h"] + LAUNCHER_BOTTOM_PAD <= LauncherWinH - LAUNCHER_STATUS_H)
            lgVisRows += 1
Check(LauncherRows.Length = lgVisRows
    , "LauncherRows 应只含完整可见行（实际 " LauncherRows.Length "，可见 " lgVisRows "）")
; ④ 保留的必须是最上面那一行、且是最常用的前 6 项（内容硬编码）：② 只比「行数」，
;    对「丢中间行 + 保留越界行」是盲的 —— 那种实现下 LauncherRows.Length 与 lgVisRows
;    恰好相等，只有逐项比名字才抓得到。期望值写字面量、完全不引用实现。
;    修复前应为红（依据）：不收起第 2 行时 LauncherRows 有 2 行、12 项全在。
Check(LauncherRows.Length = 1, "收缩后首页只应剩 1 行，实际 " LauncherRows.Length " 行")
Check(LauncherRows[1]["items"][1]["name"] = "过滤应用01"
    , "第 1 行第 1 项应是最常用的「过滤应用01」（实际 ["
    . (LauncherRows.Length ? LauncherRows[1]["items"][1]["name"] : "<无行>") "]）")
Check(LauncherRows[1]["items"].Length = 6 && LauncherRows[1]["items"][6]["name"] = "过滤应用06"
    , "第 1 行应排满 6 项、末项是「过滤应用06」（实际 "
    . LauncherRows[1]["items"].Length " 项、末项 ["
    . LauncherRows[1]["items"][LauncherRows[1]["items"].Length]["name"] "]）")
; 被第 2 行丢掉的 07~12 不许以任何形式留在视图里
lgDropped := ""
for lgRow in LauncherRows
    for lgRowIt in lgRow["items"]
        if (lgRowIt["name"] = "过滤应用07" || lgRowIt["name"] = "过滤应用12")
            lgDropped .= "[" lgRowIt["name"] "]"
Check(lgDropped = "", "被高度丢掉的项不应留在 LauncherRows 里，实际 " lgDropped)
Check(LauncherResults.Length = 6, "扁平项应只剩可见的 6 项，实际 " LauncherResults.Length)
; ③ 键盘选不到看不见的行：一路 ↓ 到底也不许越界、更不许落到被丢掉的项上（把过滤删掉这条会红）
Loop 12
    LauncherSelectMove(0, 1)
Check(LauncherSelRow <= lgVisRows - 1
    , "连续 ↓ 后选中行应留在可见行内（实际选到行 " LauncherSelRow "，可见行数 " lgVisRows "）")
lgCurName := IsObject(LauncherCurItem()) ? LauncherCurItem()["name"] : ""
Check(lgCurName != "过滤应用07" && lgCurName != "过滤应用12"
    , "键盘不许选到被丢掉的项，实际选中 [" lgCurName "]")
PinMaxH()                                    ; 复原固定上限
; 复原注入的假应用与用量夹具（后面的小节仍按原夹具断言）
lgDropCount := LauncherItems.Length - lgSavedItemCount
Loop lgDropCount
    LauncherItems.Pop()
if FileExist(LAUNCHER_USAGE_FILE)
    try FileDelete(LAUNCHER_USAGE_FILE)
PutUsage("记事本 Test", 3)
PutUsage("任务栏应用", 2)
PutUsage("手写样例", 1)
LauncherRefresh()
Sleep 100

; ------------------------------------------------------------------
; A 分支：网址直达
; ------------------------------------------------------------------
Step("A 分支断言")
LauncherEdit.Value := "github.com/zestcaps"
LauncherRefresh()
Sleep 120
Check(LauncherSections.Length = 2, "A 分支应有两段，实际 " LauncherSections.Length)
Check(SecKind(1) = "url", "第一段应为网页直达，实际 [" SecKind(1) "]")
Check(SecType(2) = "grid", "第二段应为引擎磁贴（grid 段），实际 [" SecType(2) "]")
Check(SecItemCount(2) = 2, "A 分支的引擎段也应并排 2 个磁贴，实际 " SecItemCount(2))
lgUrlItem := LauncherRows[1]["items"][1]
Check(lgUrlItem["kind"] = "url", "直达项 kind 应为 url")
Check(lgUrlItem["url"] = "https://github.com/zestcaps"
    , "裸域名应补 https，实际 " lgUrlItem["url"])
Check(lgUrlItem["name"] = "github.com", "直达卡片标题应为主机名，实际 " lgUrlItem["name"])
Check(LauncherStatusRightText = "↵ 打开网页 · esc 关闭"
    , "选中直达时提示应为网址版，实际 [" LauncherStatusRightText "]")

; ------------------------------------------------------------------
; 命令模式
; ------------------------------------------------------------------
Step("命令模式断言")
LauncherEdit.Value := ">ping 127.0.0.1"
LauncherRefresh()
Sleep 120
Check(SecKind(1) = "cmd", "命令模式第一段应为 cmd，实际 [" SecKind(1) "]")
Check(SecItemCount(1) = 1, "命令应只有 1 条，实际 " SecItemCount(1))
Check(LauncherResults[1]["kind"] = "cmd", "命令项 kind 应为 cmd")

; ------------------------------------------------------------------
; 文件模式（空输入按空格）
; ------------------------------------------------------------------
Step("文件模式断言")
; 唯一入口：空输入按空格 → LauncherOnChar 置起标记（这里直接置标记，等价于那次空格）
LauncherFileModeFlag := true
LauncherEdit.Value := "第1份"
LauncherRefresh()
Sleep 120
Check(SecKind(1) = "file" && SecType(1) = "list", "文件模式应为文件列表")
Check(SecItemCount(1) = 1, "「第1份」应命中 1 条，实际 " SecItemCount(1))
Check(SecTitle(1) = "文件", "有结果时标题应为「文件」，实际 [" SecTitle(1) "]")

; 文件模式是「模式」而不是「前缀」：空输入也必须留在文件模式，
; 否则按空格后界面与首页完全一样（用户以为按了个空键），Esc 也会退化成直接关窗
Step("文件模式空输入与退出")
LauncherEdit.Value := ""
LauncherRefresh()
Sleep 120
Check(LauncherFileActive, "文件模式空输入时 LauncherFileActive 应为 true")
Check(SecKind(1) = "file" && SecType(1) = "list", "文件模式空输入应仍是文件列表段")
Check(SecItemCount(1) = 0, "文件模式空输入不应有结果项，实际 " SecItemCount(1))
lgGuideRow := LauncherSections[1]["rows"][1]
Check(IsObject(lgGuideRow["empty"]), "文件模式空输入应有空态文案")
Check(IsObject(lgGuideRow["empty"]) && lgGuideRow["empty"]["t2"] = LAUNCHER_FILE_GUIDE_TEXT
    , "空态第二行应是文件搜索引导文案，实际 [" (IsObject(lgGuideRow["empty"]) ? lgGuideRow["empty"]["t2"] : "") "]")

; 退出文件模式：不许关窗，焦点要回到输入框（漏 global LauncherEdit 会在这里抛「未赋值」）
LauncherExitFileMode()
Sleep 120
Check(IsObject(LauncherGui) && WinExist("ahk_id " LauncherGui.Hwnd), "退出文件模式不应关窗")
Check(!LauncherFileModeFlag, "退出文件模式后标记应清除")
Check(!LauncherFileActive, "退出文件模式后本次刷新不应再处于文件模式")
; 焦点只在「本窗口确实是活动窗口」时才可判：SetFocus 对非活动窗口是空操作，
; 沙箱里别的程序偶发抢焦点会让这条假失败，故窗口没激活时跳过而不是判失败
lgFocusHwnd := DllCall("GetFocus", "ptr")
lgWinActive := (WinActive("ahk_id " LauncherGui.Hwnd) != 0)
Check(!lgWinActive || lgFocusHwnd = LauncherEdit.Hwnd
    , "退出文件模式后焦点应回到输入框（活动=" lgWinActive "，焦点=" lgFocusHwnd "，输入框=" LauncherEdit.Hwnd "）")

; 回归：内置文件搜索会把开始菜单应用一起返回（FileSearch.LauncherAppMatches），
; 那些项没有 isDir —— 早先直接读 f.isDir 会抛「no property named isDir」，整段文件列表渲染中断
; ⚠️ 顶层 catch 的变量名也是脚本级全局：不能叫 err（src 里大量 catch as err 会全部变成
;    LocalSameAsGlobal 告警），故用 lgCatchErr
Step("应用项混入文件结果")
lgMixedItems := 0
lgMixedErr := ""
try
    lgMixedItems := LauncherItemsFromFiles([{name: "微信", path: A_Temp "\_tmp_launcher_mixed_微信.lnk", kind: "app"}])
catch as lgCatchErr
    lgMixedErr := lgCatchErr.Message
Check(lgMixedErr = "", "应用项混入文件结果不应抛异常，实际 [" lgMixedErr "]")
Check(IsObject(lgMixedItems) && lgMixedItems.Length = 1
    , "应转换出 1 项，实际 " (IsObject(lgMixedItems) ? lgMixedItems.Length : -1))
Check(IsObject(lgMixedItems) && lgMixedItems[1]["kind"] = "app"
    , "应用项的 kind 应保持 app（不能一律改成 file，否则执行通道走错）")
Check(IsObject(lgMixedItems) && lgMixedItems[1]["tag"] = "LNK"
    , "应用项的类型标签应取自扩展名，实际 [" (IsObject(lgMixedItems) ? lgMixedItems[1]["tag"] : "") "]")

; 运行层兜底：LauncherRunFile 对应用项（没有 isDir）不许抛「no property named isDir」。
; ⚠️ 这里只判「不是缺 isDir 那个错」：假路径交给 ShellExecute 必然失败（Run 会抛），
;    那是预期副作用、不算缺陷；而缺 isDir 的异常会在 Run 之前抛，所以能区分开。
;    修复前应为红（依据）：去掉 HasProp 后先抛 "no property named isDir"。
Step("应用项运行兜底")
lgRunApp := {name: "微信", path: A_Temp "\_tmp_launcher_runfile_微信.lnk", kind: "app"}
Check(lgRunApp.HasProp("isDir") = 0, "夹具前提：应用项确实没有 isDir 字段")
lgRunErr := ""
try
    LauncherRunFile(lgRunApp)
catch as lgRunCatchErr
    lgRunErr := lgRunCatchErr.Message
Check(InStr(lgRunErr, "isDir") = 0
    , "LauncherRunFile 对应用项不应因缺 isDir 抛异常，实际 [" lgRunErr "]")

; ------------------------------------------------------------------
; 深色分支
; ------------------------------------------------------------------
Step("深色分支断言")
ThemeMode := "dark"
LauncherClose()
Sleep 150
LauncherOpen()
Sleep 250
PinMaxH()
lgDarkPal := ThemeClipPal()
Check(LauncherPal["surface"] = lgDarkPal["surface"], "深色调色板应生效")
Check(LauncherEditBrush != 0, "深色下输入框画刷应已重建")
Check(LauncherCanvasBitmap != 0, "深色重开后画布位图应重新创建")
ThemeMode := "auto"

; ------------------------------------------------------------------
; 无记录时的空状态
; ------------------------------------------------------------------
Step("空状态断言")
LauncherClose()
Sleep 100
if FileExist(LAUNCHER_USAGE_FILE)
    try FileDelete(LAUNCHER_USAGE_FILE)
LAUNCHER_PREFS_FILE := A_Temp "\_tmp_launcher_prefs_gui.ini"   ; 引擎偏好也隔离，别改用户真实选择
if FileExist(LAUNCHER_PREFS_FILE)
    try FileDelete(LAUNCHER_PREFS_FILE)
LauncherOpen()
Sleep 250
PinMaxH()
Check(LauncherSections.Length = 1, "首页仍应是单段，实际 " LauncherSections.Length)
Check(SecTitle(1) = "常用" && SecItemCount(1) = 0
    , "无使用记录时唯一的一段「常用」应为空（任务栏固定项不再单独成段），实际 "
    . SecItemCount(1) " 项")
Check(LauncherSections[1]["rows"].Length >= 1, "空段应有一行占位")
lgEmptyRow := LauncherSections[1]["rows"][1]
Check(IsObject(lgEmptyRow["empty"]), "空段的那一行应带 empty 文案")
Check(InStr(lgEmptyRow["empty"]["t2"], "输入应用名") = 1, "空状态应给出引导文案")
lgGuideW := TextWidthPx(lgEmptyRow["empty"]["t2"], "empty2")
Check(lgGuideW > 0 && lgGuideW <= Round((LAUNCHER_W - 40) * LauncherScale)
    , "引导文案应能完整显示（" lgGuideW "px）")

; 一条结果都没有时（新装机器、一次都没用过）：空格入口同样要露出来
lgSavedItems := LauncherItems
LauncherItems := []
LauncherRefresh()
Sleep 80
Check(InStr(LauncherStatusRightText, "空格") > 0
    , "完全无结果时也应提示空格入口，实际 [" LauncherStatusRightText "]")
LauncherItems := lgSavedItems
LauncherRefresh()
Sleep 80

; ------------------------------------------------------------------
; 鼠标：搜索结果上「悬停高亮 + 单击即运行」
;   走真实消息链路（直接调 OnMessage 注册的回调），lParam 是客户区物理坐标
; ------------------------------------------------------------------
Step("鼠标断言")
LauncherOpen()
Sleep 250
PinMaxH()
LauncherEdit.Value := "记事"
LauncherRefresh()
Sleep 150
lgLayoutM := LauncherLayout()
lgRowM := LauncherSections[1]["rows"][1]
lgPx := Round((lgLayoutM["padX"] + 10) * LauncherScale)
lgPy := Round((lgRowM["y"] + 10) * LauncherScale)
lgLParam := (lgPx & 0xFFFF) | ((lgPy & 0xFFFF) << 16)
LauncherOnMouseMove(0, lgLParam, 0x0200, LauncherGui.Hwnd)
Check(LauncherHoverR = 0 && LauncherHoverC = 0
    , "鼠标移到第一行第一列应产生悬停高亮，实际 r=" LauncherHoverR " c=" LauncherHoverC)
; 单击 = 直接运行（点哪项执行哪项，然后关窗）
lgClickEdit := LauncherEdit.Hwnd
lgClickRet := LauncherOnMouseDown(1, lgLParam, 0x0201, LauncherGui.Hwnd)
Check(lgClickRet = 1, "单击结果应被处理（返回 1），实际 [" lgClickRet "]")
Sleep 250
Check(!WinExist("ahk_id " lgClickEdit), "单击结果后浮窗应关闭")
if IsObject(LauncherGui)
    LauncherClose()
; 后面还有 Esc 用例，重新开一个
LauncherOpen()
Sleep 200
PinMaxH()

; ------------------------------------------------------------------
; 命中缩小没有被「显示条数」污染（调用点级：BuildView 必须给 LauncherFileSearch 传满额）
;   变异「把显示条数交回 LauncherFileSearch」只在「真命中项排在前 N 名之外」时才丢结果，
;   所以夹具要 6 条命中、且目标排在最后：
;     rep1..5.txt → 前缀档 90；xreport.md → 打 rep / report 都只命中 contains 档
;     （InStr("xreport.md","rep") 位置 2 → 60 − (2−1) = 59），跨分档排序，
;     不依赖任何 tie-break（路径长度 / 文件夹优先）。
;   一屏能放几条按 LauncherFlow 的判据算：bodyLimit = maxH − statusH = 286，
;     文件段 bodyY = contentTop 66 + 段标题 26 = 92，第 i 行底 = 92 + 39i + 38 ≤ bodyLimit 276
;     （= 320 − 状态栏 34 − 留白 10）→ i ≤ 3 → 4 行。
;   所以 6 条命中里第 5、6 名都会被截掉 —— 正是我们要的观测点（xreport.md 排第 6）。
;   修复前应为红（依据）：limit 被交回搜索时缩小集只含前 4 条（= 一屏能放的条数），
;   于是第 5、6 条（含 xreport.md）被丢 → 第二次查 0 条。
Step("命中缩小不被显示条数污染")
LauncherFileIndexReset([A_Temp "\_tmp_lg_rep1.txt", A_Temp "\_tmp_lg_rep2.txt"
    , A_Temp "\_tmp_lg_rep3.txt", A_Temp "\_tmp_lg_rep4.txt", A_Temp "\_tmp_lg_rep5.txt"
    , A_Temp "\_tmp_lg_xreport.md"])
LauncherMaxH := 320
LauncherFileModeFlag := true
LauncherEdit.Value := "rep"
LauncherRefresh()
Sleep 120
Check(SecItemCount(1) >= 1 && SecItemCount(1) < 6
    , "矮屏下「rep」应被截断到少于 6 条（证明截断确实发生，第 6 名被切掉），实际 " SecItemCount(1))
LauncherEdit.Value := "report"
LauncherRefresh()
Sleep 120
Check(SecItemCount(1) = 1
    , "多打字母后仍应命中 xreport.md（缩小集不许被显示条数污染），实际 " SecItemCount(1))
; 复原：上限、模式、文件索引夹具（后面的用例还要用 lgFiles）
LauncherMaxH := 0
LauncherFileModeFlag := false
LauncherFileIndexReset(lgFiles)
LauncherEdit.Value := ""
LauncherRefresh()
Sleep 100

; ------------------------------------------------------------------
; Esc 关窗
; ------------------------------------------------------------------
Step("Esc 关窗断言")
lgEditHwnd := LauncherEdit.Hwnd
DllCall("PostMessage", "ptr", lgEditHwnd, "uint", 0x0100, "ptr", 0x1B, "ptr", 0)
Sleep 300
Check(!IsObject(LauncherGui) || !LauncherGui, "Esc 后浮窗应已关闭")
Check(!WinExist("ahk_id " lgEditHwnd), "Esc 后输入框窗口应已销毁")
Check(LauncherCanvasBitmap = 0, "关窗后画布位图应已释放")
; 线程 DPI 上下文必须成对恢复：留在 PMv2 会让本线程后续创建的窗口（剪贴板浮窗 / 截图 /
; 设置窗）按物理像素解释「逻辑坐标 × A_ScreenDPI/96」，在异缩放屏上整体偏移。
Check(DllCall("GetAwarenessFromDpiAwarenessContext"
    , "ptr", DllCall("GetThreadDpiAwarenessContext", "ptr"), "int") = lgBaseAwareness
    , "关窗后线程 DPI 感知应恢复为进入前的 " lgBaseAwareness)
; 恢复必须「既还原上下文、又把标记清零」：只还原不清零会让下一次 Open 把旧句柄再还一遍，
; 而清得过早（还没还原就清零）则等于永久留在 PMv2 —— 两条都只能靠这个标记看出来
Check(LauncherDpiCtx = 0, "关窗后 LauncherDpiCtx 应已清零，实际 " LauncherDpiCtx)

; ------------------------------------------------------------------
; 落位锚点（非纯函数那一半）：前台窗口是普通窗口时必须用它的中心，不能被误判成「没有前台窗口」
;   为什么单独测：LauncherAnchorPointPure 只钉住「用哪一组坐标」，真正决定成败的是它前面那段
;   「排除 0 / 最小化 / 桌面 / 任务栏 / -32000」的判据 —— 多排一类（比如把普通窗口也排掉）或
;   少排一类，单测全绿而真机上窗口直接开到错误的屏幕/屏幕上。
;   夹具：临时建一个普通 Gui 摆到已知矩形并激活，锚点应等于该窗口的中心。
;   线程口径与生产一致（先切 PMv2 再取锚点）：生产里 LauncherOpen 正是这个顺序。
; ⚠️ 沙箱里抢前台可能失败（焦点受限）：拿不到前台就跳过本小节，绝不把夹具问题记成回归。
; ------------------------------------------------------------------
Step("落位锚点断言")
lgAnchorGui := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale")
lgAnchorGui.Show("x220 y180 w400 h300")
lgAnchorHwnd := lgAnchorGui.Hwnd
Loop 3 {
    WinActivate("ahk_id " lgAnchorHwnd)
    Sleep 120
    if (DllCall("GetForegroundWindow", "ptr") = lgAnchorHwnd)
        break
}
if (DllCall("GetForegroundWindow", "ptr") != lgAnchorHwnd) {
    Check(true, "跳过：无法把临时窗口抢到前台（夹具未就绪，锚点小节不计入判定）")
} else {
    lgPrevCtx := DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    lgAnX := 0, lgAnY := 0
    LauncherAnchorPoint(&lgAnX, &lgAnY)
    DllCall("SetThreadDpiAwarenessContext", "ptr", lgPrevCtx, "ptr")
    ; 期望值取「该窗口自己的矩形中心」而不是 Show 时给的 x/y：
    ;   本用例可能跑在非 PMv2 线程口径下（窗口被系统按系统 DPI 虚拟化），
    ;   拿 Show 的入参当期望值会变成在断言里重算一遍同一个公式。
    lgAnRect := Buffer(16, 0)
    DllCall("GetWindowRect", "ptr", lgAnchorHwnd, "ptr", lgAnRect)
    lgExpX := (NumGet(lgAnRect, 0, "int") + NumGet(lgAnRect, 8, "int")) // 2
    lgExpY := (NumGet(lgAnRect, 4, "int") + NumGet(lgAnRect, 12, "int")) // 2
    Check(lgAnX = lgExpX && lgAnY = lgExpY
        , "前台是普通窗口时锚点应为窗口中心 (" lgExpX "," lgExpY ")，实际 (" lgAnX "," lgAnY ")")
    ; 锚点必须落在某块显示器的工作区内：中心算错（比如漏除 2 或用了 (r-l)）会跳出去
    WorkAreaAt(lgAnX, lgAnY, &lgWA_L, &lgWA_T, &lgWA_R, &lgWA_B)
    Check(lgAnX >= lgWA_L && lgAnX < lgWA_R && lgAnY >= lgWA_T && lgAnY < lgWA_B
        , "锚点 (" lgAnX "," lgAnY ") 应落在其显示器工作区 ("
        . lgWA_L "," lgWA_T " - " lgWA_R "," lgWA_B ") 内")
}
lgAnchorGui.Destroy()

if FileExist(lgResultFile)
    try FileAppend FileRead(lgResultFile), "*"
FileAppend "DONE failCount=" lgFailCount "`n", lgResultFile
ExitApp lgFailCount ? 1 : 0

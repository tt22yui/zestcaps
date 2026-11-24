; ==================================================================
; GUI 回归测试：应用启动器浮窗（Gdip 自绘版）
; 覆盖（都是「只有真窗口里才看得见」的行为）：
;   1) 打开后窗口 / 输入框 / 画布控件均已建好，画布位图已创建
;   2) 图标列表尺寸正确（小图标那一套，Round(22 × DPI/96)）
;   3) 深/浅主题下视图模型用的是对应调色板，输入框画刷已建/已重建
;   4) 视图模型：行数、分组标题、选中行、状态栏徽章与正文、键位提示文案
;   5) 无匹配 / 首次打开 → 空状态文案（自绘后没有控件文本，断言 view.empty）
;   6) 文件模式：徽章、提示、行内二级路径（父目录）
;   7) 命中测试：几何纯函数把点和行对应起来（点击行即运行的依据）
;   8) 文案放得下：用 Gdip 真量一次宽度（静态控件截断是静默的）
;   9) Esc 能关窗（走 WM_KEYDOWN → OnMessage，必须是排队消息，故用 PostMessage）
; 带看门狗（15 秒强制关窗退出），结果写入 %TEMP%\_tmp_launcher_gui.txt
; ⚠️ 本用例会创建可见窗口，只能在 Windows 沙箱里跑（test\sandbox\run_tests_in_sandbox.ps1），
;    不要在本机桌面弹窗。
; 运行：AutoHotkey64 test\Launcher\test_launcher_gui.ahk
;
; 命名约定：本文件顶层的变量都是脚本级全局（与 src 下所有模块同处一个作用域），
; 为避免 #Warn All 的 LocalSameAsGlobal 告警（以及真的写错全局），统一加 lg 前缀。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

lgResultFile := A_Temp "\_tmp_launcher_gui.txt"
if FileExist(lgResultFile)
    try FileDelete(lgResultFile)

; 按 Main.ahk 的真实加载顺序引入（Config → DebugLog → Launcher）
#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false                 ; 屏蔽日志写入，避免污染正式日志
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Launcher\Launcher.ahk"

; ---- 测试隔离：不碰用户真实数据，也不在测试期拉 PowerShell 改缓存 ----
LAUNCHER_USAGE_FILE := A_Temp "\_tmp_launcher_usage_gui.ini"
LAUNCHER_UWP_CACHE := A_Temp "\_tmp_launcher_uwp_gui.txt"
LauncherUwpAutoRefresh := false
; 文件搜索：不扫真盘、不读真缓存、不探测本机 Everything（索引由下文注入）
LAUNCHER_FILE_CACHE := A_Temp "\_tmp_launcher_files_gui.txt"
LauncherFileAutoStart := false
LauncherIndexAutoRefresh := false   ; 不自动重建索引（否则会覆盖用例注入的假条目）
LauncherEverythingEnabled := false
if FileExist(LAUNCHER_USAGE_FILE)
    try FileDelete(LAUNCHER_USAGE_FILE)

; 未捕获异常 → 写 FAIL 并立即非零退出（否则运行期异常会弹模态框，把用例挂住）
; 报错里带上 err.File / err.What 与当前步骤：跨模块的「未赋值局部变量」只有文件+行号才定位得动
GuiTestFail(Thrown, Mode) {
    global lgResultFile, lgStep
    lgMsg := Thrown is Error ? Thrown.Message " | what=" Thrown.What " | extra=" Thrown.Extra " | file=" Thrown.File " | line=" Thrown.Line " | stack=" StrReplace(Thrown.Stack, "`n", " <- ") : String(Thrown)
    try FileAppend "FAIL: 未捕获异常[" Mode "] 在步骤 " lgStep "：" lgMsg "`n", lgResultFile
    try FileAppend "FAIL: 未捕获异常[" Mode "] 在步骤 " lgStep "：" lgMsg "`n", "*"
    ExitApp 1
}
OnError(GuiTestFail)

; 步骤追踪：出错时能看出卡在哪一步（写进结果文件也便于沙箱回传后复盘）
lgStep := "start"
Step(name) {
    global lgStep, lgResultFile
    lgStep := name
    try FileAppend "STEP " name "`n", lgResultFile
}

; 看门狗：15 秒强制关窗并退出（防止窗口残留 / 卡死）
SetTimer(Watchdog, -15000)
Watchdog() {
    global lgResultFile, LauncherGui
    try {
        if IsObject(LauncherGui) && LauncherGui
            LauncherClose()
        FileAppend "TIMEOUT 看门狗触发`n", lgResultFile
        try FileAppend "TIMEOUT 看门狗触发`n", "*"   ; 同步回显，聚合器才看得到超时原因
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

; 用画布位图的 Gdip graphics 量一段文字的物理像素宽度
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

; ------------------------------------------------------------------
; 预置可控数据：索引与最近使用都注入合成项，用例不依赖本机装了什么
; （沙箱里开始菜单可能几乎没有 .lnk，靠真实索引会让断言随机失败）
; ------------------------------------------------------------------
Step("注入合成数据")
AddFakeItem(name, target, kind) {
    global LauncherItems
    fake := {name: name, path: target, kind: kind}
    fake.key := StrLower(name)
    fake.initials := LauncherInitials(name)
    LauncherApplyPinyin(fake)      ; 与 Index.ahk 三条建项路径走同一个入口（pyFull / pyInitials）
    LauncherItems.Push(fake)
}

AddFakeItem("记事本 Test", A_WinDir "\System32\notepad.exe", "app")   ; 有真实图标（IL_Add 可取）
AddFakeItem("手写样例", "https://example.com", "manual")              ; 手写项，无图标
AddFakeItem("UWP 样例", "Microsoft.WindowsCalculator_8wekyb3d8bbwe!App", "uwp")  ; UWP，无图标
AddFakeItem("微信 测试", A_WinDir "\System32\notepad.exe", "app")      ; 拼音用例：中文名 → pyFull=weixinceshi / pyInitials=wxcs

; 最近使用：记事本记两次（次数加分更高），手写项记一次 → 空查询时应「记事本」在前
LauncherUsageRecord("记事本 Test")
LauncherUsageRecord("记事本 Test")
LauncherUsageRecord("手写样例")

; ------------------------------------------------------------------
; 打开并检查基础结构
; ------------------------------------------------------------------
Step("打开窗口")
LauncherOpen()
Sleep 300

Check(IsObject(LauncherGui) && WinExist("ahk_id " LauncherGui.Hwnd), "启动器窗口已打开")
Check(IsObject(LauncherEdit) && IsObject(LauncherCanvas), "输入框与画布控件已创建")
Check(LauncherCanvasBitmap != 0, "画布位图已创建（否则整窗没有内容）")
Check(LauncherCanvasHbm != 0, "画布已输出过一帧（HBITMAP 非 0）")
Check(IsObject(LauncherView) && LauncherView.Count > 0, "视图模型已构建")

; 圆角：Win10 没有 DWM 圆角属性，必须真的裁出圆角区域（COMPLEXREGION=3）；
; Win11 由 DWM 接管，GetWindowRgn 返回 ERROR(0)，跳过（两者的观感都靠肉眼确认）
lgRgn := DllCall("gdi32\CreateRectRgn", "int", 0, "int", 0, "int", 1, "int", 1, "ptr")
lgRgnType := DllCall("user32\GetWindowRgn", "ptr", LauncherGui.Hwnd, "ptr", lgRgn, "int")
DllCall("gdi32\DeleteObject", "ptr", lgRgn)
if (A_OSVersion = "WIN_10")
    Check(lgRgnType = 3, "Win10 下窗口应有圆角区域（COMPLEXREGION），实际类型 " lgRgnType)
else
    Check(lgRgnType = 0 || lgRgnType = 3, "Win11 下圆角由 DWM 接管，区域类型 " lgRgnType)

Step("主题与图标断言")
; 主题：调色板必须是当前主题那份（自绘后窗口底色也来自它）
lgPal := ThemeClipPal()
Check(LauncherPal.Count > 0 && LauncherPal["surface"] = lgPal["surface"]
    , "调色板应为当前主题（surface 期望 " lgPal["surface"] "，实际 " LauncherPal["surface"] ")")
Check(LauncherGui.BackColor = lgPal["surface"]
    , "窗口底色应与卡片表面一致 [" lgPal["surface"] "]，实际 [" LauncherGui.BackColor "]")
Check(LauncherEditBrush != 0, "输入框底色画刷已创建（WM_CTLCOLOREDIT 才有刷子可返回）")
Check(LauncherEditBk = LauncherColorRef(lgPal["surface"])
    , "输入框底色应与卡片表面一致，实际 " LauncherEditBk)

; 图标源尺寸：必须**不小于**行内绘制尺寸（Round(22 × DPI/96)），否则会被放大而糊
; ⚠️ IL_Create 的第三个参数才是「大图标」，前两个是容量 —— 传错就退回 20×20 小图标
if LauncherIcons {
    lgIconCx := 0
    lgIconCy := 0
    lgSizeOk := DllCall("ImageList_GetIconSize", "ptr", LauncherIcons, "int*", &lgIconCx, "int*", &lgIconCy, "int")
    lgNeedCx := Round(LAUNCHER_ICON_SIZE * A_ScreenDPI / 96)
    Check(lgSizeOk, "ImageList_GetIconSize 调用成功")
    Check(lgIconCx >= lgNeedCx
        , "图标源边长应 ≥ 行内绘制 " lgNeedCx "（22 × " A_ScreenDPI "/96），实际 " lgIconCx "（cy=" lgIconCy "）")
    Check(lgIconCx = lgIconCy, "图标应保持正方形，实际 " lgIconCx "×" lgIconCy)
}

; ------------------------------------------------------------------
; 空查询 = 最近使用：只列有记录的项，按加权分降序
; ------------------------------------------------------------------
Step("最近使用断言")
Sleep 100
lgRows := LauncherView["rows"]
Check(lgRows.Length = 2, "空查询应只列 2 个有记录的应用，实际 " lgRows.Length)
Check(LauncherView["group"] = "最近使用", "空查询应带「最近使用」分组标题，实际 [" LauncherView["group"] "]")
if (lgRows.Length >= 1)
    Check(lgRows[1]["name"] = "记事本 Test"
        , "用得更多的应排第一，实际 " lgRows[1]["name"])
if (lgRows.Length >= 2)
    Check(lgRows[2]["name"] = "手写样例", "第二项应为手写样例，实际 " lgRows[2]["name"])
Check(LauncherView["sel"] = 1, "刷新后应默认选中第 1 行，实际 " LauncherView["sel"])
; 状态栏：徽章 = 来源标签，正文 = 路径
Check(LauncherView["badge"] = "开始菜单"
    , "空查询时徽章应为「开始菜单」，实际 [" LauncherView["badge"] "]")
Check(LauncherStatusLeftText != "", "状态栏正文应显示选中项的路径")
Check(LauncherStatusRightText = LAUNCHER_HINT_TEXT
    , "右侧提示应为 [" LAUNCHER_HINT_TEXT "]，实际 [" LauncherStatusRightText "]")

; ------------------------------------------------------------------
; 输入查询：结果行数 / 图标 / 状态栏
; ------------------------------------------------------------------
Step("输入查询断言")
lgSample := "记事"
; 程序设值不触发 Edit 的 Change 事件，必须显式调刷新函数（见 lessons-learned）
LauncherEdit.Value := lgSample
LauncherRefresh()
Sleep 150

lgRows := LauncherView["rows"]
Check(lgRows.Length > 0, "查询 [" lgSample "] 应有匹配结果")
Check(LauncherView["group"] = "", "有查询时不应显示分组标题，实际 [" LauncherView["group"] "]")

; 图标：解析过的项都应进缓存，且至少一项真的拿到了图标（记事本 exe）
lgIconTotal := LauncherIconCache.Count
lgIconHits := 0
for lgIconKey, lgIconVal in LauncherIconCache {
    if (lgIconVal > 0)
        lgIconHits++
}
Check(lgIconTotal > 0, "应至少尝试解析过一项图标（缓存 " lgIconTotal " 条）")
Check(lgIconHits > 0, "应至少取到 1 个图标（成功 " lgIconHits " / 尝试 " lgIconTotal "）")

; 状态栏左侧：徽章 + 路径
lgFirst := LauncherResults[1]
lgExpectLabel := LauncherSourceLabel(lgFirst.kind)
Check(LauncherView["badge"] = lgExpectLabel
    , "徽章应为「" lgExpectLabel "」，实际 [" LauncherView["badge"] "]")
Check(LauncherStatusLeftText = lgFirst.path
    , "状态栏正文应是完整路径，实际 [" LauncherStatusLeftText "] vs [" lgFirst.path "]")

; 选中第 2 行 → 状态栏正文随之变化（若只有 1 条则跳过，不计失败）
if (LauncherResults.Length >= 2) {
    lgBefore := LauncherStatusLeftText
    LauncherSelect(1)
    Sleep 100
    Check(LauncherSel = 2, "↓ 后选中行应为 2，实际 " LauncherSel)
    Check(LauncherView["sel"] = 2, "视图模型的选中行应同步为 2，实际 " LauncherView["sel"])
    Check(LauncherStatusLeftText != lgBefore, "选中行变化后状态栏正文应刷新")
}

; 来源标签：三类索引项的标签各不相同（命令项单独验）
Check(LauncherSourceLabel("app") = "开始菜单", "app 的来源标签应为「开始菜单」")
Check(LauncherSourceLabel("manual") = "手写", "manual 的来源标签应为「手写」")
Check(LauncherSourceLabel("uwp") = "UWP", "uwp 的来源标签应为「UWP」")
Check(LauncherSourceLabel("cmd") = "命令", "cmd 的来源标签应为「命令」")

; ------------------------------------------------------------------
; 命中测试：几何纯函数（点击行即运行就靠它把点映射到行）
; ------------------------------------------------------------------
Step("命中测试断言")
lgLayout := LauncherLayout()
lgHasGroup := (LauncherView["group"] != "")
lgRowTop := LauncherRowY(lgLayout, 2, lgHasGroup)
lgMidX := lgLayout["rowX"] + lgLayout["rowW"] / 2
Check(LauncherRowAtPoint(lgLayout, lgMidX, lgRowTop + lgLayout["rowH"] / 2, lgHasGroup, 3) = 2
    , "第 2 行中线应命中第 2 行")
Check(LauncherRowAtPoint(lgLayout, lgMidX, lgRowTop - 2, lgHasGroup, 3) = 1
    , "第 2 行上方的边界外一点应命中第 1 行")
Check(LauncherRowAtPoint(lgLayout, lgMidX, LauncherListTop(lgLayout, lgHasGroup) - 4, lgHasGroup, 3) = 0
    , "列表上方（分组标题区 / 输入区）不应命中任何行")
Check(LauncherRowAtPoint(lgLayout, 2, lgRowTop + 10, lgHasGroup, 3) = 0
    , "行左外（窗口内边距）不应命中任何行")
Check(LauncherRowAtPoint(lgLayout, lgMidX, LauncherRowY(lgLayout, 4, lgHasGroup) + 10, lgHasGroup, 3) = 0
    , "超出结果条数（第 4 行）不应命中")

; ------------------------------------------------------------------
; 无匹配 → 空状态 + 徽章收起
; ------------------------------------------------------------------
Step("无匹配断言")
LauncherEdit.Value := "zzzzzzzzzz"
LauncherRefresh()
Sleep 100
Check(LauncherResults.Length = 0, "无匹配查询应得空结果")
Check(LauncherView["rows"].Length = 0, "无匹配查询时视图行数应为 0")
Check(IsObject(LauncherView["empty"]) && LauncherView["empty"]["t1"] = LAUNCHER_EMPTY_TEXT
    , "空状态首行应为 [" LAUNCHER_EMPTY_TEXT "]，实际 [" (IsObject(LauncherView["empty"]) ? LauncherView["empty"]["t1"] : "（无）") "]")
Check(LauncherView["badge"] = "", "没有选中项时徽章应收起，实际 [" LauncherView["badge"] "]")
Check(LauncherStatusRightText = LauncherHintText("none")
    , "没有可选项时提示应只剩关闭，实际 [" LauncherStatusRightText "]")

; ------------------------------------------------------------------
; 拼音：中文条目用首字母 / 全拼都能搜到（纯英文条目行为不变）
; ------------------------------------------------------------------
Step("拼音命中断言")
Check(LauncherItems.Length > 0, "索引应已注入合成项")
lgCnItem := 0
for lgItem in LauncherItems
    if (lgItem.name = "微信 测试")
        lgCnItem := lgItem
Check(IsObject(lgCnItem), "应能找到注入的中文条目「微信 测试」")
if IsObject(lgCnItem) {
    Check(lgCnItem.pyFull = "weixinceshi", "中文条目应有全拼 weixinceshi，实际 [" lgCnItem.pyFull "]")
    Check(lgCnItem.pyInitials = "wxcs", "中文条目应有首字母 wxcs，实际 [" lgCnItem.pyInitials "]")
}
; 首字母：wx → 命中「微信 测试」（85 档），不应命中任何英文名
LauncherEdit.Value := "wx"
LauncherRefresh()
Sleep 100
Check(LauncherResults.Length = 1, "查询 [wx] 应只命中 1 条，实际 " LauncherResults.Length)
Check(LauncherResults.Length >= 1 && LauncherResults[1].name = "微信 测试"
    , "首字母 wx 应命中「微信 测试」，实际 " (LauncherResults.Length ? LauncherResults[1].name : "（无结果）"))
Check(LauncherView["rows"].Length = LauncherResults.Length, "拼音命中后视图行数应与结果条数一致")
; 全拼：weixin → 命中同一项（88 档：全拼前缀）
LauncherEdit.Value := "weixin"
LauncherRefresh()
Sleep 100
Check(LauncherResults.Length >= 1 && LauncherResults[1].name = "微信 测试"
    , "全拼 weixin 应命中「微信 测试」，实际 " (LauncherResults.Length ? LauncherResults[1].name : "（无结果）"))
; 拼音不能让纯英文查询多出命中：wechat 谁都不该命中
LauncherEdit.Value := "wechat"
LauncherRefresh()
Sleep 100
Check(LauncherResults.Length = 0, "wechat 不应命中任何条目，实际 " LauncherResults.Length)

; ------------------------------------------------------------------
; 深色分支：ThemeMode 强制 dark 后重开一次，验证调色板与输入框画刷都换到深色板
; （沙箱的系统主题是浅色，不强制就永远测不到深色分支）
; ------------------------------------------------------------------
Step("深色分支断言")
ThemeMode := "dark"
LauncherClose()
Sleep 150
LauncherOpen()
Sleep 250
lgDarkPal := ThemeClipPal()
Check(LauncherPal["surface"] = lgDarkPal["surface"]
    , "深色调色板应为 [" lgDarkPal["surface"] "]，实际 [" LauncherPal["surface"] "]")
Check(LauncherGui.BackColor = lgDarkPal["surface"]
    , "深色窗口底色应为 [" lgDarkPal["surface"] "]，实际 [" LauncherGui.BackColor "]")
Check(LauncherEditBrush != 0, "深色下输入框画刷应已重建（不能沿用浅色画刷）")
Check(LauncherEditBk = LauncherColorRef(lgDarkPal["surface"])
    , "深色下输入框底色应与深色板一致，实际 " LauncherEditBk)
Check(ThemeIsLight() = false, "ThemeMode=dark 时 ThemeIsLight 应为 false")
Check(LauncherCanvasBitmap != 0, "深色重开后画布位图应重新创建")
Check(LauncherCanvasHbm != 0, "深色重开后应已画过一帧")
ThemeMode := "auto"          ; 立刻恢复，后面的断言不依赖主题

; ------------------------------------------------------------------
; 空查询且暂无最近使用 → 引导文案（而不是让用户以为坏了）
; ------------------------------------------------------------------
Step("空查询引导文案断言")
LauncherClose()
Sleep 100
if FileExist(LAUNCHER_USAGE_FILE)
    try FileDelete(LAUNCHER_USAGE_FILE)   ; 清掉使用记录，制造「首次打开」状态
LauncherOpen()
Sleep 250
Check(LauncherView["rows"].Length = 0, "无使用记录时空查询应为空结果")
Check(IsObject(LauncherView["empty"]) && InStr(LauncherView["empty"]["t2"], "输入应用名") = 1
    , "首次打开应给出引导文案，实际 [" (IsObject(LauncherView["empty"]) ? LauncherView["empty"]["t2"] : "（无）") "]")
Check(LauncherView["empty"]["t1"] != LAUNCHER_EMPTY_TEXT
    , "首次打开不应显示「" LAUNCHER_EMPTY_TEXT "」")
; 文案必须真的放得下（自绘也会裁，只是从控件截断变成绘制层省略号）
lgGuideW := TextWidthPx(LauncherView["empty"]["t2"], "empty2")
lgGuideMax := Round((LAUNCHER_W - 40) * A_ScreenDPI / 96)
Check(lgGuideW > 0 && lgGuideW <= lgGuideMax
    , "引导文案应能完整显示（文字 " lgGuideW "px ≤ 可用 " lgGuideMax "px）")

; ------------------------------------------------------------------
; 文件搜索模式：空格进入 / ' 前缀 / 引导文案 / 无结果文案 / Esc 只退出模式
; ------------------------------------------------------------------
Step("文件模式断言")
; 用一份可控索引（不扫真盘）：一个真实 exe（能取到图标）+ 一个不存在的 txt
LauncherFileIndexReset([A_WinDir "\System32\notepad.exe", A_Temp "\_tmp_launcher_gui_file.txt"])
Check(LauncherFileIndexCount() = 2, "注入的文件索引应有 2 项，实际 " LauncherFileIndexCount())

; 空输入按空格 → 进文件模式，且这次空格被吞掉（Edit 仍为空）
lgEditHwnd2 := LauncherEdit.Hwnd
DllCall("PostMessage", "ptr", lgEditHwnd2, "uint", 0x0102, "ptr", 0x20, "ptr", 0)
Sleep 200
Check(LauncherFileActive, "空输入按空格应进入文件模式")
Check(LauncherEdit.Value = "", "这次空格应被吞掉（输入框仍为空），实际 [" LauncherEdit.Value "]")
Check(LauncherView["mode"] = "file", "视图模式应为 file，实际 [" LauncherView["mode"] "]")
Check(LauncherView["rows"].Length = 0, "文件模式空查询不应列出文件，实际 " LauncherView["rows"].Length)
Check(IsObject(LauncherView["empty"]) && LauncherView["empty"]["t2"] = LAUNCHER_FILE_GUIDE_TEXT
    , "空查询应给出文件搜索引导，实际 [" (IsObject(LauncherView["empty"]) ? LauncherView["empty"]["t2"] : "（无）") "]")
Check(LauncherStatusRightText = LAUNCHER_FILE_HINT_TEXT
    , "文件模式提示应为 [" LAUNCHER_FILE_HINT_TEXT "]，实际 [" LauncherStatusRightText "]")
; 引导文案必须真的放得下
lgFileGuideW := TextWidthPx(LAUNCHER_FILE_GUIDE_TEXT, "empty2")
Check(lgFileGuideW > 0 && lgFileGuideW <= Round((LAUNCHER_W - 40) * A_ScreenDPI / 96)
    , "文件引导文案应能完整显示（文字 " lgFileGuideW "px）")

; ' 前缀 + 查询：命中 notepad.exe，行内带二级路径（父目录）
LauncherEdit.Value := "'notepad"
LauncherRefresh()
Sleep 150
Check(LauncherFileActive, "' 前缀应进入文件模式")
Check(LauncherResults.Length >= 1, "「notepad」应命中文件，实际 " LauncherResults.Length)
if (LauncherResults.Length >= 1) {
    lgRows := LauncherView["rows"]
    Check(LauncherResults[1].kind = "file", "文件结果的 kind 应为 file，实际 " LauncherResults[1].kind)
    Check(lgRows[1]["name"] = "notepad.exe"
        , "应命中 notepad.exe，实际 " lgRows[1]["name"])
    Check(lgRows[1]["sub"] != "", "文件结果应带父目录（行内二级路径），实际空")
    Check(LauncherView["badge"] = "文件"
        , "文件模式徽章应为「文件」，实际 [" LauncherView["badge"] "]")
}

; 无结果：文案回到「没有匹配项」
LauncherEdit.Value := "'zzzzzzzzzz"
LauncherRefresh()
Sleep 100
Check(LauncherResults.Length = 0, "无匹配文件查询应得空结果")
Check(IsObject(LauncherView["empty"]) && LauncherView["empty"]["t1"] = LAUNCHER_EMPTY_TEXT
    , "文件模式无结果时应显示 [" LAUNCHER_EMPTY_TEXT "]，实际 [" (IsObject(LauncherView["empty"]) ? LauncherView["empty"]["t1"] : "（无）") "]")

; Esc 只退出文件模式，不关窗（' 前缀被去掉，剩余文本继续当应用查询）
DllCall("PostMessage", "ptr", lgEditHwnd2, "uint", 0x0100, "ptr", 0x1B, "ptr", 0)
Sleep 250
Check(IsObject(LauncherGui) && WinExist("ahk_id " LauncherGui.Hwnd), "文件模式下的 Esc 不应关窗")
Check(!LauncherFileActive, "Esc 后应回到普通搜索")
Check(LauncherEdit.Value = "zzzzzzzzzz", "Esc 应只去掉 ' 前缀（实际 [" LauncherEdit.Value "]）")
; 退出后仍在「无结果的普通搜索」，按设计提示只剩 esc（不再提文件模式）
Check(LauncherView["mode"] = "app", "退出文件模式后视图模式应为 app，实际 [" LauncherView["mode"] "]")
Check(LauncherStatusRightText != LAUNCHER_FILE_HINT_TEXT
    , "退出文件模式后不应再提示文件模式，实际 [" LauncherStatusRightText "]")
Check(LauncherStatusRightText = LauncherHintText("none")
    , "无结果时应只剩关闭提示，实际 [" LauncherStatusRightText "]")

; 再进一次文件模式（空格），输入为空时按 Backspace 也能退出模式
LauncherEdit.Value := ""
LauncherRefresh()
DllCall("PostMessage", "ptr", lgEditHwnd2, "uint", 0x0102, "ptr", 0x20, "ptr", 0)
Sleep 150
Check(LauncherFileActive, "再次按空格应重新进入文件模式")
DllCall("PostMessage", "ptr", lgEditHwnd2, "uint", 0x0100, "ptr", 0x08, "ptr", 0)
Sleep 200
Check(!LauncherFileActive, "空输入再按退格应退出文件模式")
Check(IsObject(LauncherGui) && WinExist("ahk_id " LauncherGui.Hwnd), "退格退出模式不应关窗")

; ------------------------------------------------------------------
; Esc 关窗（排队消息才会走 OnMessage；SendMessage 绕过队列，测不出这条链路）
; ------------------------------------------------------------------
Step("Esc 关窗断言")
lgEditHwnd := LauncherEdit.Hwnd
; 直接 Post 到 Edit 的窗口句柄：OnMessage 监控的是本线程消息队列，
; 而回调里的 hwnd 过滤条件正是 LauncherEdit.Hwnd
DllCall("PostMessage", "ptr", lgEditHwnd, "uint", 0x0100, "ptr", 0x1B, "ptr", 0)
Sleep 300
Check(!IsObject(LauncherGui) || !LauncherGui, "Esc 后浮窗应已关闭")
Check(!WinExist("ahk_id " lgEditHwnd), "Esc 后输入框窗口应已销毁")
Check(LauncherCanvasBitmap = 0, "关窗后画布位图应已释放（否则每次开窗泄漏一张）")

if FileExist(lgResultFile)
    try FileAppend FileRead(lgResultFile), "*"   ; 有重定向时回显明细
FileAppend "DONE failCount=" lgFailCount "`n", lgResultFile
ExitApp lgFailCount ? 1 : 0

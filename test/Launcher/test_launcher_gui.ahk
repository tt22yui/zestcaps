; ==================================================================
; GUI 回归测试：应用启动器浮窗（三步流程版）
; 覆盖（只有真窗口里才看得见 / 只有真实消息链才走得通的部分）：
;   1) 打开后窗口 / 输入框 / 画布 / 位图 / 视图模型都已就绪
;   2) 主题调色板、图标源尺寸、窗口圆角
;   3) 第 1 步解析：空白 / 网址 / 关键词 / ' 文件 / > 命令
;   4) 第 2 步分流：C（应用网格 + 引擎）、B（引擎 + 文件列表）、A（网址直达 + 引擎）
;   5) 第 3 步导航：←→↑↓ 二维移动，跨段时列号夹取
;   6) 命中测试：LauncherFlowHit 把点映射到 (行, 列)
;   7) 最近使用只收应用（文件/命令/网页不进网格）
;   8) 窗口高度随内容变化
;   9) Esc 关窗（走 WM_KEYDOWN → OnMessage，必须是排队消息）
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

AddFakeItem("记事本 Test", A_WinDir "\System32\notepad.exe", "app")
AddFakeItem("手写样例", "https://example.com", "manual")
AddFakeItem("UWP 样例", "Microsoft.WindowsCalculator_8wekyb3d8bbwe!App", "uwp")
AddFakeItem("微信 测试", A_WinDir "\System32\notepad.exe", "app")
; 任务栏固定项：首页「常驻」段只认它
AddFakeItem("常驻应用", A_WinDir "\System32\notepad.exe", "taskbar")

LauncherUsageRecord("记事本 Test")
LauncherUsageRecord("记事本 Test")
LauncherUsageRecord("手写样例")

; 文件索引：10 个含「报告」的假路径 + notepad.exe（不扫真盘）
lgFiles := []
Loop 10
    lgFiles.Push("D:\工作\报告\第" A_Index "份报告.pdf")
lgFiles.Push(A_WinDir "\System32\notepad.exe")

Step("打开窗口")
LauncherOpen()
Sleep 300

Check(IsObject(LauncherGui) && WinExist("ahk_id " LauncherGui.Hwnd), "启动器窗口已打开")
Check(IsObject(LauncherEdit) && IsObject(LauncherCanvas), "输入框与画布控件已创建")
Check(LauncherCanvasBitmap != 0, "画布位图已创建")
Check(LauncherCanvasHbm != 0, "画布已输出过一帧")
Check(LauncherWinH > 0, "窗口高度已按内容算出，实际 " LauncherWinH)
Check(IsObject(LauncherView) && LauncherView.Count > 0, "视图模型已构建")

Step("主题与图标断言")
lgPal := ThemeClipPal()
Check(LauncherPal["surface"] = lgPal["surface"], "调色板应为当前主题")
Check(LauncherGui.BackColor = lgPal["surface"], "窗口底色应与卡片表面一致")
Check(LauncherEditBrush != 0, "输入框底色画刷已创建")
Check(LauncherEditBk = LauncherColorRef(lgPal["surface"]), "输入框底色应与卡片表面一致")

if LauncherIcons {
    lgIconCx := 0
    lgIconCy := 0
    DllCall("ImageList_GetIconSize", "ptr", LauncherIcons, "int*", &lgIconCx, "int*", &lgIconCy, "int")
    ; ImageList 最大只给到系统大图标（32 逻辑 × DPI），网格按 40 逻辑画时是 1.25 倍放大；
    ; 这里钉住「源图必须是大图标那套」，掉回小图标（20 物理）会糊得更明显
    lgNeedCx := Round(32 * A_ScreenDPI / 96)
    Check(lgIconCx >= lgNeedCx, "图标源应是大图标（≥ " lgNeedCx "），实际 " lgIconCx)
    Check(lgIconCx = lgIconCy, "图标应保持正方形")
}

; 圆角：Win10 必须真的裁出区域；Win11 由 DWM 接管
lgRgn := DllCall("gdi32\CreateRectRgn", "int", 0, "int", 0, "int", 1, "int", 1, "ptr")
lgRgnType := DllCall("user32\GetWindowRgn", "ptr", LauncherGui.Hwnd, "ptr", lgRgn, "int")
DllCall("gdi32\DeleteObject", "ptr", lgRgn)
if (A_OSVersion = "WIN_10")
    Check(lgRgnType = 3, "Win10 下窗口应有圆角区域（COMPLEXREGION），实际 " lgRgnType)
else
    Check(lgRgnType = 0 || lgRgnType = 3, "Win11 下圆角由 DWM 接管，区域类型 " lgRgnType)

; ------------------------------------------------------------------
; 空查询 → 最近使用网格（只收应用）
; ------------------------------------------------------------------
Step("首页两段断言")
Sleep 100
Check(LauncherSections.Length = 2, "空查询应有「常驻 + 最近使用」两段，实际 " LauncherSections.Length)
Check(SecType(1) = "grid" && SecTitle(1) = "常驻", "第一段应为「常驻」网格，实际 [" SecTitle(1) "]")
Check(SecItemCount(1) = 1, "常驻应只有任务栏那 1 项，实际 " SecItemCount(1))
Check(SecType(2) = "grid" && SecTitle(2) = "最近使用", "第二段应为「最近使用」，实际 [" SecTitle(2) "]")
Check(SecItemCount(2) = 2, "有使用记录的应只有 2 项（常驻项不重复占位），实际 " SecItemCount(2))
lgAllApp := true
for lgIt in LauncherResults {
    if (lgIt["kind"] != "app" && lgIt["kind"] != "uwp" && lgIt["kind"] != "manual" && lgIt["kind"] != "taskbar")
        lgAllApp := false
}
Check(lgAllApp, "首页里不应出现文件/命令/网页项")
Check(LauncherStatusLeftText != "", "状态栏应显示选中项路径")
Check(LauncherStatusRightText = LauncherHintText("appblank")
    , "空输入提示应带「空格 搜文件」，实际 [" LauncherStatusRightText "]")
Check(InStr(LauncherStatusRightText, "空格") > 0, "空输入提示应露出文件搜索入口")

; ------------------------------------------------------------------
; C 分支：应用有结果 → 网格 + 引擎
; ------------------------------------------------------------------
Step("C 分支断言")
LauncherEdit.Value := "记事"
LauncherRefresh()
Sleep 120
Check(LauncherSections.Length = 2, "C 分支应有两段，实际 " LauncherSections.Length)
Check(SecType(1) = "grid" && SecKind(1) = "app", "第一段应为应用网格")
Check(SecType(2) = "row" && SecKind(2) = "web", "第二段应为引擎卡片")
Check(SecItemCount(1) >= 1, "应用段应有结果")
Check(SecItemCount(2) = 1, "引擎段只显示当前引擎 1 项，实际 " SecItemCount(2))
Check(LauncherSelRow = 0 && LauncherSelCol = 0, "默认应选中第一行第一列")
lgCHeight := LauncherWinH
Check(lgCHeight > 200, "C 分支窗口高度应大于 200，实际 " lgCHeight)

; 引擎项内容：默认 Bing，另一家收在 Alt+2 键帽里，URL 含关键词的百分号编码
lgEngineRow := LauncherRows[LauncherRows.Length]
Check(lgEngineRow["type"] = "row", "最后一行应是引擎行")
Check(lgEngineRow["items"][1]["name"] = "Bing", "默认引擎应为 Bing")
Check(lgEngineRow["items"][1]["alt"] = "Alt+2", "另一家应作为 Alt+2 键帽提示，实际 [" lgEngineRow["items"][1]["alt"] "]")
Check(InStr(lgEngineRow["items"][1]["url"], "bing.com/search?q=") > 0, "Bing URL 应指向搜索接口")
Check(InStr(lgEngineRow["items"][1]["url"], "%E8%AE%B0%E4%BA%8B") > 0
    , "关键词应按 UTF-8 编码进 URL，实际 " lgEngineRow["items"][1]["url"])

; ------------------------------------------------------------------
; 二维导航：↓ 到引擎行、→ 换引擎、↑ 回网格
; ------------------------------------------------------------------
Step("导航断言")
LauncherSelectMove(0, 1)
Check(LauncherSelRow = 1, "↓ 后应到引擎行，实际 " LauncherSelRow)
Check(LauncherSelCol = 0, "↓ 后列应保持 0，实际 " LauncherSelCol)
Check(LauncherStatusRightText = LauncherHintText("web", LauncherCurItem())
    , "选中引擎后提示应切换，实际 [" LauncherStatusRightText "]")
Check(InStr(LauncherStatusRightText, "Alt+2") > 0
    , "引擎提示里应有换引擎键帽 Alt+2，实际 [" LauncherStatusRightText "]")
LauncherSelectMove(1, 0)
Check(LauncherSelCol = 0, "只有一个引擎时 → 应夹在 0 列，实际 " LauncherSelCol)
LauncherSelectMove(0, -1)
Check(LauncherSelRow = 0, "↑ 应回到网格行，实际 " LauncherSelRow)
Check(LauncherSel = 1, "选中项应回到第 1 个扁平项，实际 " LauncherSel)

; 选中必须只落在「一个单元格」上：早先只判行号，一行 6 个图标全高亮，
; ←→ 移动看不出变化（用户以为方向键没有焦点框）
; 「记事」只有 1 个应用（单列），换成能命中 2 项的「样」才有第二列可测
LauncherEdit.Value := "样"
LauncherRefresh()
Sleep 150
Check(SecItemCount(1) = 2, "「样」应命中 2 个应用用于列判定，实际 " SecItemCount(1))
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
; 用「样」同时命中手写样例与 UWP 样例，网格才有第二列可点
LauncherEdit.Value := "样"
LauncherRefresh()
Sleep 120
Check(SecItemCount(1) = 2, "「样」应命中 2 个应用，实际 " SecItemCount(1))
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
; B 分支：应用无结果 → 引擎 + 文件列表（10 条）
; ------------------------------------------------------------------
Step("B 分支断言")
LauncherFileIndexReset(lgFiles)
Check(LauncherFileIndexCount() = 11, "注入的文件索引应有 11 项，实际 " LauncherFileIndexCount())
LauncherEdit.Value := "报告"
LauncherRefresh()
Sleep 150
Check(LauncherSections.Length = 2, "B 分支应有两段，实际 " LauncherSections.Length)
Check(SecType(1) = "row" && SecKind(1) = "web", "第一段应为引擎卡片")
Check(SecType(2) = "list" && SecKind(2) = "file", "第二段应为文件列表")
Check(SecItemCount(2) = 10, "文件段应最多 10 条，实际 " SecItemCount(2))
Check(LauncherSelRow = 0 && LauncherSelCol = 0, "默认应选中第一个引擎")
Check(LauncherWinH > lgCHeight, "B 分支（10 条文件）应比 C 分支更高，实际 " LauncherWinH " vs " lgCHeight)
Check(LauncherStatusRightText = LauncherHintText("web", LauncherCurItem()), "选中引擎时提示应为引擎版")

; 文件行内容：文件名 + 父目录
lgFileRow := LauncherRows[2]
Check(lgFileRow["type"] = "list", "第二行应是文件行")
Check(lgFileRow["items"][1]["kind"] = "file", "文件项 kind 应为 file")
Check(lgFileRow["items"][1]["sub"] != "", "文件项应带父目录副标题")
Check(lgFileRow["items"][1]["tag"] = "PDF", "PDF 文件类型标签应为 PDF，实际 " lgFileRow["items"][1]["tag"])

; 下移到文件段后提示切换为文件版
LauncherSelectMove(0, 1)
Check(LauncherSelRow = 1, "↓ 后应到第一行文件，实际 " LauncherSelRow)
Check(LauncherStatusRightText = LauncherHintText("file")
    , "选中文件后提示应为文件版，实际 [" LauncherStatusRightText "]")
Check(InStr(LauncherStatusLeftText, "第1份报告.pdf") > 0, "状态栏应显示文件路径")

; ------------------------------------------------------------------
; A 分支：网址直达
; ------------------------------------------------------------------
Step("A 分支断言")
LauncherEdit.Value := "github.com/zestcaps"
LauncherRefresh()
Sleep 120
Check(LauncherSections.Length = 2, "A 分支应有两段，实际 " LauncherSections.Length)
Check(SecKind(1) = "url", "第一段应为网页直达，实际 [" SecKind(1) "]")
Check(SecType(2) = "row", "第二段应为引擎卡片")
lgUrlItem := LauncherRows[1]["items"][1]
Check(lgUrlItem["kind"] = "url", "直达项 kind 应为 url")
Check(lgUrlItem["url"] = "https://github.com/zestcaps"
    , "裸域名应补 https，实际 " lgUrlItem["url"])
Check(lgUrlItem["name"] = "github.com", "直达卡片标题应为主机名，实际 " lgUrlItem["name"])
Check(LauncherStatusRightText = LauncherHintText("url")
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

; ------------------------------------------------------------------
; 深色分支
; ------------------------------------------------------------------
Step("深色分支断言")
ThemeMode := "dark"
LauncherClose()
Sleep 150
LauncherOpen()
Sleep 250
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
Check(SecTitle(1) = "常驻" && SecItemCount(1) = 1, "常驻段应仍在（任务栏固定项不依赖使用记录）")
Check(SecItemCount(2) = 0, "无使用记录时最近使用应为空")
Check(LauncherSections[2]["rows"].Length >= 1, "空段应有一行占位")
lgEmptyRow := LauncherSections[2]["rows"][1]
Check(IsObject(lgEmptyRow["empty"]), "空段的那一行应带 empty 文案")
Check(InStr(lgEmptyRow["empty"]["t2"], "输入应用名") = 1, "空状态应给出引导文案")
lgGuideW := TextWidthPx(lgEmptyRow["empty"]["t2"], "empty2")
Check(lgGuideW > 0 && lgGuideW <= Round((LAUNCHER_W - 40) * A_ScreenDPI / 96)
    , "引导文案应能完整显示（" lgGuideW "px）")

; 一条结果都没有时（新装机器、任务栏也没钉东西）：空格入口同样要露出来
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

if FileExist(lgResultFile)
    try FileAppend FileRead(lgResultFile), "*"
FileAppend "DONE failCount=" lgFailCount "`n", lgResultFile
ExitApp lgFailCount ? 1 : 0

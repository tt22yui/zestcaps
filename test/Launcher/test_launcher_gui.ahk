; ==================================================================
; GUI 回归测试：应用启动器浮窗
; 覆盖（都是「只有真窗口里才看得见」的行为）：
;   1) 打开后输入框 / 列表 / 状态行控件均已建好，且列表行数 == 结果条数
;   2) 图标列表真的绑到了 ListView（LVM_GETIMAGELIST），并确实取到了图标
;   3) 深/浅主题下列表底色（LVM_GETBKCOLOR）与调色板一致，输入框画刷已创建
;   4) 底部状态行：左侧「来源 · 路径」随选中项变化、超宽按像素截断；右侧固定提示
;   5) 无匹配时左侧显示「没有匹配项」
;   6) Esc 能关窗（走 WM_KEYDOWN → OnMessage，必须是排队消息，故用 PostMessage）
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

; 读 ListView 的某个颜色（0x1000 = LVM_GETBKCOLOR）
ListViewColor(hwnd, message) {
    return DllCall("SendMessage", "ptr", hwnd, "uint", message, "ptr", 0, "ptr", 0, "ptr")
}

; 读 ListView 当前绑定的图像列表句柄（0x1002 = LVM_GETIMAGELIST，wParam 1 = LVSIL_SMALL）
ListViewImageList(hwnd) {
    return DllCall("SendMessage", "ptr", hwnd, "uint", 0x1002, "ptr", 1, "ptr", 0, "ptr")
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
Check(IsObject(LauncherEdit) && IsObject(LauncherList), "输入框与结果列表已创建")
Check(IsObject(LauncherStatusLeft) && IsObject(LauncherStatusRight), "底部状态行（左右两段）已创建")
Check(LauncherStatusRight.Text = LAUNCHER_HINT_TEXT
    , "右侧固定提示应为 [" LAUNCHER_HINT_TEXT "]，实际 [" LauncherStatusRight.Text "]")

Step("主题与图标断言")
; 主题：窗口底色 + 列表底色都要跟调色板一致（浅色下也不许出现深色窗口配白底列表）
lgPal := ThemeClipPal()
Check(LauncherGui.BackColor = lgPal["bg"]
    , "窗口底色应为主题色 [" lgPal["bg"] "]，实际 [" LauncherGui.BackColor "]")
lgExpectListBk := LauncherColorRef(lgPal["surface"])
lgActualListBk := ListViewColor(LauncherList.Hwnd, 0x1000)
Check(lgActualListBk = lgExpectListBk
    , "列表底色应为 " lgExpectListBk "（" lgPal["surface"] "），实际 " lgActualListBk)
Check(LauncherEditBrush != 0, "输入框底色画刷已创建（WM_CTLCOLOREDIT 才有刷子可返回）")

; 图标列表：IL_Create 成功时必须已绑到 ListView
lgBoundIl := ListViewImageList(LauncherList.Hwnd)
Check(LauncherIcons ? (lgBoundIl = LauncherIcons) : (lgBoundIl = 0)
    , "ListView 已绑定图标列表（LauncherIcons=" LauncherIcons "，绑定=" lgBoundIl "）")

; 图标尺寸：必须是「小图标」那套（Round(16 × DPI/96)），不能变成大图标
; 回归：IL_Create 传第三个参数会让整张列表变成大图标（实测 125% DPI 下 40×40），
;       而列表是按 LVSIL_SMALL 绑的，40×40 会撑破 24px 行高被裁掉
if LauncherIcons {
    lgIconCx := 0
    lgIconCy := 0
    lgSizeOk := DllCall("ImageList_GetIconSize", "ptr", LauncherIcons, "int*", &lgIconCx, "int*", &lgIconCy, "int")
    lgExpectCx := Round(LAUNCHER_ICON_SIZE * A_ScreenDPI / 96)
    Check(lgSizeOk, "ImageList_GetIconSize 调用成功")
    Check(lgIconCx = lgExpectCx
        , "图标应为小图标尺寸 " lgExpectCx "（16 × " A_ScreenDPI "/96），实际 " lgIconCx "（cy=" lgIconCy "）")
    Check(lgIconCx = lgIconCy, "图标应保持正方形，实际 " lgIconCx "×" lgIconCy)
}

; ------------------------------------------------------------------
; 空查询 = 最近使用：只列有记录的项，按加权分降序
; ------------------------------------------------------------------
Step("最近使用断言")
Sleep 100
Check(LauncherResults.Length = 2, "空查询应只列 2 个有记录的应用，实际 " LauncherResults.Length)
if (LauncherResults.Length >= 1)
    Check(LauncherResults[1].name = "记事本 Test"
        , "用得更多的应排第一，实际 " LauncherResults[1].name)
if (LauncherResults.Length >= 2)
    Check(LauncherResults[2].name = "手写样例", "第二项应为手写样例，实际 " LauncherResults[2].name)
; 空查询下状态行同样要跟着选中项刷新（来源标签为 app）
Check(InStr(LauncherStatusLeft.Text, "开始菜单 · ") = 1
    , "空查询时左侧应显示「开始菜单 · 路径」，实际 [" LauncherStatusLeft.Text "]")

; ------------------------------------------------------------------
; 输入查询：结果行数 / 图标 / 状态行
; ------------------------------------------------------------------
Step("输入查询断言")
lgSample := "记事"
; 程序设值不触发 Edit 的 Change 事件，必须显式调刷新函数（见 lessons-learned）
LauncherEdit.Value := lgSample
LauncherRefresh()
Sleep 150

Check(LauncherResults.Length > 0, "查询 [" lgSample "] 应有匹配结果")
Check(LauncherList.GetCount() = LauncherResults.Length
    , "列表行数应等于结果条数（行 " LauncherList.GetCount() " / 结果 " LauncherResults.Length "）")
Check(LauncherSel = 1, "刷新后应默认选中第 1 行，实际 " LauncherSel)

; 图标：解析过的项都应进缓存，且至少一项真的拿到了图标（记事本 exe）
lgIconTotal := LauncherIconCache.Count
lgIconHits := 0
for lgIconKey, lgIconVal in LauncherIconCache {
    if (lgIconVal > 0)
        lgIconHits++
}
Check(lgIconTotal > 0, "应至少尝试解析过一项图标（缓存 " lgIconTotal " 条）")
Check(lgIconHits > 0, "应至少取到 1 个图标（成功 " lgIconHits " / 尝试 " lgIconTotal "）")

; 状态行左侧：来源标签 + 路径（路径可能被截断，截断时后半段应是省略号）
lgFirst := LauncherResults[1]
lgExpectLabel := LauncherSourceLabel(lgFirst.kind)
Check(InStr(LauncherStatusLeft.Text, lgExpectLabel " · ") = 1
    , "左侧应以「" lgExpectLabel " · 」开头，实际 [" LauncherStatusLeft.Text "]")
lgBody := SubStr(LauncherStatusLeft.Text, StrLen(lgExpectLabel) + 4)
lgBodyOk := (lgBody = lgFirst.path)
if (!lgBodyOk && SubStr(lgBody, -1) = "…")
    lgBodyOk := (SubStr(lgFirst.path, 1, StrLen(lgBody) - 1) = SubStr(lgBody, 1, -1))
Check(lgBodyOk, "左侧正文应是完整路径或它的截断，实际 [" lgBody "] vs [" lgFirst.path "]")

; 选中第 2 行 → 左侧文本随之变化（若只有 1 条则跳过，不计失败）
if (LauncherResults.Length >= 2) {
    lgBefore := LauncherStatusLeft.Text
    LauncherSelect(1)
    Sleep 100
    Check(LauncherSel = 2, "↓ 后选中行应为 2，实际 " LauncherSel)
    Check(LauncherStatusLeft.Text != lgBefore, "选中行变化后左侧状态行应刷新")
}

; 来源标签：三类索引项的标签各不相同（命令项单独验）
Check(LauncherSourceLabel("app") = "开始菜单", "app 的来源标签应为「开始菜单」")
Check(LauncherSourceLabel("manual") = "手写", "manual 的来源标签应为「手写」")
Check(LauncherSourceLabel("uwp") = "UWP", "uwp 的来源标签应为「UWP」")
Check(LauncherSourceLabel("cmd") = "命令", "cmd 的来源标签应为「命令」")

; ------------------------------------------------------------------
; 按像素截断：长文本必须被截到给定宽度以内且以省略号结尾
; ------------------------------------------------------------------
Step("像素截断断言")
lgLongPath := "C:\Program Files\Some Very Long Vendor Name\Another Very Long Sub Folder\app.exe"
lgTruncated := LauncherTruncateToPx(lgLongPath, LauncherStatusLeft.Hwnd, 120)
Check(lgTruncated != lgLongPath, "超宽文本应被截断")
Check(SubStr(lgTruncated, -1) = "…", "截断结果应以省略号结尾，实际 [" lgTruncated "]")
lgWidth := LauncherTextWidthPx(lgTruncated, LauncherStatusLeft.Hwnd)
Check(lgWidth <= 120, "截断后宽度应 ≤ 120px，实际 " lgWidth)
Check(LauncherTruncateToPx("短", LauncherStatusLeft.Hwnd, 400) = "短", "不超宽时不应截断")

; ------------------------------------------------------------------
; 无匹配 → 左侧「没有匹配项」
; ------------------------------------------------------------------
Step("无匹配断言")
LauncherEdit.Value := "zzzzzzzzzz"
LauncherRefresh()
Sleep 100
Check(LauncherResults.Length = 0, "无匹配查询应得空结果")
Check(LauncherList.GetCount() = 0, "无匹配查询下列表应为空")
Check(LauncherStatusLeft.Text = LAUNCHER_EMPTY_TEXT
    , "无匹配时左侧应显示 [" LAUNCHER_EMPTY_TEXT "]，实际 [" LauncherStatusLeft.Text "]")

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
Check(LauncherList.GetCount() = LauncherResults.Length, "拼音命中后列表行数应与结果条数一致")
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
; 深色分支：ThemeMode 强制 dark 后重开一次，验证窗口/列表/输入框都换到深色板
; （沙箱的系统主题是浅色，不强制就永远测不到深色分支）
; ------------------------------------------------------------------
Step("深色分支断言")
ThemeMode := "dark"
LauncherClose()
Sleep 150
LauncherOpen()
Sleep 250
lgDarkPal := ThemeClipPal()
Check(LauncherGui.BackColor = lgDarkPal["bg"]
    , "深色窗口底色应为 [" lgDarkPal["bg"] "]，实际 [" LauncherGui.BackColor "]")
lgDarkListBk := ListViewColor(LauncherList.Hwnd, 0x1000)
lgDarkExpectBk := LauncherColorRef(lgDarkPal["surface"])
Check(lgDarkListBk = lgDarkExpectBk
    , "深色列表底色应为 " lgDarkExpectBk "（" lgDarkPal["surface"] "），实际 " lgDarkListBk)
Check(LauncherEditBrush != 0, "深色下输入框画刷应已重建（不能沿用浅色画刷）")
Check(LauncherEditBk = LauncherColorRef(lgDarkPal["surface"])
    , "深色下输入框底色应与深色板一致，实际 " LauncherEditBk)
Check(ThemeIsLight() = false, "ThemeMode=dark 时 ThemeIsLight 应为 false")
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
Check(LauncherResults.Length = 0, "无使用记录时空查询应为空结果")
Check(LauncherStatusLeft.Text = LAUNCHER_IDLE_TEXT
    , "空查询无记录时左侧应显示 [" LAUNCHER_IDLE_TEXT "]，实际 [" LauncherStatusLeft.Text "]")
Check(LauncherStatusLeft.Text != LAUNCHER_EMPTY_TEXT
    , "空查询无记录时不应显示「" LAUNCHER_EMPTY_TEXT "」")
; 文案必须真的放得下（静态控件放不下就是静默截断，代码和日志都看不出来）
lgStatusRect := Buffer(16, 0)
DllCall("GetWindowRect", "ptr", LauncherStatusLeft.Hwnd, "ptr", lgStatusRect)
lgStatusCtrlW := NumGet(lgStatusRect, 8, "int") - NumGet(lgStatusRect, 0, "int")
lgIdleTextW := LauncherTextWidthPx(LAUNCHER_IDLE_TEXT, LauncherStatusLeft.Hwnd)
Check(lgIdleTextW <= lgStatusCtrlW
    , "引导文案应能完整显示（文字 " lgIdleTextW "px ≤ 控件 " lgStatusCtrlW "px）")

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
Check(LauncherResults.Length = 0, "文件模式空查询不应列出文件，实际 " LauncherResults.Length)
Check(LauncherStatusLeft.Text = LAUNCHER_FILE_GUIDE_TEXT
    , "空查询左侧应显示 [" LAUNCHER_FILE_GUIDE_TEXT "]，实际 [" LauncherStatusLeft.Text "]")
Check(LauncherStatusRight.Text = LAUNCHER_FILE_HINT_TEXT
    , "文件模式右侧提示应为 [" LAUNCHER_FILE_HINT_TEXT "]，实际 [" LauncherStatusRight.Text "]")
; 两句长文案都必须真的放得下（放不下就是静默截断，代码与日志都看不出来）
lgLeftRect := Buffer(16, 0)
DllCall("GetWindowRect", "ptr", LauncherStatusLeft.Hwnd, "ptr", lgLeftRect)
lgLeftCtrlW := NumGet(lgLeftRect, 8, "int") - NumGet(lgLeftRect, 0, "int")
lgGuideW := LauncherTextWidthPx(LAUNCHER_FILE_GUIDE_TEXT, LauncherStatusLeft.Hwnd)
Check(lgGuideW <= lgLeftCtrlW
    , "文件引导文案应能完整显示（文字 " lgGuideW "px ≤ 控件 " lgLeftCtrlW "px）")
lgRightRect := Buffer(16, 0)
DllCall("GetWindowRect", "ptr", LauncherStatusRight.Hwnd, "ptr", lgRightRect)
lgRightCtrlW := NumGet(lgRightRect, 8, "int") - NumGet(lgRightRect, 0, "int")
lgFileHintW := LauncherTextWidthPx(LAUNCHER_FILE_HINT_TEXT, LauncherStatusRight.Hwnd)
Check(lgFileHintW <= lgRightCtrlW
    , "文件模式提示应能完整显示（文字 " lgFileHintW "px ≤ 控件 " lgRightCtrlW "px）")

; ' 前缀 + 查询：命中 notepad.exe，列表两列（名称 / 父目录）
LauncherEdit.Value := "'notepad"
LauncherRefresh()
Sleep 150
Check(LauncherFileActive, "' 前缀应进入文件模式")
Check(LauncherResults.Length >= 1, "「notepad」应命中文件，实际 " LauncherResults.Length)
if (LauncherResults.Length >= 1) {
    Check(LauncherResults[1].kind = "file", "文件结果的 kind 应为 file，实际 " LauncherResults[1].kind)
    Check(LauncherResults[1].name = "notepad.exe"
        , "应命中 notepad.exe，实际 " LauncherResults[1].name)
    Check(LauncherList.GetCount() = LauncherResults.Length, "列表行数应等于文件结果条数")
    Check(InStr(LauncherStatusLeft.Text, "文件 · ") = 1
        , "文件模式左侧应以「文件 · 」开头，实际 [" LauncherStatusLeft.Text "]")
    Check(LauncherList.GetText(1, 2) != "", "文件结果第二列应显示父目录")
}

; 无结果：文案回到「没有匹配项」
LauncherEdit.Value := "'zzzzzzzzzz"
LauncherRefresh()
Sleep 100
Check(LauncherResults.Length = 0, "无匹配文件查询应得空结果")
Check(LauncherStatusLeft.Text = LAUNCHER_EMPTY_TEXT
    , "文件模式无结果时应显示 [" LAUNCHER_EMPTY_TEXT "]，实际 [" LauncherStatusLeft.Text "]")

; Esc 只退出文件模式，不关窗（' 前缀被去掉，剩余文本继续当应用查询）
DllCall("PostMessage", "ptr", lgEditHwnd2, "uint", 0x0100, "ptr", 0x1B, "ptr", 0)
Sleep 250
Check(IsObject(LauncherGui) && WinExist("ahk_id " LauncherGui.Hwnd), "文件模式下的 Esc 不应关窗")
Check(!LauncherFileActive, "Esc 后应回到普通搜索")
Check(LauncherEdit.Value = "zzzzzzzzzz", "Esc 应只去掉 ' 前缀（实际 [" LauncherEdit.Value "]）")
Check(LauncherStatusRight.Text = LAUNCHER_HINT_TEXT
    , "退出文件模式后右侧提示应恢复 [" LAUNCHER_HINT_TEXT "]")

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

if FileExist(lgResultFile)
    try FileAppend FileRead(lgResultFile), "*"   ; 有重定向时回显明细
FileAppend "DONE failCount=" lgFailCount "`n", lgResultFile
ExitApp lgFailCount ? 1 : 0

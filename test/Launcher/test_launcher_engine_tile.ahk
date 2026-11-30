; ==================================================================
; GUI 回归测试：引擎磁贴（2026-11「网页搜索」从宽卡片改成 app 同款网格磁贴）
;   本文件与 test_launcher_gui.ahk 的分工：那边验整套交互流程，这边只钉**本次改动**的
;   四条要害，且都走「产品真的会走的那条路」，不复用工程师写的断言：
;     a) 右键可达性：合成 WM_RBUTTONUP 的 lParam → LauncherMouseHit（与 LauncherOnMouseRightUp
;        完全同一个入口）→ 选中态 → LauncherCurItem()。旧实现走 "row" 分支要读 view 段上
;        不存在的 sec["padW"]，在这里必抛 "Item has no value"（用户报「引擎右键没反应」的根因）。
;        两个引擎磁贴在末尾并排，故**两格各点一次**都要命中 engine 项。
;        同时钉「引擎不该支持用管理员打开」（LauncherCanRunAsAdmin=false）。
;     b) 图标降级 → 生效 → 再降级：<LAUNCHER_WEBICON_DIR>\bing.ico 在/不在两种状态下
;        LauncherIconBitmap 必须分别是 非0 / 0，且窗口重绘不崩（负缓存必须靠 CacheRelease 清）。
;     c) C 分支几何：1 行 = 250（被 minH 夹）、2 行 = 344；注入 LauncherMaxHOverride=331
;        （模拟 1366×768@150%）后**两个**引擎磁贴**都还在**（末两格 type=engine），
;        这正是合并的理由。
;     d) 回归面：首页「常用」不含引擎、B / A 分支段结构与 kind 不变、文件模式不受影响。
; 带看门狗（15 秒强制关窗退出），结果写入 %TEMP%\_tmp_launcher_engine_tile.txt
; ⚠️ 本用例会创建可见窗口，只能在 Windows 沙箱里跑（test\sandbox\run_tests_in_sandbox.ps1）
; 命名约定：本文件顶层的变量都是脚本级全局（与 src 下所有模块同处一个作用域），
; 统一加 et 前缀，避免 #Warn All 的 LocalSameAsGlobal 告警。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

etResultFile := A_Temp "\_tmp_launcher_engine_tile.txt"
if FileExist(etResultFile)
    try FileDelete(etResultFile)

#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Launcher\Launcher.ahk"

; ---- 测试隔离：不碰用户真实数据，也不在测试期拉 PowerShell / 联网 ----
LAUNCHER_USAGE_FILE := A_Temp "\_tmp_launcher_usage_tile.ini"
LAUNCHER_UWP_CACHE := A_Temp "\_tmp_launcher_uwp_tile.txt"
LauncherUwpAutoRefresh := false
LAUNCHER_FILE_CACHE := A_Temp "\_tmp_launcher_files_tile.txt"
LauncherFileAutoStart := false
LauncherIndexAutoRefresh := false
LauncherEverythingEnabled := false
LAUNCHER_WEBICON_DIR := A_Temp "\_tmp_launcher_icons_tile"   ; 引擎图标的隔离缓存目录
LauncherWebIconAutoRefresh := false                         ; 绝不联网、绝不拉 PowerShell
FileSearchEnabled := true                                   ; B 分支要不要出文件段由它决定
if FileExist(LAUNCHER_USAGE_FILE)
    try FileDelete(LAUNCHER_USAGE_FILE)
LAUNCHER_PREFS_FILE := A_Temp "\_tmp_launcher_prefs_tile.ini"
if FileExist(LAUNCHER_PREFS_FILE)
    try FileDelete(LAUNCHER_PREFS_FILE)

; ⚠️ 变量名不能与函数同名（AHK 里函数与变量共用一个命名空间，EtStep 这种同名会被判
;    「This Func cannot be used as an output variable」），故当前步骤变量叫 etCurStep。
etCurStep := "start"
EtStep(name) {
    global etCurStep, etResultFile
    etCurStep := name
    try FileAppend "STEP " name "`n", etResultFile
}

EtFail(Thrown, Mode) {
    global etResultFile, etCurStep
    etMsg := Thrown is Error ? Thrown.Message " | what=" Thrown.What " | file=" Thrown.File
        . " | line=" Thrown.Line : String(Thrown)
    try FileAppend "FAIL: 未捕获异常[" Mode "] 在步骤 " etCurStep "：" etMsg "`n", etResultFile
    try FileAppend "FAIL: 未捕获异常[" Mode "] 在步骤 " etCurStep "：" etMsg "`n", "*"
    ExitApp 1
}
OnError(EtFail)

SetTimer(EtWatchdog, -15000)
EtWatchdog() {
    global etResultFile, LauncherGui
    try {
        if IsObject(LauncherGui) && LauncherGui
            LauncherClose()
        FileAppend "TIMEOUT 看门狗触发`n", etResultFile
        try FileAppend "TIMEOUT 看门狗触发`n", "*"
    }
    ExitApp 1
}

etFailCount := 0
EtCheck(cond, label) {
    global etFailCount, etResultFile
    if cond
        FileAppend "PASS " label "`n", etResultFile
    else {
        FileAppend "FAIL " label "`n", etResultFile
        etFailCount++
    }
}

; 当前视图里第 si 段的类型 / kind / 项数
EtSecType(si) {
    global LauncherSections
    return (si >= 1 && si <= LauncherSections.Length) ? LauncherSections[si]["type"] : ""
}
EtSecKind(si) {
    global LauncherSections
    return (si >= 1 && si <= LauncherSections.Length) ? LauncherSections[si]["kind"] : ""
}
EtSecItemCount(si) {
    global LauncherSections
    if (si < 1 || si > LauncherSections.Length)
        return 0
    n := 0
    for row in LauncherSections[si]["rows"]
        n += row["items"].Length
    return n
}
; 全视图里有没有某个展示类别的项（回归面用：「不该出现引擎」）
EtViewHasType(itype) {
    global LauncherSections
    for sec in LauncherSections
        for row in sec["rows"]
            for item in row["items"]
                if (LauncherItemType(item) = itype)
                    return true
    return false
}

; 把可用高度上限钉成固定值（10000 = 等于不夹），让几何断言不依赖沙箱分辨率
EtPinMaxH(h := 10000) {
    global LauncherMaxH
    LauncherMaxH := h
    LauncherRefresh()
    Sleep 60
}

EtQuery(text, wait := 120) {
    global LauncherEdit
    LauncherEdit.Value := text
    LauncherRefresh()
    Sleep wait
}

; 合成鼠标消息的 lParam：逻辑坐标 → 物理像素（启动器窗口是物理像素，消息里也是物理像素）
;   lParam 低 16 位 = x、高 16 位 = y；两者都必须按 0xFFFF 掩掉再拼。
EtMouseLParam(logicalX, logicalY) {
    global LauncherScale
    px := Round(logicalX * LauncherScale)
    py := Round(logicalY * LauncherScale)
    return ((py & 0xFFFF) << 16) | (px & 0xFFFF)
}

; ------------------------------------------------------------------
; 预置可控数据：**开窗前**注入假应用 → LauncherOpen 看到 LauncherItems 非空就不再建真索引，
; 于是查询结果只可能来自这些夹具，断言不随沙箱里装了什么软件而变。
; ------------------------------------------------------------------
EtAddFakeItem(name) {
    global LauncherItems
    fake := {name: name, path: A_WinDir "\System32\notepad.exe", kind: "app"}
    fake.key := StrLower(name)
    fake.initials := LauncherInitials(name)
    LauncherApplyPinyin(fake)
    LauncherItems.Push(fake)
}
Loop 8
    EtAddFakeItem(Format("磁贴样例{:02d}", A_Index))

EtStep("打开窗口")
LauncherOpen()
Sleep 300                 ; 等淡入结束（分层窗口移除后才量与画相关的量）
EtPinMaxH()
EtCheck(IsObject(LauncherGui) && WinExist("ahk_id " LauncherGui.Hwnd), "启动器窗口已打开")

; ==================================================================
; c) C 分支几何：1 行 250 / 2 行 344，注入 331 后两个引擎都还在
; ==================================================================
EtStep("C 分支几何")
EtQuery("磁贴样例01")
EtCheck(LauncherSections.Length = 1
    , "C 分支只应有 1 段（引擎并入应用段），实际 " LauncherSections.Length)
EtCheck(EtSecType(1) = "grid" && EtSecKind(1) = "app"
    , "唯一一段应是 grid/app，实际 [" EtSecType(1) "/" EtSecKind(1) "]")
EtCheck(EtSecItemCount(1) = 3, "1 个应用 + 2 个引擎应共 3 项，实际 " EtSecItemCount(1))
EtCheck(LauncherSections[1]["rows"].Length = 1
    , "3 项应排成 1 行，实际 " LauncherSections[1]["rows"].Length " 行")
EtCheck(LauncherWinH = LAUNCHER_MIN_H
    , "1 行内容 240 应被 minH 夹到 " LAUNCHER_MIN_H "，实际 " LauncherWinH)
; 末两格是并排的两个引擎：末格 = 第二个引擎（Google），倒数第 2 格 = 默认引擎（Bing）
EtCheck(LauncherItemType(LauncherResults[LauncherResults.Length]) = "engine"
    , "末格应是引擎磁贴（第二个引擎），实际 ["
    . LauncherItemType(LauncherResults[LauncherResults.Length]) "]")
EtCheck(LauncherItemType(LauncherResults[LauncherResults.Length - 1]) = "engine"
    , "倒数第 2 格应是引擎磁贴（默认引擎），实际 ["
    . LauncherItemType(LauncherResults[LauncherResults.Length - 1]) "]")
EtCheck(LauncherItemType(LauncherResults[1]) != "engine"
    , "第 1 格不许是引擎（默认回车必须是打开应用），实际 ["
    . LauncherItemType(LauncherResults[1]) "]")

; 8 个应用 + 2 个引擎 = 10 项 → 两行（6 + 4）；不限高时内容高 = 344
EtQuery("磁贴样例")
EtCheck(EtSecItemCount(1) = 10, "8 个应用 + 2 个引擎应共 10 项，实际 " EtSecItemCount(1))
EtCheck(LauncherSections[1]["rows"].Length = 2
    , "10 项应排成 2 行，实际 " LauncherSections[1]["rows"].Length " 行")
EtCheck(LauncherWinH = 344, "两行网格高度应为 344，实际 " LauncherWinH)

; 1366×768@150%：可用高度只有 331 < 344 → 必须收成 1 行，但**两个引擎都不许被牺牲**
EtStep("注入 331 高度的 C 分支")
LauncherMaxHOverride := 331
etPlX := 0
etPlY := 0
LauncherPlace(&etPlX, &etPlY)
EtCheck(LauncherMaxH = 331, "高度上限开关应生效（期望 331），实际 " LauncherMaxH)
LauncherRefresh()
Sleep 150
EtCheck(LauncherSections.Length = 1, "收行后仍应是 1 段（整段不许消失），实际 " LauncherSections.Length)
EtCheck(LauncherSections[1]["rows"].Length = 1
    , "331 下 2 行装不下 → 应收成 1 行，实际 " LauncherSections[1]["rows"].Length " 行")
EtCheck(LauncherResults.Length = 6
    , "收成 1 行应是 4 应用 + 2 引擎共 6 项，实际 " LauncherResults.Length)
EtCheck(LauncherItemType(LauncherResults[LauncherResults.Length]) = "engine"
    , "收行后第二个引擎必须还在（宁可少两个应用），实际末项 ["
    . LauncherItemType(LauncherResults[LauncherResults.Length]) "]")
EtCheck(LauncherItemType(LauncherResults[LauncherResults.Length - 1]) = "engine"
    , "收行后默认引擎也必须还在，实际倒数第 2 项 ["
    . LauncherItemType(LauncherResults[LauncherResults.Length - 1]) "]")
EtCheck(LauncherWinH = LAUNCHER_MIN_H, "1 行窗口高应落到 " LAUNCHER_MIN_H "，实际 " LauncherWinH)
LauncherMaxHOverride := 0
EtPinMaxH()

; ==================================================================
; a) 右键可达性：合成 WM_RBUTTONUP 的 lParam 走 LauncherMouseHit
;    （LauncherOnMouseRightUp 前半段与这里逐行一致：命中 → 选中态 → LauncherCurItem）
;    两个引擎磁贴在末尾并排 → 第 count-2 格与第 count-1 格各点一次，都必须落到 engine 项。
; ==================================================================
EtStep("引擎磁贴右键可达性")
EtQuery("磁贴样例01")
etGeo := LauncherSections[1]["rows"][1]
etLayout := LauncherLayout()
etCount := EtSecItemCount(1)
EtCheck(etCount = 3, "「磁贴样例01」应是 1 应用 + 2 引擎共 3 项，实际 " etCount)
etCols := [etCount - 2, etCount - 1]                    ; 两个引擎磁贴所在的列（并排）
for etIdx, etCol in etCols {
    etLogX := etLayout["padX"] + etLayout["cellW"] * etCol + 10
    etLogY := etGeo["y"] + 10
    etHitErr := ""
    etHit := 0
    try
        LauncherMouseHit(EtMouseLParam(etLogX, etLogY), &etHit)
    catch as etErr
        etHitErr := etErr.Message
    EtCheck(etHitErr = "", "在第 " etCol " 列（引擎格）上做命中测试不应抛异常（旧 row 分支在此抛"
        . " Item has no value），实际 [" etHitErr "]")
    EtCheck(IsObject(etHit) && etHit["gi"] = etGeo["gi"] && etHit["c"] = etCol
        , "点第 " etCol " 列应命中该格（gi=" etGeo["gi"] "），实际 "
        . (IsObject(etHit) ? etHit["gi"] "," etHit["c"] : "<未命中>"))
    ; 复刻右键处理器的「把选中态落到命中项」这两步，然后取当前项——菜单拿的就是它
    LauncherSelRow := IsObject(etHit) ? etHit["gi"] : -1
    LauncherSelCol := IsObject(etHit) ? etHit["c"] : -1
    etItem := LauncherCurItem()
    EtCheck(IsObject(etItem), "右键第 " etCol " 列后 LauncherCurItem() 应取到项（取不到 = 菜单根本弹不出来）")
    EtCheck(IsObject(etItem) && LauncherItemType(etItem) = "engine"
        , "第 " etCol " 列取到的项应是引擎（右键第一项文案才会是「搜索」），实际 type=["
        . (IsObject(etItem) ? LauncherItemType(etItem) : "<无>") "]")
    EtCheck(IsObject(etItem) && etItem["kind"] = "web"
        , "引擎项 kind 应保持 web（启动通道不变），实际 [" (IsObject(etItem) ? etItem["kind"] : "") "]")
    ; 第 1 个引擎格是默认引擎（Bing），第 2 个是另一家（Google）
    etIconName := (etIdx = 1) ? "bing.ico" : "google.ico"
    EtCheck(IsObject(etItem) && etItem["path"] = LAUNCHER_WEBICON_DIR "\" etIconName
        , "第 " etCol " 列引擎项 path 应指向隔离缓存里的 " etIconName "，实际 ["
        . (IsObject(etItem) ? etItem["path"] : "") "]")
    EtCheck(!LauncherCanRunAsAdmin(etItem), "引擎项不应支持「用管理员打开」")
}

; 悬停走的是同一条命中链路（旧实现在这里同样抛错）：直接调真实的消息处理器
etCol := etCount - 1                                    ; 悬停最后一格（第二个引擎）
etLogX := etLayout["padX"] + etLayout["cellW"] * etCol + 10
etLogY := etGeo["y"] + 10
etHoverErr := ""
try
    LauncherOnMouseMove(0, EtMouseLParam(etLogX, etLogY), 0x0200, LauncherGui.Hwnd)
catch as etErr2
    etHoverErr := etErr2.Message
EtCheck(etHoverErr = "", "悬停到引擎磁贴不应抛异常，实际 [" etHoverErr "]")
EtCheck(LauncherHoverR = etGeo["gi"] && LauncherHoverC = etCol
    , "悬停应落在引擎磁贴（gi=" etGeo["gi"] " 列 " etCol "），实际 "
    . LauncherHoverR "," LauncherHoverC)

; ==================================================================
; b) 引擎图标：缺失 → 0（色块降级）；放到缓存 → 非 0；删掉再释放 → 回到 0，全程不崩
; ==================================================================
EtStep("引擎图标降级与生效")
etIconSrc := A_ScriptDir "\..\..\resources\capslock.ico"
etIconDir := LAUNCHER_WEBICON_DIR
etIconFile := etIconDir "\bing.ico"
EtCheck(FileExist(etIconSrc) != "", "仓库内应有可复制的 .ico 夹具，实际 [" etIconSrc "]")
; 清干净起点（逐个删具体文件，不用通配）
if FileExist(etIconFile)
    try FileDelete(etIconFile)
if !DirExist(etIconDir)
    try DirCreate(etIconDir)

etEngines := LauncherItemsFromEngines("图标样例")
EtCheck(etEngines.Length = 2, "两个引擎各应出 1 项（默认引擎在前），实际 " etEngines.Length)
etEngine := etEngines[1]                                ; 默认引擎 Bing（图标夹具就是它的 .ico）
EtCheck(etEngine["name"] = "Bing", "第 1 项应是默认引擎 Bing，实际 [" etEngine["name"] "]")
EtCheck(etEngine["path"] = etIconFile, "引擎项 path 应指向隔离目录里的 bing.ico，实际 [" etEngine["path"] "]")

; ① 缓存文件不存在：必须返回 0（绘制层退回品牌色块 + 首字母），且不许抛错
EtCheck(LauncherIconBitmap(etEngine, 50) = 0, "favicon 缺失时应返回 0（降级）")
; ② 放进缓存文件 + 释放负缓存 → 必须取到非 0 位图（这正是下载完成回调做的那一步）
;   ⚠️ 别拿 FileCopy 的返回值当判据：AHK v2 的 FileCopy **没有返回值**（实测返回空串，
;      永远为假），照 `if !FileCopy(...)` 写会把「复制成功」判成失败。判据只能是目标文件存在。
etCopyErr := ""
try FileCopy(etIconSrc, etIconFile, 1)
catch as etErr3
    etCopyErr := etErr3.Message
if (etCopyErr = "" && !FileExist(etIconFile))
    etCopyErr := "复制后目标文件不存在：" etIconFile
EtCheck(etCopyErr = "", "复制 .ico 夹具到缓存目录应成功，实际 [" etCopyErr "]")
LauncherIconCacheRelease()
etIconBmp := LauncherIconBitmap(etEngine, 50)
EtCheck(etIconBmp != 0, "缓存文件到位且释放负缓存后应取到图标位图（否则引擎永远只剩色块）")
if etIconBmp {
    etIconW := 0
    etIconH := 0
    Gdip_GetImageDimensions(etIconBmp, &etIconW, &etIconH)
    EtCheck(etIconW = 50 && etIconH = 50, "图标位图应正好 50×50，实际 " etIconW "×" etIconH)
    EtCheck(LauncherIconBitmap(etEngine, 50) = etIconBmp, "同尺寸第二次应命中缓存（不重复提取）")
}
; 带上图标重绘一帧：整条绘制链路（含引擎走真图标）不许崩
LauncherRefresh()
Sleep 120
EtCheck(IsObject(LauncherGui) && WinExist("ahk_id " LauncherGui.Hwnd), "带引擎图标重绘后窗口仍在")
EtCheck(LauncherCanvasHbm != 0, "带引擎图标重绘后画布应真的输出过一帧")
; ③ 删掉缓存文件 + 释放 → 必须回到 0（且不崩）
if FileExist(etIconFile)
    try FileDelete(etIconFile)
LauncherIconCacheRelease()
EtCheck(LauncherIconBitmap(etEngine, 50) = 0, "删掉缓存文件并释放缓存后应回到 0（降级为色块）")
LauncherRefresh()
Sleep 120
EtCheck(IsObject(LauncherGui) && WinExist("ahk_id " LauncherGui.Hwnd), "图标降级后重绘窗口仍在（不崩）")

; ==================================================================
; d) 回归面：首页「常用」无引擎 / B 分支 / A 分支 / 文件模式
; ==================================================================
EtStep("回归：首页常用段")
LauncherEdit.Value := ""
LauncherRefresh()
Sleep 120
EtCheck(!EtViewHasType("engine"), "首页「常用」段里不该出现引擎磁贴")
for etSec in LauncherSections
    EtCheck(etSec["kind"] != "web"
        , "首页各段 kind 不该是 web（引擎只出现在 B/A/C 分支），实际段 kind=[" etSec["kind"] "]")

EtStep("回归：B 分支（无应用结果）")
; 文件索引夹具：10 个含「报告」的假路径（不扫真盘）。同一批也供后面的文件模式小节用
; （「第1份」能唯一命中第 1 条）。
etFiles := []
Loop 10
    etFiles.Push("D:\工作\报告\第" A_Index "份报告.pdf")
LauncherFileIndexReset(etFiles)
EtQuery("报告", 150)
EtCheck(LauncherSections.Length = 2, "B 分支应是 2 段（引擎 + 文件），实际 " LauncherSections.Length)
EtCheck(EtSecKind(1) = "web" && EtSecType(1) = "grid"
    , "B 分支第 1 段应是 kind=web 的 grid 段，实际 [" EtSecType(1) "/" EtSecKind(1) "]")
EtCheck(EtSecItemCount(1) = 2, "引擎段应并排 2 个磁贴，实际 " EtSecItemCount(1))
EtCheck(LauncherSections[1]["rows"].Length = 1
    , "两个引擎磁贴应排在同一行，实际 " LauncherSections[1]["rows"].Length " 行")
EtCheck(LauncherItemType(LauncherSections[1]["rows"][1]["items"][1]) = "engine"
    , "B 分支引擎段第 1 格 type 应为 engine")
EtCheck(LauncherItemType(LauncherSections[1]["rows"][1]["items"][2]) = "engine"
    , "B 分支引擎段第 2 格 type 也应为 engine")
EtCheck(EtSecKind(2) = "file" && EtSecType(2) = "list"
    , "B 分支第 2 段应是文件列表，实际 [" EtSecType(2) "/" EtSecKind(2) "]")
EtCheck(EtSecItemCount(2) > 0, "B 分支文件段应有结果，实际 " EtSecItemCount(2))

EtStep("回归：A 分支（网址直达）")
EtQuery("github.com/zestcaps")
EtCheck(LauncherSections.Length = 2, "A 分支应是 2 段（直达 + 引擎），实际 " LauncherSections.Length)
EtCheck(EtSecKind(1) = "url", "A 分支第 1 段应是网页直达，实际 [" EtSecKind(1) "]")
EtCheck(EtSecKind(2) = "web" && EtSecType(2) = "grid"
    , "A 分支第 2 段应是 kind=web 的 grid 段，实际 [" EtSecType(2) "/" EtSecKind(2) "]")
EtCheck(EtSecItemCount(2) = 2, "A 分支引擎段应并排 2 个磁贴，实际 " EtSecItemCount(2))
EtCheck(LauncherItemType(LauncherSections[2]["rows"][1]["items"][1]) = "engine"
    , "A 分支引擎段第 1 格 type 应为 engine")
EtCheck(LauncherItemType(LauncherSections[2]["rows"][1]["items"][2]) = "engine"
    , "A 分支引擎段第 2 格 type 也应为 engine")

EtStep("回归：文件模式")
LauncherFileModeFlag := true
EtQuery("第1份")
EtCheck(EtSecKind(1) = "file" && EtSecType(1) = "list"
    , "文件模式应是文件列表，实际 [" EtSecType(1) "/" EtSecKind(1) "]")
EtCheck(!EtViewHasType("engine"), "文件模式里不该出现引擎磁贴")
EtCheck(EtSecItemCount(1) > 0, "文件模式应有结果，实际 " EtSecItemCount(1))
LauncherFileModeFlag := false
LauncherRefresh()
Sleep 80

; ==================================================================
; 收尾
; ==================================================================
etCaught := ""
try LauncherClose()
catch as etErr4
    etCaught := etErr4.Message
EtCheck(etCaught = "", "关窗不应抛异常，实际 [" etCaught "]")

; 清理隔离产物：逐个删具体文件（禁止通配批量删）
if FileExist(etIconFile)
    try FileDelete(etIconFile)
if FileExist(LAUNCHER_WEBICON_DIR "\.done")
    try FileDelete(LAUNCHER_WEBICON_DIR "\.done")
if DirExist(LAUNCHER_WEBICON_DIR)
    try DirDelete(LAUNCHER_WEBICON_DIR)
if FileExist(LAUNCHER_USAGE_FILE)
    try FileDelete(LAUNCHER_USAGE_FILE)
if FileExist(LAUNCHER_PREFS_FILE)
    try FileDelete(LAUNCHER_PREFS_FILE)

try FileAppend "DONE failCount=" etFailCount "`n", etResultFile
try FileAppend "DONE failCount=" etFailCount "`n", "*"
ExitApp etFailCount ? 1 : 0

; ==================================================================
; 启动器（原型）—— 一个输入框 + 一个结果列表
; 交互：热键开关；输入即过滤；↑↓ 选择、Enter 运行、Esc / 失焦 / 空闲自动关闭
; 刻意保持最小的部分（正式化时再逐项决定）：
;   - 索引只在首次打开时建一次（本机 407 个 .lnk 约 68ms），新装程序需重载脚本
;   - 无图标、无 UWP、无拼音首字母、无 frecency、无动作面板、无设置页开关
;   - 不切输入法：打开时沿用当前中英状态（中文输入法下直接敲 pow 会进候选窗），
;     要「打开即英文」得接 Indicator 模块的 IME 控制，属正式化阶段的事
;   - 浅色单主题：原生 Edit / ListView 不跟随深色（深色要么上 RichEdit，
;     要么改成剪贴板那套控件池自绘行，属正式化阶段的皮肤工作）
; 依赖：Config.ahk（CONFIG_FILE）、DebugLog.ahk、Match.ahk、Index.ahk、
;       Common\Monitor.ahk（按光标所在显示器工作区落位）、Common\UiKit.ahk（取光标）
; ==================================================================

#Include "..\Common\Monitor.ahk"
#Include "..\Common\UiKit.ahk"
#Include "Match.ahk"
#Include "Index.ahk"

; ----- 窗口几何（逻辑像素；4 的倍数）-----
LAUNCHER_W        := 520
LAUNCHER_H        := 276
LAUNCHER_PAD      := 12
LAUNCHER_EDIT_H   := 28
LAUNCHER_LIST_TOP := 50
LAUNCHER_LIST_H   := 192
LAUNCHER_HINT_TOP := 250
LAUNCHER_ROWS     := 8       ; 结果最多显示几行（也是匹配结果条数上限）
LAUNCHER_IDLE_MS  := 15000   ; 无任何交互多久自动关闭（防「浮窗没拿到焦点、Esc 也进不来」）
LAUNCHER_FONT     := "Microsoft YaHei UI"
LAUNCHER_FONT_PT  := 10

; ----- 会话状态（初始化必须早于任何顶层调用，见 lessons-learned「全局初始化顺序」）-----
LauncherGui     := 0     ; 浮窗 Gui 对象（0 = 未打开）
LauncherEdit    := 0     ; 查询输入框
LauncherList    := 0     ; 结果列表（原生 ListView；-Hdr 单列）
LauncherHint    := 0     ; 底部提示 / 错误信息
LauncherItems   := []    ; 索引（首次打开时建；重载脚本后重建）
LauncherResults := []    ; 当前匹配结果
LauncherSel     := 0     ; 当前选中行（1 起；0 = 无）
LauncherIdle    := 0     ; 最后一次交互的时刻（A_TickCount）

; ------------------------------------------------------------------
; 热键注册（Main.ahk 调用）：默认 Alt+Space；被占用（本机 ALTRun 就占着这个键）
; 时回退 Ctrl+Alt+Space —— 注册失败只写日志，不影响启动
; ------------------------------------------------------------------
InitLauncherHotkey() {
    try {
        Hotkey("!Space", (*) => LauncherToggle(), "On")
        DebugLog("启动器: 热键 Alt+Space 已注册")
        return
    } catch as err {
        DebugLog("启动器: Alt+Space 注册失败（可能被 ALTRun 等占用）- " err.Message)
    }
    try {
        Hotkey("^!Space", (*) => LauncherToggle(), "On")
        DebugLog("启动器: 回退热键 Ctrl+Alt+Space 已注册")
    } catch as err {
        DebugLog("启动器: 回退热键 Ctrl+Alt+Space 注册失败 - " err.Message)
    }
}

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
    global LauncherGui, LauncherEdit, LauncherList, LauncherHint, LauncherItems, LauncherSel
    global LAUNCHER_W, LAUNCHER_H, LAUNCHER_PAD, LAUNCHER_EDIT_H, LAUNCHER_LIST_TOP
    global LAUNCHER_LIST_H, LAUNCHER_HINT_TOP, LAUNCHER_FONT, LAUNCHER_FONT_PT
    if LauncherGui
        return
    ; 索引惰性构建：放在首次打开，不占启动耗时（失败也要开窗，只是搜不到东西）
    if !LauncherItems.Length {
        started := A_TickCount
        try LauncherItems := LauncherBuildIndex()
        catch as err
            DebugLog("启动器: 建索引失败 - " err.Message)
        DebugLog("启动器: 索引 " LauncherItems.Length " 项，耗时 " (A_TickCount - started) " ms")
    }

    g := Gui("+AlwaysOnTop -Caption +ToolWindow +Border")
    g.BackColor := "FFFFFF"
    g.MarginX := 0
    g.MarginY := 0
    g.SetFont("s" LAUNCHER_FONT_PT, LAUNCHER_FONT)
    g.OnEvent("Escape", (*) => LauncherClose())
    LauncherGui := g

    editW := LAUNCHER_W - LAUNCHER_PAD * 2
    LauncherEdit := g.Add("Edit", "x" LAUNCHER_PAD " y" LAUNCHER_PAD " w" editW " h" LAUNCHER_EDIT_H, "")
    LauncherList := g.Add("ListView", "x1 y" LAUNCHER_LIST_TOP " w" (LAUNCHER_W - 2) " h" LAUNCHER_LIST_H " -Hdr -Multi -Grid", ["应用"])
    LauncherList.ModifyCol(1, LAUNCHER_W - 8)
    LauncherHint := g.Add("Text", "x" LAUNCHER_PAD " y" LAUNCHER_HINT_TOP " w" editW " h18", "")

    ; 输入变化即重排（程序设值不触发 Change，本模块也没有程序设查询的场景）
    LauncherEdit.OnEvent("Change", (*) => LauncherRefresh())
    ; 单击某行 = 直接运行该行（Alfred 同款；同时也避开「点空白后焦点跑到 ListView、
    ; 输入框再也收不到字」这个坑 —— 点击必然关窗，不存在后续输入）
    LauncherList.OnEvent("Click", LauncherOnRowClick)
    ; 点空白区（行下方）会把焦点交给 ListView，输入框就再也收不到字 —— 立刻抢回来。
    ; 点中行时 Click 先执行（关窗），这条只在「点了空白」时才起作用。
    ; ⚠️ 不能写成箭头函数：箭头函数里读 LauncherEdit 会被当成未赋值的局部变量
    LauncherList.OnEvent("Focus", LauncherOnListFocus)

    LauncherPlace(&x, &y)
    g.Show("x" x " y" y " w" LAUNCHER_W " h" LAUNCHER_H)
    LauncherEdit.Focus()

    ; 消息钩子在 Show 之后注册，并成对注销（见 LaunchClose）
    OnMessage(0x100, LauncherOnKey)        ; WM_KEYDOWN：↑↓ / Enter / Esc
    OnMessage(0x0006, LauncherOnActivate)  ; WM_ACTIVATE：失焦即关
    LauncherSel := 0
    LauncherIdleTouch()
    SetTimer(LauncherIdleCheck, 1000)
    LauncherRefresh()
}

LauncherClose() {
    global LauncherGui, LauncherEdit, LauncherList, LauncherHint, LauncherResults, LauncherSel, LauncherIdle
    if !LauncherGui
        return
    SetTimer(LauncherIdleCheck, 0)
    ; 先注销再销毁，避免销毁过程中的消息回调摸到已失效的会话状态
    OnMessage(0x100, LauncherOnKey, 0)
    OnMessage(0x0006, LauncherOnActivate, 0)
    try LauncherGui.Destroy()
    LauncherGui := 0
    LauncherEdit := 0
    LauncherList := 0
    LauncherHint := 0
    LauncherResults := []
    LauncherSel := 0
    LauncherIdle := 0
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
; 结果重排 / 选择 / 运行
; ------------------------------------------------------------------
LauncherRefresh() {
    global LauncherEdit, LauncherList, LauncherHint, LauncherResults, LauncherSel, LauncherItems
    global LAUNCHER_ROWS
    q := Trim(LauncherEdit.Value)
    if q = "" {
        LauncherResults := []
    } else if SubStr(q, 1, 1) = ">" {
        cmd := Trim(SubStr(q, 2))
        LauncherResults := (cmd = "") ? [] : [LauncherCommandItem(cmd)]
    } else {
        LauncherResults := LauncherRank(LauncherItems, LauncherNormalizeQuery(q), LAUNCHER_ROWS)
    }

    LauncherList.Delete()
    for item in LauncherResults
        LauncherList.Add("", item.name)
    LauncherSel := LauncherResults.Length ? 1 : 0
    if LauncherSel
        LauncherList.Modify(1, "Select Vis")

    if q = ""
        LauncherHint.Text := "输入应用名；以 > 开头可直接执行命令"
    else if LauncherResults.Length = 0
        LauncherHint.Text := "没有匹配项"
    else
        LauncherHint.Text := LauncherResults.Length " 项 · ↑↓ 选择 · Enter 运行 · Esc 关闭"
}

; ">" 前缀的伪条目：直接交给 cmd 执行整条命令
LauncherCommandItem(cmd) {
    item := {name: "运行命令：" cmd, path: cmd, kind: "cmd"}
    item.key := ""
    item.initials := ""
    return item
}

LauncherSelect(delta) {
    global LauncherSel, LauncherResults, LauncherList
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
    LauncherList.Modify(next, "Select Vis")
    LauncherIdleTouch()
}

LauncherRun() {
    global LauncherResults, LauncherSel
    if !LauncherSel || LauncherSel > LauncherResults.Length
        return
    item := LauncherResults[LauncherSel]
    ; 先关窗再启动：避免新程序被置顶浮窗挡在后面
    LauncherClose()
    try {
        if item.kind = "app"
            Run("`"" item.path "`"")                  ; .lnk 交给 ShellExecute
        else if item.kind = "cmd"
            Run("`"" A_ComSpec "`" /c " item.path)
        else
            Run(item.path)                            ; 手写项：整条命令行 / 网址
    } catch as err {
        DebugLog("启动器: 运行失败 [" item.path "] - " err.Message)
        ToolTip("启动失败：" err.Message)
        SetTimer(() => ToolTip(), -3000)
    }
}

; ------------------------------------------------------------------
; 事件
; ------------------------------------------------------------------
; OnMessage 回调是本线程全局的：必须按消息目标窗口过滤，否则别的窗口按键也会进来
LauncherOnKey(wParam, lParam, msg, hwnd) {
    global LauncherGui, LauncherEdit
    if !LauncherGui || hwnd != LauncherEdit.Hwnd
        return ""
    LauncherIdleTouch()
    switch wParam {
        case 0x26:            ; VK_UP
            LauncherSelect(-1)
            return 1
        case 0x28:            ; VK_DOWN
            LauncherSelect(1)
            return 1
        case 0x0D:            ; VK_RETURN
            LauncherRun()
            return 1
        case 0x1B:            ; VK_ESCAPE
            LauncherClose()
            return 1
    }
    return ""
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

LauncherOnRowClick(ctrl, row) {
    global LauncherSel
    if !row
        return
    LauncherSel := row
    LauncherRun()
}

; 列表拿到焦点（点空白区）时把焦点交还输入框，保证「随时能继续打字」
LauncherOnListFocus(ctrl, info) {
    global LauncherEdit
    if LauncherEdit
        LauncherEdit.Focus()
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

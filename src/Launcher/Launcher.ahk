; ==================================================================
; 启动器 —— 一个输入框 + 一个结果列表 + 底部状态行
; 交互：热键开关；输入即过滤；↑↓ 选择、Enter 运行、Esc / 失焦 / 空闲自动关闭
; 热键由 src\Hotkeys\Hotkeys.ahk 统一注册（默认 Ctrl+Shift+Space，设置窗口可改；
; 设置页「启用应用启动器」关闭时不注册）
; 能力：
;   - 索引：开始菜单 .lnk + config.ini [LauncherApps] 手写项 + AppsFolder 应用（UWP）
;   - 中文名支持拼音：全拼（weixin → 微信）与首字母（wx → 微信），纯英文名行为不变
;   - 空查询显示「最近使用」（frecency，见 Usage.ahk）；有查询时基础分 + 使用加权
;   - 每项带应用图标（Image List；.lnk 直接取不到时解析 TargetPath 再取，失败只是没图标）
;   - 跟随系统深浅色：窗口底色 + ListView 三色 + 输入框（WM_CTLCOLOREDIT 自绘底色）
;   - 底部状态行：左侧「来源 · 路径」（按像素截断），右侧固定操作提示
; 仍未做（属下一阶段）：动作面板、打开即切英文输入法
; 依赖：Config.ahk（CONFIG_FILE）、DebugLog.ahk、Pinyin.ahk（拼音表与派生）、
;       PinyinData.ahk（拼音数据）、Match.ahk、Index.ahk、Usage.ahk、
;       Common\Theme.ahk（深浅色判定与调色板）、
;       Common\Monitor.ahk（按光标所在显示器工作区落位）、Common\UiKit.ahk（取光标）
; ==================================================================

#Include "..\Common\Theme.ahk"
#Include "..\Common\Monitor.ahk"
#Include "..\Common\UiKit.ahk"
#Include "Pinyin.ahk"      ; 必须先于 PinyinData.ahk：数据文件用顶层调用往它里面追加音节
#Include "PinyinData.ahk"
#Include "Match.ahk"
#Include "Index.ahk"
#Include "Usage.ahk"

; ----- 窗口几何（逻辑像素；4 的倍数）-----
LAUNCHER_W         := 520
LAUNCHER_H         := 276
LAUNCHER_PAD       := 12
LAUNCHER_EDIT_H    := 28
LAUNCHER_LIST_TOP  := 50
LAUNCHER_LIST_H    := 192
LAUNCHER_STATUS_TOP := 250
LAUNCHER_STATUS_H  := 18
LAUNCHER_STATUS_LEFT_X  := 12
LAUNCHER_STATUS_LEFT_W  := 270   ; 需放得下「输入应用名开始搜索…」这句引导文案（GUI 测试按像素量过）
LAUNCHER_STATUS_RIGHT_X := 286
LAUNCHER_STATUS_RIGHT_W := 222   ; 只放「↑↓ 选择 · Enter 运行 · Esc 关闭」
LAUNCHER_ROWS      := 8       ; 结果最多显示几行（也是匹配结果条数上限）
LAUNCHER_IDLE_MS   := 15000   ; 无任何交互多久自动关闭（防「浮窗没拿到焦点、Esc 也进不来」）
LAUNCHER_FONT      := "Microsoft YaHei UI"
LAUNCHER_FONT_PT   := 10
LAUNCHER_ICON_SIZE  := 16     ; 小图标逻辑边长（像素；ListView 用 LVSIL_SMALL 那一份，实际按 DPI 放大）
LAUNCHER_ICON_LARGE := 16     ; 大图标逻辑边长（本启动器只用小图标，取同值即可）
LAUNCHER_HINT_TEXT  := "↑↓ 选择 · Enter 运行 · Esc 关闭"
LAUNCHER_EMPTY_TEXT := "没有匹配项"                                      ; 查询非空但没匹配
LAUNCHER_IDLE_TEXT  := "输入应用名开始搜索，用过的应用会出现在这里"      ; 查询为空且暂无最近使用

; 消息常量（避免正文里出现魔数）
LVM_SETBKCOLOR     := 0x1001
LVM_SETTEXTCOLOR   := 0x1024
LVM_SETTEXTBKCOLOR := 0x1026
LVSIL_SMALL        := 1       ; SetImageList 的「小图标列表」类型
WM_CTLCOLOREDIT    := 0x0133
WM_GETFONT         := 0x0031
WM_KEYDOWN         := 0x0100
WM_ACTIVATE        := 0x0006

; ----- 会话状态（初始化必须早于任何顶层调用，见 lessons-learned「全局初始化顺序」）-----
LauncherGui      := 0     ; 浮窗 Gui 对象（0 = 未打开）
LauncherEdit     := 0     ; 查询输入框
LauncherList     := 0     ; 结果列表（原生 ListView；-Hdr 单列）
LauncherStatusLeft  := 0  ; 底部左：选中项的「来源 · 路径」
LauncherStatusRight := 0  ; 底部右：固定操作提示
LauncherItems    := []    ; 索引（首次打开时建；UWP 后台刷新成功后重建）
LauncherResults  := []    ; 当前匹配结果
LauncherSel      := 0     ; 当前选中行（1 起；0 = 无）
LauncherIdle     := 0     ; 最后一次交互的时刻（A_TickCount）
LauncherIcons    := 0     ; 小图标列表（进程内复用；索引重建不重建它，图标序号才稳定）
LauncherIconCache := Map()  ; 图标缓存：path（小写）→ 图标序号（0 = 无图标）
LauncherShell    := 0     ; WScript.Shell（解析 .lnk 用，惰性创建）
LauncherPal      := Map() ; 本次打开时的调色板快照
LauncherEditBrush := 0    ; 输入框底色画刷（WM_CTLCOLOREDIT 返回它；关窗 DeleteObject）
LauncherEditBk   := 0     ; 输入框背景色（COLORREF）
LauncherEditFg   := 0     ; 输入框文字色（COLORREF）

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

; ------------------------------------------------------------------
; 打开 / 关闭
; ------------------------------------------------------------------
LauncherOpen() {
    global LauncherGui, LauncherEdit, LauncherList, LauncherStatusLeft, LauncherStatusRight
    global LauncherItems, LauncherSel, LauncherPal, LauncherIcons, LauncherIconCache
    global LauncherUsage
    global LAUNCHER_W, LAUNCHER_H, LAUNCHER_PAD, LAUNCHER_EDIT_H, LAUNCHER_LIST_TOP
    global LAUNCHER_LIST_H, LAUNCHER_STATUS_TOP, LAUNCHER_STATUS_H, LAUNCHER_FONT, LAUNCHER_FONT_PT
    global LAUNCHER_STATUS_LEFT_X, LAUNCHER_STATUS_LEFT_W, LAUNCHER_STATUS_RIGHT_X
    global LAUNCHER_STATUS_RIGHT_W, LVSIL_SMALL
    if LauncherGui
        return
    ; 最近使用：每次打开读一次盘（后续按键只查内存快照，不重复读文件）
    LauncherUsage := LauncherUsageLoad()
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

    g := Gui("+AlwaysOnTop -Caption +ToolWindow +Border")
    g.BackColor := pal["bg"]
    g.MarginX := 0
    g.MarginY := 0
    g.SetFont("s" LAUNCHER_FONT_PT " c" pal["text"], LAUNCHER_FONT)
    g.OnEvent("Escape", (*) => LauncherClose())
    LauncherGui := g

    editW := LAUNCHER_W - LAUNCHER_PAD * 2
    LauncherEdit := g.Add("Edit", "x" LAUNCHER_PAD " y" LAUNCHER_PAD " w" editW " h" LAUNCHER_EDIT_H, "")
    LauncherList := g.Add("ListView"
        , "x1 y" LAUNCHER_LIST_TOP " w" (LAUNCHER_W - 2) " h" LAUNCHER_LIST_H " -Hdr -Multi -Grid", ["应用"])
    LauncherList.ModifyCol(1, LAUNCHER_W - 8)
    ; 绑定小图标列表：必须在「往列表里加行」之前绑定，否则首屏那批行不会带图标
    if LauncherIcons {
        try LauncherList.SetImageList(LauncherIcons, LVSIL_SMALL)
        catch as err
            DebugLog("启动器: 绑定图标列表失败 - " err.Message)
    }
    ; 底部状态行：字体先用「次要文字」色，两个控件共用
    g.SetFont("s9 c" pal["text_dim"], LAUNCHER_FONT)
    LauncherStatusLeft := g.Add("Text"
        , "x" LAUNCHER_STATUS_LEFT_X " y" LAUNCHER_STATUS_TOP " w" LAUNCHER_STATUS_LEFT_W
        . " h" LAUNCHER_STATUS_H " +0x80", "")     ; 0x80=SS_NOPREFIX：路径里的 & 原样显示
    LauncherStatusRight := g.Add("Text"
        , "x" LAUNCHER_STATUS_RIGHT_X " y" LAUNCHER_STATUS_TOP " w" LAUNCHER_STATUS_RIGHT_W
        . " h" LAUNCHER_STATUS_H " Right +0x80", LAUNCHER_HINT_TEXT)
    g.SetFont("s" LAUNCHER_FONT_PT " c" pal["text"], LAUNCHER_FONT)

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
    LauncherApplyTheme()
    LauncherEdit.Focus()

    ; 消息钩子在 Show 之后注册，并成对注销（见 LauncherClose）
    OnMessage(WM_KEYDOWN, LauncherOnKey)          ; ↑↓ / Enter / Esc
    OnMessage(WM_ACTIVATE, LauncherOnActivate)    ; 失焦即关
    OnMessage(WM_CTLCOLOREDIT, LauncherOnCtlColor) ; 输入框底色（父窗口收，按 lParam 过滤）
    LauncherSel := 0
    LauncherIdleTouch()
    SetTimer(LauncherIdleCheck, 1000)
    LauncherRefresh()
}

LauncherClose() {
    global LauncherGui, LauncherEdit, LauncherList, LauncherStatusLeft, LauncherStatusRight
    global LauncherResults, LauncherSel, LauncherIdle, LauncherEditBrush, LauncherEditBk
    global LauncherEditFg
    global WM_KEYDOWN, WM_ACTIVATE, WM_CTLCOLOREDIT
    if !LauncherGui
        return
    SetTimer(LauncherIdleCheck, 0)
    ; 先注销再销毁，避免销毁过程中的消息回调摸到已失效的会话状态
    OnMessage(WM_KEYDOWN, LauncherOnKey, 0)
    OnMessage(WM_ACTIVATE, LauncherOnActivate, 0)
    OnMessage(WM_CTLCOLOREDIT, LauncherOnCtlColor, 0)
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
    LauncherList := 0
    LauncherStatusLeft := 0
    LauncherStatusRight := 0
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

; 按当前主题给窗口上色。必须在 Show 之后调用（ListView 的句柄此时才存在）。
; 说明：
;   - ListView 的三个颜色不走 AHK 选项（原生 ListView 没有对应属性），只能发消息；
;   - 深色下再叠 SetWindowTheme("DarkMode_Explorer")：Win11 生效、Win10 可能无效，
;     失败不影响上面三个颜色（已 try 包裹）；
;   - 输入框靠父窗口的 WM_CTLCOLOREDIT 自绘底色（见 LauncherOnCtlColor），
;     画刷只建一次，关窗释放 —— 否则「深色窗口配白输入框」。
LauncherApplyTheme() {
    global LauncherGui, LauncherList, LauncherPal, LauncherEditBrush, LauncherEditBk, LauncherEditFg
    global LVM_SETBKCOLOR, LVM_SETTEXTCOLOR, LVM_SETTEXTBKCOLOR
    if !LauncherGui
        return
    pal := LauncherPal
    light := ThemeIsLight()
    g := LauncherGui
    g.BackColor := pal["bg"]

    listBk := LauncherColorRef(pal["surface"])
    listFg := LauncherColorRef(pal["text"])
    if IsObject(LauncherList) {
        hwnd := LauncherList.Hwnd
        try {
            DllCall("SendMessage", "ptr", hwnd, "uint", LVM_SETBKCOLOR, "ptr", 0, "ptr", listBk)
            DllCall("SendMessage", "ptr", hwnd, "uint", LVM_SETTEXTCOLOR, "ptr", 0, "ptr", listFg)
            DllCall("SendMessage", "ptr", hwnd, "uint", LVM_SETTEXTBKCOLOR, "ptr", 0, "ptr", listBk)
        }
        if !light {
            ; 选中态的蓝底/白字由系统主题决定，换不了；DarkMode_Explorer 能让 Win11 跟上暗色
            LauncherSetWindowTheme(hwnd, "DarkMode_Explorer")
        }
    }

    ; 输入框：文字色 = 主文字，底色 = 卡片表面（比窗口底色略亮，形成「输入区」层次）
    LauncherEditBk := LauncherColorRef(pal["surface"])
    LauncherEditFg := LauncherColorRef(pal["text"])
    if LauncherEditBrush {
        try DllCall("gdi32\DeleteObject", "ptr", LauncherEditBrush)
        LauncherEditBrush := 0
    }
    try LauncherEditBrush := DllCall("gdi32\CreateSolidBrush", "uint", LauncherEditBk, "ptr")
    ; 立刻让输入框重画一次，否则要先输入一个字才看到新底色
    if IsObject(LauncherGui) && LauncherGui.Hwnd
        DllCall("InvalidateRect", "ptr", LauncherGui.Hwnd, "ptr", 0, "int", 1)
}

; 把控件切到某个系统主题变体（暗色用 "DarkMode_Explorer"）。
; AHK v2 没有内置封装，直接调 uxtheme；Win10 上对原生 Edit / ListView 常常无效，
; 属「能生效更好、不生效也可接受」的装饰，故全程 try 包裹、失败返回 0。
LauncherSetWindowTheme(hwnd, subAppName) {
    try {
        return DllCall("uxtheme\SetWindowTheme", "ptr", hwnd, "wstr", subAppName, "ptr", 0)
    } catch {
        return 0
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
; ⚠️ IL_Create 只能传两个参数：本机实测（125% DPI）
;      两参 IL_Create(16, 16)     → ImageList_GetIconSize = 20×20（小图标，16×1.25）
;      三参 IL_Create(16, 32, 16) → 40×40（变成「大图标」那一套）
;    列表是按 LVSIL_SMALL 绑的，绑 40×40 会在 24px 行高里被裁掉 —— 第三个参数绝对不要传。
LauncherIconsEnsure() {
    global LauncherIcons, LAUNCHER_ICON_SIZE, LAUNCHER_ICON_LARGE
    if LauncherIcons
        return LauncherIcons
    ; ⚠️ catch 必须成块：写成「catch as err」+ 两行无花括号的语句时，第二行会脱离 catch
    ;    变成无条件执行，于是 `err` 在没抛异常时是未赋值局部变量，
    ;    读 err.Message 直接抛「This local variable has not been assigned a value」
    try {
        LauncherIcons := IL_Create(LAUNCHER_ICON_SIZE, LAUNCHER_ICON_LARGE)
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
        }
        ; kind="uwp"（只有 AppID，拿不到文件）与 kind="cmd" 一律无图标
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
    global LauncherEdit, LauncherList, LauncherResults, LauncherSel, LauncherItems
    global LAUNCHER_ROWS
    if !IsObject(LauncherList)
        return
    q := Trim(LauncherEdit.Value)
    if q = "" {
        ; 空查询 = 最近使用（没有记录就是空列表，不展示全量索引）
        LauncherResults := LauncherRank(LauncherItems, "", LAUNCHER_ROWS, LauncherItemBoost)
    } else if SubStr(q, 1, 1) = ">" {
        cmd := Trim(SubStr(q, 2))
        LauncherResults := (cmd = "") ? [] : [LauncherCommandItem(cmd)]
    } else {
        LauncherResults := LauncherRank(LauncherItems, LauncherNormalizeQuery(q), LAUNCHER_ROWS, LauncherItemBoost)
    }

    LauncherList.Delete()
    for item in LauncherResults {
        iconIndex := LauncherIconIndex(item)
        if iconIndex
            LauncherList.Add("Icon" iconIndex, item.name)
        else
            LauncherList.Add("", item.name)
    }
    LauncherSel := LauncherResults.Length ? 1 : 0
    if LauncherSel
        LauncherList.Modify(1, "Select Vis")
    LauncherRefreshStatus()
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
    global LauncherSel, LauncherResults, LauncherList
    if !IsObject(LauncherList) || !LauncherResults.Length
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
    LauncherRefreshStatus()
    LauncherIdleTouch()
}

; 底部状态行：左侧「来源 · 路径」（超宽按像素截断），右侧固定提示
; 两种「空」要分开说：查询为空且暂无最近使用 → 引导文案（首次打开别像坏了）；
;                     查询非空但没命中     → 「没有匹配项」
LauncherRefreshStatus() {
    global LauncherStatusLeft, LauncherStatusRight, LauncherResults, LauncherSel, LauncherEdit
    global LAUNCHER_STATUS_LEFT_W, LAUNCHER_HINT_TEXT, LAUNCHER_EMPTY_TEXT, LAUNCHER_IDLE_TEXT
    if !IsObject(LauncherStatusLeft) || !IsObject(LauncherStatusRight)
        return
    LauncherStatusRight.Text := LAUNCHER_HINT_TEXT
    if !LauncherResults.Length {
        query := IsObject(LauncherEdit) ? Trim(LauncherEdit.Value) : ""
        LauncherStatusLeft.Text := (query = "") ? LAUNCHER_IDLE_TEXT : LAUNCHER_EMPTY_TEXT
        return
    }
    index := LauncherSel
    if (index < 1 || index > LauncherResults.Length)
        index := 1
    item := LauncherResults[index]
    text := LauncherSourceLabel(item.kind) " · " item.path
    ; 留 4px 余量：文本控件按逻辑像素量宽，实测贴边时最后一个字容易被裁掉半个
    LauncherStatusLeft.Text := LauncherTruncateToPx(text, LauncherStatusLeft.Hwnd, LAUNCHER_STATUS_LEFT_W - 4)
}

; 来源标签（状态行与测试共用）：开始菜单 / 手写 / UWP / 命令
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
    }
    return "其他"
}

; 按像素宽度截断文本（末尾补 …）。屏幕上的「放不下」是像素问题，不是字符数问题。
LauncherTruncateToPx(text, hwnd, maxPx) {
    if (maxPx <= 0 || !hwnd)
        return text
    if (LauncherTextWidthPx(text, hwnd) <= maxPx)
        return text
    ellipsis := "…"
    length := StrLen(text)
    while (length > 0) {
        candidate := SubStr(text, 1, length)
        ; 不要切出孤立代理：末位是高代理说明这一刀落在 emoji 中间，退一个码元再试
        lastCode := Ord(SubStr(candidate, -1))
        if (lastCode >= 0xD800 && lastCode <= 0xDBFF) {
            length -= 1
            continue
        }
        candidate .= ellipsis
        if (LauncherTextWidthPx(candidate, hwnd) <= maxPx)
            return candidate
        length -= 1
    }
    return ellipsis
}

; 用控件自己的字体量一段文字的像素宽度（不依赖任何全局 DC / 字体状态）
; 任何一步失败都返回 0：这个函数只服务「状态行截断」这种装饰性逻辑，绝不能因量宽失败弹错
LauncherTextWidthPx(text, hwnd) {
    global WM_GETFONT
    hdc := DllCall("GetDC", "ptr", hwnd, "ptr")
    if !hdc
        return 0
    width := 0
    try {
        hfont := DllCall("SendMessage", "ptr", hwnd, "uint", WM_GETFONT, "ptr", 0, "ptr", 0, "ptr")
        previous := 0
        if hfont
            previous := DllCall("SelectObject", "ptr", hdc, "ptr", hfont, "ptr")
        size := Buffer(8, 0)
        DllCall("GetTextExtentPoint32", "ptr", hdc, "wstr", text, "int", StrLen(text), "ptr", size)
        width := NumGet(size, 0, "Int")
        if previous
            DllCall("SelectObject", "ptr", hdc, "ptr", previous)
    } catch {
        width := 0
    }
    DllCall("ReleaseDC", "ptr", hwnd, "ptr", hdc)
    return width
}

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
        else
            Run(item.path)                            ; 手写项：整条命令行 / 网址
        succeeded := true
    } catch as err {
        DebugLog("启动器: 运行失败 [" item.path "] - " err.Message)
        ToolTip("启动失败：" err.Message)
        SetTimer(() => ToolTip(), -3000)
    }
    ; 只有真的启动成功才计入「最近使用」（命令条目不算，它不是「应用」）
    if succeeded && item.kind != "cmd"
        LauncherUsageRecord(item.name)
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
    global LauncherGui, LauncherEdit
    if !LauncherGui || !LauncherEdit || hwnd != LauncherEdit.Hwnd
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

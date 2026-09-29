; ==================================================================
; 剪贴板历史列表 GUI 回归测试
; 覆盖范围（此前无任何测试触及剪贴板运行期路径）：
;   - InitClipboardHistory 启动链路（载入落盘 + 注册监听）不抛异常
;   - 浮窗渲染：空历史占位、每行 4 个控件（行背景 + 置顶 + 纯文本 + 编辑）
;   - 行内 Tag 定位：行号 -> 行背景文字（验证「显示行号 == 存储下标」的不变式）
;   - 置顶 / 取消置顶、编辑提交、空文本保存即删除、行号失效保护
;   - 滚动：↑ ↓ PgUp PgDn Home End 与滚轮，且只在可见 10 行内渲染
;   - 浮窗落位：落在输入法指示器的位置、开启期间抑制指示器（关掉恢复）、不越出工作区
;     （回归：物理/逻辑像素混用）
;   - 落盘往返：含制表符/换行/反斜杠的文本经 写盘 -> 读回 完全一致
; 带看门狗（20 秒强制退出），结果写入 %TEMP%\_tmp_clip_list_gui.txt
; 注意：浮窗「失焦即关闭」是设计行为，测试环境焦点会漂移，
;   故每组断言前统一调 EnsureOpen() 重开，避免假失败
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

resultFile := A_Temp "\_tmp_clip_list_gui.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false             ; 屏蔽日志写入，避免污染正式日志
#Include "..\..\src\DebugLog\DebugLog.ahk"
; 指示器模块也一并加载：浮窗落点用的正是指示器的偏移量（IND_OFFSET_*），且浮窗期间要抑制
; 指示器 —— 直接断言真实的抑制计数，比在测试里自搭回调桩更接近实际链路。
; IndicatorEnabled := false：不启动跟随定时器，也就不需要真的跑 IME 检测（IME.ahk 仍按
; Main.ahk 的顺序一并加载，否则 Indicator.ahk 里对它的调用会被 #Warn 报成 UseUnsetLocal）
IndicatorEnabled := false
#Include "..\..\src\Indicator\IME.ahk"
#Include "..\..\src\Indicator\Indicator.ahk"
#Include "..\..\src\Clipboard\Clipboard.ahk"

; 落盘重定向到临时目录：绝不读写开发机上真实的 src\Data\clipboard.txt
; （CLIP_STORE_DIR 指向已存在的 %TEMP%，ClipStoreSave 就不会新建目录）
CLIP_STORE_DIR  := A_Temp
CLIP_STORE_FILE := A_Temp "\zestcaps_test_clip_list.txt"
try FileDelete(CLIP_STORE_FILE)

; 运行期异常兜底：#ErrorStdOut 只覆盖「加载期」，运行期抛错会弹模态错误框把脚本卡死，
; 表现出来只有看门狗超时，看不出真实原因。这里统一落盘后非零退出。
OnError ClipTestOnError
ClipTestOnError(thrown, mode) {
    global resultFile
    try {
        what := thrown.What
    } catch {
        what := "?"
    }
    try {
        FileAppend "ERROR " thrown.Message " @ " what " (line=" thrown.Line ", file=" thrown.File ", mode=" mode ")`n", resultFile
    }
    ExitApp 1
}

; 看门狗：20 秒强制退出，防止浮窗残留 / 卡死打扰用户
SetTimer Watchdog, -20000
Watchdog() {
    global resultFile
    try {
        FileAppend "TIMEOUT 看门狗触发`n", resultFile
    }
    ExitApp 1   ; 超时按失败计（非零退出，聚合器 / CI 可见）
}

failCount := 0
; 每条结果带序号：聚合器只回显 FAIL/ERROR 行，序号便于定位是第几条断言出的问题
; （中文标签在部分控制台编码下会显示成乱码，序号不受影响）
checkNo := 0
Check(cond, label) {
    global failCount, resultFile, checkNo
    checkNo++
    if cond
        FileAppend "PASS #" checkNo " " label "`n", resultFile
    else {
        FileAppend "FAIL #" checkNo " " label "`n", resultFile
        failCount++
    }
}

; 确保浮窗处于打开态，返回窗口 hwnd（0 = 打开失败）
; 打开后注销「失焦自动关闭」：本测试进程没有前台窗口，浮窗会被毫秒级回收，
; 后续断言会随机失败。该行为本身在最后一节用投递 WM_KILLFOCUS 确定性验证。
EnsureOpen() {
    global ClipGui
    if !ClipGui {
        ClipListOpen()
        OnMessage(0x0008, ClipListOnLostFocus, 0)   ; 仅测试期注销
    }
    return ClipGui ? ClipGui.Hwnd : 0
}

; 取浮窗的全部控件对象：AHK v2 的 Gui 对象没有 GetControls()，
; 需用 WinGetControlsHwnd 取子控件 hwnd 再经 GuiCtrlFromHwnd 还原
; （与 test\Settings\test_settings_gui.ahk 的 FindCtrlByText 同一范式）
GuiControls(g) {
    arr := []
    for h in WinGetControlsHwnd("ahk_id " g.Hwnd) {
        c := ""
        try c := GuiCtrlFromHwnd(h)
        if IsObject(c)
            arr.Push(c)
    }
    return arr
}

; 只数「可见」控件：浮窗用的是控件池，隐藏的槽位仍在窗口里，不该计入
; （AHK v2 无法销毁控件，故按 Visible 判定当前实际渲染出的内容）
CountVisible(g) {
    n := 0
    for c in GuiControls(g) {
        try {
            if c.Visible
                n++
        }
    }
    return n
}

; 取某行「行背景」控件的文字：行背景最宽（铺满整行），
; 按钮只有 CLIP_BTN_W 且是图标，据此识别行背景
RowLabel(g, rowNo) {
    for c in GuiControls(g) {
        try {
            if c.Visible && c.Tag = rowNo && StrLen(c.Text) > 1
                return c.Text
        }
    }
    return ""
}


; 统计某行可见且带该 Tag 的控件数（每行应为 4 个：行背景 + 三个按钮）
RowCtrlCount(g, rowNo) {
    n := 0
    for c in GuiControls(g) {
        try {
            if c.Visible && c.Tag = rowNo
                n++
        }
    }
    return n
}

; 构造 WM_MOUSEWHEEL 的 wParam：低位按键状态(0) + 高 16 位有符号增量
; 无符号 32 位形式，与真实消息一致（例如向下滚一格 = 0xFF880000）
WheelParam(delta) {
    return ((delta & 0xFFFF) << 16) & 0xFFFFFFFF
}



; 控件在屏幕上的矩形（像素）
CtrlRect(hwnd) {
    r := Buffer(16)
    DllCall("GetWindowRect", "ptr", hwnd, "ptr", r)
    return {x: NumGet(r, 0, "int"), y: NumGet(r, 4, "int")
        , w: NumGet(r, 8, "int") - NumGet(r, 0, "int"), h: NumGet(r, 12, "int") - NumGet(r, 4, "int")}
}

; 两矩形是否相交（相切不算相交）
RectsIntersect(a, b) {
    return !(a.x + a.w <= b.x || b.x + b.w <= a.x || a.y + a.h <= b.y || b.y + b.h <= a.y)
}


; 统计落盘文件里能解析成合法记录的行数（坏行会被 ClipParseRecord 拒绝）
CountParsableLines(path) {
    n := 0
    content := ""
    try {
        content := FileRead(path, "UTF-8")
    } catch {
        return 0
    }
    for ln in StrSplit(content, "`n") {
        ln := StrReplace(ln, "`r")
        if ln = ""
            continue
        p := false
        t := ""
        if ClipParseRecord(ln, &p, &t)
            n++
    }
    return n
}

; 提交编辑：包一层诊断，运行期异常时把上下文（编辑行号 / 编辑态 / 条数）落盘，
; 否则只有看门狗超时或一句 "Invalid index"，定位不到是哪个函数
CommitEdit(text) {
    global ClipEditBox, ClipEditRow, ClipEditing, resultFile
    ClipEditBox.Value := text
    try {
        ClipEditCommit()
    } catch as e {
        FileAppend "DIAG commit threw: " e.Message " @ " e.What " (row=" ClipEditRow ", editing=" ClipEditing ")" "`n", resultFile
    }
}

RunChecks() {
    global ClipItems, ClipGui, ClipScroll, ClipEditing, ClipEditBox, ClipListLimit
    global IndicatorCaptureSuppress, IndicatorCaptureSuppressCount
    global ClipAnchorX, ClipAnchorY

    ; ---------------- 启动链路 ----------------
    InitClipboardHistory()
    Check(ClipItemCount() = 0, "初始历史为空")

    ; ---------------- 空历史渲染 ----------------
    h := EnsureOpen()
    Check(h != 0, "浮窗已创建")
    Check(CountVisible(ClipGui) = 1, "空历史应只显示 1 个占位控件，实际 " CountVisible(ClipGui))
    Check(GuiControls(ClipGui).Length > 40, "控件池应一次性建好，实际 " GuiControls(ClipGui).Length)

    ; ---------------- 新增与显示顺序 ----------------
    ClipAdd("第一条", false)
    ClipAdd("第二条", false)
    ClipAdd("第三条", false)
    Check(ClipItemCount() = 3, "应新增 3 条")
    EnsureOpen()
    Check(CountVisible(ClipGui) = 3 * 4, "3 行应显示 12 个控件，实际 " CountVisible(ClipGui))
    Check(RowCtrlCount(ClipGui, 2) = 4, "第 2 行应有 4 个控件")
    Check(RowLabel(ClipGui, 1) = "第三条", "第 1 行应是最新一条，实际 [" RowLabel(ClipGui, 1) "]")
    Check(RowLabel(ClipGui, 3) = "第一条", "第 3 行应是最旧一条，实际 [" RowLabel(ClipGui, 3) "]")

    ; 控件池不随条目增减而变（AHK v2 无法销毁控件，靠 Visible 复用）
    poolSize := GuiControls(ClipGui).Length

    ; ---------------- 置顶 / 取消置顶 ----------------
    ClipTogglePinByDisplay(3)
    Check(ClipIsPinnedByDisplay(1), "置顶第 3 行后它应排到第 1 位并处于置顶态")
    Check(ClipGetTextByDisplay(1) = "第一条", "置顶项应排到最前，实际 [" ClipGetTextByDisplay(1) "]")
    Check(ClipItemCount() = 3, "置顶不应改变条数")
    ClipTogglePinByDisplay(1)
    Check(!ClipIsPinnedByDisplay(3), "再次点击应取消置顶")
    Check(ClipGetTextByDisplay(1) = "第三条", "取消置顶后应回到按新→旧排序")

    ; ---------------- 编辑提交 ----------------
    EnsureOpen()
    ClipListEnterEdit(1)
    Check(ClipEditing, "应进入编辑态")
    Check(ClipEditBox.Visible, "编辑态应显示多行 Edit 控件")
    ; 编辑态下整窗切成输入框：行与占位全部隐藏，只留输入框 + 提示条 = 2 个可见控件
    Check(CountVisible(ClipGui) = 2, "编辑态应只剩输入框与提示条，实际 " CountVisible(ClipGui))
    CommitEdit("改过的内容")
    Check(!ClipEditing, "提交后应退出编辑态")
    Check(ClipGetTextByDisplay(1) = "改过的内容", "提交后文本应已更新，实际 [" ClipGetTextByDisplay(1) "]")
    Check(ClipItemCount() = 3, "编辑不应改变条数")

    ; ---------------- 空文本保存 = 删除 ----------------
    EnsureOpen()
    ClipListEnterEdit(1)
    Check(ClipEditing, "删除场景应能进入编辑态")
    CommitEdit("")
    Check(ClipItemCount() = 2, "空文本保存应删除该条，实际 " ClipItemCount())

    ; ---------------- 行号失效保护 ----------------
    Check(ClipTogglePinByDisplay(99) = false, "越界行号应被拒绝")
    Check(ClipSetTextByDisplay(99, "x") = false, "越界行号的编辑应被拒绝")
    Check(ClipGetTextByDisplay(0) = "", "行号 0 应返回空串")

    ; ---------------- 显示行号 vs 新近下标（最易改错条目的一处）----------------
    ; ClipItems 保持「新→旧」新近顺序，显示顺序（置顶在前）是派生视图，两者下标不同。
    ; 删中间那条时若误用显示下标，会删掉置顶项。
    while ClipItemCount() > 0
        ClipSetTextByDisplay(1, "")          ; 本模块不提供「清空」，用逐条删除代替
    ClipAdd("A", false)
    ClipAdd("B", false)
    ClipAdd("C", false)
    ; 新近顺序 [C, B, A]；显示顺序相同
    ClipTogglePinByDisplay(2)                ; 显示行 2 = B
    ; 新近顺序仍是 [C, B, A]；显示顺序应变成 [B, C, A]
    Check(ClipGetTextByDisplay(1) = "B", "置顶项应显示在第 1 行，实际 [" ClipGetTextByDisplay(1) "]")
    Check(ClipGetTextByDisplay(2) = "C", "普通项应顺延到第 2 行，实际 [" ClipGetTextByDisplay(2) "]")
    Check(ClipGetTextByDisplay(3) = "A", "普通项应顺延到第 3 行，实际 [" ClipGetTextByDisplay(3) "]")
    ; 删除显示行 2（= C）：C 的新近下标是 1、显示下标是 2，正好考换算
    Check(ClipSetTextByDisplay(2, "") = true, "删除显示行 2 应成功")
    Check(ClipItemCount() = 2, "应剩 2 条，实际 " ClipItemCount())
    Check(ClipGetTextByDisplay(1) = "B" && ClipIsPinnedByDisplay(1), "置顶项 B 不应被误删")
    Check(ClipGetTextByDisplay(2) = "A", "剩下的应是 A，实际 [" ClipGetTextByDisplay(2) "]")

    ; ---------------- 落盘往返（含制表符 / 换行 / 反斜杠）----------------
    ClipAdd("含制表符`t与换行`n的内容", false)
    ClipAdd("C:\\Program Files\\zestcaps", false)
    expectCount := ClipItemCount()
    ClipStoreFlush()
    Check(FileExist(CLIP_STORE_FILE), "写盘后应存在历史文件")
    Check(CountParsableLines(CLIP_STORE_FILE) = expectCount,
        "落盘每行都应是可解析记录（写 " expectCount " 条）")
    loaded := []
    ClipStoreLoad(&loaded)
    Check(loaded.Length = expectCount, "读回条数应一致（写 " expectCount " 读 " loaded.Length "）")
    same := loaded.Length = expectCount
    if same {
        Loop expectCount
            if loaded[A_Index].text != ClipItems[A_Index].text
                same := false
    }
    Check(same, "落盘往返后每条正文应完全一致（含制表符 / 换行 / 反斜杠）")

    ; ---------------- 滚动（超过可见行数才生效）----------------
    ClipListLimit := 30          ; 临时放大上限以制造可滚动场景
    expectTotal := ClipItemCount() + 25
    Loop 25
        ClipAdd("条目" A_Index, false)
    Check(ClipItemCount() = expectTotal, "上限 30 时总条数应为 " expectTotal "，实际 " ClipItemCount())
    maxScroll := Max(1, expectTotal - 10 + 1)
    ; 重新取 hwnd：浮窗可能被「失焦自动关闭」回收过，旧 hwnd 已失效
    h := EnsureOpen()
    Check(CountVisible(ClipGui) = 10 * 4, "条目超过可见行数时仍只显示 10 行，实际 " CountVisible(ClipGui))
    Check(ClipScroll = 1, "初始滚动位置应为 1")

    ClipListOnKey(0x28, 0, 0, h)        ; ↓
    Check(ClipScroll = 2, "↓ 应下移一行")
    ClipListOnKey(0x26, 0, 0, h)        ; ↑
    Check(ClipScroll = 1, "↑ 应上移一行")
    ClipListOnKey(0x22, 0, 0, h)        ; PgDn
    Check(ClipScroll = Min(maxScroll, 11), "PgDn 应下翻一屏")
    ClipListOnKey(0x21, 0, 0, h)        ; PgUp
    Check(ClipScroll = 1, "PgUp 应上翻一屏")
    ClipListOnKey(0x23, 0, 0, h)        ; End
    Check(ClipScroll = maxScroll, "End 应跳到最底")
    ClipListOnKey(0x24, 0, 0, h)        ; Home
    Check(ClipScroll = 1, "Home 应回到最新")

    ; 滚轮：wParam 低位是按键状态、高位是有符号增量（120 的整数倍，向下为负）
    ; ⚠️ 必须用真实消息的形状（无符号 32 位）构造，否则测不出解码 bug：
    ;   真实向下滚一格是 0xFF880000（右移得 65416），而不是 64 位符号扩展的 -120
    before := ClipScroll
    ClipListOnWheel(WheelParam(-120), 0, 0, h)
    Check(ClipScroll = before + 1, "滚轮下滚应下移一行，实际 " ClipScroll)
    ClipListOnWheel(WheelParam(120), 0, 0, h)
    Check(ClipScroll = before, "滚轮上滚应回到原位，实际 " ClipScroll)
    Loop 60
        ClipListOnWheel(WheelParam(-120), 0, 0, h)   ; 一路滚到底，验证不越界
    Check(ClipScroll = maxScroll, "滚到底应停在最后一屏（" maxScroll "），实际 " ClipScroll)
    Check(ClipScroll = Floor(ClipScroll), "滚动位置应始终是整数，实际 " ClipScroll)
    ClipListOnKey(0x26, 0, 0, h)
    ClipListOnKey(0x26, 0, 0, h)
    Check(ClipScroll = maxScroll - 2, "到底后 ↑ 仍应可上移")
    ; 非本浮窗的按键一律不处理（消息回调必须自行按 hwnd 过滤）
    Check(ClipListOnKey(0x28, 0, 0, 0) = "", "非本浮窗的按键应原样交给系统")
    Check(ClipScroll = maxScroll - 2, "非本浮窗的按键不应改变滚动位置")

    ; ---------------- 本浮窗 hwnd 识别 ----------------
    EnsureOpen()
    Check(ClipIsOwnHwnd(h), "浮窗自身 hwnd 应识别为本浮窗")
    childHwnd := 0
    for c in GuiControls(ClipGui) {
        childHwnd := c.Hwnd
        break
    }
    Check(ClipIsOwnHwnd(childHwnd), "子控件 hwnd 应识别为本浮窗")
    Check(!ClipIsOwnHwnd(0), "0 应识别为非本浮窗")


    ; ---------------- 浮窗落位：指示器位置，且开启期间指示器让位 ----------------
    ; 需求：浮窗出现在输入法指示器的位置（光标右下方，偏移 IND_OFFSET_X/Y）；指示器在浮窗
    ;   打开期间隐藏、关掉浮窗再恢复 —— 占位 + 让位，取代早先「躲到光标左下方」的绕行方案。
    ; 回归：ClipListPosition 曾把「物理像素的光标 / 工作区」直接喂给 Gui.Move，而 AHK 会按
    ;   A_ScreenDPI/96 再缩放一次 → 125% 屏上浮窗落到光标坐标的 1.25 倍处（实测偏出约
    ;   290px），夹取也按错的边界算、右边会顶出屏幕。故这里同时钉住「落点相对光标」与「在
    ;   工作区内」，落位规则本身由单测（ClipPlacement）覆盖。
    ; 指示器就是本测试一并加载的 Indicator 模块，故这里断言真实的抑制计数：
    ; 打开置 1、关闭归 0（引用计数由该模块维护，成对调用是本模块的责任）。
    ClipListClose()
    ClipListOpen()
    OnMessage(0x0008, ClipListOnLostFocus, 0)     ; 测试进程无前台窗口，避免浮窗被回收
    Check(IndicatorCaptureSuppress && IndicatorCaptureSuppressCount = 1,
        "打开浮窗应抑制输入法指示器（浮窗占的正是它的位置），实际计数=" IndicatorCaptureSuppressCount)
    while ClipItemCount() > 0
        ClipSetTextByDisplay(1, "")
    ClipAdd("落位测试甲", false)
    ClipAdd("落位测试乙", false)
    ClipAdd("落位测试丙", false)
    ClipScroll := 1
    ClipListRender()                              ; 3 行 → 浮窗高度固定，落点可精确断言
    MonitorGetWorkArea(MonitorGetPrimary(), &pwl, &pwt, &pwr, &pwb)
    ; ① 光标在工作区右侧中部（右、下都放得下）→ 必须落在指示器位置：
    ;    浮窗左上角 = 光标 + (IND_OFFSET_X, IND_OFFSET_Y)，即指示器本来出现的那个点
    ;    （x 要给浮窗宽高留足余量：贴太右会被夹取，断言就测不到「指示器位置」本身了）
    cx := pwr - 800, cy := (pwt + pwb) // 2
    ClipListPosition(cx, cy)
    Sleep 80
    rr := CtrlRect(ClipGui.Hwnd)
    Check(Abs(rr.x - (cx + IND_OFFSET_X)) <= 2,
        "浮窗左缘应在光标右侧偏移处（左缘=" rr.x " 期望=" cx + IND_OFFSET_X "）")
    Check(Abs(rr.y - (cy + IND_OFFSET_Y)) <= 2,
        "浮窗上缘应在光标下方偏移处（上缘=" rr.y " 期望=" cy + IND_OFFSET_Y "）")
    ; ② 四角附近各来一发：无论怎么翻上 / 夹取，都必须整块落在工作区内
    for pos in [[pwl + 10, pwt + 10], [pwr - 10, pwt + 10], [pwl + 10, pwb - 10], [pwr - 10, pwb - 10]] {
        ClipListPosition(pos[1], pos[2])
        Sleep 60
        rr := CtrlRect(ClipGui.Hwnd)
        Check(rr.x >= pwl && rr.y >= pwt && rr.x + rr.w <= pwr && rr.y + rr.h <= pwb,
            "落位不得越出工作区（光标 " pos[1] "," pos[2] " 浮窗 " rr.x "," rr.y " " rr.w "x" rr.h "）")
    }
    ; ③ 落点只在打开时确定：之后每次渲染都按「打开时的光标锚点」算，不跟实时光标走 ——
    ;    否则点一下横在光标下的置顶 / 编辑按钮，浮窗就会整块跳到光标右下方（旧实现每次
    ;    渲染都重新取实时光标）。这里直接改锚点后调一次 auto 定位来验证：
    ;    落点必须跟着锚点走，而不是真实光标当时所在处。
    ax := pwl + 100, ay := pwt + 100
    ClipAnchorX := ax, ClipAnchorY := ay
    ClipListPosition()
    Sleep 80
    rr := CtrlRect(ClipGui.Hwnd)
    Check(Abs(rr.x - (ax + IND_OFFSET_X)) <= 2 && Abs(rr.y - (ay + IND_OFFSET_Y)) <= 2,
        "落点应按打开时的锚点算（左缘=" rr.x " 期望=" ax + IND_OFFSET_X "；上缘=" rr.y " 期望=" ay + IND_OFFSET_Y "）")
    ; ④ 关闭浮窗：指示器抑制计数必须归零（否则指示器一直不显示）
    ClipListClose()
    Check(!IndicatorCaptureSuppress && IndicatorCaptureSuppressCount = 0,
        "关闭浮窗应恢复输入法指示器（引用计数归零），实际计数=" IndicatorCaptureSuppressCount)
    ; 还原成打开态，供后续小节继续断言控件池
    ClipListOpen()
    OnMessage(0x0008, ClipListOnLostFocus, 0)

    ; ---------------- 关闭清理 ----------------
    Check(GuiControls(ClipGui).Length = poolSize,
        "反复渲染后控件总数不应增长（写 " poolSize " 读 " GuiControls(ClipGui).Length "）")
    ClipListClose()
    Check(!ClipGui, "浮窗应已关闭")
    Check(WinExist("ahk_id " h) = 0, "关闭后窗口不应残留")

    ; ---------------- 失焦自动关闭 ----------------
    ; 设计行为：AlwaysOnTop 浮窗不自动消失会一直压住别的窗口，故失焦即关。
    ; 真实焦点漂移不可控，这里直接投递 WM_KILLFOCUS 确定性复现
    ; （一律从 ClipboardListToggle / ClipListOpen 打开，确保 0x0008 钩子处于注册态）
    ClipListOpen()
    Check(ClipGui ? true : false, "重新打开浮窗以便验证失焦关闭")
    focusHwnd := ClipGui.Hwnd
    PostMessage(0x0008, 0, 0, focusHwnd)
    Sleep 120
    Check(!ClipGui, "失焦后浮窗应自动关闭")
    Check(WinExist("ahk_id " focusHwnd) = 0, "失焦关闭后窗口不应残留")
}

RunChecks()

; 清空数据后再退出：OnExit 的强制落盘只会写一个空文件，不会残留真实历史
ClipItems := []
ClipListClose()
try FileDelete(CLIP_STORE_FILE)
FileAppend "DONE failCount=" failCount "`n", resultFile
ExitApp failCount ? 1 : 0

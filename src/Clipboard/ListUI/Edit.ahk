; ==================================================================
; ListUI 子模块：Edit（由 ListUI.ahk 机械拆分，仅搬运、逻辑不变）
; ==================================================================
;
; 职责：进/出编辑态（窗口长高、输入框接管焦点、实时保存），以及粘贴出口
;       （行点击粘贴与编辑态「粘贴」按钮共用 ClipPasteText）。
;
; ⚠️ 本文件只允许顶层函数定义：不得出现任何顶层可执行语句（赋值 / SetTimer / OnMessage 等），
;    否则会插进 ListUI.ahk 顶部的常量与会话状态初始化序列中间，改变加载顺序。
;
; 依赖的模块级常量与会话全局全部在 ListUI.ahk 中定义，函数内以 global 声明访问。

; 「粘贴」动作（按钮与 Ctrl+Enter 共用）：先收尾（实时保存之外的去重 / 清空即删除），
; 再把编辑后的内容粘回原窗口
ClipEditPasteAndClose() {
    global ClipEditBox
    text := ClipEditBox.Value
    ClipEditLeave()
    ClipPasteText(text)
}

; ------------------------------------------------------------------
; 粘贴：写剪贴板 → 关闭浮窗 → 把焦点还给原窗口 → ^v
; plain=true 时先做纯文本清洗（去首尾空白），与原纯文本粘贴语义一致
; ------------------------------------------------------------------
ClipPasteRow(row, plain) {
    text := ClipGetTextByDisplay(row)
    if plain
        text := PlainTextClean(text)
    ClipPasteText(text)
}

; 粘贴指定文本（行点击粘贴与编辑态「粘贴」共用）；空文本直接返回，无内容可粘
ClipPasteText(text) {
    global ClipPrevHwnd
    if text = ""
        return
    ; 写不进剪贴板就别往下走：浮窗先关掉再发现没写进去，用户只会粘上一条旧内容
    if !ClipWriteClipboard(text) {
        TrayTip "无法写入剪贴板", "剪贴板正被其他程序占用，请稍后重试。", "IconX"
        return
    }
    target := ClipPrevHwnd
    ClipListClose()
    ; 目标窗口在打开浮窗后可能已经没了（被关掉 / 进程退出）：这时**不能照样发 ^v** ——
    ;   浮窗已销毁，焦点会落在别的窗口上，内容粘进用户没预期的程序，而且从界面上看不出来。
    ;   文本已经写进剪贴板，直接不发，让用户自己决定粘到哪。
    if !ClipPasteTargetAlive(target)
        return
    ; 回跳原窗口再发 ^v：浮窗抢过焦点，直接发送会粘到浮窗自己身上
    if target {
        SetWinDelay(-1)
        WinActivate("ahk_id " target)
        SetWinDelay(20)
        Sleep 60
    }
    ; 埋点：Ctrl+Enter 触发的粘贴，此刻物理 Ctrl 往往还按着 —— 记一条，日后对上「Ctrl 像被按住」
    ;   的时间点（Send "^v" 本身是原子的 down/up 序列，不会把 Ctrl 留在按下状态）
    if GetKeyState("Ctrl", "P")
        DiagLog("粘贴: 发送 ^v 时物理 Ctrl 仍按下")
    Send "^v"
}

; 目标窗口还能不能收这次 ^v。
;   · 没记录过目标（0：例如由别的路径直接调 ClipPasteText）：无从判断，交给当前焦点，尽力而为；
;   · 记录过就必须仍然存在 —— 不在就不发（理由见 ClipPasteText）。
;   ⚠️ 不能拿 WinActivate 的返回值代替判断：窗口不存在时它只是「没激活成功」，而焦点这时
;     可能已经自动落到别的窗口上，照样发 ^v 就粘错地方。
ClipPasteTargetAlive(target) {
    if !target
        return true
    return WinExist("ahk_id " target) ? true : false
}

; ------------------------------------------------------------------
; 编辑态：整窗切换为「顶部标题条（`编辑 · 第 N 条` + 实时字数）+ 输入卡片 + 底部操作条」
;   （控件在 ClipListBuildControls 里一次建好，这里只负责显隐与取值）
; 为什么不用行内编辑：30px 行高放不下多行输入与光标，且一次只改一条时
; 整窗切换比在行内塞控件更省心，误触概率也更小
; ------------------------------------------------------------------
ClipListEnterEdit(row) {
    global ClipGui, ClipEditing, ClipEditRow, ClipEditBox, ClipHoverRow, ClipHoverTip, ClipEditItem
    global ClipTweenFrom, ClipLastRect
    if !ClipGui || ClipEditing
        return
    it := ClipItemByDisplay(row)
    if !it
        return
    ; 记下当前矩形：下面的渲染会从它补间到编辑态矩形（钉边 + 淡入，见 ClipListPosition / ClipTransitionStart），
    ;   而不是按新高度重算落点（那会在屏幕下半部整窗翻面）
    ClipTweenFrom := ClipLastRect
    ClipEditing := true
    ClipEditRow := row
    ; 按**对象引用**记住在编辑哪一条：实时保存要写回它，而显示行号在编辑期间可能漂移
    ;   （比如浮窗自己写剪贴板 / 其它路径加了条目），按行号写会改到别人身上
    ClipEditItem := it
    ; 进编辑态前的悬停态一律清掉：列表行悬停不再有意义，操作条按钮也不该带着上次的高亮
    ClipHoverRow := 0
    ClipHoverTip := ""
    ClipTooltipClear()      ; 进编辑态时悬停的行内按钮已隐藏，其提示也要收起
    ClipPaintTips()
    ; Text 属性原样存取不翻译换行；多行输入要用 Value（内部走 CRLF 转换）
    ClipEditBox.Value := it.text
    ClipEditBox.Visible := true
    ClipListRender()
    ClipEditHeadRefresh()
    ; 文本（可能很长）已经进控件了，这时才谈得上「是否超出可视区」→ 决定滚动条是否出现
    ClipEditScrollbarSync()
    ClipEditBox.Focus()
    ; 光标放到开头，并清掉 WM_SETTEXT 带来的「全选」（否则接着输入会把整条内容替换掉）：
    ; 直接发 EM_SETSEL(0xB1)，不走注入按键 —— 注入按键在某些输入状态下根本到不了控件
    ; （本机实测 Send 的按键对任何窗口都不生效，而 SendMessage 直投消息有效）
    SendMessage(0x00B1, 0, 0, ClipEditBox)
}

; 离开编辑态（「返回」按钮 / Esc / 「粘贴」按钮 / 关窗前的收尾，全部走这里）：
;   · 文本实时落过库了，这里补的是「只能离开时才算得准」的那几件事 —— 空文本 = 删除该条、
;     去重、超长截断、上限裁剪（数据层 ClipSetTextByItem 一次做掉）；
;   · 空文本特意推迟到这一刻才删：实时保存期间「全选重打」的中途空档不能把条目删掉；
;   · 幂等：已经不在编辑态就是空操作，故「粘贴」之后再跟一次关窗不会重复写库。
ClipEditLeave() {
    global ClipGui, ClipEditing, ClipEditRow, ClipEditItem, ClipEditBox, ClipHoverTip
    global ClipTweenFrom, ClipLastRect
    if !ClipEditing
        return
    ; 退编辑态同样走补间（钉边 + 淡入）：先记下当前矩形，下面的渲染从它出发
    ClipTweenFrom := ClipLastRect
    it := ClipEditItem
    text := ClipEditBox.Value
    ; 先退出编辑态再写库：写库末尾会回调 ClipListRefreshIfOpen 重绘，此时编辑界面已收，
    ;   浮窗才会画回列表（与早期「保存」同一条理由）
    ClipEditing := false
    ClipEditItem := 0
    ClipHoverTip := ""
    ClipTooltipClear()      ; 退编辑态时操作条按钮已隐藏，其提示也要收起
    ClipPaintTips()
    ClipEditHide()
    ; 文本与库里一致就不写库：免得每次进出编辑都触发一次改写 + 去重 + 落盘调度
    ; ⚠️ 用 !== 而不是 !=：AHK v2 的 != 不区分大小写，只改了大小写会被判成「没改动」而不落库
    if it && text !== it.text {
        ; 写库被拒（条目已被别的路径删掉 / 被上限裁掉）也要把浮窗画回列表，不能停在编辑界面
        if !ClipSetTextByItem(it, text)
            ClipListRender()
    } else if ClipGui {
        ClipListRender()
    }
}

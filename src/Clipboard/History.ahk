; ==================================================================
; 剪贴板列表 —— 数据层（采集 / 去重 / 置顶 / 编辑 / 裁剪，不含 UI）
; 数据模型：ClipItems 数组，每项 {ts, pinned, text, truncated}
; 关键不变式：ClipItems 永远保持「新→旧」的新近顺序，与是否置顶无关。
;   显示顺序（置顶项在前、组内仍是新→旧）一律由 ClipDisplayOrder 派生，
;   所以置顶/取消置顶不需要移动任何条目 —— 取消置顶能自然回到原来的时间位置。
;   （早期把 ClipItems 直接压成显示顺序，导致「置顶再取消」会把该条永久提到最前。）
; 对象引用：ClipDisplayOrder 返回的新数组里装的是与 ClipItems 同一批对象引用，
;   故「取显示行 -> 改属性」会直接作用到真正的那一条，无需按对象身份回查。
;   也正因如此，全模块都不做对象比较（AHK 的 == 对对象是按值比较，
;   同秒同文的两条会被误判成同一条）。
; 「显示行号 -> ClipItems 下标」的换算统一走 ClipDisplayIndex（纯函数，可单测）。
; 浮窗（ListUI.ahk）只调用本文件函数，不直接改数组。
; ==================================================================

; 历史项数组（全局唯一数据源）
ClipItems := []

; 自写抑制标记：程序自己往剪贴板写文本时会触发 OnClipboardChange，
; 该事件必须忽略，否则「粘贴某条历史」会把它当成新采集，列表越用越乱
ClipSelfWriteText := ""

; 重复内容是否移到顶部（true）；置 false 则重复内容直接忽略、不新增
CLIP_DEDUP_MOVE_TO_TOP := true

; ------------------------------------------------------------------
; 初始化：载入落盘历史 + 注册剪贴板变化监听 + 注册退出落盘
; 由 Main.ahk 显式调用（刻意不放在文件顶层）：
; 顶层执行会连带触发 OnClipboardChange 副作用，污染单测与加载检查
; ------------------------------------------------------------------
InitClipboardHistory() {
    global ClipboardListEnabled, ClipItems
    if !ClipboardListEnabled {
        DebugLog("剪贴板: 列表功能已关闭，不采集历史")
        return
    }
    ; & 按引用传入：ClipStoreLoad 的形参是输出参数，直接传数组名会抛
    ; 「requires a variable reference, but received an Array」
    ClipStoreLoad(&ClipItems)
    ; 读回的记录可能多于当前上限（换过配置 / 置顶项不计入上限），此处统一裁剪一次
    ClipNormalize()
    OnClipboardChange(ClipOnClipboardChange)
    ClipHistoryHookExit()
    DebugLog("剪贴板: 历史监听已启动，当前 " ClipItems.Length " 条，非置顶上限 " ClipListLimit)
}

; 退出落盘只注册一次：设置页来回开关会反复调用启用入口，重复 OnExit 会让同一函数挂多份
global ClipHistoryExitHooked := false
ClipHistoryHookExit() {
    global ClipHistoryExitHooked
    if ClipHistoryExitHooked
        return
    OnExit ClipHistoryOnExit
    ClipHistoryExitHooked := true
}

; 退出前强制落盘（先注销监听，避免退出流程中再被回调）
ClipHistoryOnExit(*) {
    try OnClipboardChange(ClipOnClipboardChange, 0)
    ClipStoreFlush()
}

; ------------------------------------------------------------------
; 运行期启停（设置页即时生效用）
;   开：载入落盘历史 + 注册剪贴板监听（浮窗本身仍由热键打开）
;   关：注销监听 + 立即落盘 + 关掉已打开的浮窗（不关会留下一个不再更新的旧列表）
; ------------------------------------------------------------------
ClipboardSetEnabled(on) {
    global ClipboardListEnabled, ClipItems
    if (on = ClipboardListEnabled)
        return
    ClipboardListEnabled := on
    if on {
        ClipStoreLoad(&ClipItems)
        ClipNormalize()
        OnClipboardChange(ClipOnClipboardChange)
        ClipHistoryHookExit()
        DebugLog("剪贴板: 历史监听已启用，当前 " ClipItems.Length " 条")
        return
    }
    try OnClipboardChange(ClipOnClipboardChange, 0)
    ClipStoreFlush()
    try ClipListClose()
    DebugLog("剪贴板: 历史监听已关闭")
}

; ------------------------------------------------------------------
; 剪贴板变化回调
; AHK v2 的 OnClipboardChange 只传一个参数（变化类型码），不传新内容：
; 写成两个参数的回调会被判为 "Invalid callback function" 而注册失败
; ------------------------------------------------------------------
ClipOnClipboardChange(changeType) {
    ; 一次外部复制通常触发多次事件，且第一次事件里读到的可能还是旧内容
    ; （应用先 OpenClipboard、再 EmptyClipboard/SetClipboardData，消息早于数据就位）。
    ; 因此不在事件里直接采集，改为防抖后统一读一次：既躲开旧内容，也合并连续复制
    SetTimer ClipCollectFromClipboard, -80
}

; 防抖到期：真正读一次剪贴板并入库（读失败 / 非文本静默跳过，不算异常）
ClipCollectFromClipboard() {
    global ClipSelfWriteText
    ; 自写抑制只在**本次采集**有效：无论本次读取成败、内容是否命中，都先把标志清掉。
    ;   以前是「只有内容完全相等才清」，于是一次不匹配（自写后 80ms 内别的程序又改了
    ;   剪贴板、或写剪贴板失败）就会让标志永久非空 —— 此后每次外部复制都被当成自写吞掉，
    ;   历史静默停摆，既没提示也没有日志线索，只能靠重启自愈。
    ;   清标志必须放在读剪贴板**之前**：读失败（剪贴板被别的进程锁着）时也要清，
    ;   否则「无条件清」只在读成功的那半边成立。
    pending := ClipSelfWriteText
    ClipSelfWriteText := ""
    text := ""
    try {
        text := A_Clipboard
    } catch {
        return   ; 剪贴板瞬时无可读文本（图片/文件等），本工具只收文本
    }
    if text = ""
        return
    if (pending != "" && text = pending)
        return   ; 自己刚写进剪贴板的那一条，不入库
    ClipAdd(text, false)
}

; ------------------------------------------------------------------
; 新增一条历史（pinned=true 即「置顶收藏」）
; - 纯空白文本不入库（复制空行/空格没有保留价值）
; - 重复内容「移到顶部」而不是新增；CLIP_DEDUP_MOVE_TO_TOP 置 false 则重复直接忽略
; ------------------------------------------------------------------
ClipAdd(text, pinned) {
    global ClipItems
    if PlainTextClean(text) = ""
        return
    dupIdx := 0            ; 0 = 未找到（ClipItems 为 1 起始下标，0 可当哨兵）
    for i, it in ClipItems {
        ; ⚠️ 必须用 ==（区分大小写）：`=` / `!=` 在 AHK v2 里是**不区分大小写**的比较，
        ;    用它做去重会把 "Hello" 与 "hello" 判成同一条（复制后者就把前者删掉）。
        if it.text == text {
            dupIdx := i
            break
        }
    }
    if dupIdx {
        if !CLIP_DEDUP_MOVE_TO_TOP
            return
        ; 重复内容若此前被置顶，不静默取消用户的置顶意图
        pinned := pinned || ClipItems[dupIdx].pinned
        ClipItems.RemoveAt(dupIdx)
    }
    ; 新条目一律插在最前（= 最新）。置顶与否只影响派生出来的显示视图，
    ; 不在这里挪位置，这样取消置顶能准确回到原来的时间位置
    ClipItems.InsertAt(1, ClipNewItem(FormatTime(A_Now, "yyyyMMddHHmmss"), pinned, text))
    ClipNormalize()
    ClipStoreScheduleSave()
    ClipListRefreshIfOpen()
}

; ------------------------------------------------------------------
; 置顶 / 取消置顶（行号为用户在浮窗里看到的行号，从 1 开始）
; 只翻转标志位，不移动条目：显示顺序是派生的，重排由 ClipNormalize 后的
; ClipDisplayOrder 自然完成，取消置顶即回到原时间位置
; refresh=false：只改数据、不渲染 —— 供浮窗的滑动过渡（ClipPinToggleAnimated）先翻转、
;   再由补间收口时统一渲染（默认 true 保持原语义，单测 / 其它调用方不受影响）
; ------------------------------------------------------------------
ClipTogglePinByDisplay(row, refresh := true) {
    it := ClipItemByDisplay(row)
    if !it
        return false
    it.pinned := !it.pinned
    ClipNormalize()
    ClipStoreScheduleSave()
    if refresh
        ClipListRefreshIfOpen()
    return true
}

; ------------------------------------------------------------------
; 编辑某条：新文本为空串视为删除该条
; 返回 false 表示行号已失效（浮窗未刷新过）
; ------------------------------------------------------------------
ClipSetTextByDisplay(row, newText) {
    global ClipItems
    ; 行号是显示行号，删除时要换算成 ClipItems 的新近下标
    k := ClipDisplayIndex(ClipItems, row)
    if !k
        return false
    return ClipSetTextAt(k, newText)
}

; 同上，但按**条目对象**定位（编辑态实时保存后的收尾用）。
; 为什么不直接用显示行号：编辑期间历史可能又被改动（浮窗自己写剪贴板、其它路径加条目），
;   行号会整体漂移，按行号写会把别的条目改掉；对象引用不会。
ClipSetTextByItem(it, newText) {
    global ClipItems
    k := ClipItemIndex(ClipItems, it)
    if !k
        return false
    return ClipSetTextAt(k, newText)
}

; 实时保存（编辑态每敲一个字就落一次库）：只改文本本身，**不做**去重 / 上限裁剪这类结构性收拾 ——
;   它们由离开编辑态时的 ClipSetTextByItem 统一做一次。理由：边打字边收拾太吓人，内容瞬间与
;   别的条目相同时就会把对方删掉，而用户接着往下打字也不会把它变回来。
; 不重绘：编辑态下浮窗画的是编辑界面，列表重绘没有意义（也不该在打字路径上做整表重画）。
ClipSetItemTextLive(it, newText) {
    global ClipItems
    if !ClipItemIndex(ClipItems, it)
        return false
    ClipSetItemText(it, newText)
    ClipStoreScheduleSave()
    return true
}

; 改写 ClipItems 第 k 条（内部收口：空文本即删除、去重、上限裁剪、落盘调度、重绘）
ClipSetTextAt(k, newText) {
    global ClipItems
    it := ClipItems[k]
    if newText = "" {
        ClipItems.RemoveAt(k)
    } else {
        ClipSetItemText(it, newText)
        ; 改写后若与别的条目重复：保留被编辑的这条，摘掉其余同文项。
        ; 倒序遍历删除：正序边遍历边删会让下标错位（AHK 的 for-in 也扛不住中途删除）
        i := ClipItems.Length
        while i >= 1 {
            ; 同上去重口径：区分大小写（"Hello" 与 "hello" 是两条不同内容）
            if (i != k && ClipItems[i].text == it.text) {
                ClipItems.RemoveAt(i)
                if i < k
                    k -= 1
            }
            i -= 1
        }
    }
    ClipNormalize()
    ClipStoreScheduleSave()
    ClipListRefreshIfOpen()
    return true
}

; 只把文本写进条目（含超长截断标记），不落盘、不重绘：实时保存与正式改写共用这一段
ClipSetItemText(it, newText) {
    it.truncated := StrLen(newText) > CLIP_MAX_ITEM_CHARS
    it.text := it.truncated ? SubStr(newText, 1, CLIP_MAX_ITEM_CHARS) : newText
}

; 按对象引用找下标（0 = 不在列表里）
; ⚠️ 必须比**对象引用**，不能比 `it.text` 之类的值：内容相同的另一条是另一条（同秒同文的两条
;   内容完全一样）。实测本机 AHK v2 里对象用 `==` 与 `=` 都是比引用（`{x:1} == {x:1}` 为 0、
;   同一个对象为 1），这里写 `==` 只是显式表达「比身份」的意图。
ClipItemIndex(items, it) {
    if !IsObject(it)
        return 0
    loop items.Length {
        if items[A_Index] == it
            return A_Index
    }
    return 0
}

; ------------------------------------------------------------------
; 取显示第 row 行的条目对象（越过返回 0）
; 返回的是与 ClipItems 同一批对象引用，调用方直接改属性即可落回真实数据
; ------------------------------------------------------------------
ClipItemByDisplay(row) {
    global ClipItems
    if row < 1 || row > ClipItems.Length
        return 0
    return ClipDisplayOrder(ClipItems)[row]
}

; ------------------------------------------------------------------
; 读某条完整文本（按浮窗行号）
; ------------------------------------------------------------------
ClipGetTextByDisplay(row) {
    it := ClipItemByDisplay(row)
    return it ? it.text : ""
}

; 某条是否已置顶（浮窗刷新按钮图标时用）
ClipIsPinnedByDisplay(row) {
    it := ClipItemByDisplay(row)
    return it ? it.pinned : false
}

; ------------------------------------------------------------------
; 归一化：先按保留时间清过期项，再按条数上限裁剪
; ClipItems 保持「新→旧」新近顺序，故直接在它上面裁剪即等价于
; 「置顶项全留 + 普通项留最新 N 条」（普通项在新近顺序里天然是最新在前）
; 两步都是「只删不增」且只删更旧的普通项，先后顺序不影响结果
; 任何改动 ClipItems 的路径在收尾处都要过一遍
; ------------------------------------------------------------------
ClipNormalize() {
    global ClipItems, ClipListLimit, ClipKeepDays
    ClipItems := ClipApplyLimit(ClipItems, ClipListLimit)
    ClipItems := ClipApplyKeepDays(ClipItems, ClipKeepDays, A_Now)
}

; ------------------------------------------------------------------
; 打开浮窗时的过期清理：按保留时间裁一遍，确有删除才调度落盘
; 启动（InitClipboardHistory）与新增（ClipAdd）两条路径已各走一次 ClipNormalize，
; 这里补的是「脚本长期挂着、期间没新增」时打开浮窗仍能看到过滤后的列表
; ------------------------------------------------------------------
ClipExpireNow() {
    global ClipItems
    before := ClipItems.Length
    ClipNormalize()
    if ClipItems.Length != before
        ClipStoreScheduleSave()
}

; ------------------------------------------------------------------
; 当前条数（UI 只经此读，不直接摸 ClipItems）
; ------------------------------------------------------------------
ClipItemCount() {
    global ClipItems
    return ClipItems.Length
}

; ------------------------------------------------------------------
; 自写剪贴板：写前登记内容，供 ClipCollectFromClipboard 的抑制逻辑识别
; ------------------------------------------------------------------
ClipWriteClipboard(text) {
    global ClipSelfWriteText
    ; 写失败（别的进程正持有剪贴板）必须能被看见：以前没有 try，异常被全局 OnError 吞掉，
    ;   用户侧就是「点了某一行，浮窗一动不动、什么都没粘上」，日志里也没有记录；
    ;   而抑制标志已经置上，还会连带让采集停摆（见 ClipCollectFromClipboard）。
    try {
        A_Clipboard := text
    } catch as err {
        ClipSelfWriteText := ""
        DebugLog("剪贴板: 写入剪贴板失败 - " err.Message)
        return false
    }
    ; 写完再置标志：失败路径不留残留
    ClipSelfWriteText := text
    return true
}

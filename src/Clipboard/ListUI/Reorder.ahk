; ==================================================================
; ListUI 子模块：Reorder（由 ListUI.ahk 机械拆分，仅搬运、逻辑不变）
; ==================================================================
;
; 职责：置顶/取消置顶时条目换位的滑动动画（目标位置 → 逐帧补间 → 收位），
;       以及配套的 Z 序抬升、位置回填与形变衔接（ClipFadeRelayout）。
;
; ⚠️ 本文件只允许顶层函数定义：不得出现任何顶层可执行语句（赋值 / SetTimer / OnMessage 等），
;    否则会插进 ListUI.ahk 顶部的常量与会话状态初始化序列中间，改变加载顺序。
;
; 依赖的模块级常量与会话全局全部在 ListUI.ahk 中定义，函数内以 global 声明访问。

; ------------------------------------------------------------------
; 置顶 / 取消置顶的重排过渡（仅**鼠标点击**走这里；数据层 ClipTogglePinByDisplay 仍是纯翻转）
; 为什么需要：点置顶后条目会从原行**瞬移**到最上面，硬切太突兀。这里让它滑过去，分两种情况：
;   · 可见区内一次**纯置换**（重排前后可见的是同一批条目，只是顺序变了）→ 逐行从旧位补间到新位，
;     内容（序号 / 图钉态 / 配色）等落定后再统一重挂，避免「滑到一半就换脸」；
;   · 可见集变了（条目移出 / 移入可见区，例如浮窗已滚动）→ 退回「压暗换脸再淡入」，与进出编辑态同一套观感。
; 不在这里做的情况：编辑态没有列表行、控件尚未建好（窗口期），都直接走数据层（其内部会渲染）。
; ⚠️ 滑动期间任何一次普通渲染都会先 ClipReorderSettle 收尾（见 ClipListRender 开头），
;   否则会把内容重挂到停在半路的控件上（位置与内容对不上）。
; ⚠️ 被搬动的那一行在滑动前会被提到**所有行之上**（见 ClipRaiseRowZ）：行是一个个不透明子控件、
;   z 序按槽位固定，点下面某行置顶时它正好在最底层，否则会一路从别的行**下面**钻过去、每穿过一行
;   就被切掉半个字（实测抓帧：两行的序号/文字在同一个 32px 行带里互相压住）。
; ------------------------------------------------------------------
ClipPinToggleAnimated(row) {
    global ClipGui, ClipBuilt, ClipEditing, ClipScroll, ClipReorder
    if !ClipGui || !ClipBuilt || ClipEditing {
        ClipTogglePinByDisplay(row)
        return
    }
    ; 上一次滑动还没落定：先收尾，别把「半路的控件位置」当成重排前的基准
    if ClipReorder
        ClipReorderSettle()
    ; 记下重排前的可见条目（按槽位顺序，对象引用）
    before := []
    Loop CLIP_VISIBLE_ROWS {
        it := ClipItemByDisplay(ClipScroll + A_Index - 1)
        if !it
            break
        before.Push(it)
    }
    ; 数据层翻转，但先不渲染（渲染交给下面的滑动 / 淡入收口）
    if !ClipTogglePinByDisplay(row, false)
        return
    targets := ClipReorderTargets(before)
    if !targets {
        ClipFadeRelayout()               ; 可见集变了：淡入换脸
        return
    }
    ClipReorderStart(targets)
}

; 重排后的可见条目应与重排前是同一批（只是顺序不同）。是则返回「每个槽位要滑到的目标槽位」，
; 否则返回 0。条目是对象引用，用 ObjPtr 比身份（不能比值：同秒同文的两条内容一模一样）。
ClipReorderTargets(before) {
    global ClipScroll
    after := []
    Loop CLIP_VISIBLE_ROWS {
        it := ClipItemByDisplay(ClipScroll + A_Index - 1)
        if !it
            break
        after.Push(it)
    }
    if after.Length != before.Length
        return 0
    idx := Map()
    Loop after.Length
        idx[ObjPtr(after[A_Index])] := A_Index
    targets := []
    for b in before {
        p := ObjPtr(b)
        if !idx.Has(p)
            return 0
        targets.Push(idx[p])
    }
    return targets
}

; 起一段滑动补间：targets[i] = 第 i 个槽位的内容重排后应去的槽位（1 起始）
ClipReorderStart(targets) {
    global ClipReorder
    global CLIP_REORDER_FRAMES, CLIP_REORDER_MS, CLIP_REORDER_EASE
    moving := false
    carried := 1, travel := 0
    for i, tgt in targets {
        d := Abs(tgt - i)
        if (d > 0)
            moving := true
        if (d > travel) {                 ; 行程最长的那个槽位就是「被搬动的那一行」（置顶 / 取消置顶各只一个）
            travel := d
            carried := i
        }
    }
    if !moving {                          ; 顺序没变：不需要动画，直接渲染
        ClipListRender()
        return
    }
    ClipReorder := {targets: targets}
    ClipReorder.tween := AnimTweenNew({total: CLIP_REORDER_FRAMES, step: CLIP_REORDER_MS
        , ease: CLIP_REORDER_EASE, tick: ClipReorderFrame, done: ClipReorderSettle})
    ClipRaiseRowZ(carried)                ; 先提层再起动画：第一帧就是「卡片在上层」的样子
    AnimTweenRun(ClipReorder.tween)
}

; 把某个槽位的 4 个控件提到**所有行之上**（四根外框线若本就在行之上，则仍留在它们之下）。
; 静止时行与行不重叠、z 序无意义；只有滑动穿越才看得见，故只在起滑动时提一次，落定**不用**还原：
;   · 静止的各行 y 互不重叠 → 谁高谁低不影响显示，也不影响命中测试（点到的仍是那一行自己的控件）；
;   · 下一次滑动会把自己那一行提到「四根外框线之下、其余行之上」，仍然压住上一次提起来的行。
ClipRaiseRowZ(slot) {
    global ClipRows
    if (!IsObject(ClipRows) || slot < 1 || slot > ClipRows.Length)
        return
    ref := ClipZRefAboveRows()
    SWP := 0x0001 | 0x0002 | 0x0010      ; NOSIZE | NOMOVE | NOACTIVATE
    c := ClipRows[slot]
    try {
        for ctrl in [c.bg, c.pin, c.plain, c.edit]
            DllCall("SetWindowPos", "ptr", ctrl.Hwnd, "ptr", ref, "int", 0, "int", 0, "int", 0, "int", 0, "uint", SWP)
    }
}

; 见 ClipRaiseRowZ：返回「插在它后面 = 仍在四根外框线之下、但在所有行之上」的参考窗口（0 = 提到最上层）。
; 不去赌 AHK 的子控件 z 序约定（仓库里踩过坑，见 lessons-learned），而是直接问系统当前谁在上层：
; 沿子窗口链从最上层往下走，只要还是外框线就记下、碰到非外框线就停 —— 记下的最后一根就是「最低那根外框线」。
; 若最上层子窗口根本不是外框线（说明外框线本就不在行之上），退回 HWND_TOP：
; 两种情况都保持外框线原有的可见性，不会因为一次滑动凭空多出一圈边框。
ClipZRefAboveRows() {
    global ClipGui, ClipFrame
    if (!ClipGui || !IsObject(ClipFrame))
        return 0
    GW_CHILD := 5, GW_HWNDNEXT := 2
    isFrame := Map()
    for f in ClipFrame
        if f
            isFrame[f.Hwnd] := true
    h := DllCall("GetWindow", "ptr", ClipGui.Hwnd, "uint", GW_CHILD, "ptr")   ; 最上层子窗口
    ref := 0
    while (h && isFrame.Has(h)) {
        ref := h
        h := DllCall("GetWindow", "ptr", h, "uint", GW_HWNDNEXT, "ptr")       ; 往下走一层
    }
    return ref
}

; 推一帧：定时器（见 Common\Anim.ahk）与测试手工推帧共用 AnimTweenStep 这**一条**推进路径。
;   测试为去掉时序依赖而直接调本函数（见 test\Clipboard\test_clip_list_gui.ahk）；
;   落定后 ClipReorder 归 0，再调是空操作。
ClipReorderTick() {
    global ClipReorder
    if ClipReorder
        AnimTweenStep(ClipReorder.tween)
}

; 每帧：只动**位置**（内容等落定后由 ClipReorderSettle 统一重挂，避免滑到一半就换脸）
ClipReorderFrame(tw, t, e) {
    global ClipReorder, ClipRows, CLIP_ROW_H
    st := ClipReorder
    if !st
        return
    try {
        for i, tgt in st.targets {
            if (tgt = i)
                continue
            ; 起点 = 规范行位（i-1），终点 = 目标槽位（tgt-1）；Move 用的逻辑坐标与建控件时同一套
            y := Round((i - 1) * CLIP_ROW_H + (tgt - i) * CLIP_ROW_H * e)
            slot := ClipRows[i]
            slot.bg.Move(, y)
            slot.pin.Move(, y)
            slot.plain.Move(, y)
            slot.edit.Move(, y)
        }
    } catch {
        ClipReorderSettle()               ; 窗口被别的路径销毁：静默收尾，别让定时器反复报错
    }
}

; 收尾：控件归回规范行位 + 按新顺序重挂内容。两步在同一执行步内完成（不返回消息循环），故不闪。
; 归位后每个 y 上显示的仍是同一条（补间终点就是它该在的位置），所以「归位 + 重挂」看着是静止的。
; 幂等（没有滑动时是空操作），故 ClipListRender / 滑动起点 / 推帧收尾都能直接调。
ClipReorderSettle() {
    global ClipReorder
    if !ClipReorder
        return
    AnimTweenStop(ClipReorder.tween)
    ClipReorder := 0
    ClipRestoreRowPositions()
    ClipListRender()
}

; 关窗专用：只撤定时器与状态，**不动控件**（窗口马上销毁，此时移动只会闪一下）
ClipReorderAbort() {
    global ClipReorder
    if ClipReorder
        AnimTweenStop(ClipReorder.tween)
    ClipReorder := 0
}

; 把每个槽位的四个控件挪回规范行位（内容由随后的 ClipListRender 重挂）
ClipRestoreRowPositions() {
    global ClipRows, CLIP_ROW_H
    Loop CLIP_VISIBLE_ROWS {
        if (A_Index > ClipRows.Length)     ; 控件池已丢弃（关窗窗口期）：无可归位
            break
        slot := ClipRows[A_Index]
        y := (A_Index - 1) * CLIP_ROW_H
        try {
            slot.bg.Move(, y)
            slot.pin.Move(, y)
            slot.plain.Move(, y)
            slot.edit.Move(, y)
        }
    }
}

; 可见集变化（条目移出 / 移入可见区）时的兜底过渡：压暗 → 换内容 → 淡回，硬切发生在最暗的一帧。
; 复用进出编辑态的补间，只是 from == to（窗口不改变形）；没有可用矩形时退化为直接渲染。
ClipFadeRelayout() {
    global ClipGui, ClipLastRect
    if !ClipGui || !ClipLastRect {
        ClipListRender()
        return
    }
    ClipTransitionStart(ClipLastRect, ClipLastRect)
    ClipListRender()
}

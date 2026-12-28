; ==================================================================
; Editor 子模块：Lifecycle（由 Editor.ahk 机械拆分，仅搬运、逻辑不变）
; ==================================================================

; ------------------------------------------------------------------
; 编辑窗最小化 / 还原：同步覆盖层（边框 / 工具栏 / 蒙版）可见性
; 编辑器虽无标题栏，仍可从任务栏最小化；覆盖层都是独立顶层窗口(+AlwaysOnTop)，
; 不跟随宿主最小化，不处理就会在桌面上残留边框与工具栏（与钉屏同一根因，见 Pin.ahk 的 PinSizeChanged）。
; 直接复用保存框那套隐藏/恢复流程（覆盖层集合完全一致，且恢复只依赖缓存坐标，不查询分层窗口位置）。
; WM_SIZE 的 wParam：1=SIZE_MINIMIZED，0=SIZE_RESTORED，2=SIZE_MAXIMIZED；
; 注册时机见 ShowEditor（覆盖层就绪后注册，避免初始化期间提前显现）
; ------------------------------------------------------------------
EditorSizeChanged(wParam, lParam, msg, hwnd) {
    global EditorHwnd
    if (hwnd != EditorHwnd)
        return
    if (wParam = 1)
        EditorHideOverlaysForDialog()
    else
        EditorRestoreOverlaysForDialog()
}

EditorEscClose(*) {
    global EditorResult
    EditorResult := "cancel"
}

; ------------------------------------------------------------------
; 关闭编辑窗的悬浮工具栏与相关回调，保留编辑窗本身（蒙版/边框由 EditorOverlayCleanup 处理）
; 幂等，可安全重复调用；fadeMs>0 时工具栏渐隐后再销毁（编辑 → 钉住过渡用），调用立即返回
; ------------------------------------------------------------------
EditorCloseOverlays(fadeMs := 0) {
    global EditorToolbar, EditorColorToolbar
    global EditorToolButtons, EditorColorSwatches, EditorSwatchFrames
    global ToolbarHoverActive, ToolbarHoverAux
    global EditorDragging
    SetTimer EditorDragTick, 0
    _ToolbarTransitionStop()  ; 先中止过渡动画：row2 分层中，动画途中 Destroy 偶发死锁
    ; 悬停提示条是全局单例窗，与工具栏生命周期无关：点按钮的那一刻鼠标正悬停在按钮上，
    ; 提示条可见；不先收掉就会在工具栏消失后残留一拍（同样的残留问题见 Select.ahk _DestroyOverlays）
    ToolbarTipHide()
    tbList := []
    if EditorToolbar {
        ; 工具栏销毁后悬停分发不再转发到其状态实例（防止 ToolbarHoverActive 悬空引用）
        if IsObject(EditorToolbar.HoverState) && ToolbarHoverActive = EditorToolbar.HoverState
            ToolbarHoverActive := 0
        try EditorToolbar.HoverState.ClearTransient()  ; 先取消渐变/清理暂存，避免 Map 残存控件引用
        tbList.Push(EditorToolbar)
        EditorToolbar := 0
    }
    if EditorColorToolbar {
        if IsObject(EditorColorToolbar.HoverState) && ToolbarHoverAux = EditorColorToolbar.HoverState
            ToolbarHoverAux := 0
        try EditorColorToolbar.HoverState.ClearTransient()
        tbList.Push(EditorColorToolbar)
        EditorColorToolbar := 0
    }
    for tb in tbList
        ToolbarFadeOutDestroy(tb, fadeMs)
    EditorToolButtons := Map()
    EditorColorSwatches := []
    EditorSwatchFrames := []
    EditorDragging := false
}

; ------------------------------------------------------------------
; 销毁编辑器持有的覆盖层（蒙版 + 边框），幂等
; 就地钉屏时蒙版单独销毁、边框转移给钉屏会话，本函数不参与
; ------------------------------------------------------------------
EditorOverlayCleanup() {
    global EditorMaskOv, EditorBorders
    MaskOverlayDestroy(EditorMaskOv)
    BorderStripsDestroy(EditorBorders)
    EditorMaskOv := 0
    EditorBorders := []
}

; ------------------------------------------------------------------
; 清理编辑窗资源（幂等，可安全重复调用）
; ------------------------------------------------------------------
EditorCleanup() {
    global EditorGui, EditorHwnd, EditorWorkBitmap, EditorBaseBitmap
    global EditorPending, EditorResult, EditorAnnotations, EditorBgBitmap, EditorBgBase
    global EditorCircleCursor
    EditorTextEnd()   ; 防御：若存在未结束的文本输入会话，销毁覆盖窗并注销消息
    ; 消息钩子统一注销（初始化中途异常时主循环的 finally 未执行，否则会残留为常驻无操作钩子）
    OnMessage(0x201, EditorLButtonDown, 0)
    OnMessage(0x200, EditorMouseMove, 0)
    OnMessage(0x202, EditorLButtonUp, 0)
    OnMessage(0x204, EditorRButtonDown, 0)
    OnMessage(0x20, EditorSetCursor, 0)
    OnMessage(0x06, EditorActivated, 0)
    OnMessage(0x0005, EditorSizeChanged, 0)
    EditorCloseOverlays()
    EditorOverlayCleanup()
    if EditorGui {
        try EditorGui.Destroy()
        EditorGui := 0
        EditorHwnd := 0
    }
    if EditorWorkBitmap {
        Gdip_DisposeImage(EditorWorkBitmap)
        EditorWorkBitmap := 0
    }
    ; 标注集合与分层缓存（基础层/标注层）随后释放，最后释放原图；
    ; 标注缓存是普通 Map（马赛克格索引/平均色），随对象一并回收，无需显式释放
    EditorAnnotations := []
    EditorPending := 0
    if EditorBgBitmap {
        Gdip_DisposeImage(EditorBgBitmap)
        EditorBgBitmap := 0
    }
    if EditorBgBase {
        Gdip_DisposeImage(EditorBgBase)
        EditorBgBase := 0
    }
    ; 光标收尾：先复位系统箭头再释放句柄 —— 一是避免工具遗留的十字（矩形/椭圆/箭头）/工字形（文本）
    ; 指针悬停在桌面上直到下次移动，二是避免销毁「当前正在生效」的动态光标句柄（与 EditorPinInPlace 同一手法）
    DllCall("SetCursor", "Ptr", DllCall("LoadCursor", "Ptr", 0, "Ptr", 32512))  ; IDC_ARROW 标准箭头
    if EditorCircleCursor {   ; 释放动态光标（CreateCursor 句柄）
        DllCall("DestroyCursor", "Ptr", EditorCircleCursor)
        EditorCircleCursor := 0
    }
    if EditorBaseBitmap {
        Gdip_DisposeImage(EditorBaseBitmap)
        EditorBaseBitmap := 0
    }
    EditorResult := ""
}

; ------------------------------------------------------------------
; 就地钉屏：编辑窗画面原地保留，仅关闭工具栏并切换钉屏交互（无感，零跳变）；
; 蒙版销毁（钉屏不需要暗区），边框转移给钉屏会话（拖动跟随、关闭释放）
; 不阻塞等待窗口关闭——清理挂到 Close 事件，编辑线程立即返回，
; F1 热键恢复空闲，支持连续截/钉多张图（多钉屏：每次调用独立转移资源，互不干扰）
; ------------------------------------------------------------------
EditorPinInPlace() {
    global EditorGui, EditorHwnd, EditorWorkBitmap, EditorBgBitmap, EditorBaseBitmap, EditorBgBase
    global EditorAnnotations, EditorPending, EditorMaskOv, EditorBorders
    global EditorWinW, EditorWinH, EditorImgW, EditorImgH
    global EditorCircleCursor, EditorResult
    global PIN_TRANSITION_MASK_MS, PIN_TRANSITION_TOOLBAR_MS

    ; 防御：文本输入会话若仍活跃（正常点击工具栏会先触发 KILLFOCUS 提交），
    ; 必须先提交再合成钉屏图，否则这段文字不进画面、Edit 覆盖窗可能残留在钉屏上
    if EditorTextSessionActive()
        EditorTextCommit()

    ; 缩放源：原图分辨率合成图（原图 + 全部标注），钉屏缩放时按它等比重绘（保证标注随缩放保留）
    resSource := EditorRenderFull()

    ; 转移本次编辑窗资源到局部（全局清 0，防止下一编辑会话覆盖全局后误释放）
    localGui := EditorGui
    localHwnd := EditorHwnd
    workBmp := EditorWorkBitmap
    bgBmp := EditorBgBitmap
    bgBaseBmp := EditorBgBase
    baseBmp := EditorBaseBitmap
    anns := EditorAnnotations
    pend := EditorPending
    borders := EditorBorders  ; 覆盖层边框转移给钉屏会话（拖动跟随、关闭释放）
    winW := EditorWinW, winH := EditorWinH  ; 窗口尺寸随会话移交（缩放/拖动时边框跟随定位用）
    imgW := EditorImgW, imgH := EditorImgH
    EditorGui := 0
    EditorHwnd := 0
    EditorWorkBitmap := 0
    EditorBgBitmap := 0
    EditorBgBase := 0
    EditorBaseBitmap := 0
    EditorAnnotations := []
    EditorPending := 0
    EditorBorders := []

    ; 记录编辑窗屏幕位置：钉屏图钉徽章要贴在右上角（编辑窗与钉屏同坐标，原地不动）
    ex := 0, ey := 0
    try WinGetPos &ex, &ey, , , "ahk_id " localHwnd
    maskOv := EditorMaskOv
    EditorMaskOv := 0

    ; 过渡：工具栏渐隐、蒙版淡出（异步销毁，立即返回），图钉徽章随后弹入；画面本体原地保留
    try {
        EditorCloseOverlays(PIN_TRANSITION_TOOLBAR_MS)
        MaskOverlayFadeOutDestroy(maskOv, PIN_TRANSITION_MASK_MS)

        ; 原图已并入缩放源（resSource 含全部内容），就地释放，不再随会话保留
        Gdip_DisposeImage(baseBmp)

        ; 就地钉屏后不再占据任务栏 / Alt+Tab（编辑窗此前是普通窗口，这里摘掉任务栏入口）
        PinStripTaskbar(localHwnd)
        ; 刷新分层窗口（画面内容不变，不再叠加右下角斜线）
        handle := PinHandleSize(localHwnd)
        _PinUpdateLayer(localHwnd, workBmp)

        ; 注册为钉屏会话（消息钩子常驻按 hwnd 分发，Esc 需求 +1），边框随会话移交
        PinRegister(localHwnd, localGui, borders, winW, winH, resSource, workBmp, imgW, imgH, handle)
        ; 右上角图钉徽章（方案 A）+ 入场过渡
        PinAttachBadge(PinSessions.Get(localHwnd, 0), ex, ey)
    } catch as e {
        ; 交接中断：释放尚未被钉屏会话接管的本地位图/边框，避免编辑窗与资源泄漏（全局已清 0）
        EditorCloseOverlays()
        try MaskOverlayDestroy(maskOv)
        BorderStripsDestroy(borders)
        try Gdip_DisposeImage(baseBmp)
        try Gdip_DisposeImage(bgBmp)
        try Gdip_DisposeImage(bgBaseBmp)
        try Gdip_DisposeImage(workBmp)
        try Gdip_DisposeImage(resSource)
        if IsObject(localGui)
            try localGui.Destroy()
        throw
    }

    ; 不阻塞等待窗口关闭：清理挂到窗口 Close 事件（右键 / Esc → WinClose → WM_CLOSE 触发），
    ; 本函数立即返回，编辑线程随之结束，F1 热键恢复空闲，可继续截/钉下一张图（多张钉屏）
    localGui.OnEvent("Close", (*) => PinCleanupSession(localHwnd, bgBmp, bgBaseBmp, anns, pend))

    ; 就地钉屏不经过 EditorCleanup，这里补做两件只属于「编辑会话」的收尾：
    ;   1) 圆圈光标句柄只在 EditorCleanup 中释放，本路径必须自己释放，否则每次就地钉屏泄漏一个 USER 句柄；
    ;      先无条件切回系统箭头再销毁动态光标，避免销毁正在生效的光标（否则指针可能瞬间异常），
    ;      同时复位矩形/椭圆/箭头（十字）、文本（工字形）留下的系统光标，避免钉屏画面残留十字/工字形指针
    ;   2) EditorResult 复位，避免上一会话的结果残留到下一次编辑
    DllCall("SetCursor", "Ptr", DllCall("LoadCursor", "Ptr", 0, "Ptr", 32512))  ; IDC_ARROW 标准箭头
    if EditorCircleCursor {
        DllCall("DestroyCursor", "Ptr", EditorCircleCursor)
        EditorCircleCursor := 0
    }
    EditorResult := ""
}

; 钉屏会话关闭清理（Close 事件回调）：注销会话并释放全部资源（含覆盖层边框）；
; 每步独立 try 保护：单项失败不阻断其余资源释放（避免异常被全局错误钩子吞掉后静默泄漏）；
; 返回 0 允许 Gui 默认关闭流程继续（窗口销毁）
PinCleanupSession(hwnd, bgBmp, bgBaseBmp, anns, pend) {
    s := PinGetSession(hwnd)
    if s {
        BorderStripsDestroy(s.borders)  ; 释放钉屏会话持有的覆盖层边框
        try Gdip_DisposeImage(s.work)   ; 释放显示工作位图（编辑窗转移画面）
        try Gdip_DisposeImage(s.src)    ; 释放缩放源合成图（原图 + 标注）
        try PinRemove(hwnd)
    }
    ; anns/pend（标注集合）无需显式释放：马赛克缓存是普通 Map，随对象一并回收
    try Gdip_DisposeImage(bgBmp)
    try Gdip_DisposeImage(bgBaseBmp)
    return 0
}

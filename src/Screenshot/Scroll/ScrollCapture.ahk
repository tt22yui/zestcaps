; ==================================================================
; 滚动截图（手动滚动 + 抓帧投票拼接）
; 入口：RunScrollCapture(region) —— 由 F1 选区工具栏「滚动截图」动作调用
;
; 交互（与 sniplite 一致）：进入后**不向任何窗口投递输入**，用户自己滚动页面
;   （滚轮、键盘、拖动滚动条都行），程序只负责每 100ms 抓一帧并拼接。
;   屏幕上给出两个反馈窗口：下方提示条（状态 + 完成/取消）与选区右侧缩略进度条。
;   点「完成」立即收尾；画面连续静止 SCROLL_IDLE_MS 自动收尾；Esc / 右键取消。
;
; 收尾后**不再进标注编辑窗**（用户要的就是那张长图，多一层编辑器反而多一次点击）：
;   提示条原地换成「复制 / 保存 / 取消」，选完输出方式即结束 ——
;   复制 → 剪贴板；保存 → 系统保存对话框；取消 → 丢弃长图。
;   故本函数返回的是**字符串结果**，不再返回位图（位图在函数内部全部释放）。
;
; 为什么不再自动滚：投递 WM_MOUSEWHEEL 只在「窗口自己处理滚轮消息」时有效，
;   Chromium 的平滑滚动、虚拟列表、自绘控件经常不认；而且程序滚动和用户滚动会打架。
;   改成用户自己滚之后，「滚多快、滚多少」完全由用户掌握，拼接引擎只需要判断
;   「这一帧相对画布落在哪」，见 ScrollCanvas.ahk 的投票定位。
;
; 依赖：ScrollCanvas.ahk（拼接引擎）、ScrollUI.ahk（提示条 / 缩略条）、
;       Gdip 库、Screenshot.ahk 的 CaptureRegionLive / SelectSaveFilename、
;       Pin.ahk 的 EscRegister / EscUnregister / EscNeeded / EditorEscDispatch。
; ==================================================================

#Include "ScrollCanvas.ahk"
#Include "ScrollUI.ahk"

; ------------------------------------------------------------------
; 内存块是否逐字节相等（RtlCompareMemory 返回相等字节数，无需 CRT memcmp）
; ------------------------------------------------------------------
ScrollBytesEqual(a, b, n) {
    return DllCall("ntdll\RtlCompareMemory", "Ptr", a, "Ptr", b, "UPtr", n, "UPtr") = n
}

; ------------------------------------------------------------------
; 滚动截图主流程（阻塞到输出完成 / 取消）
; region：选区（RegionSetting）；调用方需已拆掉选区内拦截层/工具栏，
;         并保留蒙版/边框作区域指示（本函数不接管覆盖层）
; 返回字符串（**不再返回位图**）：
;   "copy"        已复制到剪贴板
;   "save:<路径>" 已保存到该文件
;   "save_fail"   写文件失败（对话框选定的路径不可写）
;   "cancel"      取消：Esc / 右键 /「取消」按钮 / 选区过小 / 长图合成失败
; 位图在本函数内部释放（成功、取消、异常三条路径都只释放一次）
; ------------------------------------------------------------------
RunScrollCapture(region) {
    global SCROLL_TICK_MS, SCROLL_IDLE_MS, SCROLL_TIMEOUT_MS, ScreenshotEscCancel

    region.GetRegionRect(&rx, &ry, &rw, &rh)
    if (rw < 32 || rh < 32) {
        DebugLog("滚动截图: 选区过小（" rw "×" rh "）")
        return "cancel"
    }

    SuppressIndicator(true)   ; 输入指示器会跟着光标进画面，全程抑制

    ; done：「完成」按钮或自动收尾条件；cancel：Esc / 右键 /「取消」按钮
    state := {done: false, cancel: false}
    rect := {l: rx, t: ry, r: rx + rw, b: ry + rh}
    bar := 0, strip := 0, cv := 0, lastBmp := 0, bmp := 0
    frames := 0
    try {
        bar := ScrollBarCreate(rect, (*) => (state.done := true), (*) => (state.cancel := true))
        strip := ScrollStripCreate(rect)
        cv := ScrollCanvas(rw, rh)
        DebugLog("滚动截图: 开始（选区 " rw "×" rh "，手动滚动）")

        ; Esc / 右键的注册跨越「拼接阶段 + 结果态」两段（结果态里同样要用它们取消），
        ; 统一在最外层 finally 摘掉；中途只有保存对话框会临时 Off 再恢复
        Hotkey "*RButton", (*) => (state.cancel := true), "On"
        ScreenshotEscCancel := () => (state.cancel := true)
        EscRegister()

        ; ----- 拼接阶段：用户自己滚动，每 tick 抓一帧并投票定位 -----
        deadline := A_TickCount + SCROLL_TIMEOUT_MS
        idleSince := 0
        while !state.done && !state.cancel {
            if (A_TickCount > deadline) {
                DebugLog("滚动截图: 超时，收尾")
                break
            }
            cur := CaptureRegionLive(region)   ; 必须抓实时内容，不能用冻结尾图
            if !cur {
                Sleep SCROLL_TICK_MS
                continue
            }
            st := "same"
            stride := 0, bits := 0, bd := 0
            if !Gdip_LockBits(cur, 0, 0, rw, rh, &stride, &bits, &bd, 1, 0x26200A) {
                st := cv.Push(bits, stride)
                Gdip_UnlockBits(cur, &bd)
            }
            if lastBmp
                Gdip_DisposeImage(lastBmp)
            lastBmp := cur

            switch st {
                case "first", "ok":
                    frames++
                    idleSince := 0
                    ScrollBarUpdate(bar, Format("{} × {}　（滚动页面继续拼接）", rw, cv.rows))
                case "lost":
                    idleSince := 0
                    ScrollBarUpdate(bar, "往回滚一点：这一段对不上", true)
                case "full":
                    ScrollBarUpdate(bar, "已到长度上限，点「完成」收尾", true)
                    state.done := true
                default:   ; "same"：画面没变（用户在犹豫、或已经滚到底）
                    if !idleSince
                        idleSince := A_TickCount
                    else if (A_TickCount - idleSince >= SCROLL_IDLE_MS)
                        state.done := true
            }
            ScrollStripDraw(strip, cv)
            if state.done
                break
            Sleep SCROLL_TICK_MS
        }

        ; ----- 收尾：合成长图 -----
        ; 缩略进度条只服务拼接阶段（它画的是「已拼多长 + 当前页在长图的位置」），
        ; 结果态不再需要，先销毁，避免它跟着提示条一起挡在选区旁边
        ScrollStripDestroy(strip)
        strip := 0
        if (state.cancel || !IsObject(cv)) {
            DebugLog("滚动截图: 取消")
            return "cancel"
        }
        ; 把最后一帧里还没并进画布的行补上（被扣下的固定底栏在这里补）
        if lastBmp {
            stride := 0, bits := 0, bd := 0
            if !Gdip_LockBits(lastBmp, 0, 0, rw, rh, &stride, &bits, &bd, 1, 0x26200A) {
                bmp := cv.Finish(bits, stride)
                Gdip_UnlockBits(lastBmp, &bd)
            }
            ; 用完立刻释放并置 0：最外层 finally 还会兜底检查它，提前置 0 才不会双释放
            Gdip_DisposeImage(lastBmp)
            lastBmp := 0
        } else {
            bmp := cv.Finish()
        }
        if !bmp {
            DebugLog("滚动截图: 长图合成失败，按取消处理")
            return "cancel"
        }
        DebugLog("滚动截图: 拼接完成，帧数 " frames "，尺寸 " cv.w "×" cv.rows)

        ; ----- 结果态：复制 / 保存 / 取消 -----
        return ScrollResultLoop(bar, bmp, cv, state)
    } finally {
        ; 位图、提示条、缩略条、取消热键、指示器抑制全部在这里统一兜底：
        ; 成功 / 取消 / 异常共用；bmp/lastBmp 在各自分支用过就置 0，保证这里不会双释放
        if lastBmp
            Gdip_DisposeImage(lastBmp)
        if bmp
            Gdip_DisposeImage(bmp)
        try Hotkey "*RButton", "Off"
        ScreenshotEscCancel := 0
        EscUnregister()
        ScrollBarDestroy(bar)
        ScrollStripDestroy(strip)
        SuppressIndicator(false)   ; 成功/取消/超时/异常均走这里
    }
}

; ------------------------------------------------------------------
; 结果态等待循环：「复制 / 保存 / 取消」直到用户选完
;
; 为什么是轮询而不是在按钮回调里干活：保存要弹系统对话框、复制要写剪贴板，
;   都是阻塞且可能失败的调用；放进 Gui 事件回调就等于在一个 pseudo-thread 里
;   改主循环的输出结果，重入与清理顺序都不可控。改成「回调只置标记，主循环消费」，
;   整条路径仍然只有一条控制流。
;
; bar：提示条（本函数负责切到结果态）；bmp：拼好的长图；cv：画布（取尺寸做状态文字）
; state：与主流程共享的取消标记（Esc / 右键 /「取消」按钮都会置它）
; 返回 "copy" | "save:<路径>" | "save_fail" | "cancel"；位图由调用方统一释放
; ------------------------------------------------------------------
ScrollResultLoop(bar, bmp, cv, state) {
    global SCROLL_RESULT_POLL_MS, SCROLL_RESULT_DONE_MS
    ; 文案必须塞进提示条那格 230px 的状态文字里。那格的高度在 Add 时就按首行文字定死（23px），
    ; 之后再改 Text 不会重新量高 —— 超宽的长句会折到第二行并被裁掉（用户看到半句「已拼接 300 × 200，请选择」）。
    ; 实测 10pt 微软雅黑自然宽：「已拼接 300 × 200，请选择输出方式」275px（超宽 ✗）、
    ; 「已拼接 300 × 200」139px、「已拼接 3840 × 99000」169px —— 宽高都写全也不到 170；
    ; 输出方式已由右侧「复制 / 保存 / 取消」三个按钮表达，不必再在文字里重复一遍
    ScrollBarToResult(bar, Format("已拼接 {} × {}", cv.w, cv.rows))
    while !state.cancel {
        if bar.wantCopy {
            bar.wantCopy := false
            if ScrollResultCopy(bar, bmp) {
                Sleep SCROLL_RESULT_DONE_MS   ; 让「已复制到剪贴板」留个能看清的停留
                return "copy"
            }
            ; 复制失败：状态已改警示色，留在结果态让用户重试或改用保存
        }
        if bar.wantSave {
            bar.wantSave := false
            r := ScrollResultSave(bar, bmp, state)
            if (r != "")
                return r   ; "save:<路径>" / "save_fail"；"" = 用户取消了保存框，继续等
        }
        Sleep SCROLL_RESULT_POLL_MS
    }
    DebugLog("滚动截图: 结果态取消，丢弃长图")
    return "cancel"
}

; ------------------------------------------------------------------
; 结果态「复制」：长图写入剪贴板
; 成功返回 true（调用方显示「已复制」后结束）；失败返回 false 并留在结果态 ——
;   剪贴板被别的程序占着是瞬时的，用户再点一次就可能成功，没必要整张长图作废
; ------------------------------------------------------------------
ScrollResultCopy(bar, bmp) {
    try {
        Gdip_SetBitmapToClipboard(bmp)
        ; 库里这个函数失败时只是静默返回（OpenClipboard 被占用就什么都不写），不抛错，
        ; 所以再确认一次 CF_DIB（格式 8）真的进了剪贴板 —— 否则用户会以为复制成功了
        if !DllCall("IsClipboardFormatAvailable", "UInt", 8)
            throw Error("剪贴板写入失败（可能被其他程序占用）")
    } catch as err {
        DebugLog("滚动截图: 复制到剪贴板失败 - " err.Message)
        ScrollBarUpdate(bar, "复制失败，可重试", true)
        return false
    }
    ScrollBarUpdate(bar, "已复制到剪贴板")
    return true
}

; ------------------------------------------------------------------
; 结果态「保存」：系统保存对话框 + 写 PNG
; 返回 "save:<路径>"（成功）| "save_fail"（写文件失败）| ""（用户取消保存，仍在结果态可重选）
;
; 对话框期间必须临时摘掉 Esc / 右键：
;   Esc 是全局热键（统一分发 → ScreenshotEscCancel → 本流程按「取消」收尾），
;     用户在保存框里按 Esc 取消保存，会被当成「取消整次滚动截图」，长图直接没了；
;   右键更直接：*RButton 的回调就是把 state.cancel 置真，一按右键整个流程即废。
; 这里直接 Off 而不走 EscUnregister：EscNeed 是编辑/钉屏共享的**引用计数**，
;   多张钉屏共存时计数不会归零，EscUnregister 关不掉热键（与 Editor\Output.ahk 同一手法）。
; 恢复：Esc 在 EscNeeded() 为真时重新 On（本次只是 Off/On，**不动计数**），右键一律重新 On。
;   顺序固定为「先 Off 两个 → try 弹框/写文件 → finally 先恢复 Esc 再恢复右键」，
;   与注册顺序相反、成对出现，任何异常路径都不会把热键留在 Off 状态。
; ------------------------------------------------------------------
ScrollResultSave(bar, bmp, state) {
    global SCROLL_RESULT_DONE_MS
    try Hotkey "Esc", "Off"
    try Hotkey "*RButton", "Off"
    try {
        filename := SelectSaveFilename()   ; 用户取消返回 ""（定义见 Screenshot.ahk）
        if (filename = "") {
            ; 取消保存 ≠ 取消整次滚动截图：留在结果态继续等（可再点复制/保存/取消）
            ; 文案压到 170px 内：高 DPI 下字体按 A_ScreenDPI/96 放大，230px 那格容不下长句
            ScrollBarUpdate(bar, "已取消保存，请重选")
            return ""
        }
        ; Gdip 库约定：0=成功、负值=失败（见 Gdip_All_v2.ahk 的 Gdip_SaveBitmapToFile），
        ; 必须显式比较，直接当布尔用会把成功判成失败
        if (Gdip_SaveBitmapToFile(bmp, filename) != 0) {
            DebugLog("滚动截图: 保存失败 -> " filename)
            ; 失败提示与普通截图（Screenshot.ahk 的 case "save"）**完全一致**：同一句标题 + 同一句正文。
            ; 为什么两处都要有：提示条只活 SCROLL_RESULT_DONE_MS（600ms）就被销毁，靠它交代失败
            ;   太短、且用户视线可能在选区另一端；TrayTip 留在通知区，事后仍能看到。
            ;   反过来说，普通截图没有提示条，所以它只靠 TrayTip —— 两边失败时看到的是同一句话。
            ; 参数顺序是 TrayTip(Text, Title, Options)：正文在前、标题在后。三处「截图保存失败」
            ;   （Screenshot.ahk / Editor.ahk / 本文件）必须逐字相同。
            TrayTip "无法写入文件，请检查磁盘空间或目标目录权限。", "截图保存失败", "IconX"
            ScrollBarUpdate(bar, "保存失败，换个目录", true)
            Sleep SCROLL_RESULT_DONE_MS   ; 留个能看清警示文字的停留，提示条随后就会销毁
            return "save_fail"
        }
        DebugLog("滚动截图: 已保存 -> " filename)
        ScrollBarUpdate(bar, "已保存")
        Sleep SCROLL_RESULT_DONE_MS   ; 与复制路径一致：让「已保存」看得见再收条
        return "save:" filename
    } finally {
        ; 无论成功 / 取消 / 异常都要把热键还给用户，否则本次会话之后 Esc 与右键全废
        if EscNeeded()
            Hotkey "Esc", EditorEscDispatch, "On"
        try Hotkey "*RButton", (*) => (state.cancel := true), "On"
    }
}

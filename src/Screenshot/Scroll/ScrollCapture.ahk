; ==================================================================
; 滚动截图（手动滚动 + 抓帧投票拼接）
; 入口：RunScrollCapture(region) —— 由 F1 选区工具栏「滚动截图」动作调用
;
; 交互（与 sniplite 一致）：进入后**不向任何窗口投递输入**，用户自己滚动页面
;   （滚轮、键盘、拖动滚动条都行），程序只负责每 100ms 抓一帧并拼接。
;   屏幕上给出两个反馈窗口：下方提示条（状态 + 完成/取消）与选区右侧缩略进度条。
;   点「完成」立即收尾；画面连续静止 SCROLL_IDLE_MS 自动收尾；Esc / 右键取消。
;
; 为什么不再自动滚：投递 WM_MOUSEWHEEL 只在「窗口自己处理滚轮消息」时有效，
;   Chromium 的平滑滚动、虚拟列表、自绘控件经常不认；而且程序滚动和用户滚动会打架。
;   改成用户自己滚之后，「滚多快、滚多少」完全由用户掌握，拼接引擎只需要判断
;   「这一帧相对画布落在哪」，见 ScrollCanvas.ahk 的投票定位。
;
; 依赖：ScrollCanvas.ahk（拼接引擎）、ScrollUI.ahk（提示条 / 缩略条）、
;       Gdip 库、Screenshot.ahk 的 CaptureRegionLive、Pin.ahk 的 EscRegister。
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
; 滚动截图主流程（阻塞到完成/取消）
; region：选区（RegionSetting）；调用方需已拆掉选区内拦截层/工具栏，
;         并保留蒙版/边框作区域指示（本函数不接管覆盖层）
; 返回：拼好的长图 bitmap（调用方接管，编辑窗负责释放）；取消/失败返回 0
; ------------------------------------------------------------------
RunScrollCapture(region) {
    global SCROLL_TICK_MS, SCROLL_IDLE_MS, SCROLL_TIMEOUT_MS, ScreenshotEscCancel

    region.GetRegionRect(&rx, &ry, &rw, &rh)
    if (rw < 32 || rh < 32) {
        DebugLog("滚动截图: 选区过小（" rw "×" rh "）")
        return 0
    }

    SuppressIndicator(true)   ; 输入指示器会跟着光标进画面，全程抑制

    state := {done: false, cancel: false}
    rect := {l: rx, t: ry, r: rx + rw, b: ry + rh}
    bar := 0, strip := 0, cv := 0, lastBmp := 0
    frames := 0
    try {
        bar := ScrollBarCreate(rect, (*) => (state.done := true), (*) => (state.cancel := true))
        strip := ScrollStripCreate(rect)
        cv := ScrollCanvas(rw, rh)
        DebugLog("滚动截图: 开始（选区 " rw "×" rh "，手动滚动）")

        Hotkey "*RButton", (*) => (state.cancel := true), "On"
        ScreenshotEscCancel := () => (state.cancel := true)
        EscRegister()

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
    } finally {
        try Hotkey "*RButton", "Off"
        ScreenshotEscCancel := 0
        EscUnregister()
        ScrollBarDestroy(bar)
        ScrollStripDestroy(strip)
        SuppressIndicator(false)   ; 成功/取消/超时/异常均走这里
    }

    if state.cancel || !IsObject(cv) {
        if lastBmp
            Gdip_DisposeImage(lastBmp)
        DebugLog("滚动截图: 取消")
        return 0
    }
    ; 收尾：把最后一帧里还没并进画布的行补上（被扣下的固定底栏在这里补）
    bmp := 0
    if lastBmp {
        stride := 0, bits := 0, bd := 0
        if !Gdip_LockBits(lastBmp, 0, 0, rw, rh, &stride, &bits, &bd, 1, 0x26200A) {
            bmp := cv.Finish(bits, stride)
            Gdip_UnlockBits(lastBmp, &bd)
        }
        Gdip_DisposeImage(lastBmp)
    } else {
        bmp := cv.Finish()
    }
    DebugLog("滚动截图: 完成，帧数 " frames "，高度 " cv.rows)
    return bmp
}

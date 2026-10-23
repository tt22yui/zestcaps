; ==================================================================
; 选区 HUD：尺寸/坐标徽标 + 首次使用操作提示条
;
; 解决两件事：
;   1) 选区阶段**没有任何数值反馈** —— 想截 1200×628 只能目测后进编辑器再看；
;      徽标贴在选区内侧右下角，实时显示 W × H 与左上角坐标。
;   2) 双击复制 / 拖角调整 / Esc 取消这些「常识」只写在 README 里；
;      首次使用（跨会话累计前 SEL_HINT_MAX_SHOWS 次）在屏幕底部给一条提示，之后不再打扰。
;
; ⚠️ 两者都在**按下鼠标拖框之后**才出现（由 Select.ahk 的 _DragUpdate 触发），不在按下热键的
;   悬停预览阶段显示：悬停期间光标下的窗口一直在换，徽标会随之反复显隐/跳位，提示条则会
;   在「按下热键」和「按下鼠标」之间整块闪一下，用户看到的就是「屏幕角落闪一串字符」。
;
; 两者都是纯视觉小窗口：+E0x08000000 不抢焦点、+E0x20 点击穿透，
; 跟随已有的 10ms 选区定时器移动（不新增定时器）。
;
; 依赖：Config.ahk（SEL_* / EDIT_TB_* 配色与尺寸）、Common\Monitor.ahk（WorkAreaAt）
; ==================================================================

#Include "..\..\Common\Monitor.ahk"

; HUD 尺寸换算：用主显示器 DPI。
; 为什么不走工具栏那套「先 Show 再读 GetDpiForWindow」：HUD 每帧跟着选区跑，
; 反复 Show/量尺寸会闪；跨屏混合 DPI 下的误差（±1px 级）小于「每帧重建窗口」的代价。
HudDpi(n) {
    return Round(n * A_ScreenDPI / 96)
}

; ------------------------------------------------------------------
; 创建 HUD（徽标 + 提示条各一个窗口；提示条初始隐藏）
; 返回 {badge, main, sub, hint, hintTimer, w, h, pad, mainH, mw, sw}
; ------------------------------------------------------------------
SelHudCreate() {
    global EDIT_TB_BG, EDIT_TB_BTN_TEXT, EDIT_TB_TEXT_DIM

    ; ---- 尺寸徽标：主信息「1024 × 768」+ 次信息「X 402  Y 178」（两行，强调主信息）----
    ; 两个 Text 都是等宽字体：宽度可以直接由**字符数**算出来（实测 s9 Consolas 8px/字符、
    ; s7 7px/字符），于是每帧都能把窗口收到刚好包住文字，不留固定宽度的空白。
    ; 这条比「固定最坏宽度」重要：坐标有负数时字符串会长 4~5 个字符，固定宽度会一直空着一大截。
    pad := HudDpi(8)
    badge := Gui("-Caption +AlwaysOnTop -DPIScale ToolWindow +E0x08000000 +E0x20")
    badge.BackColor := EDIT_TB_BG
    badge.MarginX := pad
    badge.MarginY := HudDpi(3)
    badge.SetFont("s9", "Consolas")
    main := badge.Add("Text", "c" EDIT_TB_BTN_TEXT " Background" EDIT_TB_BG, "8888 × 8888")
    main.GetPos(, , , &mainH)
    badge.SetFont("s7", "Consolas")
    sub := badge.Add("Text", "c" EDIT_TB_TEXT_DIM " Background" EDIT_TB_BG, "X -8888  Y -8888")
    sub.GetPos(, , , &subH)

    ; ---- 操作提示条：屏幕底部居中一条胶囊 ----
    hint := Gui("-Caption +AlwaysOnTop -DPIScale ToolWindow +E0x08000000 +E0x20")
    hint.BackColor := EDIT_TB_BG
    hint.MarginX := HudDpi(14)
    hint.MarginY := HudDpi(6)
    hint.SetFont("s9", "Microsoft YaHei")
    ; 文案是常量，必须在创建时就交给控件：AHK 的 Text 不会因 .Text 变化重新量尺寸，
    ; 先建空控件再赋值会得到一个「只装得下空串」的窄条（实测踩过）
    hint.Add("Text", "c" EDIT_TB_BTN_TEXT " Background" EDIT_TB_BG, SEL_HINT_TEXT)
    hint.Show("NA AutoSize x-32000 y-32000")
    hint.Hide()

    return {badge: badge, main: main, sub: sub, pad: pad, mainH: mainH, subH: subH
        , w: HudDpi(130), h: HudDpi(3) * 2 + mainH + HudDpi(2) + subH, gapY: HudDpi(2), mw: 0, sw: 0, hint: hint, hintTimer: 0, hintShown: false}
}

; 按字符数算等宽文本宽度（多留 2px 抗锯齿余量）；数值串只含数字/符号/空格，字符宽度一致
HudMonoW(text, perChar) {
    return HudDpi(StrLen(text) * perChar + 2)
}

; ------------------------------------------------------------------
; 跟随选区：更新数值 + 把徽标摆到选区内侧右下角；放不下就隐藏
; ------------------------------------------------------------------
SelHudUpdate(hud, x, y, w, h) {
    global SEL_BADGE_GAP, SEL_BADGE_MIN_W, SEL_BADGE_MIN_H
    if !IsObject(hud) || !IsObject(hud.badge)
        return
    ; 徽标宽度随文本变化 → 用上一帧算出的宽度判断放不放得下（差 1 个字符不影响结论）
    if (w < Max(SEL_BADGE_MIN_W, hud.w + HudDpi(2 * SEL_BADGE_GAP)) || h < Max(SEL_BADGE_MIN_H, hud.h + HudDpi(2 * SEL_BADGE_GAP))) {
        try hud.badge.Hide()
        return
    }
    mt := w " × " h
    st := "X " x "  Y " y
    mw := HudMonoW(mt, 8)
    sw := HudMonoW(st, 7)
    if (hud.mw != mw || hud.sw != sw) {
        ; 字符数变了（如 999→1000、坐标出现负号）：重排两个控件并收紧窗口
        hud.main.Move(hud.pad, hud.pad, mw)
        hud.sub.Move(hud.pad, hud.pad + hud.mainH + hud.gapY, sw)
        hud.mw := mw, hud.sw := sw
        hud.w := Max(mw, sw) + 2 * hud.pad
    }
    hud.main.Text := mt
    hud.sub.Text := st
    gap := HudDpi(SEL_BADGE_GAP)
    px := x + w - hud.w - gap
    py := y + h - hud.h - gap
    if !DllCall("IsWindowVisible", "Ptr", hud.badge.Hwnd)
        hud.badge.Show("NA x" px " y" py " w" hud.w " h" hud.h)
    else
        hud.badge.Move(px, py, hud.w, hud.h)
}

; ------------------------------------------------------------------
; 提示条：仅前 SEL_HINT_MAX_SHOWS 次显示（计数落在 config.ini，跨会话累计）
; ------------------------------------------------------------------
SelHintShownCount() {
    global CONFIG_FILE
    return IniReadInt(CONFIG_FILE, "Screenshot", "HintShown", 0)
}

SelHintBumpCount() {
    global CONFIG_FILE
    try IniWrite(SelHintShownCount() + 1, CONFIG_FILE, "Screenshot", "HintShown")
}

; rectCenterX/Y：用来决定提示条落在哪个显示器的工作区（多屏时跟着选区走）
SelHudHintShow(hud, centerX, centerY) {
    global SEL_HINT_MAX_SHOWS, SEL_HINT_AUTO_HIDE_MS, SEL_HINT_BOTTOM_GAP
    if !IsObject(hud) || !IsObject(hud.hint)
        return
    if (SelHintShownCount() >= SEL_HINT_MAX_SHOWS)
        return
    WorkAreaAt(centerX, centerY, &ml, &mt, &mr, &mb)
    hud.hint.Show("NA AutoSize")
    WinGetPos(, , &hw, &hh, hud.hint)
    hud.hint.Move(ml + (mr - ml - hw) // 2, mb - hh - HudDpi(SEL_HINT_BOTTOM_GAP), hw, hh)
    SelHintBumpCount()   ; 真正显示出来才计数：中途异常退出不会白烧一次额度
    hud.hintTimer := () => SelHudHintHide(hud)
    SetTimer hud.hintTimer, -SEL_HINT_AUTO_HIDE_MS
}

SelHudHintHide(hud) {
    if !IsObject(hud)
        return
    if hud.hintTimer {
        try SetTimer(hud.hintTimer, 0)
        hud.hintTimer := 0
    }
    if IsObject(hud.hint)
        try hud.hint.Hide()
}

; ------------------------------------------------------------------
; 销毁 HUD（幂等；选区结束/取消统一走这里）
; ------------------------------------------------------------------
SelHudDestroy(hud) {
    if !IsObject(hud)
        return
    SelHudHintHide(hud)
    try hud.badge.Destroy()
    try hud.hint.Destroy()
}

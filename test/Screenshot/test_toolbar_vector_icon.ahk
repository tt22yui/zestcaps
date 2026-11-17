; ==================================================================
; GUI 回归：矢量图标按钮真的把图画到了控件上
;
; 为什么需要：VectorIcon.ahk 的实现是「给 Text 控件链一层 WndProc，在 WM_PAINT/
;   WM_PRINTCLIENT 末尾叠图标」。这条链路错了不会报错，只会静默地显示空按钮 ——
;   靠肉眼开窗口看一遍既不可自动化、也容易漏（例如只有某一个图标坐标写错、整图落在画布外）。
;   本用例把「有没有像素」变成可断言数据：用 PrintWindow 让控件自己渲染到内存位图，
;   再回读像素（窗口摆在 x-3000 离屏位置，屏幕上不出现任何东西，也不注入键鼠）。
;
; 断言：
;   1) 6 个图标各自都能画出足量前景像素（坐标写错/画布外/空图 → 失败）
;   2) 图形包围盒水平居中（居中算法错 → 偏移可见）
;   3) 换色后同一张图变成新颜色、旧颜色不再出现（VectorIconTint 链路）
;   4) 连续取两次图结果一致（缓存位图复用不会越画越花）
;
; 结果写入 %TEMP%\_tmp_toolbar_vector_icon.txt；看门狗 15 秒。
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

resultFile := A_Temp "\_tmp_toolbar_vector_icon.txt"
if FileExist(resultFile)
    try FileDelete(resultFile)

#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Common\Gdip_All_v2.ahk"
#Include "..\..\src\Screenshot\Common\ToolbarUI.ahk"

token := Gdip_Startup()

fails := 0
Check(name, ok, detail := "") {
    global resultFile, fails
    if !ok
        fails++
    line := (ok ? "PASS " : "FAIL ") name (detail != "" ? " :: " detail : "") "`n"
    try FileAppend line, resultFile
    try FileAppend line, "*"
}

SetTimer Watchdog, -15000
Watchdog() {
    global resultFile
    try FileAppend "TIMEOUT 看门狗触发`n", resultFile
    try FileAppend "TIMEOUT 看门狗触发`n", "*"
    ExitApp 1
}

OnError(TestOnError)
TestOnError(Thrown, Mode) {
    global resultFile, tb
    msg := Thrown is Error ? Thrown.Message " @" Thrown.Line : String(Thrown)
    try FileAppend "ERROR: " msg "`n", resultFile
    try FileAppend "ERROR: " msg "`n", "*"
    if IsObject(tb)
        try tb.Destroy()
    ExitApp 1
}

; ------------------------------------------------------------------
; 离屏建一行工具栏（与编辑窗 row1 同款：24 高、30 宽按钮）
; ------------------------------------------------------------------
names := ["rect", "arrow", "ellipse", "text", "mosaic", "brush", "ocr"]
tb := Gui("-Caption +AlwaysOnTop -DPIScale ToolWindow +E0x08000000")
tb.BackColor := "1B1E24"
tb.SetFont("s11", "Microsoft YaHei")
tb.MarginX := ToolbarDpi(6)
tb.MarginY := ToolbarDpi(5)
tb.HoverState := ToolbarHoverState()
btns := Map()
for name in names
    btns[name] := tb.HoverState.AddVectorIcon(tb, name, (*) => 0, name)
tb.Show("NA x-3000 y-3000 AutoSize")
Sleep 250   ; 等首次 WM_PAINT 落定（离屏窗口不会自动重绘，PrintWindow 会自己再发一次）

; ------------------------------------------------------------------
; 1) 每个图标都要有足量前景像素
; ------------------------------------------------------------------
for name in names {
    img := ViGrab(btns[name].Hwnd)
    n := ViCountFore(img)
    Check("icon-" name, n >= 6, "前景像素 " n)
}

; ------------------------------------------------------------------
; 2) 图形水平居中
; ------------------------------------------------------------------
img := ViGrab(btns["rect"].Hwnd)
ViForeBox(img, &l, &t, &r, &b)
cx := (l + r) / 2
want := (img.w - 1) / 2
Check("centered", Abs(cx - want) <= 2, Format("包围盒中心 {:.1f} / 期望 {:.1f}", cx, want))

; ------------------------------------------------------------------
; 3) 换色：白 → 红，旧色消失、新色出现
; ------------------------------------------------------------------
VectorIconTint(btns["rect"], "FF3B30")
img2 := ViGrab(btns["rect"].Hwnd)
Check("tint-red", ViCountRed(img2) >= 6, "红色像素 " ViCountRed(img2))
Check("tint-no-white", ViCountFore(img2) = 0, "残留白色像素 " ViCountFore(img2))

; ------------------------------------------------------------------
; 4) 幂等：同一张图连取两次，前景像素数一致
; ------------------------------------------------------------------
img3 := ViGrab(btns["rect"].Hwnd)
Check("stable", ViCountRed(img3) = ViCountRed(img2), ViCountRed(img3) " vs " ViCountRed(img2))

try tb.Destroy()
try Gdip_Shutdown(token)
if fails {
    try FileAppend "RESULT: FAIL (" fails ")`n", resultFile
    ExitApp 1
}
try FileAppend "RESULT: PASS`n", resultFile
ExitApp 0

; ==================================================================
; 取控件像素：PrintWindow → 32bpp 位图 → 回读（自上而下）
; ==================================================================
ViGrab(hwnd) {
    rc := Buffer(16, 0)
    DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc.Ptr)
    w := NumGet(rc, 8, "Int"), h := NumGet(rc, 12, "Int")
    hdc := DllCall("GetDC", "Ptr", hwnd, "Ptr")
    hMem := DllCall("CreateCompatibleDC", "Ptr", hdc, "Ptr")
    hBmp := DllCall("CreateCompatibleBitmap", "Ptr", hdc, "Int", w, "Int", h, "Ptr")
    old := DllCall("SelectObject", "Ptr", hMem, "Ptr", hBmp, "Ptr")
    ; 不用 PrintWindow：离屏窗口走不通（返回空白位图）。直接发 WM_PRINT，
    ; PRF_CLIENT|PRF_ERASEBKGND 会转到控件的 WM_PRINTCLIENT —— 正是图标叠加的那条分支。
    DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x0317, "Ptr", hMem, "Ptr", 0x14, "Ptr")
    bi := Buffer(40, 0)
    NumPut("UInt", 40, bi, 0)      ; biSize
    NumPut("Int", w, bi, 4)        ; biWidth
    NumPut("Int", -h, bi, 8)       ; biHeight 负数 = 自上而下
    NumPut("Short", 1, bi, 12)     ; biPlanes
    NumPut("Short", 32, bi, 14)    ; biBitCount
    NumPut("UInt", 0, bi, 16)      ; BI_RGB
    buf := Buffer(w * h * 4, 0)
    DllCall("GetDIBits", "Ptr", hMem, "Ptr", hBmp, "UInt", 0, "UInt", h, "Ptr", buf, "Ptr", bi, "UInt", 0)
    DllCall("SelectObject", "Ptr", hMem, "Ptr", old)
    DllCall("DeleteObject", "Ptr", hBmp)
    DllCall("DeleteDC", "Ptr", hMem)
    DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
    return {w: w, h: h, buf: buf}
}

; 前景（浅色）像素数：底色是 1B1E24，图标常态是白色
ViCountFore(img) {
    n := 0
    Loop img.h {
        y := A_Index - 1
        Loop img.w {
            v := NumGet(img.buf, (y * img.w + A_Index - 1) * 4, "UInt")
            if ((v & 0xFF) > 150 && ((v >> 8) & 0xFF) > 150 && ((v >> 16) & 0xFF) > 150)
                n++
        }
    }
    return n
}

; 红色像素数（换色后的前景）
ViCountRed(img) {
    n := 0
    Loop img.h {
        y := A_Index - 1
        Loop img.w {
            v := NumGet(img.buf, (y * img.w + A_Index - 1) * 4, "UInt")
            r := (v >> 16) & 0xFF, g := (v >> 8) & 0xFF, b := v & 0xFF
            if (r > 150 && g < 120 && b < 120)
                n++
        }
    }
    return n
}

; 前景像素包围盒
ViForeBox(img, &l, &t, &r, &b) {
    l := img.w, t := img.h, r := -1, b := -1
    Loop img.h {
        y := A_Index - 1
        Loop img.w {
            x := A_Index - 1
            v := NumGet(img.buf, (y * img.w + x) * 4, "UInt")
            if ((v & 0xFF) > 150 && ((v >> 8) & 0xFF) > 150 && ((v >> 16) & 0xFF) > 150) {
                if (x < l)
                    l := x
                if (x > r)
                    r := x
                if (y < t)
                    t := y
                if (y > b)
                    b := y
            }
        }
    }
}

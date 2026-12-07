; ==================================================================
; 文字识别（OCR）门面 —— 结果窗 / 提示窗 / 文本清理
;
; 引擎细节不在这里：双引擎调度见 OcrEngine.ahk，具体实现见 EngineSystem.ahk（系统
; Windows.Media.Ocr）与 EngineExternal.ahk（可选组件 RapidOCR-json，放 Runtime\Ocr\）。
; 本文件只负责「怎么把结果给用户看」，调用方（截图工具栏）也只认识这里的 OcrRun()。
;
; 为什么结果窗是可编辑的 Edit：任何 OCR 都会错字（系统引擎对小字号中文尤其明显，
;   汉字间还会插空格），能就地改再复制才实用；这也是不改「复制并关闭」交互的原因。
;
; 识别链路（系统引擎）：AHK 存 PNG → PowerShell 走 WinRT → 写 TSV → AHK 读回解析成 lines[]。
; 实测（Win10 21H2，780×220 测试图）：从进程启动到出结果约 255ms；内置模块首次调用含模型
;   加载，明显更慢，所以两边的临时文件与超时都在各自引擎里管。
; ==================================================================

#Include "OcrModule.ahk"       ; 可选的外部模块就绪判定
#Include "EngineSystem.ahk"    ; 引擎实现：系统 Windows.Media.Ocr
#Include "EngineExternal.ahk"  ; 引擎实现：RapidOCR-json（外部可选组件）
#Include "OcrEngine.ahk"       ; 引擎选择 + 失败降级 + 统一结果结构
; 跨模块依赖：Common\Monitor.ahk —— MonitorIndexAt / MonitorGetWorkArea（结果窗落位）与
; DpiScaleAt（结果窗 / 提示窗的几何换算）。重复 include 由 AHK 自动去重（同 ListUI\Motion.ahk）。
#Include "..\Common\Monitor.ahk"

; ------------------------------------------------------------------
; Esc 关闭回调（super-global，跨模块共享）
;
; 为什么需要它：结果窗 / 提示窗里本来就有 g.OnEvent("Escape", …)，但用户在编辑窗里点「识别文字」
;   时，Screenshot\Pin.ahk 的 EscRegister() 已经把 Esc 注册成**全局热键**；热键钩子会把键吞掉，
;   按键根本落不到窗口上，Gui 的 Escape 事件永不触发 —— 表现为「在 OCR 结果窗按 Esc 没反应」
;   （实际发生的是整个编辑会话被 EditorEscDispatch 关掉，结果窗还挂在屏幕上）。
;   于是反向登记：本模块把「当前该被 Esc 关掉的窗口」放进这个上下文对象，由 EditorEscDispatch
;   最优先消费（见 src\Screenshot\Pin.ahk）。这样不必改动全局热键的注册状态。
;
; 为什么是「上下文对象」而不是直接调 Pin.ahk 的函数：Ocr.ahk 会被 test\Ocr\ 下的用例单独
;   #Include（只带 Config/DebugLog/Gdip），硬依赖 Pin.ahk 会直接把测试加载打挂；
;   Pin.ahk 侧用 IsSet 软调用 (OcrEscClose)，与 Screenshot.ahk 的 IndicatorCaptureSuppressFn 同一约定。
;
; 结构：{ hwnd, close }；hwnd 用于「只在窗口是活动窗口时接管」，close 是关窗回调；无人占用时为 0。
; ------------------------------------------------------------------
global OcrEscClose := 0

; ------------------------------------------------------------------
; 识别并在结果窗里展示（阻塞到窗口关闭）
; pBmp：待识别位图；anchor：{l,t,r,b} 用来摆窗口
; ------------------------------------------------------------------
OcrRun(pBmp, anchor) {
    global ScreenshotEscCancel, OCR_COMMON_MAX_DIM
    if !pBmp
        return
    ; 识别是同步的（系统引擎约 300~500ms，内置模块首次更久），期间界面不响应属正常；
    ; 先给用户一个「在处理」的反馈
    ToolbarTipShow("正在识别文字…", (anchor.l + anchor.r) // 2, anchor.b + 4, false)
    res := OcrRecognize(pBmp, {maxDim: OCR_COMMON_MAX_DIM})
    ToolbarTipHide()

    if !res.ok {
        OcrMessage("文字识别失败。`n`n" (res.err != "" ? res.err : "未知原因")
            . "`n`n可试试：检查 config.ini 的 [Ocr] 设置，或稍后重试。", anchor)
        return
    }
    if (res.text = "") {
        OcrMessage("没有识别到文字。`n`n可能是：画面里没有可识别的文字、字号太小，`n或识别引擎缺少中文模型 / 语言包。", anchor)
        return
    }
    ; 系统引擎没装中文语言包时，中文会被整段丢掉（只认出拉丁/数字），用户看到的像是「瞎识别」。
    ; 这是真实产品缺陷（环境缺件），必须给一句能行动的话，而不是让用户以为是程序坏了。
    ; 判定口径统一：lang 不以 zh 开头 = 不能认中文（内置模块恒为 "zh"，故只会命中系统引擎）
    hint := ""
    if !OcrLangHasChinese(res.lang) {
        hint := "当前系统无中文识别语言包，中文可能整段丢失。可安装内置模块（约 30MB）或安装 Windows 中文语言包"
        DebugLog("OCR: 语言包非中文（lang=" res.lang "），中文将无法识别")
    }
    ; 结果窗打开期间，Esc 归它自己（关闭窗口），不要顺带取消整个截图会话
    savedEsc := ScreenshotEscCancel
    ScreenshotEscCancel := 0
    try OcrShowResult(res.text, anchor, res.engine, hint)
    finally ScreenshotEscCancel := savedEsc
}

; ==================================================================
; 结果窗 / 提示窗的 DPI 换算（与工具栏 ToolbarUI.ahk 的 ToolbarDpi 同一套思路）
;
; 为什么需要：这两个窗口都带 -DPIScale，交给 Gui 的 x/y/w/h 全是**物理像素**（AHK 不再缩放），
;   但 AHK 对**字体**始终按 A_ScreenDPI/96 放大，-DPIScale 管不到字号（实测见
;   Launcher\Launcher.ahk 的 LauncherFontPt 注释）。于是 125% 屏上 s10 会按 12.5pt 渲染，
;   而按钮若写死 w84 h28（物理像素），「复制并关闭」5 个汉字就超出边框被切掉；
;   100% DPI 下勉强够，所以只在缩放屏暴露。
; 因此：只把**几何**按锚点所在显示器的缩放比放大，字号保持原样（否则双重放大）。
; ==================================================================

; 锚点所在显示器的缩放比（物理像素口径）。多屏各自设了不同缩放时取锚点那一块，
; 与结果窗落位（MonitorIndexAt + MonitorGetWorkArea）同源 —— 两处取不同屏幕就会错位。
; anchor 不是 {l,t,r,b} 几何对象时（提示窗可能被别处直接调用）回退系统 DPI。
OcrDpiScaleAt(anchor) {
    if IsObject(anchor)
        return DpiScaleAt((anchor.l + anchor.r) // 2, (anchor.t + anchor.b) // 2)
    return A_ScreenDPI / 96
}

; 设计尺寸（100% DPI 下的像素）→ 当前显示器的物理像素。100% DPI 时 scale = 1，结果与原值相同。
OcrDpiPx(n, scale) {
    return Round(n * scale)
}

; ------------------------------------------------------------------
; 结果窗：可编辑文本框（OCR 必然有错字，能改才实用）+ 复制 / 关闭
; text：整段识别文本；anchor：{l,t,r,b}；engine：实际出结果的引擎名（用于标题）
; hint：非空时在**顶部**加一行警示（「系统无中文语言包」这类），底部短句保持原样
; ------------------------------------------------------------------
OcrShowResult(text, anchor, engine := "", hint := "") {
    global OcrEscClose
    ; 全部几何走 px()：见文件上方「DPI 换算」段。字号 s10 不动（字体已被 AHK 放大）。
    s := OcrDpiScaleAt(anchor)
    px := OcrDpiPx.Bind(s)
    g := Gui("+AlwaysOnTop +Resize -DPIScale", "识别结果 · " OcrEngineLabel(engine))
    g.SetFont("s10", "Microsoft YaHei")
    g.MarginX := px(10)
    g.MarginY := px(8)
    g.BackColor := "F7F7F8"
    if (hint != "") {
        ; 置顶警示：整宽换行 + 琥珀色。放在 Edit 之上 —— 结果对不对要先看这句，
        ; 塞在按钮行右侧既会被截断，也会把结果窗撑到 ~700px 宽
        g.Add("Text", "w" px(460) " cB45309", hint)
    }
    ed := g.Add("Edit", "w" px(460) " h" px(200) " +Multi VScroll WantReturn", text)
    btnCopy := g.Add("Button", "x" px(10) " y+" px(10) " w" px(84) " h" px(28) " Default", "复制并关闭")
    g.Add("Button", "x+" px(8) " w" px(84) " h" px(28), "关闭").OnEvent("Click", (*) => g.Destroy())
    g.Add("Text", "x+" px(12) " yp+" px(7) " c707070", "可先改错字，再复制")
    btnCopy.OnEvent("Click", (*) => (A_Clipboard := ed.Text, g.Destroy()))
    ; 两条 Esc 通道都保留，分工见本文件顶部 OcrEscClose 的注释：
    ;   全局 Esc 热键在册时由 EditorEscDispatch 走 OcrEscClose 关窗（本行的 Escape 事件收不到键）；
    ;   热键没注册时（EscRegister 没跑过，或将来从别处直接调本函数）本行才是唯一通道。
    g.OnEvent("Escape", (*) => g.Destroy())
    g.OnEvent("Close", (*) => g.Destroy())
    ; 放在锚点下方；放不下翻到上方；再钳制到工作区。
    ; 注意下面的 ±8 是「窗口与选区的屏幕间距」，不是控件尺寸，故不乘 scale：
    ; 它与 OcrRun 里提示气泡的 anchor.b + 4 同一口径（选区物理像素上的偏移量）。
    ; 落位本身不用改：-DPIScale 下 GetPos 与工作区都是物理像素，与上面的几何同源。
    g.Show("Hide AutoSize")
    g.GetPos(, , &gw, &gh)
    idx := MonitorIndexAt((anchor.l + anchor.r) // 2, (anchor.t + anchor.b) // 2)
    MonitorGetWorkArea(idx, &ml, &mt, &mr, &mb)
    x := Min(Max(anchor.l, ml), mr - gw)
    y := anchor.b + 8
    if (y + gh > mb)
        y := anchor.t - 8 - gh
    y := Max(y, mt)
    g.Show("x" x " y" y)
    ; 打开即全选？不：用户多半要先看，全选会让误触覆盖；改为聚焦编辑框
    try ed.Focus()
    ; 登记「Esc 该关掉我」：窗口已 Show，hwnd 与置顶状态都已就绪
    OcrEscClose := { hwnd: g.Hwnd, close: (*) => g.Destroy() }
    try {
        WinWaitClose("ahk_id " g.Hwnd)
    } finally {
        ; 点复制 / 点关闭 / Esc / WM_CLOSE 各路退出路径都汇集到 WinWaitClose 之后，
        ; 所以清空只放这一处；在单个回调里清会漏掉其它出口
        OcrEscClose := 0
    }
}

; ------------------------------------------------------------------
; 引擎名 -> 结果窗标题里的中文标注
; ------------------------------------------------------------------
OcrEngineLabel(engine) {
    if (engine = "external")
        return "内置模块"
    if (engine = "system")
        return "系统"
    return "未知引擎"
}

; ------------------------------------------------------------------
; 语言包标记是否「能认中文」：只看前缀 zh（zh-Hans-CN / zh-CN / zh-Hant-TW 都算）
; 注意：内置模块返回的是 "paddle"（自带中文模型），所以调用方先看 engine，再决定要不要问这里
; ------------------------------------------------------------------
OcrLangHasChinese(lang) {
    return SubStr(StrLower(lang), 1, 2) = "zh"
}

; ------------------------------------------------------------------
; 提示窗（识别失败等），点确定或 Esc 关闭
; anchor：{l,t,r,b}，只用来取「锚点所在显示器」的缩放比（见本文件 DPI 换算段）
; ------------------------------------------------------------------
OcrMessage(msg, anchor := 0) {
    global OcrEscClose
    ; 与结果窗同一个病：-DPIScale 下 w320 文本 / w80 h28「知道了」是物理像素，
    ; 而字号被 AHK 按 DPI 放大 —— 200% 屏上按钮照样装不下三个汉字，故几何一起乘 scale。
    s := OcrDpiScaleAt(anchor)
    px := OcrDpiPx.Bind(s)
    g := Gui("+AlwaysOnTop -DPIScale", "文字识别")
    g.SetFont("s10", "Microsoft YaHei")
    g.MarginX := px(14)
    g.MarginY := px(12)
    g.Add("Text", "w" px(320), msg)
    btn := g.Add("Button", "x" px(120) " y+" px(14) " w" px(80) " h" px(28) " Default", "知道了")
    btn.OnEvent("Click", (*) => g.Destroy())
    ; 两条通道保留，理由同结果窗（见文件顶部 OcrEscClose 注释）
    g.OnEvent("Escape", (*) => g.Destroy())
    g.Show("AutoSize")
    ; 提示窗同样可能开在编辑会话里（识别失败就是这样），必须同样登记，
    ; 否则用户在这个「文字识别」小窗上按 Esc 依然是关掉整个编辑会话
    OcrEscClose := { hwnd: g.Hwnd, close: (*) => g.Destroy() }
    try {
        WinWaitClose("ahk_id " g.Hwnd)
    } finally {
        OcrEscClose := 0     ; 所有退出路径（确定 / Esc / WM_CLOSE）都汇集在此
    }
}

; ------------------------------------------------------------------
; 清理识别文本：系统 OCR 会把汉字逐字用空格隔开（「截 图 工 具」），这里把汉字之间的空白去掉；
; 中英文之间的空格保留（那是正常的排版分隔）。行尾统一 CRLF，末尾多余空行去掉。
; 两种引擎的结果文本都过这一层，保证结果窗里的文本风格一致。
; ------------------------------------------------------------------
OcrCleanText(text) {
    text := StrReplace(text, "`r`n", "`n")
    ; 两个汉字之间的空白直接删掉。注意只吃「行内空白」([^\S\r\n])：
    ; 用 \s 会把换行也吃掉，整段中文会被连成一行
    text := RegExReplace(text, "(?<=[\x{4e00}-\x{9fff}\x{3000}])[^\S\r\n\x{3000}]*[\x{3000}]+[^\S\r\n]*(?=[\x{4e00}-\x{9fff}\x{3000}])", "")
    text := RegExReplace(text, "(?<=[\x{4e00}-\x{9fff}])[ \t]+(?=[\x{4e00}-\x{9fff}])", "")
    text := RegExReplace(text, "\n{3,}", "`n`n")
    text := RegExReplace(text, "\s+$", "")
    return StrReplace(text, "`n", "`r`n")
}

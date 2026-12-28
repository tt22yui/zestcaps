; ==================================================================
; 简单截图（默认 F1，热键可配置）
; 热键由 Hotkeys.ahk 动态注册（可配置，见 src\Hotkeys\Hotkeys.ahk）
; 可通过设置窗口或 config.ini 的 ScreenshotEnabled 开关
;
; 依赖：Gdip 库（src\Lib\Gdip_All_v2.ahk，第三方）
;   来源：mmikeww/AHKv2-Gdip（已适配 AHK v2），仅用于屏幕截图与剪贴板
;
; 交互流程：
;   0) 冻结画面（Config.ahk 内置开关 SCREENSHOT_FREEZE，默认开）：按下热键先抓整个虚拟桌面
;      快照铺满屏幕，选区期间用户看到的是定格画面；确认后从快照裁剪并立即恢复实时桌面
;   1) 单窗口灰度蒙版（全屏挖洞）：非选区区域灰色半透明并拦截所有点击，选区透明露出下层内容
;   2) 蓝色边框 + 透明内部拦截层：悬停高亮窗口，拖动选择自定义矩形（选区可见下层内容且点击不穿透）
;   3) 拖出矩形后展示动作工具栏并进入微调阶段（选区保持未固定）：
;      选区内部左键拖动整体平移、沿外侧边框/四角拖动改大小（钉屏合并手法，丝滑），
;      悬停边/角/内部时切换对应的方向光标给出可拖动提示；
;      工具栏动作即确认：点击标注工具（矩形/箭头/椭圆/马赛克）→ 自动选中第 1 色（红色）
;      并无缝进入编辑窗（无需再点颜色，工具与颜色状态同步显示），立即可标注；
;      保存/钉屏/复制 → 直接输出到剪贴板/文件/置顶，取消由 Esc / 右键承担
; ==================================================================

#Include "..\Lib\Gdip_All_v2.ahk"
#Include "..\Ocr\Ocr.ahk"             ; 文字识别（系统 Windows.Media.Ocr）
#Include "..\Common\Anim.ahk"       ; 补间与缓动（工具栏「选区→编辑」过渡；与剪贴板浮窗形变 / 重排同一来源）
#Include "Common\Overlay.ahk"    ; 覆盖层共享组件（全屏挖洞蒙版 + 4 条边框），选区/编辑器/钉屏三阶段复用
#Include "Common\FreezeFrame.ahk" ; 冻结帧（按下热键先抓整屏快照，选区期间画面定格）
#Include "Common\ToolbarUI.ahk"  ; 工具栏通用组件（色块/扁平按钮/悬停），Editor 与选区工具栏共用
#Include "Editor.ahk"
#Include "Scroll\ScrollCapture.ahk"  ; 滚动截图（手动滚动 + 抓帧投票拼接），依赖 Editor/Pin 的 Esc 分发
#Include "Selection\WindowFind.ahk"
#Include "Selection\WindowList.ahk"  ; 窗口列表缓存 + 候选链（悬停不再每次 EnumWindows）
#Include "Selection\Hud.ahk"      ; 选区 HUD（尺寸/坐标徽标 + 首次使用提示条）
#Include "Selection\Select.ahk"

; ------------------------------------------------------------------
; 截图参数（文件名/颜色/透明度/阈值）统一在 Config.ahk 中定义
; ------------------------------------------------------------------

; ------------------------------------------------------------------
; GDI+ 初始化 / 退出清理
; ------------------------------------------------------------------
; 引用的全局配置（值在 Config.ahk 中赋值，此处显式声明供静态分析识别，避免 IDE 误报未赋值）
global SCREENSHOT_FILENAME
global SCREENSHOT_FREEZE
global GdipToken := 0
global ScreenshotMaskHwnds := []    ; 截图蒙版窗口 hwnd 数组（单窗口挖洞，供窗口悬停检测跳过）
global ScreenshotSelHwnd := 0       ; 选区透明拦截层 hwnd（供窗口悬停检测跳过）
global ScreenshotBorderHwnds := []  ; 覆盖层边框窗口 hwnd 数组（4 条：上/下/左/右，供窗口悬停检测跳过）
global ScreenshotEscCancel := 0     ; 截图选区阶段的 Esc 取消回调（统一 Esc 分发优先调用；非截图阶段为 0）
global ScreenshotSelOverlays := 0   ; 选区确认后保留的覆盖层（{mask, borders, selGui, toolbar}）；
                                    ; 蒙版/边框由后续流程接管（编辑器就地升级 / 钉屏），拦截层与工具栏按动作销毁
global ScreenshotAdjustCtx := 0     ; 选区微调阶段上下文（{region, borders, selGui, maskGui, mx/my/mw/mh, state, toolbar, drag}），消息钩子/定时器共享
global ScreenshotHoverCtx := 0      ; 悬停预览阶段上下文（{state, region, borders, selGui, mask, selLast}），滚轮切层级时重画覆盖层用
global ScreenshotSaveFilename := "" ; 选区保存确认的保存路径（SelectRegion 内确认后交外层落盘；取消保存不设置）
global ScreenshotSaveBitmap := 0    ; 选区保存确认时已定格的截图位图（SelectRegion 内先抓图再弹框，交外层落盘并释放；取消保存不设置）
global ScrollDialogOverlays := 0    ; 滚动截图弹系统保存框期间要临时藏起来的覆盖层 {mask, borders}
                                    ; （由 SelectRegionToCapture 的 case "scroll" 在进入前挂上、finally 里摘掉；
                                    ;   为 0 时 ScrollDialogHide/Show 空跑 —— GUI 用例直调 RunScrollCapture 即是此情形）
global SelectionHud := 0            ; 选区 HUD 对象（尺寸/坐标徽标 + 首次提示条；Selection\Hud.ahk 创建，_DestroyOverlays 销毁）
global SelectionHandles := []       ; 选区手柄窗口数组（8 个：四角 + 四边中点；悬停预览时隐藏，按下后随矩形移动）

; ------------------------------------------------------------------
; 抑制/恢复输入状态指示器：滚动截图等持续抓屏场景调用，避免指示器随光标被截进画面。
; 经 Indicator.ahk 注册的 super-global 回调软调用（仅 #Include Screenshot 的测试里该变量不存在，
; IsSet 判定后自动跳过，避免硬依赖导致加载失败）；采用引用计数，多阶段可成对 on/off 复用本函数。
; ------------------------------------------------------------------
SuppressIndicator(on) {
    global IndicatorCaptureSuppressFn
    if IsSet(IndicatorCaptureSuppressFn) && IsObject(IndicatorCaptureSuppressFn)
        try IndicatorCaptureSuppressFn.Call(on)
}

GdipToken := Gdip_Startup()
if !GdipToken {
    ; GDI+ 不可用时只停用截图功能，不弹模态框、更不退出脚本：
    ; CapsLock 切换/指示器等核心功能与截图无关，不应被一起带走
    ; （闪屏同样是 GDI+ 依赖，已按「优雅跳过」处理，此处保持一致）
    ScreenshotEnabled := false
    DebugLog("截图: GDI+ 初始化失败，已自动停用截图功能（其余功能正常）")
}
; 退出时不注册 OnExit 清理、也不调用 Gdip_Shutdown：GDI+ 在最后一次 shutdown 时才释放全部全局对象，
; 截图会话累积的位图/画布对象会使这一步挂起约 2 秒，阻塞 Reload 时旧实例退出
; （新实例被 #SingleInstance 等待，造成"重启慢"）。进程退出时系统自动回收 GDI+ 资源。

; ------------------------------------------------------------------
; 截图区域数据结构（记录屏幕矩形或跟踪的窗口）
; ------------------------------------------------------------------
class RegionSetting {
    win_id := 0
    left := 0, top := 0, right := 0, bottom := 0

    ; 由任意两点（顺序无所谓）设置矩形区域
    SetRegionByPos(x1, y1, x2, y2) {
        this.left   := Min(x1, x2)
        this.top    := Min(y1, y2)
        this.right  := Max(x1, x2)
        this.bottom := Max(y1, y2)
        this.win_id := 0
    }

    ; 由左上角坐标与宽高设置矩形区域
    SetRegionRect(x, y, w, h) {
        this.left := x
        this.top := y
        this.right := x + w
        this.bottom := y + h
        this.win_id := 0
    }

    ; 设置为跟踪指定窗口（悬停高亮窗口时使用）
    SetWinID(win_id) {
        if (this.win_id != win_id) {
            this.win_id := win_id
            this.check_win_id()
        }
    }

    ; 将 win_id 同步为窗口当前屏幕坐标；win_id=0 表示自由矩形
    check_win_id() {
        if (this.win_id = 0)
            return true
        ; 用可见边界（DWM 扩展帧边界，见 WindowFind.ahk GetWindowVisibleRect）替代 WinGetPos：
        ; WinGetPos/GetWindowRect 在 Win10/11 会带上不可见的调整边框与投影，使窗口高亮与
        ; 截图区域比可见窗口外扩约 7~8px（对齐 ShareX）。窗口已销毁或查询失败时回落自由矩形。
        ; 本函数由悬停/拖动定时器与消息回调复用，DllCall 失败只返回 false、不抛异常，中断更安全。
        if !GetWindowVisibleRect(this.win_id, &l, &t, &r, &b) {
            this.win_id := 0
            return false
        }
        this.left := l
        this.top := t
        this.right := r
        this.bottom := b
        return true
    }

    ; 输出 x/y/w/h（会先同步窗口坐标）
    GetRegionRect(&x, &y, &w, &h) {
        this.check_win_id()
        x := this.left
        y := this.top
        w := this.right - this.left
        h := this.bottom - this.top
        return (w > 0 && h > 0)
    }

    ; 用于 Gui.Show 的定位字符串
    GuiString() {
        this.GetRegionRect(&x, &y, &w, &h)
        return "NA x" x " y" y " w" w " h" h
    }

    ; 用于 Gdip_BitmapFromScreen 的屏幕区域字符串
    ScreenString() {
        this.GetRegionRect(&x, &y, &w, &h)
        return x "|" y "|" w "|" h
    }
}

; ------------------------------------------------------------------
; 工具函数
; ------------------------------------------------------------------

; ------------------------------------------------------------------
; 保存对话框：使用系统 FileSelect 对话框，默认由 Windows 自行定位（居中屏幕），
; 不做位置定位（AHK v2 的 FileSelect 打开系统对话框后由独立线程托管，
; 当前线程消息循环被阻塞，钩子无法可靠拦截其激活事件，故放弃跟随截图位置）
; ------------------------------------------------------------------

; 弹出系统保存对话框选取 PNG 保存路径（取消返回 ""）
; 返回已补全 .png 扩展名的完整路径；pBitmap 为截图位图（调用方负责释放）
SelectSaveFilename() {
    global SCREENSHOT_FILENAME
    defaultName := FormatTime(, SCREENSHOT_FILENAME)  ; 对话框默认文件名（如 Screen 20260821-170000.png），作为起始"目录/文件名"传入
    try {
        selected := FileSelect("S", defaultName, "保存截图", "PNG 图片 (*.png)")
    } catch {
        return ""  ; 对话框打开失败（如系统限制），按取消处理
    }
    if selected = ""
        return ""  ; 用户取消保存
    if !RegExMatch(selected, "\.\w+$")
        selected .= ".png"  ; 用户未输入扩展名时自动补 .png
    return selected
}

; ------------------------------------------------------------------
; 滚动截图弹系统保存框期间的覆盖层临时隐藏/恢复
;
; 为什么需要：ScrollResultSave 只在提示条上点「保存」时才弹 FileSelect("S")，而那一刻屏幕上
;   还留着全屏置顶蒙版 + 4 条置顶边框（+AlwaysOnTop），另存为对话框既非置顶、也无 owner 窗口，
;   因而被压在下面 —— 用户看不到也点不到。普通截图走 ConfirmSelectionSave，弹框前已隐藏同一批
;   窗口（见该函数注释），滚动截图当初漏了这一步。
;
; 为什么用模块级变量而不是函数参数：RunScrollCapture 已有自己的调用契约（GUI 用例
;   test_scroll_flow.ahk 直调 RunScrollCapture(region)），加参数会波及测试；而这批覆盖层的
;   生命周期严格嵌在一次滚动截图内，用全局变量挂上/摘掉更省事。
;   空值安全：is 0 时两个函数直接返回（GUI 用例直调 RunScrollCapture 就是这种情形）。
; ------------------------------------------------------------------

; 弹保存框前：藏掉蒙版与边框。它们都是 +AlwaysOnTop 的全屏/环屏窗口，
;   不藏的话系统另存为对话框（既非置顶、也无 owner）会被压在下面 —— 与
;   ConfirmSelectionSave 的做法一致。空值安全：GUI 用例直调 RunScrollCapture 时这里是 0
ScrollDialogHide() {
    global ScrollDialogOverlays
    ovs := ScrollDialogOverlays
    if !IsObject(ovs)
        return
    if IsObject(ovs.mask) && ovs.mask.hwnd
        try ovs.mask.gui.Hide()
    if IsObject(ovs.borders)
        try BorderStripsHide(ovs.borders)
}

; 保存框关闭后恢复（用户取消保存时要回到「选区还在、可继续操作」的样子）
;   恢复顺序必须是「先蒙版、再边框」：Show 会把窗口提到同层最前，反序的话蒙版会压到 4 条边框之上，
;   边框（半透明天蓝）被半透明灰蒙版盖住，颜色立刻发闷 —— 与选区阶段的层次
;   「… → 蒙版 → 4 条边框 → …」（见 Select.ahk 第 114 行）以及 ConfirmSelectionSave 的恢复顺序一致
ScrollDialogShow() {
    global ScrollDialogOverlays
    ovs := ScrollDialogOverlays
    if !IsObject(ovs)
        return
    if IsObject(ovs.mask) && ovs.mask.hwnd
        try ovs.mask.gui.Show("NA")
    if IsObject(ovs.borders)
        try BorderStripsShow(ovs.borders)
}

; 选区保存动作：先按当前选区定格画面，再弹系统保存对话框确认保存路径（对齐 ShareX 先定格再弹框）
; 1) 先隐藏选区拦截层（覆盖整个选区，抓图前必须移开，否则会进入画面），按当前 region 抓取定格位图；
;    蒙版/边框/工具栏均在选区矩形外，不影响抓图内容，弹框前统一隐藏（避免全屏置顶蒙版遮挡对话框）
; 2) 覆盖层隐藏用 Gui.Hide/Show 而非 WinHide/WinShow（非阻塞，避免每窗口同步等待造成保存流程卡顿）
; 3) 用户取消保存（或对话框打开失败/抓图失败）时恢复覆盖层、释放已抓位图返回 ""，
;    由调用方回到选区微调（对齐"取消不结束截图"的交互）；保存成功保持覆盖层隐藏，
;    位图存入全局 ScreenshotSaveBitmap 交外层落盘，返回完整路径
ConfirmSelectionSave(region, maskOv, borders, selGui, toolbar) {
    global ScreenshotSaveBitmap
    ; 先隐藏选区拦截层并定格当前选区画面（此时蒙版/边框仍显示，抓图只取选区矩形内真实内容）
    if IsObject(selGui) && selGui.Hwnd
        selGui.Hide()
    pBitmap := CaptureRegion(region)
    if !pBitmap {
        ; 抓图失败：恢复拦截层后按取消处理（回选区微调）
        if IsObject(selGui) && selGui.Hwnd
            selGui.Show("NA")
        return ""
    }
    if IsObject(maskOv) && maskOv.hwnd
        maskOv.gui.Hide()
    if IsObject(borders)
        for b in borders
            b.Hide()
    if IsObject(toolbar) && toolbar.Hwnd
        toolbar.Hide()
    FreezeFrameHide()  ; 保存对话框期间恢复实时桌面，避免对话框悬浮在定格画面上
    saved := false
    filename := ""
    try {
        filename := SelectSaveFilename()
        if filename != ""
            saved := true
    } finally {
        ; 仅取消保存时恢复覆盖层（保持选区微调状态继续操作）并释放已抓位图；
        ; 保存成功时覆盖层保持隐藏，避免「恢复→随即销毁」的闪回与停留
        if !saved {
            Gdip_DisposeImage(pBitmap)
            if IsObject(maskOv) && maskOv.hwnd
                maskOv.gui.Show("NA")
            if IsObject(borders)
                for b in borders
                    b.Show("NA")
            if IsObject(selGui) && selGui.Hwnd
                selGui.Show("NA")
            if IsObject(toolbar) && toolbar.Hwnd
                toolbar.Show("NA")
            ; 冻结层压回蒙版之下（Show 会把置顶窗口提到最前，不压回会盖住蒙版挖洞）
            FreezeFrameShow(IsObject(maskOv) ? maskOv.hwnd : 0)
        }
    }
    if saved {
        ScreenshotSaveBitmap := pBitmap  ; 交外层落盘（外层负责释放与复位）
        return filename
    }
    return ""
}

; ------------------------------------------------------------------
; 截图：截取指定区域，返回 GDI+ bitmap（调用方负责释放）；失败返回 0
; 冻结模式下从按下热键时的快照裁剪（所见即所得）；否则实时抓屏
; ------------------------------------------------------------------
CaptureRegion(region) {
    global ScreenshotFreeze
    if IsObject(ScreenshotFreeze)
        return FreezeFrameCrop(region)
    return CaptureRegionLive(region)
}

; ------------------------------------------------------------------
; 实时抓屏（忽略冻结快照）：滚动截图必须在自动滚动过程中持续抓取实时内容
; ------------------------------------------------------------------
CaptureRegionLive(region) {
    pBitmap := Gdip_BitmapFromScreen(region.ScreenString(), 0x40CC0020)
    if (!pBitmap || pBitmap = -1)
        return 0
    return pBitmap
}

; ------------------------------------------------------------------
; 热键入口（默认 F1，热键可配置，见 Hotkeys.ahk）
; ------------------------------------------------------------------
SelectRegionToCapture() {
    global ScreenshotEnabled, ScreenshotSelOverlays, ScreenshotSaveFilename, ScreenshotSaveBitmap
    global ScrollDialogOverlays   ; 显式 global：函数内赋值未声明会静默变局部变量（本仓库老坑 LocalSameAsGlobal）
    global PIN_TRANSITION_MASK_MS, PIN_TRANSITION_TOOLBAR_MS   ; 选区 → 钉住过渡时长

    ; 功能关闭时直接返回（不透传 F1）
    if !ScreenshotEnabled {
        return
    }

    DebugLog("Screenshot: 热键触发")

    ; 输入状态指示器（中/英/A 小方块）是 AlwaysOnTop 且跟随光标：按下 F1 的瞬间它若正显示，
    ; 会被 CAPTUREBLT 一起抓进冻结帧，并继续盖在定格画面上淡出（IND_FADE_OUT_MS ≈ 200ms）——
    ; 用户看到的就是「一开始截图，屏幕角落快速闪一下」，而且这个小方块会被烙进截图里。
    ; 全程抑制（引用计数，与滚动截图用同一套）→ 立即隐藏、不留淡出尾巴；结束时统一恢复。
    ; 必须在 FreezeFrameBegin 之前抑制，否则已经进了快照。
    SuppressIndicator(true)

    ; 临时启用每显示器 DPI 感知，确保 GDI+ 截图坐标正确（高 DPI / 多显示器）
    prevCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -3, "Ptr")
    try {
        region := RegionSetting()
        ; 冻结画面：按下热键的瞬间先抓整屏快照，选区期间用户看到的是定格画面
        ; （功能关闭或抓取失败时自动退回实时画面，不阻断截图）
        FreezeFrameBegin()
        action := SelectRegion(region, &initialTool, &initialColor)
        if action = "cancel" {
            DebugLog("Screenshot: 已取消")
            return
        }
        ; 选区确认后蒙版/边框仍保留（见 SelectRegion）：仅隐藏选区内的透明拦截层（几乎不可见）；
        ; 边框位于选区外侧（BorderStripsMove），不进入抓屏区域，保持显示直至后续动作
        ; 就绪（由 FinishSelectionOverlays 统一处理），避免释放瞬间边框消失造成闪烁
        ; save 动作例外：位图已在 SelectRegion 内定格（ConfirmSelectionSave 先抓图再弹框），跳过公共抓图
        ; scroll 动作例外：滚动截图自行管理抓帧与覆盖层，进入独立流程（见下方 case "scroll"）
        pBitmap := 0
        if (action != "save" && action != "scroll") {
            if ScreenshotSelOverlays {
                ScreenshotSelOverlays.selGui.Hide()
            }
            pBitmap := CaptureRegion(region)
            if !pBitmap {
                DebugLog("Screenshot: 截图失败")
                FinishSelectionOverlays()  ; 兜底销毁遗留覆盖层，避免蒙版残留卡屏
                return
            }
            FreezeFrameEnd()  ; 选区已确认并裁好位图：立即恢复实时桌面
        }
        ; 按工具栏动作分发：标注 → 编辑窗；复制/保存/钉屏 → 直接输出后关闭截图
        switch action {
            case "copy":
                ; 复制失败（剪贴板被占用 / GDI+ 异常）也要销毁覆盖层并释放位图：
                ; 这条分支是「没有后续流程接管覆盖层」的终点，漏掉就是全屏蒙版留在屏幕上
                try {
                    Gdip_SetBitmapToClipboard(pBitmap)
                    DebugLog("Screenshot: 已复制到剪贴板")
                } catch as err {
                    DebugLog("Screenshot: 复制到剪贴板失败 - " err.Message)
                    TrayTip "复制失败", err.Message, "IconX"
                }
                Gdip_DisposeImage(pBitmap)
                FinishSelectionOverlays()
            case "save":
                ; 位图与路径已在选区微调阶段确认（SelectRegion 内先定格画面再弹框，
                ; 取消则恢复覆盖层回到选区微调，不会走到这里），此处仅销毁覆盖层恢复屏幕并落盘
                pBitmap := ScreenshotSaveBitmap
                ScreenshotSaveBitmap := 0  ; 复位，避免残留影响下一次截图
                filename := ScreenshotSaveFilename
                ScreenshotSaveFilename := ""
                FinishSelectionOverlays()
                ; Gdip 库约定：0=成功、负值=失败（见 Gdip_All_v2.ahk 的 Gdip_SaveBitmapToFile），
                ; 故必须显式比较 = 0，直接当布尔用会把成功判成失败
                if (pBitmap && Gdip_SaveBitmapToFile(pBitmap, filename) = 0) {
                    DebugLog("Screenshot: 已保存 -> " filename)
                } else {
                    DebugLog("Screenshot: 保存失败")
                    ; 参数顺序是 TrayTip(Text, Title, Options)：正文在前、标题在后（见 GlobalError.ahk
                    ; 的 TrayTip("发生内部错误：…", "ZestCaps", "Icon!")）。此前写成「标题在前」，
                    ; 结果是加粗标题变成 24 字长句、正文只剩「截图保存失败」，与本文件其它 TrayTip
                    ; 及 Updater 的范式都不一致。三处「截图保存失败」（本文件 / Editor.ahk /
                    ; Scroll/ScrollCapture.ahk）必须逐字相同，改一处就要一起改。
                    TrayTip "无法写入文件，请检查磁盘空间或目标目录权限。", "截图保存失败", "IconX"
                }
                if pBitmap
                    Gdip_DisposeImage(pBitmap)
            case "pin":
                ; 非阻塞钉屏：位图由钉屏会话接管，窗口关闭时自动释放；
                ; 以选区左上角为锚点（topleft）：窗口尺寸与选区一致时精确覆盖选区（无跳位），
                ; 缩图时从选区左上角向右下展开，视觉连续；
                ; 选区边框交接给钉屏会话（拖动跟随、关闭释放），蒙版/拦截层/工具栏销毁
                region.GetRegionRect(&px, &py, &pw, &ph)
                ; ⚠️ PinCreateAsync 内部是裸调用（Gdip 建位图 / Gui.Show）：它一旦抛错，
                ;    既没有会话接管位图，也没有人拆覆盖层 —— 全屏蒙版会把桌面挡住并拦掉所有点击，
                ;    用户只能重启程序。这里兜住：位图/覆盖层都归本函数释放。
                try {
                    PinCreateAsync(pBitmap, px, py, "topleft", ScreenshotSelOverlays ? ScreenshotSelOverlays.borders : 0)
                } catch as err {
                    DebugLog("Screenshot: 钉屏失败 - " err.Message)
                    FinishSelectionOverlays()
                    if pBitmap
                        Gdip_DisposeImage(pBitmap)
                    TrayTip "钉屏失败", err.Message, "IconX"
                    return
                }
                ; 过渡：蒙版淡出 + 工具栏渐隐（异步销毁，画面不瞬切）；图钉徽章入场由 PinCreateAsync 内触发
                FinishSelectionOverlays(false, true, false, PIN_TRANSITION_MASK_MS, PIN_TRANSITION_TOOLBAR_MS)
                DebugLog("Screenshot: 已钉屏")
            case "scroll":
                ; 滚动截图：拆掉选区内透明拦截层与动作工具栏（滚动由用户自己操作，
                ; 程序不投递任何输入），保留蒙版/边框作区域指示；
                ; RunScrollCapture 阻塞到用户点「复制」/「保存」/「取消」。注意这里**没有**
                ; 「完成」这一步：点「复制」或「保存」本身就已经是收尾动作（合成长图 + 直接执行），
                ; 一次点击出结果；画面静止/超时/到长度上限只是停止抓帧，提示条仍留着等用户点。
                ; 返回字符串结果（"copy" / "save:<路径>" / "save_fail" / "cancel"）——
                ; 不再进标注编辑窗，长图由它自己释放
                ovs := ScreenshotSelOverlays
                ScreenshotSelOverlays := 0
                scrollResult := ""
                ScrollDialogOverlays := ovs   ; 挂给 ScrollResultSave：点「保存」弹系统对话框前，由它藏掉蒙版/边框
                try {
                    _DestroyOverlays(0, 0, ovs.selGui, ovs.toolbar, false)
                    scrollResult := RunScrollCapture(region)
                } finally {
                    ; ⚠️ 必须在 MaskOverlayDestroy / BorderStripsDestroy 之前清 0：销毁后那两个
                    ;   对象就是悬空引用，留着会让下一次保存框的 Hide/Show 打在已销毁的 GUI 上
                    ScrollDialogOverlays := 0
                    MaskOverlayDestroy(ovs.mask)
                    BorderStripsDestroy(ovs.borders)
                    ; ⚠️ 这里**不要**再 SuppressIndicator(false)：本次进 SelectRegionToCapture 只
                    ;   acquire 了一次（第 281 行），释放统一由函数末尾的 finally 做；而
                    ;   RunScrollCapture 自己也有一对成对的 acquire/release（ScrollCapture.ahk）。
                    ;   早先在这里多松一次，引用计数就比实际少 1：并发打开剪贴板浮窗时，它自己那份
                    ;   抑制会被这次多余的 release 抹掉（指示器浮回浮窗上面）；单开截图时则表现为
                    ;   「滚动截图结束、编辑窗还在时指示器提前回来」。
                }
                DebugLog("Screenshot: 滚动截图结束 -> " scrollResult)
            default:  ; "editor"：打开标注编辑窗（接管 pBitmap 生命周期，编辑结束时自动释放）
                ; initialTool/initialColor：点击标注工具时自动选中的预选工具与第 1 色（红色），
                ; 编辑器打开时同步该状态，立即可标注；保存/钉屏/复制/双击复制等输出动作不会进编辑器；
                ; 蒙版/边框就地升级给编辑器（洞切换到编辑窗、边框跟随编辑窗），不销毁重建；
                ; 选区工具栏由编辑器接管（row1 跨阶段持久，进编辑只补行2）；编辑器环境（编辑窗首帧）
                ; 就绪后由 leftoverCleanup 销毁遗留的拦截层（keepToolbar 保留工具栏），消除整屏明暗跳变
                ovs := ScreenshotSelOverlays
                inherited := ovs ? {mask: ovs.mask, borders: ovs.borders} : 0
                try {
                    result := ShowEditor(pBitmap, region, FinishSelectionOverlays.Bind(true, true, true), initialTool, initialColor, inherited)
                } catch as e {
                    FinishSelectionOverlays()  ; 编辑器初始化异常：兜底销毁遗留覆盖层，避免全屏蒙版卡屏
                    throw
                }
                DebugLog("Screenshot: 编辑结束 -> " result)
        }
    } finally {
        FreezeFrameEnd()  ; 兜底：任何异常/提前返回路径都不留下定格窗口
        DllCall("SetThreadDpiAwarenessContext", "Ptr", prevCtx, "Ptr")
        SuppressIndicator(false)  ; 兜底恢复指示器（任何异常/提前返回路径都要还原，计数归零才真正解除）
    }
}

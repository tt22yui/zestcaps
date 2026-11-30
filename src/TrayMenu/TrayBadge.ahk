; ==================================================================
; 托盘红点 —— 「有可用更新」的通知
; 为什么不用弹窗：启动检查在新版本出现时弹 MsgBox 会打断正在做的事，
;   而且弹窗被关掉之后就没有第二次入口。0.6.0 起改为：
;   ① 托盘图标右下角叠一个红点（通知区可见即可，不抢焦点）；
;   ② 托盘悬停提示多一行版本号；
;   ③ 托盘右键菜单顶部多一条「有新版本 vX — 点击更新」的入口。
;
; 实现要点：
;   - 绿色单 exe 发行没有独立图标文件可读，故**运行期合成**：
;     取基础图标（源码运行读 resources\capslock.ico，编译版从自身 exe 提取）→
;     Gdip 画到 32×32 画布 → 叠红点 → 存 PNG → 包成 ICO → TraySetIcon。
;   - 为什么绕一圈写 ICO 而不是直接 TraySetIcon(HICON)：HICON 传参在各版本上行为不一，
;     而「TraySetIcon(ico 文件, 1, Freeze=true)」是文档明确的用法；Freeze 之后文件即使被删，
;     已加载的图标仍然有效（本模块在关闭红点时顺手删掉临时 ICO）。
;   - 合成失败只退化为「不显示红点、只改悬停提示」，绝不因为画不出图就丢掉更新通知。
; 依赖：Gdip_All_v2.ahk（Screenshot.ahk 已在启动时 Gdip_Startup，这里可复用）、DebugLog.ahk
; ==================================================================

TrayBadgeOn      := false   ; 当前是否显示红点
TrayBadgeBaseTip := ""      ; 原始托盘悬停提示（InitTrayMenu 传入，关闭红点时还原）
TrayBadgeIcoPath := ""      ; 当前生效的临时 ICO 路径（关闭红点时删除）

TRAY_BADGE_SIZE      := 32     ; 画布边长（托盘最终按 16/20/24 缩放，32 是最稳的源尺寸）
TRAY_BADGE_DOT_CX    := 23     ; 红点圆心 X（偏右下角）
TRAY_BADGE_DOT_CY    := 23     ; 红点圆心 Y
TRAY_BADGE_DOT_R     := 6      ; 红点半径（32px 画布 → 16px 托盘上约 6px 直径）
TRAY_BADGE_RING_R    := 7.5    ; 深色描边半径（浅色任务栏上不描边会糊成一片）
TRAY_BADGE_DOT_COLOR := 0xFFE5484D  ; 红点色（与设置页告警色同源）
TRAY_BADGE_RING_COLOR := 0xFF14161A ; 描边色（近黑，与深色任务栏同色系）

; ------------------------------------------------------------------
; 初始化：记下原始提示、清掉上次会话遗留的临时图
; ------------------------------------------------------------------
TrayBadgeInit(baseTip) {
    global TrayBadgeBaseTip
    TrayBadgeBaseTip := baseTip
    TrayBadgeCleanStale()
}

; 清理 %TEMP% 里本模块产生的临时文件（被占用/删不掉就忽略，下次再清）
TrayBadgeCleanStale() {
    try {
        Loop Files, A_Temp "\zestcaps_tray_*.*"
            try FileDelete A_LoopFilePath
    }
}

; ------------------------------------------------------------------
; 状态变化入口（由 Updater 经 UpdaterBadgeHook 调用）
; 状态没变就直接返回：每次启动检查都重建菜单/重画图标会让托盘图标闪一下
; ------------------------------------------------------------------
TrayBadgeSetAvailable(available) {
    global TrayBadgeOn
    available := available ? true : false
    if (available = TrayBadgeOn)
        return
    TrayBadgeOn := available
    TrayMenuRebuild()      ; 菜单里那条「有新版本」入口要跟着出现/消失
    TrayBadgeApply()
}

; ------------------------------------------------------------------
; 应用当前状态：开 → 合成并设置红点图标 + 改提示；关 → 还原默认图标与提示
; ------------------------------------------------------------------
TrayBadgeApply() {
    global TrayBadgeOn, TrayBadgeBaseTip, TrayBadgeIcoPath
    if TrayBadgeOn {
        path := TrayBadgeComposeIco()
        if (path != "") {
            try {
                TraySetIcon(path, 1, true)
                TrayBadgeIcoPath := path
            } catch as err {
                DebugLog("托盘红点: 设置图标失败 - " err.Message)
            }
        }
        ; 无论图标有没有合成成功，提示文字都要带上版本号（这是兜底的通知手段）
        TrayBadgeSetTip()
        return
    }
    try TraySetIcon()          ; 省略参数 = 还原脚本自身图标
    if (TrayBadgeIcoPath != "") {
        try FileDelete TrayBadgeIcoPath   ; Freeze 加载后删文件不影响已生效的图标
        TrayBadgeIcoPath := ""
    }
    try A_IconTip := TrayBadgeBaseTip
}

; 悬停提示：原提示 + 一行「有新版本 vX」
TrayBadgeSetTip() {
    global TrayBadgeBaseTip
    ver := HasPendingUpdate() ? PendingUpdateField("version") : ""
    tip := TrayBadgeBaseTip
    if (ver != "")
        tip .= "`n有新版本 v" ver "（点托盘右键可更新）"
    try A_IconTip := tip
}

; ------------------------------------------------------------------
; 合成带红点的 ICO，返回文件路径；失败返回空串
; ------------------------------------------------------------------
TrayBadgeComposeIco() {
    global TRAY_BADGE_SIZE, TRAY_BADGE_DOT_CX, TRAY_BADGE_DOT_CY
    global TRAY_BADGE_DOT_R, TRAY_BADGE_RING_R, TRAY_BADGE_DOT_COLOR, TRAY_BADGE_RING_COLOR
    base := TrayBadgeBaseBitmap()
    if !base
        return ""
    sz := TRAY_BADGE_SIZE
    pngPath := A_Temp "\zestcaps_tray_" A_TickCount ".png"
    icoPath := A_Temp "\zestcaps_tray_" A_TickCount ".ico"
    canvas := 0, g := 0, brushRing := 0, brushDot := 0
    try {
        canvas := Gdip_CreateBitmap(sz, sz)          ; 默认 32bpp ARGB，背景全透明
        g := Gdip_GraphicsFromImage(canvas)
        if !g
            throw Error("Gdip 画布创建失败")
        Gdip_SetSmoothingMode(g, 4)                  ; 4 = AntiAlias：红点边缘不锯齿
        Gdip_SetInterpolationMode(g, 7)              ; 7 = HighQualityBicubic：缩放基础图标不发虚
        ; 基础图标铺满画布
        Gdip_DrawImage(g, base, 0, 0, sz, sz
            , 0, 0, Gdip_GetImageWidth(base), Gdip_GetImageHeight(base))
        ; 先描边再红点：2px 宽的深色环让红点在浅色任务栏上也能立住
        brushRing := Gdip_BrushCreateSolid(TRAY_BADGE_RING_COLOR)
        Gdip_FillEllipse(g, brushRing
            , TRAY_BADGE_DOT_CX - TRAY_BADGE_RING_R, TRAY_BADGE_DOT_CY - TRAY_BADGE_RING_R
            , TRAY_BADGE_RING_R * 2, TRAY_BADGE_RING_R * 2)
        brushDot := Gdip_BrushCreateSolid(TRAY_BADGE_DOT_COLOR)
        Gdip_FillEllipse(g, brushDot
            , TRAY_BADGE_DOT_CX - TRAY_BADGE_DOT_R, TRAY_BADGE_DOT_CY - TRAY_BADGE_DOT_R
            , TRAY_BADGE_DOT_R * 2, TRAY_BADGE_DOT_R * 2)
        Gdip_SaveBitmapToFile(canvas, pngPath, 100)
        if !FileExist(pngPath)
            throw Error("PNG 落盘失败")
        TrayBadgeWriteIco(pngPath, icoPath, sz, sz)
        if !FileExist(icoPath)
            throw Error("ICO 落盘失败")
        return icoPath
    } catch as err {
        DebugLog("托盘红点: 合成图标失败 - " err.Message)
        return ""
    } finally {
        if brushDot
            Gdip_DeleteBrush(brushDot)
        if brushRing
            Gdip_DeleteBrush(brushRing)
        if g
            Gdip_DeleteGraphics(g)
        if canvas
            Gdip_DisposeImage(canvas)
        if base
            Gdip_DisposeImage(base)
        try FileDelete pngPath                       ; PNG 只是中间产物
    }
}

; ------------------------------------------------------------------
; 基础图标位图：优先仓库里的 ico（源码运行），否则从当前 exe 提取（编译版）
; 返回 Gdip 位图（调用方负责 Dispose），失败返回 0
; ------------------------------------------------------------------
TrayBadgeBaseBitmap() {
    ico := A_ScriptDir "\resources\capslock.ico"
    if FileExist(ico) {
        try {
            bmp := Gdip_CreateBitmapFromFile(ico, 1, 32)
            if bmp
                return bmp
        }
    }
    return TrayBadgeBitmapFromExe(A_ScriptFullPath)
}

; 从 exe 里取第一个图标（大图标优先，32px 更接近画布尺寸）
TrayBadgeBitmapFromExe(exePath) {
    large := 0, small := 0
    count := 0
    try count := DllCall("shell32\ExtractIconExW", "WStr", exePath, "Int", 0
        , "Ptr*", &large, "Ptr*", &small, "UInt", 1, "Int")
    catch as err {
        DebugLog("托盘红点: 提取 exe 图标失败 - " err.Message)
        return 0
    }
    hIcon := (count > 0) ? (large ? large : small) : 0
    if !hIcon {
        if large
            DllCall("user32\DestroyIcon", "Ptr", large)
        if small
            DllCall("user32\DestroyIcon", "Ptr", small)
        return 0
    }
    bmp := 0
    try bmp := Gdip_CreateBitmapFromHICON(hIcon)
    ; 位图已经独立于 HICON，句柄用完即毁（两个都要，ExtractIconEx 一次给一对）
    if large
        DllCall("user32\DestroyIcon", "Ptr", large)
    if small
        DllCall("user32\DestroyIcon", "Ptr", small)
    return bmp
}

; ------------------------------------------------------------------
; 把 PNG 包成单图 ICO（Vista+ 支持 PNG 压缩的图标条目，省掉 BMP/掩码那套老格式）
; 结构：ICONDIR(6) + ICONDIRENTRY(16) + PNG 原始字节
; ------------------------------------------------------------------
TrayBadgeWriteIco(pngPath, icoPath, w, h) {
    png := FileRead(pngPath, "RAW")     ; RAW 读法返回 Buffer，保留原始字节
    n := png.Size
    buf := Buffer(22 + n, 0)
    NumPut("UShort", 0, buf, 0)                 ; reserved
    NumPut("UShort", 1, buf, 2)                 ; type = 1（图标）
    NumPut("UShort", 1, buf, 4)                 ; 图像数量
    NumPut("UChar", w >= 256 ? 0 : w, buf, 6)   ; 宽（256 记作 0）
    NumPut("UChar", h >= 256 ? 0 : h, buf, 7)   ; 高
    NumPut("UChar", 0, buf, 8)                  ; 调色板颜色数（真彩为 0）
    NumPut("UChar", 0, buf, 9)                  ; reserved
    NumPut("UShort", 1, buf, 10)                ; planes
    NumPut("UShort", 32, buf, 12)               ; 位深
    NumPut("UInt", n, buf, 14)                  ; 图像数据长度
    NumPut("UInt", 22, buf, 18)                 ; 数据偏移（紧跟在目录之后）
    DllCall("RtlMoveMemory", "Ptr", buf.Ptr + 22, "Ptr", png.Ptr, "UPtr", n)
    f := FileOpen(icoPath, "w")
    if !IsObject(f)
        throw Error("ICO 文件无法写入")
    try f.RawWrite(buf)
    finally f.Close()
}

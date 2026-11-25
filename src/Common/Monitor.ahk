; ==================================================================
; 显示器命中共享工具（截图选区 / 编辑器 / 钉屏 / 工具栏 / 剪贴板列表 共用）
; 自 Overlay.ahk 抽出：ToolbarPlaceUnder 原另写了一份相同的命中循环，合并去重（P1-4）
; 放在 src\Common\ 而非 Screenshot\Common\：剪贴板列表浮窗也要按光标所在显示器
; 夹取位置，跨模块共用后不应挂在某个业务模块下
; 另提供 WorkAreaAt：各调用点原各自写「先 MonitorIndexAt 再 MonitorGetWorkArea」的两行组合，
; 归到一处避免命中口径（工作区 vs 全屏、多显示器取哪块）在 7 处各写各的。
; 以及 DpiScaleAt：按「锚点所在显示器」取缩放比（原 Clipboard\ListUI\Motion.ahk 的
; ClipDpiScale 搬来共用，启动器落位与画布尺寸也要同一口径）。
; 仅依赖 AHK 内置 Monitor* 函数与 Shcore\GetDpiForMonitor，无其它模块依赖。
; ==================================================================

; 返回坐标点所在的显示器编号（1-based；未命中任何显示器时返回 1 兜底）
MonitorIndexAt(x, y) {
    Loop MonitorGetCount() {
        MonitorGet(A_Index, &ml, &mt, &mr, &mb)
        if (x >= ml && x < mr && y >= mt && y < mb)
            return A_Index
    }
    return 1
}

; 取坐标点所在显示器的**工作区**（排除任务栏；多显示器取命中那一块）。
; &l/&t/&r/&b 为工作区边界（物理像素），返回该显示器编号。
; 命中口径统一走 MonitorIndexAt，避免各调用点各写一遍同样的两行组合。
WorkAreaAt(x, y, &l, &t, &r, &b) {
    idx := MonitorIndexAt(x, y)
    MonitorGetWorkArea(idx, &l, &t, &r, &b)
    return idx
}

; 物理像素 → AHK 逻辑像素的缩放比，取**锚点所在显示器那一档**。
; ⚠️ 不能直接用 A_ScreenDPI：多显示器各自设了不同缩放时它给的是主屏（系统）那一档，
;    锚点在副屏上就会按错的因子换算 —— 落点整体偏移，夹取用的工作区边界也跟着错。
;    取法：用锚点问「它落在哪个显示器」（MonitorFromPoint）→ 取该显示器的有效 DPI
;    （GetDpiForMonitor）。单屏 / 锚点在主屏时结果与 A_ScreenDPI 完全一致；
;    API 拿不到（老系统）时回退到 A_ScreenDPI。
DpiScaleAt(px, py) {
    static MONITOR_DEFAULTTONEAREST := 2
    static MDT_EFFECTIVE_DPI := 0
    ; POINT 结构按值传：8 字节 = x 在低 32 位、y 在高 32 位（负数坐标靠补码天然成立）
    pt := (py << 32) | (px & 0xFFFFFFFF)
    hMon := 0
    try
        hMon := DllCall("MonitorFromPoint", "int64", pt, "uint", MONITOR_DEFAULTTONEAREST, "ptr")
    if hMon {
        dpiX := 0, dpiY := 0
        try {
            hr := DllCall("Shcore\GetDpiForMonitor", "ptr", hMon, "int", MDT_EFFECTIVE_DPI
                , "uint*", &dpiX, "uint*", &dpiY, "int")
            if (hr = 0 && dpiX >= 96)
                return dpiX / 96
        }
    }
    return A_ScreenDPI / 96
}

; ==================================================================
; 显示器命中共享工具（截图选区 / 编辑器 / 钉屏 / 工具栏 / 剪贴板列表 共用）
; 自 Overlay.ahk 抽出：ToolbarPlaceUnder 原另写了一份相同的命中循环，合并去重（P1-4）
; 放在 src\Common\ 而非 Screenshot\Common\：剪贴板列表浮窗也要按光标所在显示器
; 夹取位置，跨模块共用后不应挂在某个业务模块下
; 另提供 WorkAreaAt：各调用点原各自写「先 MonitorIndexAt 再 MonitorGetWorkArea」的两行组合，
; 归到一处避免命中口径（工作区 vs 全屏、多显示器取哪块）在 7 处各写各的。
; 仅依赖 AHK 内置 Monitor* 函数，无其它模块依赖。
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

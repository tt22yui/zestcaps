; ==================================================================
; 设置窗口 —— 集中编辑 config.ini 中的功能开关与参数
; 入口：托盘菜单「设置...」（见 TrayMenu.ahk）
; 结构：左侧竖排导航（通用 / 指示器 / 剪贴板 / 截图 / 回收站 / 启动器 / 关于），
;       各功能模块的开关与**自己的快捷键**在同一页成对出现（点键位即录制，见 HotkeyBox.ahk）；
;       跨功能的键位冲突仍统一判定。新增模块只需加一项导航 + 一个构建器。
; 即时生效（2026-12-03 起）：任何改动立刻写 config.ini 并作用于运行时，不再重启脚本；
;       左下角「恢复默认设置」一次性恢复出厂值。成功静默，失败在底栏红字提示。
; 本文件为入口 + 通用小工具；其余拆分到子模块：
;   - HotkeyBox.ahk：热键录制控件（点击录制 / Esc 取消 / 录制期间挂起自身热键）
;   - Save.ahk：校验与时刻解析（纯函数）
;   - Apply.ahk：逐项即时应用（写配置 + 切运行时 + 恢复默认 + 防抖）
;   - Window.ahk：OpenSettings、导航与七个页面构建器
;   - Update.ahk：「检查更新 / 下载并更新」按钮交互
; ==================================================================

#Include "HotkeyBox.ahk"
#Include "Save.ahk"
#Include "Apply.ahk"
#Include "Window.ahk"
#Include "Update.ahk"

; 重启脚本（设置保存 / 托盘「重启」共用）
; Reload 前先隐藏托盘图标：AHK 退出时不总是主动移除托盘图标，
; 残留的旧图标需鼠标悬停通知区域才被系统刷新清除（Windows 缓存行为），
; 提前隐藏可避免 Reload 后出现两个托盘图标的幻影图标
RestartScript() {
    DebugLog("重启: 调用 Reload（先隐藏托盘图标避免残留）")
    A_IconHidden := true
    Reload()
}

; 关闭设置窗口（关闭按钮 / Esc / 关闭小工具共用）
; 先冲刷未到点的输入防抖（改完立刻关窗口也不能丢），再收尾快捷键录制：
; 录制期间热键处于挂起状态，窗口一关就没人恢复了
CloseSettings(GuiObj) {
    SettingsFlushPending()
    HotkeyBoxCancelAll()
    GuiObj.Destroy()
}

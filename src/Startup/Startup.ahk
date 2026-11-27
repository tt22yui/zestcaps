; ==================================================================
; 开机启动功能 —— 通过开始菜单启动文件夹中的快捷方式实现
; 状态以 config.ini 的 StartupEnabled 为准：启动时自动补齐快捷方式，
; 设置界面保存时同步（见 Settings.ahk 的 SetStartup 调用）
; 快捷方式创建/删除与桌面快捷方式共用 Common\Shortcut.ahk（P1-4 去重）
; ==================================================================
#Include "..\Common\Shortcut.ahk"

global StartupEnabled

; 开机启动快捷方式路径（统一入口，避免多处拼写不一致）
StartupShortcutPath() {
    return A_Startup "\ZestCaps.lnk"
}

; 检查是否已设置开机启动（快捷方式是否存在）
IsStartupEnabled() {
    return ShortcutExists(StartupShortcutPath())
}

; 创建开机启动快捷方式（已存在时跳过；失败记录日志但不中断脚本）
CreateStartupShortcut() {
    ShortcutCreateIfMissing(StartupShortcutPath(), "开机启动")
}

; 删除开机启动快捷方式（不存在时跳过；失败记录日志但不中断脚本）
RemoveStartupShortcut() {
    ShortcutRemoveIfExists(StartupShortcutPath(), "开机启动")
}

; 按设置状态同步开机启动（设置界面保存时调用；1=开启 0=关闭）
SetStartup(Enabled) {
    if Enabled
        CreateStartupShortcut()
    else
        RemoveStartupShortcut()
}

; 启动时自动补齐：配置要求开机启动但快捷方式被删（如用户手删）时补建，保证状态一致
; 由 Boot.ahk 的 AppStart() 调用（启动动作只有一个入口，见 Boot.ahk 文件头）。
; ⚠️ 刻意不写在文件顶层：顶层执行意味着「单测 / 加载检查 include 本文件」也会去动真实的
;    启动文件夹（config.ini 一旦开着开机启动，测试机上就会凭空多出一个快捷方式）。
InitStartupShortcut() {
    global StartupEnabled
    try {
        if StartupEnabled && !IsStartupEnabled()
            CreateStartupShortcut()
    } catch as startupErr {
        DebugLog("开机启动: 启动补齐失败 - " startupErr.Message)
    }
}

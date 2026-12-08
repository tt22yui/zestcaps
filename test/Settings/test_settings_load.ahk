#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, Off
; 设置模块加载测试：验证 Settings.ahk 加载无错误、关键函数可调用
; 失败以非零退出码返回（供聚合器/CI 判定）
#Include "..\..\src\Config\Config.ahk"
#Include "..\..\src\Elevation\Elevation.ahk"   ; 设置页「管理员权限」块依赖 IsElevated / 计划任务函数
#Include "..\..\src\Settings\Settings.ahk"

testFile := A_Temp "\_tmp_settings_load_test.txt"
try FileDelete(testFile)

failed := false

; 验证关键函数均已定义（OpenSettings / SettingsApplyItem / SettingsRestoreDefaults / CloseSettings）
try {
    ok := IsSet(OpenSettings) && IsSet(SettingsApplyItem) && IsSet(SettingsRestoreDefaults) && IsSet(CloseSettings)
    FileAppend (ok ? "OK: Settings 模块加载成功，函数齐全`n" : "FAIL: 函数缺失`n"), testFile
    if !ok
        failed := true
} catch as err {
    FileAppend "FAIL: " err.Message " @" err.Line "`n", testFile
    failed := true
}

; 验证页面坐标偏移（设置窗口从 Tab3 改成左侧导航后，各页构建器仍写页内坐标，
; 由 SettingsPage 统一右移；这里钉住偏移函数，避免以后改导航宽度时漏改）
try {
    shifted := _SettingsOffsetX("x28 y40 w332 h140", 118)
    ok := (shifted = "x146 y40 w332 h140")
    FileAppend (ok ? "OK: 页内坐标右移 118 正确`n" : "FAIL: 坐标右移结果异常 [" shifted "]`n"), testFile
    if !ok
        failed := true
    ; UpDown 这种没有 x 的选项原样返回（靠紧跟上一个 Edit 自动对齐）
    ok2 := (_SettingsOffsetX("Range0-23", 118) = "Range0-23")
    FileAppend (ok2 ? "OK: 无 x 选项原样返回`n" : "FAIL: 无 x 选项被误改`n"), testFile
    if !ok2
        failed := true
} catch as err {
    FileAppend "FAIL: 坐标偏移函数异常 - " err.Message " @" err.Line "`n", testFile
    failed := true
}

; 验证 A_IconHidden 内置变量可用（重启前隐藏托盘图标，避免 Reload 后幽灵图标残留）
try {
    A_IconHidden := true
    ok := A_IconHidden
    A_IconHidden := false
    FileAppend (ok ? "OK: A_IconHidden 可用`n" : "FAIL: A_IconHidden 赋值无效`n"), testFile
    if !ok
        failed := true
} catch as err {
    FileAppend "FAIL: A_IconHidden 异常 - " err.Message " @" err.Line "`n", testFile
    failed := true
}

ExitApp failed ? 1 : 0

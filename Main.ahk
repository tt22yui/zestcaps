#Requires AutoHotkey v2.0.26  ; 声明需要AutoHotkey v2.0.26版本
; 软件版本号见 src\Config\Config.ahk 的 APP_VERSION
; 本入口只做两件事：声明指令 + 按顺序 #Include。热键与启动动作见 src\App\Boot.ahk
#SingleInstance Force      ; 确保脚本只能运行一个实例
#UseHook False             ; 禁用钩子，避免与系统默认行为冲突（对后面 include 的热键生效）

; ==================================================================
; 模块加载：#Include 的先后 = 运行期顶层语句的执行顺序
;   Entry 必须最先：后台 worker 分支要先于任何功能模块的顶层初始化
;   Boot  必须最后：固定热键与 AppStart() 依赖前面所有模块的函数与全局
; 新增功能：在 src\<模块名>\ 下实现，然后在这里加一行 include（要注册热键/启动动作的，
;           改 src\App\Boot.ahk，不再动本文件）
; ==================================================================
#Include "src\App\Entry.ahk"                     ; 后台 worker 分流（--recycle-clean）
#Include "src\Config\Config.ahk"                 ; 所有可调参数
#Include "src\DebugLog\DebugLog.ahk"             ; 调试日志
#Include "src\DebugLog\GlobalError.ahk"          ; 全局未捕获错误处理（依赖 DebugLog）
#Include "src\Splash\Splash.ahk"                 ; 启动闪屏动画（尽早加载，覆盖后续模块加载过程）
#Include "src\Startup\Startup.ahk"               ; 开机启动
#Include "src\DesktopShortcut\DesktopShortcut.ahk"  ; 桌面快捷方式
#Include "src\Elevation\Elevation.ahk"            ; 管理员权限（提权重启 / 开机提权计划任务）
#Include "src\Indicator\IME.ahk"                 ; 输入法状态检测
#Include "src\Indicator\Indicator.ahk"           ; 输入状态指示器
#Include "src\InputSwitch\ModifierWatch.ahk"      ; 修饰键看门狗（卡键现场记录，须在 CapsLock 前）
#Include "src\InputSwitch\CapsLock.ahk"          ; CapsLock 键行为
#Include "src\InputSwitch\AutoResetEnglish.ahk"  ; 空闲自动复位到英文（依赖指示器）
#Include "src\Clipboard\Clipboard.ahk"           ; 剪贴板模块（历史列表）
#Include "src\Screenshot\Screenshot.ahk"         ; 简单截图
#Include "src\Launcher\Launcher.ahk"             ; 应用启动器（原型：开始菜单快捷方式 + 模糊匹配）
#Include "src\RecycleBin\RecycleBin.ahk"         ; 定时清空回收站
#Include "src\Hotkeys\Hotkeys.ahk"               ; 可配置快捷键（读取/注册/校验）
#Include "src\Settings\Settings.ahk"             ; 设置窗口
#Include "src\Updater\Updater.ahk"               ; GitHub 自动更新（仅编译 exe 生效）
#Include "src\TrayMenu\TrayMenu.ahk"             ; 托盘菜单
#Include "src\App\Boot.ahk"                      ; 固定热键 + 启动编排（必须最后）

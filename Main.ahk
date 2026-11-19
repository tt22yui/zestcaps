#Requires AutoHotkey v2.0.26  ; 声明需要AutoHotkey v2.0.26版本
; 软件版本号见 src\Config\Config.ahk 的 APP_VERSION（模块化：快捷键集中定义，实现分散到 src）
#SingleInstance Force      ; 确保脚本只能运行一个实例
#UseHook False             ; 禁用钩子，避免与系统默认行为冲突

; ==================================================================
; 后台清理进程分流（必须先于下面的模块加载执行）
; 回收站清理由主进程以 `--recycle-clean` 拉起一个独立进程完成：Shell 枚举回收站是
; COM 逐项 RPC，项多时要几十秒，放主进程里必然卡住托盘/热键。这里一旦命中就只跑
; 清理、写完日志立刻退出，不加载托盘/热键/截屏等任何主流程。
; 函数体定义在 src\RecycleBin\RecycleBin.ahk（解析期已可用；worker 不依赖 Config 的全局）
; ==================================================================
if (A_Args.Length >= 2 && A_Args[1] = "--recycle-clean") {
    ; ⚠ 必须先挂起全部热键，再进清理：`*$CapsLock::` 这类热键是**脚本解析期就注册**的，
    ;   与自动执行段的执行顺序无关。本分支在自动执行段里提前 ExitApp，被 #Include 的
    ;   模块顶层语句（例如 CapsLock.ahk 的 `global CapsDown := false`）从未执行过，
    ;   于是 worker 仍持有 CapsLock 热键：用户一按就进 HandleCapsLock() → 读未赋值的
    ;   CapsDown 等全局 → 弹「This global variable has not been assigned a value」模态框，
    ;   而这个模态框会把清理进程整个卡死（跑不完 → LastRun 不写回 → 下次启动继续补清）。
    ;   Suspend 只挂起热键，不影响 SetTimer / Run / COM，worker 照常干活。
    Suspend(true)
    ; worker 是无界面的后台进程，连托盘图标也不该出现：否则清理期间（本机 11 万项约 80 秒）
    ; 托盘会多出一个 zc-clean.exe，它的右键菜单带 AHK 默认的「Exit」—— 用户点一下就杀掉
    ; worker，LastRun 不写回，下次启动继续补清，正好回到这次要修的死循环。
    A_IconHidden := true
    ; worker 是无界面的后台进程：未捕获错误只写日志退出，绝不弹模态框
    OnError(RecycleWorkerFatal)
    RecycleCleanWorkerEntry(A_Args[2])
    ExitApp
}

OnExit ReleaseAllModifiers ; 退出时强制释放所有修饰键，防止按键卡死

; ==================================================================
; 加载模块（各功能实现位于 src\<模块名>\ 文件夹中；本入口文件位于仓库根目录）
; ==================================================================
#Include "src\Config\Config.ahk"          ; 所有可调参数
#Include "src\DebugLog\DebugLog.ahk"      ; 调试日志
#Include "src\DebugLog\GlobalError.ahk"   ; 全局未捕获错误处理（依赖 DebugLog）
#Include "src\Splash\Splash.ahk"          ; 启动闪屏动画（尽早加载，覆盖后续模块加载过程）
DebugLog("启动耗时: Splash 加载完成 " (A_TickCount - SCRIPT_LOAD_START) " ms")
#Include "src\Startup\Startup.ahk"        ; 开机启动
#Include "src\DesktopShortcut\DesktopShortcut.ahk"  ; 桌面快捷方式
#Include "src\Indicator\IME.ahk"            ; 输入法状态检测
#Include "src\Indicator\Indicator.ahk"    ; 输入状态指示器
#Include "src\InputSwitch\CapsLock.ahk"    ; CapsLock 键行为
#Include "src\InputSwitch\AutoResetEnglish.ahk"  ; 空闲自动复位到英文（依赖指示器）
#Include "src\Clipboard\Clipboard.ahk"            ; 剪贴板模块（历史列表）
#Include "src\Screenshot\Screenshot.ahk"  ; 简单截图
DebugLog("启动耗时: Screenshot 加载完成 " (A_TickCount - SCRIPT_LOAD_START) " ms")
#Include "src\RecycleBin\RecycleBin.ahk"      ; 定时清空回收站
#Include "src\Hotkeys\Hotkeys.ahk"        ; 可配置快捷键（读取/注册/校验）
#Include "src\Settings\Settings.ahk"      ; 设置窗口
#Include "src\Updater\Updater.ahk"        ; GitHub 自动更新（仅编译 exe 生效）
#Include "src\TrayMenu\TrayMenu.ahk"      ; 托盘菜单
; ==================================================================
DebugLog("=== 脚本启动 v" APP_VERSION "（总加载耗时 " (A_TickCount - SCRIPT_LOAD_START) " ms）===")
; ==================================================================

; ==================================================================
; 所有快捷键定义（实现逻辑见各模块文件）
; 新增功能：在此添加热键，并在对应模块文件夹中实现处理函数
; ==================================================================

; 热键名称: CapsLock
; 功能描述: 短按切换输入法（大写开着时只解锁）/ 长按切换大写（固定热键，不可配置）
;   * = 按着修饰键也捕获（远程桌面软件会补发 Alt+CapsLock）；$ = 走键盘钩子，
;       否则单键热键会走系统 RegisterHotkey，拦不住 CapsLock 自己的原生切换。
;   按下 / 松开两段分别注册：判定用单次定时器，不阻塞，见 src\InputSwitch\CapsLock.ahk
*$CapsLock::HandleCapsLock()
*$CapsLock up::HandleCapsLockUp()

; 其余快捷键（剪贴板列表 / 区域截图）均可自定义：见 src\Hotkeys\Hotkeys.ahk，
; 动态注册，配置存 config.ini [Hotkeys] 段，设置窗口「快捷键」文本框直接填写 AHK 原生格式
RegisterCustomHotkeys()

; ==================================================================
; 剪贴板历史：载入落盘历史并开始监听剪贴板变化
; 显式调用而非模块顶层自执行：顶层执行会连带注册 OnClipboardChange 副作用，
; 污染单测与加载检查（那些脚本只 include 模块，不希望真的开始采集）
; ==================================================================
InitClipboardHistory()

; ==================================================================
; 启动后自动检查更新（仅编译版 + 设置开关开启时生效；延迟触发、异步、不阻塞启动）
; 行为：静默检查，发现新版本才弹窗询问是否立即更新；详见 src\Updater\Updater.ahk
; ==================================================================
InitStartupUpdateCheck()

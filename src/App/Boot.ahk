; ==================================================================
; 启动编排 —— 固定热键 + 启动调用
; 由 Main.ahk 最后 #Include：此时所有功能模块都已在解析期加载，热键可以引用其处理函数。
;
; 为什么热键不放在 Main：入口只留 #Include 清单，新增功能（加一个热键、加一段启动动作）
; 不再改入口文件。⚠️ 热键仍是**顶层语句**——AHK 的 `::` 语法不能写进函数。
;
; 启动动作全部收进 AppStart()：Main 不再散落 InitXxx() 调用，单测/include 本文件也
; 不会因为顶层调用而把剪贴板监听、定时器之类副作用一起打开（AppStart 只在真启动时调）。
; ==================================================================

OnExit ReleaseAllModifiers   ; 退出时强制释放所有修饰键，防止按键卡死

; ------------------------------------------------------------------
; 固定热键（不可配置）
; 热键名称: CapsLock
; 功能描述: 短按切换输入法（大写开着时只解锁）/ 长按切换大写
;   * = 按着修饰键也捕获（远程桌面软件会补发 Alt+CapsLock）；$ = 走键盘钩子，
;       否则单键热键会走系统 RegisterHotkey，拦不住 CapsLock 自己的原生切换。
;   按下 / 松开两段分别注册：判定用单次定时器，不阻塞，见 src\InputSwitch\CapsLock.ahk
; ------------------------------------------------------------------
*$CapsLock::HandleCapsLock()
*$CapsLock up::HandleCapsLockUp()

DebugLog("启动耗时: 模块加载完成 " (A_TickCount - SCRIPT_LOAD_START) " ms")
DebugLog("=== 脚本启动 v" APP_VERSION "（总加载耗时 " (A_TickCount - SCRIPT_LOAD_START) " ms）===")

; ==================================================================
; 启动动作（顺序即依赖顺序）
;   ModifierWatchStart    —— 修饰键看门狗：采样 8 个修饰键的逻辑/物理态，命中阈值才写日志；
;                            受设置页「诊断 → 诊断日志」总开关控制（DiagnosticLogEnabled）
;                            （排查「Shift / Ctrl 莫名被按住」，见 InputSwitch\ModifierWatch.ahk）
;   InitStartupShortcut   —— 按配置补齐被删的开机启动快捷方式
;   InitDesktopShortcut   —— 按配置补齐被删的桌面快捷方式
;   RegisterCustomHotkeys —— 剪贴板列表 / 区域截图 / 应用启动器等可配置热键，见 src\Hotkeys\Hotkeys.ahk
;   InitClipboardHistory  —— 载入落盘历史并监听；显式调用而非模块顶层自执行，
;                            否则单测/include 模块会连带注册 OnClipboardChange
;   InitStartupUpdateCheck—— 仅编译版：静默检查更新（无开关），有新版本只点亮托盘红点，不阻塞启动
; ⚠️ 这里收的是「启动编排」。少数模块仍有自己的**顶层**初始化（托盘菜单、指示器 GUI、
;    空闲复位定时器、文件索引延迟任务）—— 它们属于模块自身的装配，只是恰好也在加载期执行；
;    include 这些模块做检查时会带上对应副作用，写测试时请注意。
; ==================================================================
AppStart() {
    ModifierWatchStart()
    InitStartupShortcut()
    InitDesktopShortcut()
    RegisterCustomHotkeys()
    InitClipboardHistory()
    InitStartupUpdateCheck()
}

AppStart()

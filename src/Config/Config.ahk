; ==================================================================
; 配置 —— 仅功能开关状态从 config.ini 读取，其余参数硬编码
; 手改 config.ini 后需重启脚本生效；通过设置窗口改则是即时生效（见 Settings\Apply.ahk）
; ==================================================================
#Include "..\Common\Theme.ahk"   ; 主题判定 + 调色板（深浅色单一来源；本模块不依赖 Config，可反向 include）

; ==================================================================
; 运行期数据目录迁移（必须早于下面的 CONFIG_FILE 读取）
; 入口 Main.ahk 已从 src\ 移到仓库根目录，A_ScriptDir 随之由 src\ 变成仓库根，
; 而旧版本把 config.ini / Data\（剪贴板历史）/ Log\ 都写在 src\ 下。
; 此处做一次性搬迁，否则老用户的开关配置与置顶历史会凭空消失。
; 目标位置已有同名项时一律跳过，绝不覆盖新数据；搬迁后再次启动是空操作。
; ==================================================================
if !A_IsCompiled
    MigrateLegacyDataDir(A_ScriptDir "\src")

CONFIG_FILE := A_ScriptDir "\config.ini"

; 启动计时起点：进程已启动，记录此刻用于统计各模块加载耗时（见 Main.ahk 的 DebugLog 打点）
SCRIPT_LOAD_START := A_TickCount

; ==================================================================
; 应用版本号（硬编码，用于启动日志/托盘标题/发布文件名）
; ==================================================================
APP_VERSION := "0.5.19"
; ==================================================================

; ==================================================================
; GitHub 自动更新（仅编译 exe 生效；值须与仓库/Release 一致）
; ==================================================================
APP_GITHUB_OWNER := "tt22yui"    ; GitHub 用户名
APP_GITHUB_REPO  := "zestcaps"   ; 仓库名
APP_GITHUB_API_URL := "https://api.github.com/repos/" APP_GITHUB_OWNER "/" APP_GITHUB_REPO "/releases/latest"  ; 最新 release 接口
; ==================================================================

; 配置文件不存在时自动创建（仅写入菜单开关状态）
; 注意：创建动作刻意放在本文件末尾——本文件在 GlobalError / DebugLog 注册之前加载，
;       早期执行的文件 I/O 一旦抛异常会弹模态错误框并中断整个脚本启动（见文件末尾同名段落）

; ==================================================================
; 托盘菜单文字（硬编码）
; ==================================================================
MENU_TITLE      := "ZestCaps v" APP_VERSION      ; 托盘菜单顶部标题
MENU_LAUNCHER   := "启动器"                        ; 应用启动器菜单项（与热键/托盘左键同一入口）
MENU_SCREENSHOT := "截图"                          ; 区域截图菜单项（与热键同一入口）
MENU_CLIPBOARD  := "剪贴板"                        ; 剪贴板列表菜单项（与热键同一入口）
MENU_SETTINGS   := "设置..."                       ; 设置窗口菜单项
MENU_RESTART    := "重启脚本"                      ; 重启脚本菜单项
MENU_EXIT       := "退出"                          ; 退出脚本菜单项
TRAY_SHOT_DELAY_MS := 400                       ; 托盘「截图」入口延迟（毫秒）：等菜单关闭动画与桌面重绘完成再抓冻结帧，避免菜单残影入图
; ==================================================================

; ==================================================================
; 输入状态指示器参数（硬编码）
; ==================================================================
IND_UPDATE_INTERVAL     := 10                ; 指示器位置刷新间隔（毫秒），10ms≈100Hz 才跟手；鼠标位置未变化时跳过窗口位移（IME 检测每拍仍会执行）
IND_WIDTH               := 28                ; 指示器窗口宽度（像素）
IND_HEIGHT              := 24                ; 指示器窗口高度（像素）
IND_OFFSET_X            := 16                ; 相对鼠标光标的水平偏移（像素）
IND_OFFSET_Y            := 20                ; 相对鼠标光标的垂直偏移（像素）
IND_BRIEF_SHOW_DURATION := 1000              ; 按 CapsLock 后强制显示时长（毫秒），超时后按光标类型决定
IND_FADE_IN_MS          := 150               ; 指示器淡入时长（毫秒）
IND_FADE_OUT_MS         := 130               ; 指示器淡出时长（毫秒）
IND_FADE_PERIOD         := 15                ; 淡入淡出透明度步进周期（毫秒）
IND_FONT_SIZE           := "s9"              ; 字体大小（AHK 格式：s+数字）
IND_FONT_WEIGHT         := "w700"            ; 字体粗细（w400=正常 w700=加粗）
IND_FONT_NAME           := "Microsoft YaHei" ; 字体名称
; 中文
IND_TEXT_CN   := "中"         ; 中文输入法时显示的文字
IND_COLOR_CN  := "cWhite"   ; 中文输入法时文字颜色
IND_BG_CN     := "1FAE6B"   ; 中文输入法时背景颜色（语义绿·现代校准，白字可读）
; 英文
IND_TEXT_EN   := "英"         ; 英文输入法时显示的文字
IND_COLOR_EN  := "cWhite"   ; 英文输入法时文字颜色
IND_BG_EN     := "2F6FD8"   ; 英文输入法时背景颜色（语义蓝·现代校准，白字可读）
; 大写
IND_TEXT_A    := "A"          ; CapsLock 大写时显示的文字
IND_COLOR_A   := "cWhite"   ; CapsLock 大写时文字颜色
IND_BG_A      := "E07B2A"   ; CapsLock 大写时背景颜色（语义橙·现代校准，白字可读）
; ==================================================================

; ==================================================================
; CapsLock 键行为参数（硬编码；状态机见 InputSwitch\CapsLock.ahk）
; 判定模型：按下时挂一个单次定时器（不阻塞、不 KeyWait），按满 CAPS_HOLD_MS 立刻切大写；
;          松开时才决定是否切输入法 —— 见 CapsDecide() 的分支表。
; ==================================================================
CAPS_HOLD_MS                := 300   ; 长按阈值（毫秒）：按住满这么久就切大写，不等松手
CAPS_MIN_TAP_MS             := 25    ; 低于此时长的「按下-松开」视为远程软件补发的 CapsLock，忽略
CAPS_REPEAT_GAP_MS          := 1000  ; 按住不放的自动重复：距上次按下超过此值仍无松开事件，按新的按下处理
; TSF-only 窗口（WebView2 / Tauri / Chromium）的切中英方式。
;   这类窗口没有经典 IMM 上下文（ImmGetContext 返回 0），**顶层窗口**的 WM_IME_CONTROL 只是
;   IMM32 影子（写入后读回会变、真实输入法不动）。但「焦点子窗口」的 IME 窗口是活的：
;   写它的 IMC_SETOPENSTATUS 能真实切换（2026-12-07 实测 0↔1 两个方向都成立），
;   且同步、不产生按键 → 不会把用户紧接着敲的第一个字符吃成 Ctrl+X。
;   故默认 IME_TSF_USE_WRITE := true；若遇到不买 Open 位的 TSF 应用（切了没反应），
;   把它改成 false 即可退回「发真按键」的老路。
IME_TSF_USE_WRITE           := true      ; true=写焦点子窗口 Open 位（推荐）；false=发真按键
IME_TSF_TOGGLE_KEY          := "Ctrl+Space"   ; 退回按键时用："Ctrl+Space" 或 "Shift"
IME_TSF_KEY_HOLD_MS         := 80        ; 按键时的按压时长（毫秒）：瞬时 down/up 会被输入法当作抖动忽略
; ==================================================================

; ==================================================================
; 修饰键看门狗参数（硬编码；实现见 InputSwitch\ModifierWatch.ahk）
; 用来抓「Shift / Ctrl 莫名被按住」的现场：区分「注入没抬起 / 别的程序发 down 没发 up /
; 物理真按着 / 其实是大写锁定」。只在命中阈值时写一行日志，正常打字不产生任何记录。
; 整个模块的总开关是设置页「诊断」里的「诊断日志」（DiagnosticLogEnabled）：
;   关掉后不采样、不写日志。
; ==================================================================
MODWATCH_POLL_MS            := 100    ; 采样周期（毫秒）
MODWATCH_STUCK_MS           := 300    ; 逻辑按下但物理已抬，持续超过此值即判「残留按住」
                                      ;   ⚠️ 必须大于 IME_TSF_KEY_HOLD_MS + 余量，否则会把本程序
                                      ;   正在进行的注入误报成残留（注入最长约 130ms）
MODWATCH_HOLD_MS            := 3000   ; 物理也按着超过此值记一条（人手拖选 / 硬件卡键 / 远程补发）
; 自愈开关：残留按住超过 MODWATCH_HEAL_MS 就替他补发 up。
;   ⚠️ 默认关：注入的 down 在系统看来「物理未按下」，远程控制软件/自动化脚本主动按住 Ctrl 时
;      也会被判定成残留，自愈会把对方的按键打断。日志先跑一轮、确认没误报再考虑打开。
MODWATCH_HEAL               := false
MODWATCH_HEAL_MS            := 1500   ; 自愈阈值（毫秒）：残留这么久基本不可能是人按着
; ==================================================================

; ==================================================================
; 自动复位到英文参数（硬编码 + config.ini 可调）
; 空闲超过阈值后自动关 CapsLock、把中文输入法切回英文；依赖输入状态指示器（其检测提供中/英状态）
; ==================================================================
AUTO_RESET_POLL_MS          := 1000  ; 空闲检测周期（毫秒）
; 空闲复位阈值改为固定档位（分钟）。OPTIONS 存秒数、LABELS 与 OPTIONS 下标一一对应
; （设置页下拉直接用 LABELS，保存时按选中索引从 OPTIONS 取回秒数）
AUTO_RESET_SECONDS_OPTIONS  := [600, 1800, 3600]
AUTO_RESET_SECONDS_LABELS   := ["10 分钟", "30 分钟", "60 分钟"]
AUTO_RESET_DEFAULT_SECONDS  := 600   ; 默认档：10 分钟
; 阈值读自 config.ini 的 [AutoReset] IdleSeconds；非档位取值（手改 ini / 旧版任意秒数）归一到最接近的档位
AutoResetIdleSeconds := AutoResetSecondsNormalize(IniReadInt(CONFIG_FILE, "AutoReset", "IdleSeconds", AUTO_RESET_DEFAULT_SECONDS))
; ==================================================================

; ==================================================================
; 功能开关初始状态（从 config.ini 读取，设置窗口保存时自动写回）
; 产品原则：除 CapsLock 大小写/中英切换（固定热键，无开关、始终生效）外，其余功能首次运行一律默认关闭，
;          由用户在设置窗口按需开启；故下列各项的「缺失回退值」与首次生成 config.ini 的写入值都取 0
; ==================================================================
IndicatorEnabled        := IniReadText(CONFIG_FILE, "Indicator", "IndicatorEnabled", 0) = "1"            ; 鼠标输入状态指示器：1=开 0=关（默认关）
ScreenshotEnabled       := IniReadText(CONFIG_FILE, "Features", "ScreenshotEnabled", 0) = "1"            ; 简单截图（默认 F1，热键可配置）：1=开 0=关（默认关）
StartupEnabled          := IniReadText(CONFIG_FILE, "Features", "StartupEnabled", 0) = "1"                ; 开机自动启动：1=开 0=关（默认关）
DesktopShortcutEnabled  := IniReadText(CONFIG_FILE, "Features", "DesktopShortcutEnabled", 0) = "1"          ; 桌面快捷方式：1=创建 0=不创建（默认关）
SplashEnabled           := IniReadText(CONFIG_FILE, "Features", "SplashEnabled", 0) = "1"                 ; 启动闪屏动画：1=开 0=关（默认关）
; 开机以管理员身份启动：1=用计划任务（最高权限）在登录时拉起 0=不用。
; 与 StartupEnabled 二选一——两者同开会在登录时起两个实例，设置页开启本项时会自动关掉启动文件夹快捷方式
AdminStartupEnabled     := IniReadText(CONFIG_FILE, "Features", "AdminStartupEnabled", 0) = "1"           ; 开机以管理员身份启动：1=开 0=关（默认关，需管理员权限才能建计划任务）
RecycleBinEnabled       := IniReadText(CONFIG_FILE, "Features", "RecycleBinEnabled", 0) = "1"             ; 定时清空回收站：1=开 0=关（默认关）
; 自动检查更新不再是开关：编译版恒定在启动后检查一次，发现新版本只点托盘红点（见 Updater.ahk）。
; 旧配置里的 [Features] AutoUpdateEnabled 在文件末尾统一清理，不再读取。
AutoResetEnglishEnabled := IniReadText(CONFIG_FILE, "Features", "AutoResetEnglishEnabled", 0) = "1"          ; 空闲自动复位到英文：1=开 0=关（默认关，依赖输入状态指示器）
ClipboardListEnabled    := IniReadText(CONFIG_FILE, "Features", "ClipboardListEnabled", 0) = "1"            ; 剪贴板列表（默认 Ctrl+Shift+V，热键可配置）：1=开 0=关（默认关）
LauncherEnabled         := IniReadText(CONFIG_FILE, "Features", "LauncherEnabled", 1) = "1"                ; 应用启动器（默认 Alt+空格，热键可配置）：1=开 0=关（默认开，保持既有行为）
; 诊断日志（设置页「诊断」页）：只控制「排查输入异常」这一类辅助记录 ——
;   修饰键看门狗、按键注入探针、粘贴埋点（见 DiagLog / InputSwitch\ModifierWatch.ahk）。
;   关掉后这些一律不写、看门狗也不再采样；普通运行日志（启动、剪贴板、截图等）不受影响。
DiagnosticLogEnabled    := IniReadText(CONFIG_FILE, "Diagnostics", "Enabled", 1) = "1"                     ; 1=开 0=关（默认开：出问题前没开就白等了）
; ==================================================================
; 剪贴板列表参数（条数上限在设置页可调；其余硬编码）
; ==================================================================
CLIP_LIMIT_MIN      := 10     ; 历史条数下限（设置页可调区间的下界）
CLIP_LIMIT_MAX      := 500    ; 历史条数上限（区间上界）
CLIP_LIMIT_DEFAULT  := 50     ; 默认保留条数
CLIP_STORE_DIR      := A_ScriptDir "\Data"        ; 历史落盘目录
CLIP_STORE_FILE     := CLIP_STORE_DIR "\clipboard.txt"  ; 历史落盘路径（UTF-8 无 BOM 明文，跨重启恢复）
; 历史条数上限：手改 ini 写成 0 / 9999 也会被夹到合法区间，不会因越界产生异常
; 语义：限制的是「普通（非置顶）历史」的保留条数；置顶项属收藏，不计入上限、永久保留
ClipListLimit       := Max(CLIP_LIMIT_MIN, Min(CLIP_LIMIT_MAX, IniReadInt(CONFIG_FILE, "Clipboard", "Limit", CLIP_LIMIT_DEFAULT)))
; 保留时间：4 个固定档位（0 = 不限），超期的「普通（非置顶）历史」自动清理；置顶项永久保留
; OPTIONS 与 LABELS 按下标一一对应（设置页下拉直接用 LABELS，保存时按索引取回 OPTIONS）
CLIP_KEEP_DAYS_OPTIONS := [1, 3, 7, 0]
CLIP_KEEP_DAYS_LABELS  := ["1 天", "3 天", "7 天", "不限"]
CLIP_KEEP_DAYS_DEFAULT := 3
; 手改 ini 写成档位之外的数（如 5）时归一化到默认档，绝不出现未定义档位
ClipKeepDays        := ClipKeepDaysNormalize(IniReadInt(CONFIG_FILE, "Clipboard", "KeepDays", CLIP_KEEP_DAYS_DEFAULT))
; ==================================================================
; 定时清空回收站参数（KeepDays/Time 由设置页保存到 config.ini 的 [RecycleBin] 段）
; ==================================================================
RB_DEFAULT_KEEP_DAYS    := 30                                         ; 默认保留天数：删除超过 N 天才清空
RB_DEFAULT_TIME         := "12:00"                                    ; 默认每日执行时刻（HH:mm，24 小时制）
; 保留天数/执行时刻均走兜底读取：手改 ini 写成 abc / 9:05 / 空值都不会再让启动失败
RecycleBinKeepDays      := IniReadInt(CONFIG_FILE, "RecycleBin", "KeepDays", RB_DEFAULT_KEEP_DAYS)  ; 保留天数（设置页可调）
RecycleBinTime          := NormalizeClockTime(IniReadText(CONFIG_FILE, "RecycleBin", "Time", RB_DEFAULT_TIME), RB_DEFAULT_TIME)  ; 每日执行时刻 HH:mm（设置页可调）
; 模块内引用名（RB* 前缀）读取自 config.ini
RBKeepDays              := RecycleBinKeepDays
RBTime                  := RecycleBinTime
; ==================================================================

; ==================================================================
; 区域截图参数（硬编码）
; ==================================================================
; 冻结画面：按下截图热键先抓整屏快照铺满屏幕（ShareX 同款），选区期间画面定格。
; 内置开关，不写入 config.ini；需要关闭时改这里并重新加载脚本。
SCREENSHOT_FREEZE       := true
SCREENSHOT_FILENAME     := "Screen yyyyMMdd-HHmmss.png"   ; 截图默认文件名模板（FormatTime 格式，保存对话框的默认文件名）
SCREENSHOT_TIMEOUT_MS   := 30000                          ; 截图流程超时（毫秒）：按 F1 后超时未完成自动取消并恢复屏幕，防止蒙版卡住
MASK_COLOR              := 0x1F1F1F                     ; 截图蒙版颜色（PixPin 风格：深灰近黑，选区外内容明显变暗突出选区）
MASK_TRANSPARENCY       := 112                            ; 截图蒙版透明度（0-255，越大越不透明）。96(38%) 在深色桌面上偏轻、选区不够跳，抬到 112(44%)
MASK_FADE_MS            := 120                            ; 截图蒙版淡入时长（毫秒）：0=不淡入，给启动一个明确的过渡
SEL_ALPHA               := 1                              ; 选区内部透明拦截层透明度（1=几乎不可见，用于拦截洞内点击防穿透）
SMALL_DELTA             := 5                              ; 鼠标移动超过该距离才刷新窗口高亮（像素）
DRAG_THRESHOLD          := 5                              ; 单击与拖动的判定阈值（像素）
MIN_SEL_SIZE            := 8                              ; 选区微调：改大小时的最小宽/高（像素）
; ---- 选区 HUD：尺寸徽标 / 8 个手柄（四角 + 四边中点）/ 首次使用提示条 ----
SEL_PREVIEW_BORDER      := 1      ; 仅悬停预览（还没按下）时的边框宽度：细线 = 「预览中」，按下确认后升至 EDIT_BORDER_WIDTH
SEL_HANDLE_SIZE         := 8      ; 角手柄边长（像素，随 DPI 缩放）：取 8 是为了在 3px 边框上仍压得住、又不遮住角上内容
SEL_HANDLE_MID_LEN      := 16     ; 四边中点手柄长边（像素，随 DPI 缩放）：上下为横条、左右为竖条（飞书式）
SEL_HANDLE_MID_THICK    := 4      ; 四边中点手柄短边（像素，随 DPI 缩放）
SEL_HANDLE_HIT_CORNER   := 12     ; 角手柄命中半边长（逻辑像素，随 DPI 缩放）：以角点为中心，比旧抓取带 8 外 4 内明显放宽
SEL_HANDLE_HIT_EDGE     := 18     ; 边中点手柄命中半长（逻辑像素，沿边方向）
SEL_HANDLE_HIT_THICK    := 12     ; 边中点手柄命中半厚（逻辑像素，垂直边方向）
SEL_BADGE_GAP           := 6      ; 尺寸徽标距选区内缘的间距（像素）
SEL_BADGE_MIN_W         := 140    ; 选区窄于该宽度时不显示徽标（否则徽标比选区还大）
SEL_BADGE_MIN_H         := 44     ; 选区矮于该高度时不显示徽标
SEL_HINT_TEXT           := "双击复制 · 拖动手柄调整 · Esc / 右键取消"
SEL_HINT_MAX_SHOWS      := 3      ; 提示条最多显示多少次（跨会话累计，计数写 config.ini 的 [Screenshot] HintShown）
SEL_HINT_AUTO_HIDE_MS   := 4500   ; 提示条自动消失（毫秒）；首次拖框（按下鼠标）时也会立刻收掉
SEL_HINT_BOTTOM_GAP     := 56     ; 提示条距工作区底边的距离（像素）
; ==================================================================

; ==================================================================
; 截图标注编辑窗参数（硬编码）
; ==================================================================
EDIT_SCREEN_MARGIN  := 40                                          ; 编辑窗距屏幕边缘的最小边距（像素）
EDIT_LINE_WIDTHS        := [3, 5, 9]                     ; 标注线宽档位（图片空间像素）：细/中/粗
; 档位曲线 1 : 1.67 : 3。旧值 [2,3,6] 是 1 : 1.5 : 3——细/中只差 1px，1:1 目视几乎分不出，
; 且显示侧 s=min(1,…) 只缩不放（4K 截图在 1080p 屏上 s≈0.5），细档会被缩成 1px 看不见。
; 3px 是「发到聊天/文档再缩到 ~0.3 倍」后仍能存活的下限。
EDIT_LINE_WIDTH_DOT     := [8, 11, 15]                   ; 粗细图标里圆点的字号（点值，纯视觉，跟真实线宽无关）。
; 为什么用圆点而不是「按线宽画的横条」：横条最能如实反映 3/5/9px，但 9px 条塞进 20px 内块会变成一块实心方砖，
; 三档看起来是「小方块/中方块/大方块」而不是「笔尖粗细」；圆点的轮廓始终是圆的，只变大小，读起来就是笔触档位。
EDIT_LINE_WIDTH_DEFAULT := 2                             ; 默认线宽档位（EDIT_LINE_WIDTHS 下标，1 起始；默认中档）
EDIT_MOSAIC_CELL        := 12                                    ; 马赛克格子尺寸（图片空间像素）：越大格子越粗，像素化越明显
EDIT_MOSAIC_BRUSH_R     := [10, 15, 22]                  ; 马赛克笔头半径（图片空间像素），按线条粗细档位（细/中/粗）取：笔划扫过的格子被像素化
EDIT_BRUSH_MIN_DIST := 3                                          ; 画笔抽稀最小间距（显示空间像素，缩放后视觉疏密一致）
; 箭头（渐细杆 + 紧凑三角头：尾端细圆头 → 箭颈最粗 → 头部近等腰三角、后缘近乎垂直于杆、尖端钝头）
; 各项尺寸均按线宽等比缩放；形制参数见 Render.ahk 的 EditorDrawArrow —— 整支是一条闭合多边形一次填充，
; 头部各角用真圆弧倒角（不是贝塞尔近似），所以尖端/翼尖的圆角在粗线宽下也不会被压扁
EDIT_ARROW_SCALE          := 1.0                            ; 箭头整体尺寸倍数（杆粗/头长/翼宽/圆角一起乘）。
; 曾为 1.5：当时基础档位偏细（2/3/6），靠「箭头比同档位粗一档」来撑住观感。
; 基础档位抬到 3/5/9 后箭头不再需要补偿，系数归 1.0（箭颈宽与矩形/椭圆/画笔一致）。
; 保留这个常量是因为它仍是「箭头整体视觉重量」的唯一旋钮：调大等于让箭头重新比其它工具粗一档。
EDIT_ARROW_HEAD_LEN       := 2.66                           ; 头长系数（× 线宽）：尖端 → 翼尖基线
EDIT_ARROW_HEAD_WING      := 1.40                           ; 翼半宽系数（× 线宽）：翼尖到杆轴的垂直距离
EDIT_ARROW_HEAD_MAX_RATIO := 0.55                           ; 短箭头头部等比缩小的上限（头长 ≤ 杆长 × 该比例，避免头比杆长）
EDIT_ARROW_HEAD_ROUND     := 0.16                           ; 翼尖圆角半径系数（× 线宽）：翼尖只擦一下圆，纯尖角在深色底上发"戳"
EDIT_ARROW_TIP_ROUND      := 0.33                           ; 尖端圆角半径系数（× 线宽）：参照图尖端是钝头，不留这个圆弧会变成针尖
EDIT_ARROW_NECK           := 0.65                           ; 箭颈半宽系数（× 线宽）：杆最粗处 = 1.3 × 线宽（对照图里杆约是头宽的 0.47）
EDIT_ARROW_TAIL           := 0.40                           ; 尾端半宽 = 箭颈半宽 × 该系数（杆从尾向颈逐渐变粗）
EDIT_ARROW_SWEEP          := 0.06                           ; 后掠量 / 头长：箭颈比翼尖基线再往后拉的比例（对照图头部后缘近乎垂直于杆，故取值很小）
EDIT_ARROW_NECK_ROUND     := 0.08                           ; 箭颈内凹处圆角半径系数（× 线宽），削掉杆与头交接的硬折角
EDIT_TEXT_FONT_SIZE  := [22, 30, 42]                              ; 文本标注字号档位（图片空间像素），按线条粗细档位（细/中/粗）取
EDIT_TEXT_FONT       := "Microsoft YaHei"                           ; 文本标注字体
EDIT_TEXT_BG_ALPHA   := 0xB3                                          ; 文本底色块不透明度（~70%，Flameshot 式深色底块，复杂背景下保证可读性）
EDIT_TEXT_PADDING    := 5                                               ; 文本四周留白（图片空间像素，底色块相对文字多出的边距）
EDIT_TEXT_BG         := "1E1E1E"                                          ; 文本输入覆盖窗 Edit 底色（近似最终深色底块，仅供输入预览用）
EDIT_BORDER_WIDTH   := 3                                           ; 覆盖层边框宽度（像素，选区/编辑器/钉屏三阶段统一）
EDIT_BORDER_COLOR   := 0xCC5B8BFF                                 ; 覆盖层边框颜色（半透明强调靛蓝 AARRGGBB，统一选区/编辑器/钉屏）。
; 原值为 0xCC00A2E8（天蓝），与工具栏强调色 UI_ACCENT(#5B8BFF) 不同源，同一界面出现两套蓝；
; 统一到强调色后：对白底 3.19:1、对深底 5.61:1，深浅截图上都立得住
EDIT_COLORS         := [0xFFFF0000, 0xFF00B050, 0xFF0070C0, 0xFFFFC000, 0xFF000000, 0xFFFFFFFF]  ; 标注颜色集（红/绿/蓝/黄/黑/白）
; ==================================================================
; 设计语言 —— 统一配色体系（精细暗色 · 效率工具）
; 三条主线叠加：中性灰阶(板底→文字) + 签名强调色(靛蓝，统一选中/主强调) + 语义三色(中/英/A)
; 语义三色按使用场景各有一套适配饱和的变体（指示器白字小芯片用深色、闪屏暗卡大芯片用亮色），
; 共用色相保持全局同源；中性灰阶与强调色供工具栏/卡片等暗色表面统一引用。
; ==================================================================
; 中性灰阶（冷调暗色，从板底到文字逐级提亮）
UI_BG              := "16171C"   ; 最深板底（工具栏 / 闪屏卡片背景）
UI_SURFACE         := "20222A"   ; 二级表面（按钮默认底）
UI_SURFACE_HOVER   := "2A2D36"   ; 表面悬停
UI_BORDER          := "3A3E49"   ; 分隔线 / 外框
UI_TEXT            := "EAECF1"   ; 主文字（亮）
UI_TEXT_DIM        := "999FAD"   ; 次要文字（冷灰蓝）
; 签名强调色：靛蓝趋蓝，暗底上校正明度、调高饱和度，醒目而不刺眼；区别于下方语义蓝
UI_ACCENT          := "5B8BFF"
UI_ACCENT_WASH     := "1F2A44"   ; 选中工具背景：低饱和深靛墨，暗底上温和凸显（精制选中态）
UI_ACCENT_TEXT     := "AEC6FF"   ; 选中工具文字：亮靛，在靛墨底上清晰可读的精致强调
; ---- 工具栏样式（随系统深浅色；色板集中定义在 Common\Theme.ahk，值为 6 位十六进制 RGB 字符串）----
; 下面这组是给截图工具栏/ToolbarUI 读的**全局名**；此处先写深色默认值（保证静态分析可见、
; 也挡住「创建前就被读」的情形），浅/深两套实际值由 ThemeToolbarPal() 提供。
; 深色沿用原手调值：面板保持最深冷灰，浅/深截图上都自带承托；浅色新增，面板用浅灰阶与浅色截图区分。
; ⚠️ 运行期由 ThemeApplyScreenshotTokens() 按当前主题刷新：创建工具栏/提示条前调用即可「打开即定」
;   （切系统主题后，下次打开才变；无需长驻监听）。

; 按当前主题刷新工具栏 / 滚动提示条的全局 token（浅/深值取自 Common\Theme.ahk）。
ThemeApplyScreenshotTokens() {
    global EDIT_TB_BG, EDIT_TB_BTN_BG, EDIT_TB_BTN_HOVER, EDIT_TB_BTN_SEL, EDIT_TB_BTN_SEL_TEXT
    global EDIT_TB_BTN_TEXT, EDIT_TB_SEP, EDIT_TB_RING, EDIT_TB_RING_SEL, EDIT_TB_ACCENT
    global EDIT_TB_TEXT_DIM
    global SCROLL_TIP_BG, SCROLL_TIP_TEXT
    tb := ThemeToolbarPal()
    EDIT_TB_BG           := tb["bg"]
    EDIT_TB_BTN_BG       := tb["btn_bg"]
    EDIT_TB_BTN_HOVER    := tb["btn_hover"]
    EDIT_TB_BTN_SEL      := tb["btn_sel"]
    EDIT_TB_BTN_SEL_TEXT := tb["btn_sel_text"]
    EDIT_TB_BTN_TEXT     := tb["btn_text"]
    EDIT_TB_SEP          := tb["sep"]
    EDIT_TB_RING         := tb["ring"]
    EDIT_TB_RING_SEL     := tb["ring_sel"]
    EDIT_TB_ACCENT       := tb["accent"]
    EDIT_TB_TEXT_DIM     := tb["text_dim"]   ; 次要文字（尺寸徽标的坐标、禁用态图标）
    tip := ThemeTipPal()
    SCROLL_TIP_BG        := tip["bg"]
    SCROLL_TIP_TEXT      := tip["text"]
}
EDIT_TB_BG          := UI_BG             ; 工具栏背景色（最深板底）
EDIT_TB_BTN_BG      := UI_SURFACE        ; 按钮默认背景色
EDIT_TB_BTN_HOVER   := "2E323C"          ; 按钮悬停背景色（对按钮底 1.24:1：终点色差过小则悬停无感）
EDIT_TB_BTN_SEL     := "2A4472"          ; 按钮选中背景色（靛蓝墨，对面板 1.85:1；浅色板靠 accent 底条表达选中）
EDIT_TB_BTN_SEL_TEXT := "D3E2FF"         ; 按钮选中文字色（亮靛，选中底上 7.42:1）
EDIT_TB_BTN_TEXT    := "FFFFFF"          ; 按钮文字颜色（纯白，与深板对比最足）
EDIT_TB_SEP         := "464C59"          ; 分组分隔线颜色（提亮，深面板内分组结构更清晰）
EDIT_TB_RING        := "4A515E"          ; 色块外框默认颜色（提亮，深面板内色块/图标边界更分明）
EDIT_TB_RING_SEL    := "FFFFFF"          ; 色块外框选中颜色（白色高亮，区分选中填色）
EDIT_TB_ACCENT      := "5B8BFF"          ; 选中按钮底条色（强调色，不依赖底色明度差表达选中）
EDIT_TB_TEXT_DIM    := "999FAD"          ; 次要文字色（徽标坐标 / 禁用态图标）
PIN_MAX_RATIO       := 0.9                                         ; 钉屏图片最大占屏幕边长比例（等比缩放，防止超屏）
; ---- 钉屏四角缩放命中区（四角均可拖拽缩放、对角锚点；实现见 src\Screenshot\Pin.ahk）----
; 命中区尺寸独立于视觉：右下角斜线视觉已移除，四角各有 hit×hit 热区（光标按角切换方向）
PIN_HIT_MIN         := 28      ; 四角命中区最小边长（像素）：保证 100% 缩放下也够点中
PIN_HIT_SHORT_RATIO := 3       ; 命中区上限 = 窗口短边 // 该值：小窗口不能整块都算手柄，否则就没地方拖动
PIN_SCALE_MIN       := 0.25    ; 缩放系数下限（相对原图，对齐 Snipaste 的 1/4x）
PIN_SCALE_MAX       := 4.0     ; 缩放系数上限（相对原图，对齐 Snipaste 的 4x）
PIN_CURSOR_ARROW    := 32512   ; IDC_ARROW：默认箭头光标（离开四角命中区、整窗拖动中必须复位到它）
PIN_CURSOR_SIZENWSE := 32642   ; IDC_SIZENWSE：左上/右下缩放光标（lt / rb 角）
PIN_CURSOR_SIZENESW := 32643   ; IDC_SIZENESW：右上/左下缩放光标（rt / lb 角）
; ---- 钉屏图钉徽章与入场过渡（方案 A：右上角强调蓝圆徽 + 白色图钉）----
PIN_BADGE_DIAMETER  := 27      ; 图钉圆徽直径（逻辑像素，随窗口 DPI 缩放）
PIN_BADGE_GLYPH     := 0.56    ; 图钉字形画布占圆徽直径比例（字形视觉高约 12~13px @27px）
PIN_TRANSITION_MASK_MS    := 180   ; 编辑/选区 → 钉住：蒙版淡出时长（毫秒）
PIN_TRANSITION_TOOLBAR_MS := 140   ; 工具栏淡出时长（毫秒）
PIN_TRANSITION_BADGE_DELAY := 70   ; 图钉入场延迟（毫秒）：等蒙版淡出一小段后再弹入
PIN_TRANSITION_BADGE_MS    := 190  ; 图钉入场时长（毫秒）：淡入 + 0.72→1 轻回弹缩放（总时长 260ms）
; ==================================================================

; ==================================================================
; 滚动截图参数（手动滚动 + 抓帧投票拼接；由 F1 选区工具栏「滚动截图」进入）
; ==================================================================
SCROLL_TICK_MS       := 100     ; 抓帧间隔（毫秒）：哈希+投票在 AHK 里约 10~20ms，100ms 一帧够跟手
SCROLL_IDLE_MS       := 3000    ; 画面连续静止多久停止抓帧（毫秒）；用户点「复制」/「保存」可提前结束整轮
SCROLL_TIMEOUT_MS    := 180000  ; 滚动截图安全超时（毫秒），防止长时间停留卡住无法退出
SCROLL_TIP_GAP       := 8       ; 提示条/缩略条与选区边距（像素）
SCROLL_TIP_BG        := UI_BG   ; 提示条背景色
SCROLL_TIP_TEXT      := UI_TEXT ; 提示条文字色（与提示条底色对应）
SCROLL_TIP_WARN      := "C06000" ; 提示文字警示色（定位失败「往回滚一点」/ 到长度上限 / 复制保存失败）
; 提示条的三个输出按钮（复制 / 保存 / 取消）从出现到销毁全程常驻，全程不进标注编辑窗
SCROLL_TIP_WIN_TITLE := "zestcaps_scroll_bar"  ; 提示条窗口标题（-Caption 不显示，只作 WinTitle 标识；
                                               ;   本进程同时可能有多条 AutoHotkeyGUI 窗口，GUI 用例靠它唯一定位）
SCROLL_RESULT_POLL_MS := 30     ; 输出按钮轮询间隔（毫秒）：按钮只置标记，主循环睡醒后消费
SCROLL_RESULT_DONE_MS := 600    ; 输出操作成功后的停留（毫秒），让「已复制 / 已保存」看得见
; ==================================================================

; ==================================================================
; 文字识别（OCR）参数（硬编码；引擎调度见 src\Ocr\OcrEngine.ahk）
; 双引擎：内置模块（RapidOCR-json，可选组件，放 Runtime\Ocr\，缺失自动降级）+ 系统 Windows.Media.Ocr。
; 模块之所以不进仓库：RapidOCR 的 onnx 模型 + 运行时约 30MB，塞进仓库会让单文件绿色包失去体积优势；
; 需要更高准确率的用户按需解压到 Runtime\Ocr\，解压后重启脚本即生效，其余人零感知。
; ==================================================================
OCR_ENGINE                := "auto"     ; 引擎选择：auto=有内置模块就用、否则系统；external=强制内置（缺失降级系统）；system=只用系统
OCR_MODULE_DIR            := A_ScriptDir "\Runtime\Ocr"                 ; 内置模块目录（绿色版可选组件）
OCR_MODULE_EXE            := OCR_MODULE_DIR "\RapidOCR_json.exe"        ; 模块主程序（命令行版，输出 JSON）
OCR_EXTERNAL_TIMEOUT_MS   := 8000       ; 内置模块单次识别超时（毫秒）：超时强杀子进程，防止模型加载卡死拖住截图线程
OCR_EXTERNAL_MAX_SIDE_LEN := 0          ; RapidOCR 的 --maxSideLen：必须是 0（不缩放）。其默认 1024 会把 4K 截图缩到 1024，小字直接丢
OCR_EXTERNAL_BOX_SCORE    := 0.4        ; 内置模块的 --boxScoreThresh：文本框置信度阈值，低于此值的框丢弃
OCR_COMMON_MAX_DIM        := 10000      ; 两种引擎共用的单边像素上限（系统 OCR 的 MaxImageDimension 就是 10000）
; ==================================================================

; ==================================================================
; 启动闪屏动画参数（硬编码）
; ==================================================================
SPLASH_WIDTH        := 340      ; 闪屏窗口宽度（像素）
SPLASH_HEIGHT       := 170      ; 闪屏窗口高度（像素）
SPLASH_RADIUS       := 14       ; 卡片圆角半径（像素）
; 启动闪屏动画时长（硬编码）—— 只需调总时长，其余时长自动按比例派生
SPLASH_DURATION_MS  := 500     ; 总显示时长（毫秒，含淡入淡出），唯一需要手动调整的时长
SPLASH_FPS          := 60      ; 动画刷新率（帧/秒，一般无需改动）
; 派生时长：淡入淡出 = 总时长的 1/8（至少 50ms 保证过渡可见）；芯片轮换一周 = 总时长；单段颜色 = 周期的 1/4
SPLASH_FADE_MS      := Max(50, Ceil(SPLASH_DURATION_MS / 8))
SPLASH_CYCLE_MS     := SPLASH_DURATION_MS
SPLASH_SEG_MS       := Ceil(SPLASH_CYCLE_MS / 4)
; 画面配色（6 位十六进制 RGB；芯片激活色用闪屏专属三色 SPLASH_ACCENT_*，独立于指示器配色）
; 深色毛玻璃卡片：冷调深灰蓝底、高不透明（≈90%），白字；深浅主题下卡片都醒目、文字都清晰，
; 透明度由 SPLASH_BG_ALPHA / SPLASH_BORDER_ALPHA 控制（此值偏大即越不透明）
SPLASH_BG           := UI_BG    ; 卡片背景 RGB（引用设计语言最深板底，深色毛玻璃底）
SPLASH_BG_ALPHA     := 230      ; 卡片背景透明度（0-255，越大越不透明；默认 230≈90% 近不透明，保证白字可读）
SPLASH_BORDER       := UI_BORDER ; 卡片描边 RGB（引用设计语言分隔线色，柔和勾勒毛玻璃边缘）
SPLASH_BORDER_ALPHA := 90       ; 卡片描边透明度（0-255，略强调边界的柔和描边）
SPLASH_TITLE        := "ZestCaps"                            ; 标题文字
SPLASH_TITLE_SIZE   := 22      ; 标题字号（像素）
SPLASH_TITLE_COLOR  := "FFFFFF" ; 标题文字颜色（白色，深色卡片上高对比）
SPLASH_SUBTITLE     := "v" APP_VERSION " · 中 / 英 / A 一键切换"  ; 副标题文字
SPLASH_SUB_SIZE     := 11      ; 副标题字号（像素）
SPLASH_SUB_COLOR    := "B7C0CE" ; 副标题文字颜色（浅冷灰，略低于白字形成层级）
SPLASH_CHIP_IDLE    := "39414F" ; 芯片未点亮背景（比卡片稍亮的冷灰，显出芯片层级）
SPLASH_CHIP_TEXT    := "9AA3B2" ; 芯片文字（未点亮，浅灰）
; 闪屏专属三色（柔和校准版，仅用于闪屏芯片；比原鲜艳版饱和度略降、亮度适中，与冷调深卡更和谐）
SPLASH_ACCENT_CN    := "3ECF8E" ; 中文（柔和绿）
SPLASH_ACCENT_EN    := "5AA9E6" ; 英文（柔和蓝）
SPLASH_ACCENT_A     := "F0A55A" ; 大写（柔和橙）
SPLASH_FONT_TITLE   := "Segoe UI"          ; 标题字体
SPLASH_FONT_CJK     := "Microsoft YaHei"   ; 副标题/芯片字体（中文）
; ==================================================================

; ==================================================================
; 调试日志 —— 用于排查按键卡死等问题
; 设为 false 可关闭日志；日志文件超过 DEBUG_LOG_MAX_SIZE_KB 自动清空
; ==================================================================
DEBUG_LOG_ENABLED     := true
DEBUG_LOG_FILE        := A_ScriptDir "\Log\capslock_debug.log"
DEBUG_LOG_MAX_SIZE_KB := 800
; ==================================================================

; ==================================================================
; 配置读取工具
; 本文件在 GlobalError 注册之前加载，故所有 ini 读取必须自行兜底：
; IniRead 在文件不可读时、Integer() 在值非数字时都会抛异常，
; 一旦抛出即弹模态错误框并中断整个脚本启动（托盘/热键全部失效），必须在此层拦截
; ==================================================================

; 把旧版散落在 src\ 下的运行期数据搬到脚本目录（一次性，可重复执行）
; 用 FileExist 的返回值区分文件与目录（目录返回含 "D" 的属性串），避免逐一断言类型；
; 单测 include 本文件时 A_ScriptDir 是测试目录，其下没有 src\，故不会误搬。
MigrateLegacyDataDir(legacyDir) {
    if !DirExist(legacyDir)
        return
    for name in ["config.ini", "Data", "Log"] {
        srcPath := legacyDir "\" name
        dstPath := A_ScriptDir "\" name
        attrs := FileExist(srcPath)
        if !attrs || FileExist(dstPath)   ; 源不存在，或目标已存在（迁移过的机器再跑即空操作）
            continue
        ; 裸 try：搬迁失败只可能是文件被占用等临时状况，放弃即可（启动继续用默认值/新目录），
        ; 绝不能中断启动；下次启动还会再试
        try {
            if InStr(attrs, "D")
                DirMove srcPath, dstPath
            else
                FileMove srcPath, dstPath
        }
    }
}

; 判断文本是否为整数写法（可选负号 + 数字），纯正则实现
; 为何不直接用内置 IsNumber()/IsInteger()：它们接受 "0x1A"、"1.5"、"1e3" 等非十进制整数写法，
; 而配置项只想要「可选负号的十进制整数」；且历史上 Gdip 库曾同名覆盖过内置版本
; （现已改名 Gdip_IsNumber/Gdip_IsInteger 修复），统一用本函数判定更稳。
; 该问题曾造成：设置窗口每次保存都报「清空时刻格式错误」、ini 里的整数配置被静默替换成默认值。
IsIntText(s) {
    return RegExMatch(s, "^\s*-?\d+\s*$") ? true : false
}

; 读取整数配置项：缺失 / 空值 / 非数字 / 读取异常均回退到 fallback
IniReadInt(filename, section, key, fallback) {
    try {
        raw := IniRead(filename, section, key, fallback)
        if IsIntText(raw)
            return Integer(raw)
    }
    return Integer(fallback)
}

; 读取文本配置项：缺失 / 空值 / 读取异常均回退到 fallback
IniReadText(filename, section, key, fallback) {
    try {
        raw := IniRead(filename, section, key, fallback)
        if raw != ""
            return raw
    }
    return fallback
}

; 数字文本归一化：去首尾空白 + 全角数字/全角冒号转半角
; 为什么需要：中文输入法状态下往输入框里键入很容易打出全角数字（０９），
; 而归一化前的文本既不是数字类型、正则 \d 也不匹配全角，会导致校验误报「格式错误」；
; 手改 config.ini 时同样可能带全角字符
NormalizeDigits(s) {
    s := Trim(s, " `t")
    out := ""
    loop StrLen(s) {
        code := Ord(SubStr(s, A_Index, 1))
        if (code >= 0xFF10 && code <= 0xFF19)          ; 全角 ０-９
            out .= Chr(code - 0xFF10 + 0x30)
        else if (code = 0xFF1A)                        ; 全角 ：
            out .= ":"
        else
            out .= Chr(code)
    }
    return out
}

; 规范化每日执行时刻为补零的 "HH:mm"（兼容 "9:05" 这类写法）；非法值回退默认值
NormalizeClockTime(raw, fallback) {
    try {
        normalized := NormalizeDigits(raw)
        if RegExMatch(normalized, "^(\d{1,2}):(\d{1,2})$", &m) {
            hour := Integer(m[1]), minute := Integer(m[2])
            if (hour <= 23 && minute <= 59)
                return Format("{:02}:{:02}", hour, minute)
        }
    }
    return fallback
}

; 剪贴板保留时间档位归一化：只接受 CLIP_KEEP_DAYS_OPTIONS 里的值，其余（手改 ini / 旧值）回退默认档
ClipKeepDaysNormalize(days) {
    for d in CLIP_KEEP_DAYS_OPTIONS
        if d = days
            return d
    return CLIP_KEEP_DAYS_DEFAULT
}

; 保留时间取值 -> 设置页下拉索引（1 起，与 CLIP_KEEP_DAYS_OPTIONS 同序；找不到回退第 1 档）
ClipKeepDaysIndex(days) {
    for i, d in CLIP_KEEP_DAYS_OPTIONS
        if d = days
            return i
    return 1
}

; 自动复位空闲档位归一化：非档位取值（手改 ini / 旧版 5-300 秒的自定义值）取最接近的档位，
; 保留用户原本的等待意图；平局取更小的档（尽早复位更安全）。越界值自然落到首个/末个档位。
AutoResetSecondsNormalize(seconds) {
    best := AUTO_RESET_SECONDS_OPTIONS[1]
    bestDist := Abs(seconds - best)
    for s in AUTO_RESET_SECONDS_OPTIONS {
        d := Abs(seconds - s)
        if (d < bestDist) {
            best := s
            bestDist := d
        }
    }
    return best
}

; 空闲秒数 -> 设置页下拉索引（1 起，与 AUTO_RESET_SECONDS_OPTIONS 同序；找不到回退第 1 档）
AutoResetSecondsIndex(seconds) {
    for i, s in AUTO_RESET_SECONDS_OPTIONS
        if s = seconds
            return i
    return 1
}
; ==================================================================

; ==================================================================
; 首次运行自动创建 config.ini（写入默认开关状态）
; 刻意放在文件末尾：此时 DEBUG_LOG_FILE 已就绪，失败可尽力写日志；
; 且整体 try 兜底——程序目录只读（装在 Program Files、只读介质）时
; 不应连带整个脚本启动失败，缺配置时上方 IniRead* 会自然使用内置默认值
; ==================================================================
if !FileExist(CONFIG_FILE) {
    try {
        ; 除 CapsLock 切换外全部默认关闭（首次运行生成的配置里显式列出每个开关，便于用户手动改）
        IniWrite 0, CONFIG_FILE, "Indicator", "IndicatorEnabled"
        IniWrite 0, CONFIG_FILE, "Features", "ScreenshotEnabled"
        IniWrite 0, CONFIG_FILE, "Features", "StartupEnabled"
        IniWrite 0, CONFIG_FILE, "Features", "DesktopShortcutEnabled"
        IniWrite 0, CONFIG_FILE, "Features", "SplashEnabled"
        IniWrite 0, CONFIG_FILE, "Features", "RecycleBinEnabled"
        IniWrite 0, CONFIG_FILE, "Features", "AutoResetEnglishEnabled"
        IniWrite 0, CONFIG_FILE, "Features", "ClipboardListEnabled"
        ; 启动器是唯一「默认开启」的额外功能（既有行为：装上就能用），故这里写 1
        IniWrite 1, CONFIG_FILE, "Features", "LauncherEnabled"
        IniWrite CLIP_LIMIT_DEFAULT, CONFIG_FILE, "Clipboard", "Limit"
        IniWrite CLIP_KEEP_DAYS_DEFAULT, CONFIG_FILE, "Clipboard", "KeepDays"
    } catch as configErr {
        ; 变量名刻意不用 err：顶层（自动执行段）赋值会创建全局 err，
        ; 使各处函数内 `catch as err` 被 #Warn LocalSameAsGlobal 判为「局部与全局同名」而刷告警
        DebugLog("配置: 创建 config.ini 失败（本次使用内置默认值运行）- " configErr.Message)
    }
}

; 旧版本曾把冻结画面持久化到 [Screenshot] FreezeScreen；现改为 Config.ahk 内置常量。
; 只在发现遗留键时删除，避免每次启动都改写 config.ini；段头保留，供以后新增截图配置。
if FileExist(CONFIG_FILE) && IniReadText(CONFIG_FILE, "Screenshot", "FreezeScreen", "") != ""
    try IniDelete CONFIG_FILE, "Screenshot", "FreezeScreen"

; 文件搜索功能已整体移除（2026-11-30）：旧配置里的开关与 [FileSearch] 参数段一并清掉，
; 留着会让「手改 ini 却不生效」变成新的困惑源
try IniDelete CONFIG_FILE, "FileSearch"
if IniReadText(CONFIG_FILE, "Features", "FileSearchEnabled", "`0") != "`0"
    try IniDelete CONFIG_FILE, "Features", "FileSearchEnabled"
; 自动更新开关已取消（编译版恒定启动检查，只走托盘红点）：旧键留着会让人误以为关了就不检查
if IniReadText(CONFIG_FILE, "Features", "AutoUpdateEnabled", "`0") != "`0"
    try IniDelete CONFIG_FILE, "Features", "AutoUpdateEnabled"
; ==================================================================

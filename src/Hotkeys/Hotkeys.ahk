; ==================================================================
; 快捷键配置模块 —— 除 CapsLock 固定热键外，其余热键均可自定义
; 配置存 config.ini 的 [Hotkeys] 段（AHK 原生热键串，如 ^v / F1 / ^+f）
; 设置窗口点击键位直接录制（见 Settings\HotkeyBox.ahk）→ 存原生串 → 写回 ini → **立即重注册**（无需重启）
; 界面上显示的是可读写法（Ctrl + Shift + V），由本文件的 HotkeyLabel 转换，落盘格式不变
; 当前可配置热键：
;   ClipListKey    —— 剪贴板列表（默认 ^+v = Ctrl+Shift+V）
;   ScreenshotKey —— 区域截图（默认 F1）
;   LauncherKey   —— 应用启动器（默认 !Space = Alt+空格；由 [Features] LauncherEnabled 控制是否注册）
; ==================================================================

; ----- 默认热键（内置兜底：ini 缺失/非法时回退） -----
CLIP_LIST_KEY_DEFAULT := "^+v"  ; 剪贴板列表默认：Ctrl+Shift+V
SCREENSHOT_KEY_DEFAULT := "F1"    ; 区域截图默认：F1
LAUNCHER_KEY_DEFAULT   := "!Space"  ; 应用启动器默认：Alt+空格
; 旧版本的启动器默认值：0.6.0 起改为 Alt+空格，老配置里还存着 ^+Space 的要跟着迁移
; （详见下方 LauncherKey 的迁移逻辑；用户自己改成别的键则不动）
LAUNCHER_KEY_DEFAULT_LEGACY := "^+Space"
HOTKEY_RESERVED        := "CapsLock"   ; 固定热键，禁止配置为其他功能（保护 Main.ahk 的 CapsLock::）

; ----- 从 config.ini 读取当前热键（无配置项时用默认值） -----
; 读 ClipList：老配置里的 PastePlain 键位就此失效（该功能已并入列表，行内「纯文本」按钮承接）
; ⚠️ 一律走 IniReadText 兜底，不要裸 IniRead：本文件在 GlobalError 注册**之后**才加载，但
;    裸 IniRead 在「文件存在却读不了」（被占用 / 权限）时仍会抛，而这段是顶层语句 ——
;    一抛就是启动中断 + 模态框；换成封装后任何读异常都只回退到默认键。
ClipListKey    := IniReadText(CONFIG_FILE, "Hotkeys", "ClipList", CLIP_LIST_KEY_DEFAULT)
ScreenshotKey := IniReadText(CONFIG_FILE, "Hotkeys", "Screenshot", SCREENSHOT_KEY_DEFAULT)
LauncherKey   := IniReadText(CONFIG_FILE, "Hotkeys", "Launcher", LAUNCHER_KEY_DEFAULT)
; 老配置里存的是旧默认 ^+Space（用户没自己改过）→ 跟随新默认改成 Alt+空格。
; 不迁移的话，改默认值对已存在的 config.ini 完全无效（IniRead 取到的永远是旧值）。
; 只认「值恰好等于旧默认」这一种情况，用户自定义过的键一律保留。
if (LauncherKey = LAUNCHER_KEY_DEFAULT_LEGACY)
    LauncherKey := LAUNCHER_KEY_DEFAULT
; 启动校验：非法热键回退默认，避免注册时报错
if !IsValidHotkey(ClipListKey)
    ClipListKey := CLIP_LIST_KEY_DEFAULT
if !IsValidHotkey(ScreenshotKey)
    ScreenshotKey := SCREENSHOT_KEY_DEFAULT
if !IsValidHotkey(LauncherKey)
    LauncherKey := LAUNCHER_KEY_DEFAULT

; ==================================================================
; 当前已注册的可配置热键（name → AHK 原生串；"" = 未注册）
; 为什么必须自己记：AHK v2 没有「注销热键」的 API，只能 Hotkey(旧键, "Off") 释放；
; 而对一个从未注册过的键执行 Off 会抛 "Nonexistent hotkey."（实测），
; 不知道「自己注册过什么」就没法安全地切换。
; 设置页即时生效、功能开关释放热键都经 HotkeyApply 走这一张表。
; ==================================================================
global HOTKEY_REGISTERED := Map("ClipList", "", "Screenshot", "", "Launcher", "")

; 功能名 → 热键回调（热键名称参数必须能接收，用变参闭包包裹 0 参函数）
HotkeyHandlerFor(name) {
    if (name = "ClipList")
        return (*) => ClipboardListToggle()
    if (name = "Screenshot")
        return (*) => SelectRegionToCapture()
    return (*) => LauncherToggle()
}

; ==================================================================
; 应用一个可配置热键（启动注册 / 设置页即时重注册 / 功能开关共用一个入口）
;   name：ClipList / Screenshot / Launcher
;   key ：要生效的 AHK 原生串
;   enabled：false = 释放该键（不注册，恢复系统原生行为）
; 返回：空串 = 成功；否则为可展示的错误文案（已回滚到旧键）
; ==================================================================
HotkeyApply(name, key, enabled) {
    global HOTKEY_REGISTERED
    cur := HOTKEY_REGISTERED.Has(name) ? HOTKEY_REGISTERED[name] : ""
    if !enabled {
        HotkeyRelease(name)
        return ""
    }
    if (key = "")
        return "快捷键为空"
    ; 同一个键重复应用：可能此前被外部关过，补一次 On 保证处于启用态
    if (cur = key) {
        try Hotkey(key, HotkeyHandlerFor(name), "On")
        catch as err
            return "快捷键 " HotkeyLabel(key) " 注册失败（" err.Message "）"
        return ""
    }
    if (cur != "")
        HotkeyRelease(name)
    try {
        Hotkey(key, HotkeyHandlerFor(name), "On")
        HOTKEY_REGISTERED[name] := key
        return ""
    } catch as err {
        ; 新键被占用时把旧键装回去，避免「改一次失败 → 原来能用的键也没了」
        if (cur != "") {
            try {
                Hotkey(cur, HotkeyHandlerFor(name), "On")
                HOTKEY_REGISTERED[name] := cur
            } catch as rollbackErr
                DebugLog("快捷键回滚失败: " cur " → " rollbackErr.Message)
        }
        DebugLog("快捷键注册失败: " key " → " err.Message)
        return "快捷键 " HotkeyLabel(key) " 注册失败，可能被其他程序占用"
    }
}

; 释放某个功能的当前热键（不注册即恢复系统/应用原生行为）
HotkeyRelease(name) {
    global HOTKEY_REGISTERED
    cur := HOTKEY_REGISTERED.Has(name) ? HOTKEY_REGISTERED[name] : ""
    if (cur = "")
        return
    try Hotkey(cur, "Off")
    catch as err
        DebugLog("快捷键释放失败: " cur " → " err.Message)
    HOTKEY_REGISTERED[name] := ""
}

; ==================================================================
; 按配置注册所有可配置热键（启动时调用；CapsLock 固定热键不在此）
; 注册失败（如被系统/其他程序占用）仅记日志，不中断启动
; ==================================================================
RegisterCustomHotkeys() {
    global ClipListKey, ScreenshotKey, LauncherKey
    global ClipboardListEnabled, ScreenshotEnabled, LauncherEnabled
    err := HotkeyApply("ClipList", ClipListKey, ClipboardListEnabled)
    if (err != "")
        DebugLog("剪贴板列表: " err)
    else if !ClipboardListEnabled
        DebugLog("剪贴板列表功能已关闭，跳过注册快捷键 " ClipListKey)
    err := HotkeyApply("Screenshot", ScreenshotKey, ScreenshotEnabled)
    if (err != "")
        DebugLog("区域截图: " err)
    else if !ScreenshotEnabled
        DebugLog("截图功能已关闭，跳过注册快捷键 " ScreenshotKey)
    err := HotkeyApply("Launcher", LauncherKey, LauncherEnabled)
    if (err != "")
        DebugLog("应用启动器: " err)
    else if !LauncherEnabled
        DebugLog("启动器已关闭，跳过注册 " LauncherKey)
}

; ==================================================================
; 显示名：AHK 原生热键串 → 界面上给人看的写法（^+v → Ctrl + Shift + V）
; 设置页只需存 AHK 原生串（config.ini 格式不变），展示统一走这里
; ~ $ * 前缀对展示无意义，先剥掉；< > 侧别显示成 左/右
; ==================================================================
HOTKEY_MOD_LABELS := Map("^", "Ctrl", "!", "Alt", "+", "Shift", "#", "Win")
HOTKEY_MOD_ORDER := ["^", "!", "+", "#"]

HotkeyLabel(hk) {
    global HOTKEY_MOD_LABELS, HOTKEY_MOD_ORDER
    hk := Trim(hk)
    if (hk = "")
        return ""
    hk := RegExReplace(hk, "^[\~\$\*]+")
    ; 逐个吃掉修饰键前缀（可带 < > 侧别），剩下的才是键名
    found := Map()
    rest := hk
    while (rest != "") {
        ch := SubStr(rest, 1, 1)
        if (ch = "<" || ch = ">") {
            if (StrLen(rest) < 2 || !HOTKEY_MOD_LABELS.Has(SubStr(rest, 2, 1)))
                break
            found[SubStr(rest, 2, 1)] := (ch = "<") ? "左" : "右"
            rest := SubStr(rest, 3)
        } else if HOTKEY_MOD_LABELS.Has(ch) {
            found[ch] := ""
            rest := SubStr(rest, 2)
        } else
            break
    }
    ; 固定 Ctrl → Alt → Shift → Win 顺序，与录制端拼接顺序保持一致
    label := ""
    for modChar in HOTKEY_MOD_ORDER {
        if !found.Has(modChar)
            continue
        label .= found[modChar] HOTKEY_MOD_LABELS[modChar] " + "
    }
    return label HotkeyKeyDisplay(rest)
}

; 单个按键的显示名：单字符统一大写（^v → V），其余取系统规范名（Space / F1 / CapsLock）
HotkeyKeyDisplay(key) {
    if (key = "")
        return ""
    if (StrLen(key) = 1)
        return StrUpper(key)
    name := ""
    try name := GetKeyName(key)
    return (name = "") ? key : name
}

; 修饰键串 + 键名 → AHK 热键串：单字符键写小写（^v），其余保持注册表名（^Space）
HotkeyCompose(mods, key) {
    return mods ((StrLen(key) = 1) ? StrLower(key) : key)
}

; 录制端判断：这个键名是不是修饰键（Control / Ctrl / Shift / Alt / Win，可带 L R 侧别）
HotkeyIsModifierKey(name) {
    return RegExMatch(name, "i)^[LR]?(Control|Ctrl|Shift|Alt|Win)$") ? true : false
}

; 录制策略：该组合是否允许作为全局热键
;   Shift 不算「安全修饰键」——Shift+A 这种仍会挡住正常打字，必须配 Ctrl / Alt / Win；
;   单独的功能键（F1、Home、媒体键等）不干扰输入，允许单用
HotkeyCaptureAllowed(hk) {
    rest := RegExReplace(hk, "^[\~\$\*]*(?:[<>]?[\^\!\+\#])*")
    mods := SubStr(hk, 1, StrLen(hk) - StrLen(rest))
    if RegExMatch(mods, "[\^\!\#]")
        return true
    if (StrLen(rest) = 1)
        return false
    return !RegExMatch(rest, "i)^(Space|Enter|Tab|Backspace|Delete|Escape|Numpad.*)$")
}

; ==================================================================
; 校验热键串是否可被 Hotkey 接受（纯语法检查，无副作用）
; AHK v2 无「卸载热键」功能，注册法校验会残留/覆盖真实热键，故改为：
; 拆出修饰符前缀后的键名，用 GetKeyName 确认是可识别按键（垃圾名返回空串）
; 显式排除固定键 CapsLock（避免误配置覆盖 CapsLock:: 的行为）
; ==================================================================
IsValidHotkey(key) {
    if key = ""
        return false
    if key = HOTKEY_RESERVED
        return false
    ; 去修饰前缀（含 < > 左右侧修饰，如 <^v / >!a / <^>! = AltGr），取键名
    rest := RegExReplace(key, "^[\~\$\*]*(?:[<>]?[\^\!\+\#])*")
    if rest = ""
        return false
    ; < > 仅作修饰前缀有意义，单独不是可识别按键（GetKeyName("<") 非空，需显式排除）
    if rest = "<" || rest = ">"
        return false
    return GetKeyName(rest) != ""
}

; ==================================================================
; 校验一对可配置热键是否合法且互不冲突（设置页保存前调用）
; 参数：keyA/keyB 两个 AHK 热键串；labelA/labelB 功能名（用于冲突提示）
; 返回：空串=通过；否则返回错误提示文案（非空即不通过）
; 实现委托给 ValidateHotkeySet，保证「两键」与「多键」的判定规则只有一份
; ==================================================================
ValidateHotkeyPair(keyA, keyB, labelA, labelB) {
    return ValidateHotkeySet([keyA, keyB], [labelA, labelB])
}

; ==================================================================
; 校验任意个可配置热键：全部合法、不含固定热键 CapsLock、两两不重复
; 参数：keys 热键串数组；labels 对应功能名数组（长度必须一致）
; 返回：空串=通过；否则返回第一条错误提示
; 为什么要有这层：原来只有两两校验，加第三个热键时若继续手写 if 判断，
;   很快就会漏掉「第 3 个和第 1 个撞了」这类组合；统一走这里只需传数组。
; ==================================================================
ValidateHotkeySet(keys, labels) {
    if (keys.Length != labels.Length || keys.Length < 2)
        return "热键校验参数不匹配。"
    for i, key in keys {
        if !IsValidHotkey(key)
            return "存在无效的快捷键，请检查输入。"
        if key = HOTKEY_RESERVED
            return HOTKEY_RESERVED " 为固定热键，不能自定义。"
    }
    ; 两两比较：i < j，保证「A 与 B 重复」只报一次，且提示顺序与界面一致
    Loop keys.Length {
        i := A_Index
        Loop keys.Length {
            j := A_Index
            if j <= i
                continue
            if keys[i] = keys[j]
                return labels[i] " 与 " labels[j] " 不能使用相同的快捷键。"
        }
    }
    return ""
}

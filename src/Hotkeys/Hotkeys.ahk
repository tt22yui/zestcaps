; ==================================================================
; 快捷键配置模块 —— 除 CapsLock 固定热键外，其余热键均可自定义
; 配置存 config.ini 的 [Hotkeys] 段（AHK 原生热键串，如 ^v / F1 / ^+f）
; 设置窗口「快捷键」文本框直接填写 AHK 原生格式 → 写回 ini → 重启生效（见 Settings.ahk）
; 当前可配置热键：
;   ClipListKey    —— 剪贴板列表（默认 ^+v = Ctrl+Shift+V）
;   ScreenshotKey —— 区域截图（默认 F1）
;   LauncherKey   —— 应用启动器（默认 ^+Space = Ctrl+Shift+Space；由 [Features] LauncherEnabled 控制是否注册）
; ==================================================================

; ----- 默认热键（内置兜底：ini 缺失/非法时回退） -----
CLIP_LIST_KEY_DEFAULT := "^+v"  ; 剪贴板列表默认：Ctrl+Shift+V
SCREENSHOT_KEY_DEFAULT := "F1"    ; 区域截图默认：F1
LAUNCHER_KEY_DEFAULT   := "^+Space"  ; 应用启动器默认：Ctrl+Shift+Space
HOTKEY_RESERVED        := "CapsLock"   ; 固定热键，禁止配置为其他功能（保护 Main.ahk 的 CapsLock::）

; ----- 从 config.ini 读取当前热键（无配置项时用默认值） -----
; 读 ClipList：老配置里的 PastePlain 键位就此失效（该功能已并入列表，行内「纯文本」按钮承接）
ClipListKey    := IniRead(CONFIG_FILE, "Hotkeys", "ClipList", CLIP_LIST_KEY_DEFAULT)
ScreenshotKey := IniRead(CONFIG_FILE, "Hotkeys", "Screenshot", SCREENSHOT_KEY_DEFAULT)
LauncherKey   := IniRead(CONFIG_FILE, "Hotkeys", "Launcher", LAUNCHER_KEY_DEFAULT)
; 启动校验：非法热键回退默认，避免注册时报错
if !IsValidHotkey(ClipListKey)
    ClipListKey := CLIP_LIST_KEY_DEFAULT
if !IsValidHotkey(ScreenshotKey)
    ScreenshotKey := SCREENSHOT_KEY_DEFAULT
if !IsValidHotkey(LauncherKey)
    LauncherKey := LAUNCHER_KEY_DEFAULT

; ==================================================================
; 动态注册所有可配置热键（Main.ahk 底部调用；CapsLock 固定热键不在此）
; Options 显式传 "On"：AHK v2 中若热键此前被禁用（Off），仅替换回调会保持禁用，
; 传 ON 才能保证注册后处于启用状态（官方文档：include the word ON in Options）
; 注册失败（如被系统/其他程序占用）仅记日志，不中断启动
; ==================================================================
RegisterCustomHotkeys() {
    global ClipboardListEnabled, ScreenshotEnabled, LauncherEnabled, LauncherKey
    ; AHK v2 约定：Hotkey 回调必须能接收热键名参数，0 参数函数（如 ClipboardListToggle /
    ; SelectRegionToCapture）需用变参闭包 `(*) => 函数()` 包裹，否则抛
    ; "Invalid callback function" 导致注册静默失败
    ; 剪贴板列表功能关闭时不注册热键：不注册即恢复系统/应用原生行为，
    ; 注册着等于把该键吞掉（同截图功能关闭时的处理）
    if ClipboardListEnabled {
        try Hotkey(ClipListKey, (*) => ClipboardListToggle(), "On")
        catch as clipErr
            DebugLog("快捷键注册失败: " ClipListKey " → " clipErr.Message)
    } else
        DebugLog("剪贴板列表功能已关闭，跳过注册快捷键 " ClipListKey)
    ; 截图功能关闭时不注册热键：SelectRegionToCapture 会直接 return（不透传），
    ; 注册着等于把该键吞掉（F1 在游戏/帮助里按不动）；不注册即恢复系统/应用原生行为
    if ScreenshotEnabled {
        try Hotkey(ScreenshotKey, (*) => SelectRegionToCapture(), "On")
        catch as err
            DebugLog("快捷键注册失败: " ScreenshotKey " → " err.Message)
    } else
        DebugLog("截图功能已关闭，跳过注册快捷键 " ScreenshotKey)
    ; 启动器由设置页「启用应用启动器」控制：关闭时不注册该键（不注册即恢复系统/应用原生行为，
    ; 注册着等于把该键吞掉，与剪贴板/截图同策略）；被占用时只记日志、不中断启动
    if LauncherEnabled {
        try Hotkey(LauncherKey, (*) => LauncherToggle(), "On")
        catch as launchErr
            DebugLog("快捷键注册失败: " LauncherKey " → 应用启动器 - " launchErr.Message)
    } else
        DebugLog("启动器已关闭，跳过注册 " LauncherKey)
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

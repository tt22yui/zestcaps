; ==================================================================
; 启动器 —— 「常用」的冷启动先验（Windows 自己记的应用使用次数）
; 为什么需要：launcher_usage.ini 在全新环境里是空的，只按本程序记录排序，首日首页只有
;   0~2 格，用户看到的是「这个功能没用」。而 Windows 从 Win10 起就在
;   HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\FeatureUsage 里按应用记
;   「启动次数（AppLaunch）」与「切到前台次数（AppSwitched）」——现成、本机、跨启动积累，
;   直接拿来当先验，第一次打开就能把 12 格铺满。
; 口径：
;   prior = Ln(1 + w) / Ln(1 + wMax)，w = 0.7·AppLaunch + 0.3·AppSwitched
;   为什么用对数：次数分布极度长尾（本机 406 条，头部 5619、尾部 1），线性归一会把除第一名
;     之外全压成 0.0x，先验就退化成「只有第一名有分」。
;   为什么 AppLaunch 权重更高：AppSwitched 统计的是窗口切前台，常驻后台的应用（飞书 / 微信）
;     会被反复切换刷到很高，未必是用户想放进首页的「启动器应用」；AppLaunch 只记启动，
;     语义更接近本模块的「常用」。
;   先验**只补空位**：真实用过的项按 own（见 Usage.ahk 的 LauncherUsageDecay）单独成组，
;     先验只在「没人用过的格子里」决定顺序，永远不会把真实用过的项挤下去。见 Match.ahk 的
;     LauncherRankHome —— 这条是产品口径，不是调参。
; 名字映射是**尽力而为**：注册表键有三种形状（exe 绝对路径 / 纯应用名 / AUMID 包名），本模块
;   把它们归一到「小写原文 + 文件名 + 去壳紧凑名」几类 token，与索引项同样生成的 token 求交集，
;   取最大值。映射不到的项先验为 0 —— 只影响「少一条先验」，不影响正确性。
; 依赖：Config.ahk、DebugLog.ahk（失败只记日志，绝不打断开窗）
; ==================================================================

; 两个来源键（本机实测：AppSwitched 406 条 / AppLaunch 36 条，均可在 20ms 内读完）
LAUNCHER_PRIOR_KEY_LAUNCH   := "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\FeatureUsage\AppLaunch"
LAUNCHER_PRIOR_KEY_SWITCH   := "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\FeatureUsage\AppSwitched"
LAUNCHER_PRIOR_W_LAUNCH     := 0.7
LAUNCHER_PRIOR_W_SWITCH     := 0.3
; 归一化后短于 3 个字符的 token 一律丢弃：`ms`、`app` 这类会误配一堆无关项
LAUNCHER_PRIOR_MIN_TOKEN_LEN := 3
; 发布者 / 容器词：AUMID（com.electron.Feishu、Microsoft.VisualStudioCode）去掉它们才有机会
;   与显示名（飞书 / Visual Studio Code）对上。只按「整词」删，避免把 windows 从
;   WindowsTerminal 之外的地方误删（删除后仍要求长度 ≥ 3，见 LauncherPriorTokenAdd）
LAUNCHER_PRIOR_VENDOR_WORDS := ["com", "org", "net", "electron", "microsoft", "windows"
    , "google", "bytedance", "tencent", "alibaba", "baidu", "app", "ms", "inc", "corp", "ltd"]

; 本会话的先验表（索引项的 key → 0..1）。
; 顶层先赋初值（见 lessons-learned「全局初始化顺序」）；索引重建时由 LauncherPriorEnsure 重填。
LauncherPriorMap   := Map()
LauncherPriorBuilt := false

; ------------------------------------------------------------------
; 读注册表（唯一的副作用点；单测一律注入假表，不碰注册表）
; ------------------------------------------------------------------
; 返回 {counts: Map(token → 加权次数), max: 最大加权次数}
; 任一键读失败只记日志：先验是锦上添花，不能因为它开不了窗
LauncherPriorReadCounts() {
    global LAUNCHER_PRIOR_KEY_LAUNCH, LAUNCHER_PRIOR_KEY_SWITCH
    global LAUNCHER_PRIOR_W_LAUNCH, LAUNCHER_PRIOR_W_SWITCH
    counts := Map()
    maxW := 0.0
    sources := [{key: LAUNCHER_PRIOR_KEY_LAUNCH, w: LAUNCHER_PRIOR_W_LAUNCH}
              , {key: LAUNCHER_PRIOR_KEY_SWITCH, w: LAUNCHER_PRIOR_W_SWITCH}]
    for src in sources {
        try {
            ; ⚠️ Loop Reg 的 "V" 只枚举**值名**：读数必须再用 RegRead(key, A_LoopRegName)。
            ;    实测 v2.0.26 里 A_LoopRegValue / A_LoopRegSubKey 都不存在（读它们直接抛
            ;    「This global variable has not been assigned a value」）。
            Loop Reg, src.key, "V" {
                raw := 0
                try raw := RegRead(src.key, A_LoopRegName)
                catch {
                    continue
                }
                if (!IsInteger(raw) || raw <= 0)
                    continue
                for tok in LauncherPriorTokens(A_LoopRegName) {
                    counts[tok] := counts.Get(tok, 0.0) + raw * src.w
                }
            }
        } catch as err {
            DebugLog("启动器: 读系统使用计数失败 [" src.key "] - " err.Message)
        }
    }
    for tok, v in counts {
        if (v > maxW)
            maxW := v
    }
    return {counts: counts, max: maxW}
}

; ------------------------------------------------------------------
; token 归一化（纯函数）
; ------------------------------------------------------------------
; 一个注册表键名 → 若干候选 token（Map 当集合用）。
;   例：`D:\APP\Everything\Everything.exe` → {d:\app\everything\everything.exe, everything.exe, everything}
;       `Microsoft.VisualStudioCode`     → {microsoft.visualstudiocode, visualstudiocode}
;       `Microsoft.WindowsTerminal_8wekyb3d8bbwe!App` → {..., microsoft.windowsterminal, windowsterminal, terminal}
; ⚠️ 只有「包名形状」（AUMID）才追加去壳紧凑名：路径形状也追加的话，
;    `Notepad--.exe` 的紧凑名会退化成 `notepad`，把 Notepad 的次数错误地算到它头上（实测踩过）。
;    所以路径分支走完就 return，不再落到包名分支。
LauncherPriorTokens(raw) {
    toks := Map()
    s := Trim(raw)
    if (s = "")
        return toks
    low := StrLower(s)
    LauncherPriorTokenAdd(toks, low)
    ; 1) 路径形状：文件名（带 / 不带扩展名）各算一个 token ——
    ;    索引项的显示名通常正是「文件名去掉 .exe」
    if InStr(low, "\") {
        base := "", nameNoExt := ""
        SplitPath(low, &base, , , &nameNoExt)
        LauncherPriorTokenAdd(toks, base)
        if (nameNoExt != base)
            LauncherPriorTokenAdd(toks, nameNoExt)
        return toks
    }
    ; 2) AUMID 形状：包名!入口 → 只留包名；再去掉发布者哈希后缀（_8wekyb3d8bbwe）。
    ;    这里必须保留**原始大小写**：紧凑名要靠「小写→大写」切词才能删掉粘在前面的发布者词
    ;    （见 LauncherPriorTokenAdd 的说明）
    pkg := s
    bang := InStr(pkg, "!")
    if bang
        pkg := SubStr(pkg, 1, bang - 1)
    pkg := RegExReplace(pkg, "(?i)_[a-z0-9]{8,}$", "")
    LauncherPriorTokenAdd(toks, pkg)          ; 与 low 重复时 Map 自动去重
    LauncherPriorTokenAdd(toks, pkg, true)
    return toks
}

; 索引项 → 候选 token（Map 当集合用）；与 LauncherPriorTokens 同一套归一化。
;   项这一侧**总是**加紧凑名：显示名「Visual Studio Code」要去对包名
;   「Microsoft.VisualStudioCode」，靠的就是两侧紧凑后相等的 visualstudiocode。
LauncherPriorItemTokens(item) {
    toks := Map()
    LauncherPriorTokenAdd(toks, LauncherItemProp(item, "name"), true)
    LauncherPriorTokenAdd(toks, LauncherItemProp(item, "key"), true)
    ; 中文别名的英文原名（Notepad ← 记事本）也要能对上注册表里的 notepad
    alias := LauncherItemProp(item, "alias", 0)
    if IsObject(alias)
        LauncherPriorTokenAdd(toks, LauncherItemProp(alias, "name"), true)
    ; UWP 项的 path 就是 AUMID，与注册表键同形，可直接复用同一套归一化
    path := LauncherItemProp(item, "path")
    if (InStr(path, "!") || RegExMatch(path, "^[A-Za-z0-9._]+_[a-z0-9]{8,}$"))
        for tok in LauncherPriorTokens(path)
            toks[tok] := true
    return toks
}

; 往集合里加「小写原文」，withCompact 为真时再加「去壳紧凑名」；短于门槛的一律丢
; 紧凑名要算**两遍**：原文一遍，按「小写→大写」切过词的一遍。
;   为什么要切词：`Microsoft.WindowsTerminal` 里 windows 与 terminal 是粘在一起的，
;   整词删除删不掉，紧凑名会变成 windowsterminal —— 与显示名侧的 terminal 永远对不上。
;   切词后变成 microsoft / windows / terminal，发布者词被删干净，才剩 terminal。
LauncherPriorTokenAdd(toks, s, withCompact := false) {
    global LAUNCHER_PRIOR_MIN_TOKEN_LEN
    text := Trim(s)
    if (StrLen(text) < LAUNCHER_PRIOR_MIN_TOKEN_LEN)
        return
    toks[StrLower(text)] := true
    if !withCompact
        return
    LauncherPriorAddCompact(toks, text)
    camel := RegExReplace(text, "(?<=[a-z0-9])(?=[A-Z])", " ")
    if (camel != text)
        LauncherPriorAddCompact(toks, camel)
}

; 只加紧凑名（不加原文）：紧凑名太短（删完只剩两三个字母）时宁可不加
LauncherPriorAddCompact(toks, s) {
    global LAUNCHER_PRIOR_MIN_TOKEN_LEN
    compact := LauncherPriorCompact(s)
    if (StrLen(compact) >= LAUNCHER_PRIOR_MIN_TOKEN_LEN)
        toks[compact] := true
}

; 去壳紧凑名：删发布者整词 → 只留 a-z0-9（中文等非 ASCII 会被清掉，原文 token 仍在）
LauncherPriorCompact(s) {
    global LAUNCHER_PRIOR_VENDOR_WORDS
    t := StrLower(Trim(s))
    for w in LAUNCHER_PRIOR_VENDOR_WORDS
        t := RegExReplace(t, "(?<![a-z0-9])" w "(?![a-z0-9])", " ")
    return RegExReplace(t, "[^a-z0-9]", "")
}

; ------------------------------------------------------------------
; 建表与查询
; ------------------------------------------------------------------
; 索引项数组 → Map(key → 0..1)。counts 可注入（单测用假表，生产传 0 = 现读注册表）
LauncherPriorBuild(items, counts := 0) {
    if !IsObject(counts)
        counts := LauncherPriorReadCounts()
    out := Map()
    ; ⚠️ 对象字面量不支持 ["counts"] 这类下标取值（会抛 no property named __Item）
    cmap := counts.counts
    cmax := counts.max
    if (cmax <= 0)
        return out
    ; Ln(1+w)/Ln(1+wMax)：w=0 → 0，w=wMax → 1，中间按对数压
    denom := Ln(1 + cmax)
    for item in items {
        best := 0.0
        for tok in LauncherPriorItemTokens(item) {
            v := cmap.Get(tok, 0.0)
            if (v > best)
                best := v
        }
        if (best <= 0)
            continue
        key := LauncherItemProp(item, "key")
        if (key = "")
            continue
        out[key] := Ln(1 + best) / denom
    }
    return out
}

; 重建本会话先验表（开窗与索引重建后各一次；不要放进按键路径）
LauncherPriorEnsure(items) {
    global LauncherPriorMap, LauncherPriorBuilt
    started := A_TickCount
    LauncherPriorMap := LauncherPriorBuild(items)
    LauncherPriorBuilt := true
    DebugLog("启动器: 系统使用先验 " LauncherPriorMap.Count " 项，耗时 " (A_TickCount - started) " ms")
    return LauncherPriorMap
}

; 索引项的先验分（0 = 没对上，等价于「没有系统记录」）
LauncherItemPrior(item) {
    global LauncherPriorMap
    if !LauncherPriorMap.Count
        return 0.0
    key := LauncherItemProp(item, "key")
    if (key = "")
        return 0.0
    return LauncherPriorMap.Get(key, 0.0)
}

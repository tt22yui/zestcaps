; ==================================================================
; 启动器 —— 索引构建
; 来源（原型只有这两类）：
;   1) 用户 / 公共开始菜单里的 *.lnk（递归；按显示名去重，当前用户目录优先）
;   2) config.ini [LauncherApps] 手写项：名称=目标（exe 路径 / 整条命令行 / 网址）
; 设计取舍：
;   - 不解析 .lnk：Run 走 ShellExecute，直接把 .lnk 路径丢给它即可，省掉 COM 解析
;   - 不覆盖 UWP：本机实测开始菜单 407 个 .lnk 里没有「终端 / 计算器 / 设置」，
;     这些只在 Get-StartApps（340 条 / 约 330ms）里；要覆盖得另加异步缓存，原型不做
;   - 索引只常驻内存，不落盘：启动时扫一遍很便宜（PowerShell 同口径枚举约 68ms）
; 依赖：CONFIG_FILE（Config.ahk）、Match.ahk（LauncherInitials）
; ==================================================================

; 显示名：去空白、去掉「 - 快捷方式 / - Shortcut」后缀（中文系统手动建快捷方式会带）
LauncherLinkName(base) {
    return RegExReplace(Trim(base), "(?i)\s*-\s*(快捷方式|shortcut)$", "")
}

; 明显不是「应用」的快捷方式：卸载器 / 说明文件 / 官网链接
LauncherIsNoise(name) {
    return RegExMatch(name, "(?i)^(uninstall|卸载|readme|read me|help|帮助|website|官网)")
}

; 扫描单个根目录下所有 .lnk 并追加到 out
; seen 按小写显示名去重：同一程序在用户 / 公共开始菜单各有一份时只留先扫到的那个
LauncherScanShortcuts(root, &out, seen) {
    if !DirExist(root)
        return
    Loop Files, root "\*.lnk", "R" {
        SplitPath(A_LoopFileFullPath, , , , &base)
        name := LauncherLinkName(base)
        if name = "" || LauncherIsNoise(name)
            continue
        key := StrLower(name)
        if seen.Has(key)
            continue
        seen[key] := true
        item := {name: name, path: A_LoopFileFullPath, kind: "app"}
        item.key := key
        item.initials := LauncherInitials(name)
        out.Push(item)
    }
}

; 读 config.ini [LauncherApps] 段的手写项（一行一个「名称=目标」）
; 段不存在时 IniRead 返回默认空串，不抛错；单项格式不完整只跳过该行，不影响其它项
LauncherLoadManual(&out, seen) {
    section := ""
    try section := IniRead(CONFIG_FILE, "LauncherApps", "", "")
    if section = ""
        return
    Loop Parse, section, "`n", "`r" {
        line := Trim(A_LoopField)
        if line = "" || SubStr(line, 1, 1) = ";" || SubStr(line, 1, 1) = "#"
            continue
        eq := InStr(line, "=")
        if !eq
            continue
        name := Trim(SubStr(line, 1, eq - 1))
        target := Trim(SubStr(line, eq + 1))
        if name = "" || target = ""
            continue
        key := StrLower(name)
        if seen.Has(key)
            continue
        seen[key] := true
        item := {name: name, path: target, kind: "manual"}
        item.key := key
        item.initials := LauncherInitials(name)
        out.Push(item)
    }
}

; 建索引：当前用户开始菜单 → 公共开始菜单 → 手写项
LauncherBuildIndex() {
    items := []
    seen := Map()
    LauncherScanShortcuts(A_StartMenu, &items, seen)
    LauncherScanShortcuts(A_StartMenuCommon, &items, seen)
    LauncherLoadManual(&items, seen)
    return items
}

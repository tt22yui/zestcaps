; ==================================================================
; 网页搜索 / 网址直达 —— 纯函数，不碰窗口与网络
;   1) 判定：关键字像不像网址（URL / URI / 本地路径）
;   2) 归一化：补协议，让 "github.com" 能被浏览器直接打开
;   3) 构造：引擎 URL + 关键词的百分号编码
;   4) 记住上次用的引擎（很小的一份偏好文件）——「帮用户选好」，不用每次都切
;   AHK 没有内置的 URL 编码，这里自己按 UTF-8 逐字节转 %XX —— 中文关键词全靠它。
; 依赖：无（可单独 include 做单测）
; ==================================================================

; 引擎表（顺序即展示顺序；short/color 供绘制层画图标，icon 供后台缓存官网 favicon）
;   icon 只是一个**数据字段**：本文件是纯函数、不联网也不碰磁盘，真正的下载由
;   WebIcon.ahk 在后台跑（它拿这里的 id + icon 拼 -Targets 交给 PowerShell）。
LauncherWebEngines() {
    return [
        Map("id", "bing", "name", "Bing", "short", "b", "color", "0C8484"
            , "host", "bing.com", "url", "https://www.bing.com/search?q="
            , "icon", "https://www.bing.com/favicon.ico"),
        Map("id", "google", "name", "Google", "short", "G", "color", "4285F4"
            , "host", "google.com", "url", "https://www.google.com/search?q="
            , "icon", "https://www.google.com/favicon.ico")
    ]
}

; ---- 上次使用的引擎：只存一行 id ----
; 为什么单独一个文件：Data\launcher_usage.ini 是「名称=次数」的纯计数表，混进配置会破坏它的解析
LAUNCHER_PREFS_FILE := A_ScriptDir "\Data\launcher_prefs.ini"

; 按 id 取引擎（找不到返回 ""）
LauncherWebEngineById(id) {
    if (id = "")
        return ""
    for e in LauncherWebEngines()
        if (e["id"] = id)
            return e
    return ""
}

; 读上次用的引擎 id；文件缺失/值不认识一律返回 ""（调用方回退到第一个引擎）
LauncherWebEngineLoad(file := "") {
    global LAUNCHER_PREFS_FILE
    if (file = "")
        file := LAUNCHER_PREFS_FILE
    if !FileExist(file)
        return ""
    saved := ""
    try saved := IniRead(file, "Web", "Engine", "")
    return IsObject(LauncherWebEngineById(saved)) ? saved : ""
}

; 写上次用的引擎；失败只忽略（偏好丢了不影响功能）
LauncherWebEngineSave(id, file := "") {
    global LAUNCHER_PREFS_FILE
    if (file = "")
        file := LAUNCHER_PREFS_FILE
    try {
        SplitPath(file, , &dir)
        if (dir != "" && !DirExist(dir))
            DirCreate(dir)
        IniWrite id, file, "Web", "Engine"
    }
}

; 常见顶级域：只认这些，避免把 "报告.docx"、"main.cpp" 当成网址
LAUNCHER_URL_TLD := "com|cn|net|org|io|dev|app|co|me|xyz|top|info|edu|gov|ai|tv|cc|site|tech"

; 关键字是不是网址（含 URI 与本地路径）
;   判据顺序：显式协议 → localhost/IP → www. 开头 → 盘符路径 / UNC → 域名 + 已知后缀
LauncherIsUrl(text) {
    global LAUNCHER_URL_TLD
    t := Trim(text)
    if (t = "")
        return false
    if RegExMatch(t, "i)^[a-z][a-z0-9+.\-]*://")
        return true
    if RegExMatch(t, "i)^(localhost|127\.0\.0\.1)(:\d+)?(/.*)?$")
        return true
    if RegExMatch(t, "i)^www\.[\w\-]+(\.[\w\-]+)+")
        return true
    if RegExMatch(t, "i)^[a-z]:\\")
        return true
    if RegExMatch(t, "^\\\\[\w.\-]+\\")
        return true
    ; 带空白的一律不当网址（"vs code"、"报告 2026" 这类是关键词）
    if InStr(t, " ") || InStr(t, "`t")
        return false
    host := t
    cut := RegExMatch(t, "[/?#]")
    if cut
        host := SubStr(t, 1, cut - 1)
    if !RegExMatch(host, "i)^[\w\-]+(\.[\w\-]+)+$")
        return false
    return RegExMatch(host, "i)\.(" LAUNCHER_URL_TLD ")$") ? true : false
}

; 归一化成可直接交给 ShellExecute 的地址
;   显式协议原样；localhost/IP 补 http；本地路径转 file:///；其余补 https
LauncherNormalizeUrl(text) {
    t := Trim(text)
    if RegExMatch(t, "i)^[a-z][a-z0-9+.\-]*://")
        return t
    if RegExMatch(t, "i)^(localhost|127\.0\.0\.1)")
        return "http://" t
    if RegExMatch(t, "i)^[a-z]:\\") || RegExMatch(t, "^\\\\")
        return "file:///" StrReplace(t, "\", "/")
    return "https://" t
}

; 取网址里的主机名（用于「网页直达」卡片的主标题）
LauncherUrlHost(url) {
    t := RegExReplace(Trim(url), "i)^[a-z][a-z0-9+.\-]*://", "")
    cut := RegExMatch(t, "[/?#]")
    if cut
        t := SubStr(t, 1, cut - 1)
    return t
}

; UTF-8 百分号编码。保留 RFC 3986 的 unreserved 字符，其余一律 %XX。
;   逐字节处理：中文在 UTF-8 下是 3 字节，会得到 3 个 %XX。
LauncherUriEncode(text) {
    if (text = "")
        return ""
    size := StrPut(text, "UTF-8")        ; 含结尾 NUL
    if (size <= 1)
        return ""
    buf := Buffer(size, 0)
    StrPut(text, buf, "UTF-8")
    out := ""
    count := size - 1
    Loop count {
        b := NumGet(buf, A_Index - 1, "UChar")
        if ((b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
            || b = 0x2D || b = 0x5F || b = 0x2E || b = 0x7E)     ; - _ . ~
            out .= Chr(b)
        else
            out .= Format("%{:02X}", b)
    }
    return out
}

; 引擎搜索 URL：关键词做百分号编码后拼到引擎模板后面
LauncherWebSearchUrl(engine, keyword) {
    return engine["url"] LauncherUriEncode(Trim(keyword))
}

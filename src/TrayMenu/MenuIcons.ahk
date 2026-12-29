; ==================================================================
; 托盘菜单「启动器 / 截图 / 剪贴板」三项的小图标
;   造型对齐截图工具栏的矢量图标（src\Screenshot\Common\VectorIcon.ahk）：
;   细线圆头圆角、单色描边；但针对 16px 托盘菜单重新定过稿——
;   启动器=2×2 实心圆角磁贴、截图=四角取景框+中心对焦点、剪贴板=板夹+夹片+内容线，
;   轮廓比首版更粗、更简，16px 下不再糊成四个小环。
;   先按 16px 画在 8× 超采样画布上再降采样；颜色随实际菜单背景亮度切（浅色菜单深灰、深色菜单白）。
;   内嵌的是白色线条 alpha 蒙版（BGRA），运行时按主题色预乘成 32bpp DIB；
;   菜单项挂 HBMMENU_CALLBACK 回调位图，在 WM_DRAWITEM 里用 AlphaBlend 画图标 ——
;   经典 Win32 菜单对 HBITMAP 菜单位图只做 BitBlt、会忽略 alpha（透明区变黑块），
;   走回调自绘才能得到真透明：菜单底色/悬停高亮/禁用灰化仍由系统绘制。
; ==================================================================

; 三张 16×16 图标的 BGRA 蒙版 base64（每项 1024 字节，RGB 恒白，仅 alpha 有形状）
; 统一 20×20 光学网格落到 16×16：8× 超采样后 LANCZOS 降采样，圆头圆角、单色描边，
; 与截图工具栏同一套线条语言；实心块只用在「启动器」的四个磁贴与取景框中心点，
; 保证 16px 下小尺寸仍能一眼分辨轮廓。
TrayMenuIconBgra(id) {
    static launcher := ""
        . "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        . "AP///w7///8R////EAAAAAAAAAAAAAAAAAAAAAD///8O////Ef///xAAAAAAAAAAAAAAAAAAAAAAAAAAAP///3/////r////6v//"
        . "/+3///+YAAAAAAAAAAD///9/////6////+r////t////mQAAAAAAAAAAAAAAAP///w7////2/////////////////////////yAA"
        . "AAAA////9/////////////////////////8jAAAAAAAAAAD///8S////7P////3////7/////f////v///8kAAAAAP///+3////9"
        . "////+/////3////7////KAAAAAAAAAAA////EP////f//////////v//////////////IgAAAAD////4//////////7/////////"
        . "/////yYAAAAAAAAAAAAAAAD///+Y/////f////v////+////sQAAAAAAAAAA////mP////3////7/////v///7IAAAAAAAAAAAAA"
        . "AAAAAAAAAAAAAP///yD///8i////IQAAAAAAAAAAAAAAAAAAAAD///8g////Iv///yEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        . "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD///9/////7P///+v////u"
        . "////mAAAAAAAAAAA////f////+z////r////7v///5gAAAAAAAAAAAAAAAD///8O////9v////////////////////////8gAAAA"
        . "AP////f/////////////////////////IwAAAAAAAAAA////Ev///+z////9////+/////3////7////JAAAAAD////t/////f//"
        . "//v////9////+////ygAAAAAAAAAAP///xD////3//////////7//////////////yIAAAAA////+P/////////+////////////"
        . "//8mAAAAAAAAAAAAAAAA////mP////3////7/////v///7IAAAAAAAAAAP///5j////9////+/////7///+zAAAAAAAAAAAAAAAA"
        . "AAAAAAAAAAD///8j////Jv///yUAAAAAAAAAAAAAAAAAAAAA////I////yb///8lAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        . "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="
    static screenshot := ""
        . "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD///9L////"
        . "nv///6P///+l////pP///7b///8p////FP///7L///+m////pf///6P///+g////XQAAAAAAAAAA////xf/////////n////6v//"
        . "/+j////i////Mv///xr////b////6f///+r////o/////////+IAAAAAAAAAAP///8X////IAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        . "AAAAAAAAAAAAAAAAAAAAAAAAAP///6X////jAAAAAAAAAAD////G////zAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        . "AAAAAAAAAAD///+p////5AAAAAAAAAAA////x////8oAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA////"
        . "qP///+UAAAAAAAAAAP///8b////kAAAAAAAAAAAAAAAAAAAAAP///wz///8NAAAAAAAAAAAAAAAAAAAAAP///8L////oAAAAAAAA"
        . "AAD///8n////MwAAAAAAAAAAAAAAAP///w7////b////6v///x8AAAAAAAAAAAAAAAD///8q////MAAAAAAAAAAA////E////xcA"
        . "AAAAAAAAAAAAAAD///8O////7f////////8hAAAAAAAAAAAAAAAA////Ev///xgAAAAAAAAAAP///7f////hAAAAAAAAAAAAAAAA"
        . "AAAAAP///x7///8gAAAAAAAAAAAAAAAAAAAAAP///8D////YAAAAAAAAAAD///+n////7AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        . "AAAAAAAAAAAAAAAAAAAAAAD////O////yQAAAAAAAAAA////pP///+oAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        . "AAAAAAAA////zP///8YAAAAAAAAAAP///6P////mAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP///8f/"
        . "///GAAAAAAAAAAD///+q/////////6b///+p////qP///7r///8q////FP///7b///+q////qf///6f////2////ywAAAAAAAAAA"
        . "////Xf///9T////i////5f///+P////d////Mf///xn////W////5P///+T////i////2P///3UAAAAAAAAAAAAAAAAAAAAAAAAA"
        . "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="
    static clipboard := ""
        . "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP///xP///8T////DQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        . "AAAAAAAAAAAA////L////9v////o////5////+L///9HAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP///yD///+Z////yv//"
        . "//D/////////////////////////+P///8r///+k////LwAAAAAAAAAAAAAAAP///x/////o/////////8r////O////////////"
        . "/////////////9T////J////9v////n///8zAAAAAAAAAAD///+Y////+f///yIAAAAAAAAAAP///0////9g////X////1YAAAAA"
        . "AAAAAP///xL////o////uwAAAAAAAAAA////yv///8sAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA////"
        . "p////+cAAAAAAAAAAP///8b////MAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP///6n////kAAAAAAAA"
        . "AAD////H////zQAAAAD///8T////Mf///yT///8l////Jf///yT///8x////FQAAAAD///+q////5QAAAAAAAAAA////x////9AA"
        . "AAAA////cP///////////////////////////////////3EAAAAA////rf///+UAAAAAAAAAAP///8f////NAAAAAP///xH///8/"
        . "////Qv///0L///9C////Qv///z////8TAAAAAP///6r////lAAAAAAAAAAD////H////zAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        . "AAAAAAAAAAAAAAAAAAAAAAD///+q////5QAAAAAAAAAA////yP///8oAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        . "AAAAAAAA////pv///+UAAAAAAAAAAP///8P////WAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP///7f/"
        . "///iAAAAAAAAAAD///9s/////////3L///8l////Jv///yT///8k////JP///yT///8l////JP///2f/////////igAAAAAAAAAA"
        . "AAAAAP///5//////////////////////////////////////////////////////////sv///wsAAAAAAAAAAAAAAAAAAAAA////"
        . "Ov///2f///9n////Z////2f///9n////Z////2f///9n////QwAAAAAAAAAAAAAAAA=="

    switch id {
        case "launcher":   return launcher
        case "screenshot": return screenshot
        case "clipboard":  return clipboard
    }
    return ""
}

; 菜单图标颜色按实际菜单背景亮度选：浅色菜单深灰、深色菜单白
; 注：AHK 托盘菜单是经典 Win32 菜单，Windows 深色模式下仍可能用浅色 COLOR_MENU 绘制，
; 故不能只看 AppsUseLightTheme，否则会出现「深色主题 + 浅色菜单 + 白图标」看不见的问题
TrayMenuIconThemeColor() {
    menuRgb := DllCall("user32\GetSysColor", "Int", 4, "UInt")  ; COLOR_MENU
    r := menuRgb & 0xFF, g := (menuRgb >> 8) & 0xFF, b := (menuRgb >> 16) & 0xFF
    lum := (r * 299 + g * 587 + b * 114) / 1000
    return lum > 128 ? 0x333333 : 0xFFFFFF
}

; 图标槽尺寸：传给 WM_MEASUREITEM 的 itemWidth（高度沿用系统默认菜单行高）
TRAY_MENU_ICON_SIZE  := 16
; 菜单项 dwItemData 魔数：高位标记属于本模块，低 8 位 1/2/3 = launcher/screenshot/clipboard。
; WM_MEASUREITEM / WM_DRAWITEM 都没有 hwndMenu 参数，只能靠 itemData 认领自己的项。
TRAY_MENU_ICON_MAGIC := 0x5A4300

; 取 itemData 里的图标序号（1..3；不是本模块的项返回 0）
TrayMenuIconIndexOf(data) {
    global TRAY_MENU_ICON_MAGIC
    if ((data & ~0xFF) != TRAY_MENU_ICON_MAGIC)
        return 0
    idx := data & 0xFF
    return idx >= 1 && idx <= 3 ? idx : 0
}

; 蒙版 + 主题色 → 预乘 alpha 的 32bpp DIB（供 AlphaBlend 用，0 = 失败）；句柄按 id|rgb 缓存，不销毁
TrayMenuIconDib(id, rgb := 0x333333) {
    static cache := Map()
    key := id "|" rgb
    if cache.Has(key)
        return cache[key]
    b64 := TrayMenuIconBgra(id)
    if (b64 = "")
        return 0
    size := 0
    if !DllCall("crypt32\CryptStringToBinaryW", "wstr", b64, "uint", 0, "uint", 0x01
        , "ptr", 0, "uint*", &size, "ptr", 0, "ptr", 0)
        return 0
    if (size != 16 * 16 * 4)
        return 0
    buf := Buffer(size, 0)
    if !DllCall("crypt32\CryptStringToBinaryW", "wstr", b64, "uint", 0, "uint", 0x01
        , "ptr", buf, "uint*", &size, "ptr", 0, "ptr", 0)
        return 0
    ; AlphaBlend(AC_SRC_ALPHA) 要求源 RGB 已预乘 alpha：R' = R*a/255；a=0 的像素 RGB 自动归 0
    b := rgb & 0xFF, g := (rgb >> 8) & 0xFF, r := (rgb >> 16) & 0xFF
    Loop 256 {
        off := (A_Index - 1) * 4
        a := NumGet(buf, off + 3, "UChar")
        NumPut("UChar", b * a // 255, buf, off)
        NumPut("UChar", g * a // 255, buf, off + 1)
        NumPut("UChar", r * a // 255, buf, off + 2)
    }
    ; BITMAPINFOHEADER：biHeight 取负表示顶行优先，与导出字节序一致
    bi := Buffer(40, 0)
    NumPut("UInt", 40, bi, 0)
    NumPut("Int", 16, bi, 4)
    NumPut("Int", -16, bi, 8)
    NumPut("UShort", 1, bi, 12)
    NumPut("UShort", 32, bi, 14)
    hdc := DllCall("user32\GetDC", "Ptr", 0, "Ptr")
    bits := 0
    hBmp := DllCall("gdi32\CreateDIBSection", "Ptr", hdc, "Ptr", bi, "UInt", 0
        , "Ptr*", &bits, "Ptr", 0, "UInt", 0, "Ptr")
    DllCall("user32\ReleaseDC", "Ptr", 0, "Ptr", hdc)
    if !hBmp
        return 0
    DllCall("kernel32\RtlMoveMemory", "Ptr", bits, "Ptr", buf, "UPtr", size)
    cache[key] := hBmp
    return hBmp
}

; 按文本找菜单项 ID（AHK v2 的 Menu 对象不暴露 itemID，只能扫菜单项）
TrayMenuItemIdByText(hMenu, text) {
    count := DllCall("user32\GetMenuItemCount", "Ptr", hMenu, "Int")
    Loop count {
        pos := A_Index - 1
        buf := Buffer(512)
        DllCall("user32\GetMenuStringW", "Ptr", hMenu, "UInt", pos, "Ptr", buf, "Int", 256, "UInt", 0x400, "Int")
        if (StrGet(buf, "UTF-16") = text)
            return DllCall("user32\GetMenuItemID", "Ptr", hMenu, "Int", pos, "UInt")
    }
    return 0xFFFFFFFF
}

; 给三项菜单挂「回调位图」：hbmpItem = HBMMENU_CALLBACK(-1)，由 WM_MEASUREITEM / WM_DRAWITEM 自绘。
; 为什么不用 HBITMAP：经典 Win32 菜单对菜单位图只做 BitBlt，完全忽略 alpha 通道 ——
; 32bpp 带 alpha 的 HBITMAP 会把透明区按 RGB=0 画成黑块（实测真机整块 16×16 黑色方块）。
; 走回调自绘就能用 AlphaBlend 真透明：底色/悬停高亮由系统先铺好，禁用项系统也会自动灰化。
; 每次 InitTrayMenu 重建菜单后都要重调（Delete 会清掉 hbmpItem 与 itemData）。
TrayMenuIconsApply() {
    global MENU_LAUNCHER, MENU_SCREENSHOT, MENU_CLIPBOARD, TRAY_MENU_ICON_MAGIC
    static hooked := false
    if !hooked {
        OnMessage(0x002C, TrayMenuIconMeasureItem)   ; WM_MEASUREITEM
        OnMessage(0x002B, TrayMenuIconDrawItem)      ; WM_DRAWITEM
        hooked := true
    }
    hMenu := A_TrayMenu.Handle
    items := [[MENU_LAUNCHER, 1], [MENU_SCREENSHOT, 2], [MENU_CLIPBOARD, 3]]
    for item in items {
        id := TrayMenuItemIdByText(hMenu, item[1])
        if (id = 0xFFFFFFFF || id = 0)
            continue
        ; MENUITEMINFOW（x64 80 字节）：fMask = MIIM_BITMAP(0x80) | MIIM_DATA(0x20)
        ; dwItemData 偏移 48、hbmpItem 偏移 72
        mii := Buffer(80, 0)
        NumPut("UInt", 80, mii, 0)
        NumPut("UInt", 0x80 | 0x20, mii, 4)
        NumPut("UPtr", TRAY_MENU_ICON_MAGIC | item[2], mii, 48)
        NumPut("Ptr", -1, mii, 72)   ; HBMMENU_CALLBACK
        DllCall("user32\SetMenuItemInfoW", "Ptr", hMenu, "UInt", id, "Int", 0, "Ptr", mii)
    }
}

; WM_MEASUREITEM（lParam = MEASUREITEMSTRUCT）：只把图标槽宽设成 16，行高沿用系统默认
TrayMenuIconMeasureItem(wParam, lParam, msg, hwnd) {
    global TRAY_MENU_ICON_SIZE
    if (NumGet(lParam, 0, "UInt") != 1)   ; ODT_MENU
        return 0
    if !TrayMenuIconIndexOf(NumGet(lParam, 24, "UPtr"))
        return 0
    NumPut("UInt", TRAY_MENU_ICON_SIZE, lParam, 12)   ; itemWidth
    return 1
}

; WM_DRAWITEM（lParam = DRAWITEMSTRUCT）：系统已铺好菜单背景/高亮，这里只往 rcItem 图标槽里 AlphaBlend 图标
TrayMenuIconDrawItem(wParam, lParam, msg, hwnd) {
    global TRAY_MENU_ICON_SIZE
    if (NumGet(lParam, 0, "UInt") != 1)   ; ODT_MENU
        return 0
    idx := TrayMenuIconIndexOf(NumGet(lParam, 56, "UPtr"))
    if !idx
        return 0
    switch idx {
        case 1: id := "launcher"
        case 2: id := "screenshot"
        default: id := "clipboard"
    }
    hSrc := TrayMenuIconDib(id, TrayMenuIconThemeColor())
    if !hSrc
        return 0
    hDC := NumGet(lParam, 32, "Ptr")
    left := NumGet(lParam, 40, "Int"), top := NumGet(lParam, 44, "Int")
    right := NumGet(lParam, 48, "Int"), bottom := NumGet(lParam, 52, "Int")
    sz := TRAY_MENU_ICON_SIZE
    x := left + Max(0, (right - left - sz) // 2)
    y := top + Max(0, (bottom - top - sz) // 2)
    hSrcDC := DllCall("gdi32\CreateCompatibleDC", "Ptr", hDC, "Ptr")
    old := DllCall("gdi32\SelectObject", "Ptr", hSrcDC, "Ptr", hSrc, "Ptr")
    ; BLENDFUNCTION 按值 4 字节：AC_SRC_OVER=0 / 0 / 255 / AC_SRC_ALPHA=1 = 0x01FF0000
    DllCall("msimg32\AlphaBlend", "Ptr", hDC, "Int", x, "Int", y, "Int", sz, "Int", sz
        , "Ptr", hSrcDC, "Int", 0, "Int", 0, "Int", sz, "Int", sz, "UInt", 0x01FF0000)
    DllCall("gdi32\SelectObject", "Ptr", hSrcDC, "Ptr", old)
    DllCall("gdi32\DeleteDC", "Ptr", hSrcDC)
    return 1
}

; ==================================================================
; 主题（深浅色）—— 全应用公共单一来源
;   1) 判定：ThemeMode + 系统设置 → 浅/深（ThemePickLight 为纯函数，便于单测钉住策略）
;   2) 调色板：剪贴板浮窗 / 截图工具栏 / 滚动提示条的色板集中于此。两套板**按 UI 角色**
;      取自成熟开源色阶 Radix Colors（12 级；浅/深各自独立标定，不是明度反转）：
;        板底→bg；组件/卡片→surface；悬停→surface_hover(slate-4)；细边框→border(slate-6)；
;        主文字→text(slate-12)；次要文字→text_dim(slate-11)；选中底→accent_wash(indigo-4)；
;        强调/选中文字→accent(_text)(indigo-11)；主按钮悬停→accent_btn_hover(indigo-5)。
;      截图工具栏另有 accent：选中按钮的 2px 底条色（不依赖底色明度差表达选中，
;      浅色板下 btn_sel 与面板对比只有 ~1.1:1，形状靠底条而非填色）。
;      各板正文/次要/选中文字的对比度由 test\Common\test_unit_theme.ahk 按 WCAG AA 钉住。
; 依赖：无（仅 AHK 内置 RegRead）。可被 Config / Clipboard / Screenshot 各自 include；
;   同一路径只会被编译一次（与 Common\UiKit.ahk 同一手法）。
; ==================================================================

; 主题模式："auto" 跟随系统（唯一面向用户的行为）/ "light" 强制浅色 / "dark" 强制深色
;   （后两者不是用户设置项，仅留给开发/排障时强制观察某套板）
ThemeMode := "auto"

; 读系统「应用」深浅色设置（Win10 1809+ 的 AppsUseLightTheme）：
;   返回 1=浅色 / 0=深色 / ""=读不到（键缺失、老系统）。
ThemeReadAppsLightTheme() {
    try {
        v := RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
            , "AppsUseLightTheme")
        return (v = 1) ? 1 : 0
    } catch {
        return ""
    }
}

; 纯函数：由「主题模式」与「系统值的原始读数」决定用浅色还是深色。
;   mode  : "auto" / "light" / "dark"
;   sysVal: 1=系统浅色 / 0=系统深色 / ""=读不到
;   读不到时**回退浅色**（决策：不用「一律深色」把老系统打黑；代价只是极端情况下观感可能不符）。
;   抽出纯函数是为了让这条策略能被单测钉住。
ThemePickLight(mode, sysVal) {
    if (mode = "light")
        return true
    if (mode = "dark")
        return false
    if (sysVal = "")           ; auto + 读不到
        return true            ; → 回退浅色
    return sysVal = 1          ; auto + 系统值
}

; 当前是否用浅色（按 ThemeMode + 系统设置）。每次调用现取，实现「打开即定」：
; 中途切换系统主题，下次打开浮窗/工具栏才会变，不需要长驻监听。
ThemeIsLight() {
    global ThemeMode
    return ThemePickLight(ThemeMode, ThemeReadAppsLightTheme())
}

; ------------------------------------------------------------------
; 剪贴板浮窗调色板（角色见文件头）
;   两套都是**字面量**、不引用 Config 的 UI_*：剪贴板模块要求可脱离 Config 单独 include。
; ------------------------------------------------------------------
ThemeClipPal() {
    if ThemeIsLight()
        return Map(
            "bg", "F0F0F3", "surface", "FFFFFF", "surface_hover", "E8E8EC",
            "border", "D9D9E0", "text", "1C2024", "text_dim", "60646C",
            "accent", "3A5BC7", "accent_wash", "E1E9FF", "accent_text", "3A5BC7",
            "accent_btn_hover", "D2DEFF")
    return Map(
        "bg", "111113", "surface", "212225", "surface_hover", "272A2D",
        "border", "363A3F", "text", "EDEEF0", "text_dim", "B0B4BA",
        "accent", "9EB1FF", "accent_wash", "1D2E62", "accent_text", "9EB1FF",
        "accent_btn_hover", "253974")
}

; ------------------------------------------------------------------
; 截图工具栏调色板
;   深色沿用原手调值（面板保持最深冷灰，在浅色/深色截图上都自带承托，保持既有观感）；
;   浅色新增——工具栏浮在「未知内容的截图」上，浅色面板用浅灰阶（比纯白略深）与浅色截图拉开，
;   故浅色 bg 取 slate-3（与剪贴板浮窗同色），而非更接近纯白的 slate-1/2。
;   ring_sel 是「选中色块的高亮外框」：深色用纯白、浅色用近黑，都是**中性最大对比**，
;   保证压在任何标注色上都看得见（不换成强调色，否则会和色块本身抢戏）。
; ------------------------------------------------------------------
ThemeToolbarPal() {
    if ThemeIsLight()
        return Map(
            "bg", "F0F0F3", "btn_bg", "FFFFFF", "btn_hover", "DFE1E8",
            "btn_sel", "D5E2FF", "btn_sel_text", "3A5BC7", "btn_text", "1C2024",
            "sep", "D9D9E0", "ring", "CDCED6", "ring_sel", "1C2024",
            "accent", "3A5BC7", "text_dim", "60646C")
    return Map(
        "bg", "16171C", "btn_bg", "20222A", "btn_hover", "2E323C",
        "btn_sel", "2A4472", "btn_sel_text", "D3E2FF", "btn_text", "FFFFFF",
        "sep", "464C59", "ring", "4A515E", "ring_sel", "FFFFFF",
        "accent", "5B8BFF", "text_dim", "999FAD")
}

; ------------------------------------------------------------------
; 滚动截图提示条调色板（与工具栏同族；深色沿用 UI_BG/UI_TEXT 的既有取值）
; ------------------------------------------------------------------
ThemeTipPal() {
    if ThemeIsLight()
        return Map("bg", "F0F0F3", "text", "1C2024")
    return Map("bg", "16171C", "text", "EAECF1")
}

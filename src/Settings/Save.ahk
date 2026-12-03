; ==================================================================
; Settings 子模块：参数校验与时刻/秒数解析
; 由 Settings.ahk #Include。
;
; 自 2026-12-03 起设置即时生效，「保存并重启」已移除：
;   本文件只保留**纯函数**（可单测），写入配置与运行时切换见 Apply.ahk。
; ==================================================================

; ==================================================================
; 每日清空时刻：两个「时/分」Edit + UpDown（0-23 / 0-59）组成的纯时间输入
; 用原生 AHK 控件，完全受页签与布局管理，不会像 Win32 裸控件那样
; 切页不跟随/错位；无日历、无日期，仅有上下微调 + 直接键入，杜绝非法时刻
; 越界输入由 UpDown 的 Range 自动钳制到合法区间
; ==================================================================

; 由「时」「分」两栏文本拼 24 时制 "HH:mm"（补零）；非法返回空串（纯函数，便于单测）
; ⚠️ 判断「是不是数字」统一用 IsIntText（正则，只认可选负号的十进制整数）：
;    不要用内置 IsNumber()——它接受 "1.5"/"1e3" 等写法；且历史上 Gdip 库同名覆盖过内置版本
;    （现已改名 Gdip_IsNumber 修复），曾导致「保存设置总是报清空时刻格式错误」。
; 归一化（去空白 + 全角转半角）先行：中文输入法下很容易把 ０９ 这种全角数字打进框里
BuildClockTime(hourText, minuteText) {
    h := NormalizeDigits(hourText)
    mi := NormalizeDigits(minuteText)
    if !IsIntText(h) || !IsIntText(mi)
        return ""
    return Format("{:02}:{:02}", Integer(h), Integer(mi))
}

; 校验每日执行时刻 HH:mm：格式 + 0-23 / 0-59 范围（纯函数）
; 单独抽出：设置页「改时刻」只关心时刻，不该被「保留天数」的校验牵连
ValidateClockTime(time) {
    if !RegExMatch(time, "^(\d{1,2}):(\d{2})$", &m)
        ; 报错带上实际读到的内容：便于用户/排查者一眼看出是空、全角数字还是别的字符
        return "清空时刻格式错误：当前读到 [" time "]，请用 24 小时制 HH:mm（如 12:30）`n「时」「分」两栏请填半角数字（0-23 与 0-59），勿留空"
    ; 仅校验格式无法拦截 99:99，超出范围会排出错误的定时（RecycleBin.ahk 按字符串拼接执行时刻）
    if (Integer(m[1]) > 23 || Integer(m[2]) > 59)
        return "清空时刻超出范围，请填写 00:00 - 23:59"
    return ""
}

; 校验「定时清空回收站」参数：每日清空时刻 HH:mm + 保留天数 ≥ 1
; 合法返回空串，非法返回错误信息（供单测与手改 ini 的兜底口径保持一份）
ValidateRecycleBin(keepDays, time) {
    err := ValidateClockTime(time)
    if (err != "")
        return err
    ; 同样用 IsIntText 而非内置 IsNumber（统一只认十进制整数写法，避免 "1.5" 等被误收）
    if !IsIntText(keepDays)
        return "保留天数需为数字"
    if Integer(keepDays) < 1
        return "保留天数需至少为 1 天"
    return ""
}

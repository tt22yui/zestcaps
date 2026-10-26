; ==================================================================
; 剪贴板列表 —— 落盘层（明文 UTF-8 无 BOM，一行一条记录）
; 职责：整份读回 / 整份覆写 / 变更后防抖写盘 / 退出前强制落盘
; 为什么不增量追加：条目会被置顶、编辑、去重移动，追加式文件无法就地改写，
; 覆写整份在「几十条、每条上限两万字」的量级下耗时可忽略，逻辑远比增量简单可靠
; ==================================================================

; 防抖写盘：新增/编辑/置顶后不必每次都落盘，连续操作合并成一次
CLIP_STORE_DEBOUNCE_MS := 1500

; 本轮「历史是否真的读回来了」：false = 读文件失败或整份解析失败，
; 不等于「历史为空」。写盘前必须看它，否则一次文件占用就会清空用户的全部历史。
ClipStoreLoadOK := true

; ------------------------------------------------------------------
; 读回整份历史到 items（调用方传数组变量，按引用填充）
; 整份读取失败（文件被占用 / 无权限）时只记日志并保持 items 为空，绝不让启动失败
; 坏行只跳过并记日志，不影响其余条目
; ⚠️ 「读失败」与「历史为空」必须区分：读失败时 items 也是空数组，若调用方照样落盘，
;    就会把用户的整份历史永久清零。故读失败 / 整份解析失败时把 ClipStoreLoadOK 置 false，
;    由 ClipStoreSave 据此拒绝写盘（宁可这一轮不持久化，也不覆盖原文件）。
; ------------------------------------------------------------------
ClipStoreLoad(&items) {
    global ClipStoreLoadOK
    items := []
    ClipStoreLoadOK := true
    if !FileExist(CLIP_STORE_FILE)
        return
    try {
        content := FileRead(CLIP_STORE_FILE, "UTF-8")
    } catch as e {
        ClipStoreLoadOK := false
        DebugLog("剪贴板: 读取历史失败（本轮禁写，磁盘上的历史保持原样）- " e.Message)
        ClipStoreBackup()
        return
    }
    ; 按行切分并去掉可能的空尾行；空行是「记录被手工清空」后的正常形态，直接跳过
    lines := StrSplit(content, "`n")
    for line in lines {
        line := StrReplace(line, "`r")     ; 容忍 CRLF（手工用记事本编辑过的情况）
        if line = ""
            continue
        pinned := false
        text := ""
        if !ClipParseRecord(line, &pinned, &text) {
            DebugLog("剪贴板: 跳过无法解析的历史行 [" SubStr(line, 1, 40) "]")
            continue
        }
        ts := StrSplit(line, "`t")[1]
        items.Push(ClipNewItem(ts, pinned, text))
    }
    ; 文件里有内容、却一条都解析不出来：多半是编码被改过（记事本存成 ANSI/UTF-16）
    ; 或文件被写坏了 —— 同样不能当成「历史为空」覆写
    if (items.Length = 0 && Trim(content, " `t`r`n") != "") {
        ClipStoreLoadOK := false
        DebugLog("剪贴板: 历史文件非空但整份解析失败（本轮禁写），已备份原文件")
        ClipStoreBackup()
        return
    }
    DebugLog("剪贴板: 已从磁盘恢复 " items.Length " 条历史")
}

; 读失败 / 解析失败时把原文件另存一份（只保留最近一次），给用户留一条手动恢复的路
ClipStoreBackup() {
    try FileCopy(CLIP_STORE_FILE, CLIP_STORE_FILE ".bak", 1)
}

; ------------------------------------------------------------------
; 覆写整份历史（内部按显示顺序落盘：置顶在前，读回后顺序稳定）
; 写盘失败只记日志：历史丢失不该影响用户当前正在做的粘贴
; ------------------------------------------------------------------
ClipStoreSave(items) {
    global ClipStoreLoadOK
    ; 上一轮没读回来就别写：拿空数组覆写等于把用户全部历史清零（含置顶项）
    if !ClipStoreLoadOK {
        DebugLog("剪贴板: 上次读取历史失败，跳过本次写盘以保护磁盘上的历史")
        ; 只提示一次：否则用户界面上什么都没发生，却在一直丢新历史
        static toldOnce := false
        if !toldOnce {
            toldOnce := true
            TrayTip "剪贴板历史本次不保存", "启动时读取历史文件失败，已暂停写盘以保护原文件；修复后重启即可恢复保存。", "Icon!"
        }
        return
    }
    ; ClipItems 由 ClipNormalize 维持「新→旧」的新近顺序，直接按序落盘即可，
    ; 读回后顺序稳定（置顶标志单独存一列，显示顺序打开浮窗时再派生）
    buf := ""
    for it in items
        buf .= ClipBuildRecord(it.ts, it.pinned, it.text) "`n"
    ; 先写临时文件再改名覆盖：FileOpen(...,"w") 是「先截断目标再写」，
    ; 写到一半被杀 / 磁盘满，留下的是一个不完整甚至 0 字节的历史文件
    tmpFile := CLIP_STORE_FILE ".tmp"
    f := 0
    try {
        if !FileExist(CLIP_STORE_DIR)
            DirCreate(CLIP_STORE_DIR)
        ; 显式 UTF-8-RAW：UTF-8 模式会写 BOM，读取端虽能容错，但文件应保持无 BOM 明文
        f := FileOpen(tmpFile, "w", "UTF-8-RAW")
        f.Write(buf)
        f.Close()
        f := 0                                  ; 已关闭，catch 里不要再关一次
        FileMove tmpFile, CLIP_STORE_FILE, 1    ; 同目录改名，近似原子
    } catch as e {
        DebugLog("剪贴板: 写入历史失败（磁盘上的历史未被改动）- " e.Message)
        ; 先放掉句柄再删：写失败时句柄还开着，直接 FileDelete 会因占用而失败、留下 .tmp
        try {
            if f
                f.Close()
        }
        try FileDelete tmpFile
    }
}

; ------------------------------------------------------------------
; 请求写盘：启动一个单次定时器，重复调用会顺延（防抖）
; ------------------------------------------------------------------
ClipStoreScheduleSave() {
    SetTimer ClipStoreFlushNow, -CLIP_STORE_DEBOUNCE_MS
}

; 定时器回调：写盘并停掉自身（防抖用的一次性定时器）
ClipStoreFlushNow() {
    global ClipItems
    SetTimer ClipStoreFlushNow, 0
    ClipStoreSave(ClipItems)
}

; ------------------------------------------------------------------
; 退出前强制落盘：等防抖时间到了才退出会丢掉最后几条，直接写
; ------------------------------------------------------------------
ClipStoreFlush() {
    global ClipItems
    SetTimer ClipStoreFlushNow, 0
    ClipStoreSave(ClipItems)
}

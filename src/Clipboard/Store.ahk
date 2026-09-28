; ==================================================================
; 剪贴板列表 —— 落盘层（明文 UTF-8 无 BOM，一行一条记录）
; 职责：整份读回 / 整份覆写 / 变更后防抖写盘 / 退出前强制落盘
; 为什么不增量追加：条目会被置顶、编辑、去重移动，追加式文件无法就地改写，
; 覆写整份在「几十条、每条上限两万字」的量级下耗时可忽略，逻辑远比增量简单可靠
; ==================================================================

; 防抖写盘：新增/编辑/置顶后不必每次都落盘，连续操作合并成一次
CLIP_STORE_DEBOUNCE_MS := 1500

; ------------------------------------------------------------------
; 读回整份历史到 items（调用方传数组变量，按引用填充）
; 整份读取失败（文件被占用 / 无权限）时只记日志并保持 items 为空，绝不让启动失败
; 坏行只跳过并记日志，不影响其余条目
; ------------------------------------------------------------------
ClipStoreLoad(&items) {
    items := []
    if !FileExist(CLIP_STORE_FILE)
        return
    try {
        content := FileRead(CLIP_STORE_FILE, "UTF-8")
    } catch as e {
        DebugLog("剪贴板: 读取历史失败（本次从空历史启动）- " e.Message)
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
    DebugLog("剪贴板: 已从磁盘恢复 " items.Length " 条历史")
}

; ------------------------------------------------------------------
; 覆写整份历史（内部按显示顺序落盘：置顶在前，读回后顺序稳定）
; 写盘失败只记日志：历史丢失不该影响用户当前正在做的粘贴
; ------------------------------------------------------------------
ClipStoreSave(items) {
    ; ClipItems 由 ClipNormalize 维持「新→旧」的新近顺序，直接按序落盘即可，
    ; 读回后顺序稳定（置顶标志单独存一列，显示顺序打开浮窗时再派生）
    buf := ""
    for it in items
        buf .= ClipBuildRecord(it.ts, it.pinned, it.text) "`n"
    try {
        if !FileExist(CLIP_STORE_DIR)
            DirCreate(CLIP_STORE_DIR)
        ; 显式 UTF-8-RAW：UTF-8 模式会写 BOM，读取端虽能容错，但文件应保持无 BOM 明文
        f := FileOpen(CLIP_STORE_FILE, "w", "UTF-8-RAW")
        f.Write(buf)
        f.Close()
    } catch as e {
        DebugLog("剪贴板: 写入历史失败（本次变更未持久化）- " e.Message)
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

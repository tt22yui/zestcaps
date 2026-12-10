; Keep the (guest) cursor pinned in the top-left corner for the whole GUI suite.
;
; Why a persistent timer instead of a one-shot move: Windows Sandbox keeps re-syncing the
; guest pointer from the host mouse, so a single SetCursorPos is undone long before the
; later tests run (observed: the cursor was back near the screen centre by the time
; test_pin_resize ran, sitting right on the freshly created pin window). A real cursor
; hovering over a freshly created/redrawn popup window can deadlock GDI+ drawing against
; mouse-message handling - see the notes at the top of test/Screenshot/test_pin_resize.ahk
; and around its `Sleep 300`.
;
; Safe in the sandbox: the guest pointer is its own, this never moves the host mouse.
; Launched in the background by sandbox_bootstrap.cmd; exits on its own after a generous
; timeout so it can never outlive the run.
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut

; 暂停标记：有些用例需要把光标**留在被测位置**上观测（例如 test_pin_handle.ahk 要证明
; WM_SETCURSOR 那条通路把线程光标设成了斜箭头，而 GetCursorInfo 只在指针真在自己窗口上时
; 才跟随）。那些用例在挪光标前创建该文件、用完删除，本定时器看到「新鲜的标记」就跳过这一拍。
;
; 为什么用「修改时间 + 120 秒」而不是「文件存不存在」：用例中途崩溃/被看门狗杀掉时标记会
; 残留，若只看存在性，后面所有 GUI 用例就再也没人 park，可能把「光标压在新窗口上导致 GDI+
; 绘制死锁」放回来。改成看修改时间，残留标记最多让保护失效 2 分钟，之后自动恢复（一段光标
; 断言只跑几秒，120 秒对正常用例绰绰有余，不需要中途续期）。
FlagPath := A_Temp "\_zestcaps_park_pause.flag"

Park() {
    global FlagPath
    if FileExist(FlagPath) {
        try {
            if (DateDiff(A_Now, FileGetTime(FlagPath, "M"), "Seconds") < 120)
                return
        }
    }
    DllCall("SetCursorPos", "int", 0, "int", 0)
}

Persistent()
Park()
SetTimer(Park, 100)
SetTimer(() => ExitApp(0), -1200000)   ; safety net: self-exit after 20 minutes

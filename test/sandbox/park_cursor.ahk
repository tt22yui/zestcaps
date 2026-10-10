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

Park() {
    DllCall("SetCursorPos", "int", 0, "int", 0)
}

Persistent()
Park()
SetTimer(Park, 100)
SetTimer(() => ExitApp(0), -1200000)   ; safety net: self-exit after 20 minutes

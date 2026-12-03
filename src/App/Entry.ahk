; ==================================================================
; 后台清理进程分流（必须最先执行）
; 回收站清理由主进程以 `--recycle-clean` 拉起一个独立进程完成：Shell 枚举回收站是
; COM 逐项 RPC，项多时要几十秒，放主进程里必然卡住托盘/热键。这里一旦命中就只跑
; 清理、写完日志立刻退出，不加载托盘/热键/截屏等任何主流程。
;
; 本文件由 Main.ahk **第一个** #Include：AHK 会把所有 include 先合并解析，再从第一条
; 顶层语句开始执行，因此本文件顶层的分支先于任何功能模块的顶层初始化跑。
; 函数体定义在 src\RecycleBin\RecycleBin.ahk 与 src\DebugLog\GlobalError.ahk
; （解析期已可用；worker 不依赖 Config 的全局）
; ==================================================================
if (A_Args.Length >= 2 && A_Args[1] = "--recycle-clean") {
    ; ⚠ 必须先挂起全部热键，再进清理：`*$CapsLock::` 这类热键是**脚本解析期就注册**的，
    ;   与自动执行段的执行顺序无关。本分支在自动执行段里提前 ExitApp，被 #Include 的
    ;   模块顶层语句（例如 CapsLock.ahk 的 `global CapsDown := false`）从未执行过，
    ;   于是 worker 仍持有 CapsLock 热键：用户一按就进 HandleCapsLock() → 读未赋值的
    ;   CapsDown 等全局 → 弹「This global variable has not been assigned a value」模态框，
    ;   而这个模态框会把清理进程整个卡死（跑不完 → LastRun 不写回 → 下次启动继续补清）。
    ;   Suspend 只挂起热键，不影响 SetTimer / Run / COM，worker 照常干活。
    Suspend(true)
    ; worker 是无界面的后台进程，连托盘图标也不该出现：否则清理期间（本机 11 万项约 80 秒）
    ; 托盘会多出一个 zc-clean.exe，它的右键菜单带 AHK 默认的「Exit」—— 用户点一下就杀掉
    ; worker，LastRun 不写回，下次启动继续补清，正好回到这次要修的死循环。
    A_IconHidden := true
    ; worker 是无界面的后台进程：未捕获错误只写日志退出，绝不弹模态框
    OnError(RecycleWorkerFatal)
    ; 第三个参数 "manual" = 设置页「立即清理」触发：跳过「程序内开关是否开启」的判定，
    ; 保留天数等参数仍读 config.ini（保持「以已保存的配置为准」这一条不变）
    RecycleCleanWorkerEntry(A_Args[2], A_Args.Length >= 3 && A_Args[3] = "manual")
    ExitApp
}

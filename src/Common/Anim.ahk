; ==================================================================
; 通用补间（Tween）与缓动 —— 全应用公共单一来源
;   1) 缓动：AnimEase 按名字取曲线、AnimLerp 两数插值（纯函数，见 test\Common\test_unit_anim.ahk）
;   2) 补间：AnimTweenNew / AnimTweenRun / AnimTweenStep / AnimTweenStop，提供
;      「按帧推进 + 统一缓动 + 打断 / 落定回调」的骨架
;
; 为什么需要：进出编辑态的窗口形变、置顶重排滑动、工具栏「选区→编辑」过渡这三处，原本各写
;   一套 SetTimer 循环、各自抄一遍缓出曲线（`1-(1-f)**2` / `1-(1-t)**3`），连「推满帧后收尾」
;   都是三份；曲线一改就得满仓库找同一个表达式。收敛到这里后，站点只剩「一帧要画什么」。
;
; 计时模型：**按帧**（total 帧 × step 毫秒），不按 A_TickCount 算实际耗时。原因有二：
;   ① 进度只由帧序决定（t = 已推帧数 / total），与调度抖动无关，观感稳定；
;   ② 能被测试手工推帧（直接调站点 tick），去掉时序依赖 —— 见 test\Clipboard\test_clip_list_gui.ahk。
;   代价：系统繁忙时整段动画的墙钟时长被拉长（而不是跳帧）。浮窗形变 / 置顶重排改造前本就是
;   帧基，观感不变；工具栏过渡改造前按**实际耗时**（160ms），改成「按帧」后帧数按 ≈15.6ms/帧
;   折算对齐原时长（10 帧 ≈ 156ms）。
; ⚠️ step 一律写 15ms：实测 SetTimer 的真实最小间隔就是系统时钟节拍 ≈15.6ms（请求 1 / 5 / 10 / 15ms
;   实测都落在 ≈15.5ms），而 16ms 会跨到下一个节拍变成 ≈23.4ms、20 / 30ms 变成 ≈31ms —— 差 1ms 就让
;   整段动画慢一半，且「标称时长」与实际墙钟对不上（这条坑踩过一次，见 .trae\rules\lessons-learned.md）。
;
; 依赖：无（仅 AHK 内置 SetTimer）。可被任意模块 include（同一路径只编译一次）。
;   ⚠️ 与 Common\UiKit.ahk / Common\Theme.ahk 同一取舍：只共享「手法」，不共享业务状态 ——
;      补间对象（tw）由调用方持有并存进自己的状态里；本模块不建全局表、不认任何窗口。
; ==================================================================

; ------------------------------------------------------------------
; 缓动曲线
; ------------------------------------------------------------------

; 缓动派发：t ∈ [0,1] → 进度（同区间）。名字与曲线：
;   linear      t                   匀速
;   inQuad      t²                  缓入（起步慢、收尾快）
;   outQuad     1-(1-t)²            缓出（起步快、收尾软）——位移 / 尺寸类补间的默认选择
;   inOutQuad   0.5 前后分段         缓入缓出
;   inCubic     t³
;   outCubic    1-(1-t)³            「更重」的缓出（工具栏行展开用）
;   inOutCubic  0.5 前后分段
; 未知名字回退 outQuad（默认曲线）——不静默变成匀速：那只会让动画「怪怪的」却查不出原因。
; 端点精确（t≤0 → 0、t≥1 → 1）：补间起止必须严丝合缝，不能因浮点误差留半像素。
AnimEase(name, t) {
    if (t <= 0)
        return 0
    if (t >= 1)
        return 1
    switch name {
        case "linear":     return t
        case "inQuad":     return t * t
        case "outQuad":    return 1 - (1 - t) ** 2
        case "inOutQuad":  return (t < 0.5) ? 2 * t * t : 1 - (-2 * t + 2) ** 2 / 2
        case "inCubic":    return t ** 3
        case "outCubic":   return 1 - (1 - t) ** 3
        case "inOutCubic": return (t < 0.5) ? 4 * t ** 3 : 1 - (-2 * t + 2) ** 3 / 2
        default:           return 1 - (1 - t) ** 2
    }
}

; 线性插值：t=0 取 a、t=1 取 b。不做取整 —— 几何类补间由调用方按需 Round（像素落位取整规则
;   各站点不同，本模块不替它们决定）。
AnimLerp(a, b, t) {
    return a + (b - a) * t
}

; ------------------------------------------------------------------
; 补间
; ------------------------------------------------------------------

; 建一个补间对象（**不挂定时器**；便于单测手工推帧）。opts：
;   total  总帧数（≥1）：进度 t = 已推帧数 / total
;   step   每帧间隔（毫秒，≥1）
;   ease   缓动曲线名（见 AnimEase）
;   tick   每帧回调 Func(tw, t, e)：t 线性进度、e 缓动后进度（**含最后一帧**，此时 e=1）
;   done   结束回调 Func()：推满 total 帧后调用（不需要时传 0）
; 返回 tw：{total, step, ease, tick, done, frame, t, e, stopped, timer}
;   frame 是「已推帧数」——字段名不用 step，是因为 step 已被「帧间隔毫秒」占用（与各站点原字段同义）。
AnimTweenNew(opts) {
    return {total: Max(1, opts.total), step: Max(1, opts.step), ease: opts.ease
        , tick: opts.tick, done: opts.done
        , frame: 0, t: 0, e: 0, stopped: false, timer: 0}
}

; 挂上定时器开始跑（每 step 毫秒推一帧）。要手工推帧的测试不要调它。
AnimTweenRun(tw) {
    tw.timer := AnimTweenTimer.Bind(tw)
    SetTimer tw.timer, tw.step
}

; 定时器回调：与站点手工推帧（直接调站点 tick）共用 AnimTweenStep 这**一条**推进路径
AnimTweenTimer(tw) {
    AnimTweenStep(tw)
}

; 推一帧：帧序 +1 → 算 t / e → 回调 tick（画这一帧）；推满则撤表并回调 done。
;   传 0 / 已停止的对象是空操作（关窗后再被调到也不出错）。
;   ⚠️ tick 里若已自行收尾（窗口中途销毁等），靠 tw.stopped 拦住重复收尾。
AnimTweenStep(tw) {
    if !tw || tw.stopped
        return
    tw.frame += 1
    tw.t := tw.frame / tw.total
    tw.e := AnimEase(tw.ease, tw.t)
    ; ⚠️ 回调必须先取到局部变量再调：AHK v2 里 `tw.tick(...)` 这种「对象属性持函数」的写法会把
    ;   tw 当 this 隐式塞成第一个实参（实测报「Too many parameters passed to function」）。
    fn := tw.tick
    fn(tw, tw.t, tw.e)
    if tw.stopped
        return
    if (tw.frame >= tw.total) {
        AnimTweenStop(tw)
        if tw.done {
            fn := tw.done
            fn()
        }
    }
}

; 停表（幂等）：正常收尾 / 打断 / 关窗都走这里；停止后 Step 不再推进
AnimTweenStop(tw) {
    if !tw || tw.stopped
        return
    tw.stopped := true
    if tw.timer
        SetTimer tw.timer, 0
}

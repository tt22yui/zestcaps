; ==================================================================
; 单元测试：Common\Anim.ahk —— 缓动曲线与补间推进
; 覆盖：
;   AnimEase     端点精确 / 已知中间值 / 未知名字回退 outQuad / 单调不减且落在 [0,1]
;   AnimLerp     端点与反向中点
;   AnimTween*   按帧推进的 t / e 序列、推满自动收尾并回调 done、停表后不再推进
; 单跑：AutoHotkey64 test\Common\test_unit_anim.ahk
; 聚合：AutoHotkey64 test\run_all_tests.ahk
; 判定：失败数 > 0 时退出码非 0；详细结果见 junit_unit_anim.xml 与 stdout
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
#Include "..\..\src\Common\Anim.ahk"

; 本模块支持的全部曲线名（与 AnimEase 的 switch 一一对应）
AnimTestCurves() {
    return ["linear", "inQuad", "outQuad", "inOutQuad", "inCubic", "outCubic", "inOutCubic"]
}

class AnimUnitTest {
    test_缓动端点精确() {
        for name in AnimTestCurves() {
            Yunit.Assert(AnimEase(name, 0) = 0, name "：t=0 应精确回 0")
            Yunit.Assert(AnimEase(name, 1) = 1, name "：t=1 应精确回 1")
            Yunit.Assert(AnimEase(name, -0.5) = 0, name "：t<0 应夹到 0")
            Yunit.Assert(AnimEase(name, 1.5) = 1, name "：t>1 应夹到 1")
        }
    }

    test_缓动已知中间值() {
        Yunit.Assert(AnimEase("linear", 0.5) = 0.5, "linear 中点")
        Yunit.Assert(AnimEase("inQuad", 0.5) = 0.25, "inQuad 中点")
        Yunit.Assert(AnimEase("outQuad", 0.5) = 0.75, "outQuad 中点")
        Yunit.Assert(AnimEase("inOutQuad", 0.5) = 0.5, "inOutQuad 中点半程连续")
        Yunit.Assert(AnimEase("inCubic", 0.5) = 0.125, "inCubic 中点")
        Yunit.Assert(AnimEase("outCubic", 0.5) = 0.875, "outCubic 中点")
        Yunit.Assert(AnimEase("inOutCubic", 0.5) = 0.5, "inOutCubic 中点半程连续")
    }

    test_缓动未知名字回退缓出() {
        ; 回退是「有意的默认」而不是静默匀速：取值必须与 outQuad 完全一致
        Yunit.Assert(AnimEase("不存在的曲线", 0.5) = 0.75, "未知名字应回退 outQuad")
        Yunit.Assert(AnimEase("", 0.25) = AnimEase("outQuad", 0.25), "空名字也回退 outQuad")
    }

    test_缓动单调不减且落在区间内() {
        for name in AnimTestCurves() {
            prev := -1
            ok := true
            Loop 21 {                          ; t = 0, 0.05, …, 1
                v := AnimEase(name, (A_Index - 1) / 20)
                if (v < prev || v < 0 || v > 1)
                    ok := false
                prev := v
            }
            Yunit.Assert(ok, name "：应单调不减且始终落在 [0,1]")
        }
    }

    test_线性插值() {
        Yunit.Assert(AnimLerp(10, 20, 0) = 10, "t=0 取起点")
        Yunit.Assert(AnimLerp(10, 20, 1) = 20, "t=1 取终点")
        Yunit.Assert(AnimLerp(10, 20, 0.5) = 15, "中点")
        Yunit.Assert(AnimLerp(20, 10, 0.25) = 17.5, "反向插值")
    }

    test_补间按帧推进并收尾() {
        state := {done: 0}
        frames := []
        tw := AnimTweenNew({total: 4, step: 10, ease: "outQuad"
            , tick: (t, p, e) => frames.Push({t: p, e: e}), done: () => state.done += 1})
        Yunit.Assert(tw.frame = 0 && !tw.stopped, "新建后帧序应为 0 且未停表")
        Loop 4
            AnimTweenStep(tw)
        Yunit.Assert(frames.Length = 4, "应推满 4 帧（实际 " frames.Length "）")
        Yunit.Assert(frames[1].t = 0.25 && frames[4].t = 1, "线性进度应为 1/4 … 4/4")
        Yunit.Assert(frames[4].e = 1, "最后一帧的缓动进度应精确为 1")
        Yunit.Assert(frames[2].e = AnimEase("outQuad", 0.5), "中间帧缓动值应走 outQuad")
        Yunit.Assert(state.done = 1, "推满应回调 done 恰好一次")
        Yunit.Assert(tw.stopped, "推满后应自动停表")
        AnimTweenStep(tw)                      ; 停表后再推
        Yunit.Assert(frames.Length = 4 && state.done = 1, "停表后不应再推进")
    }

    test_补间可无收尾回调() {
        n := 0
        tw := AnimTweenNew({total: 2, step: 10, ease: "linear", tick: (*) => n += 1, done: 0})
        AnimTweenStep(tw), AnimTweenStep(tw)
        Yunit.Assert(n = 2, "done 传 0 时应照常推帧且不抛错")
        Yunit.Assert(tw.stopped, "仍应正常停表")
    }

    test_补间停表后再推是空操作() {
        n := 0
        tw := AnimTweenNew({total: 5, step: 10, ease: "linear", tick: (*) => n += 1, done: 0})
        AnimTweenStep(tw)
        AnimTweenStop(tw)
        AnimTweenStep(tw)
        Yunit.Assert(n = 1 && tw.frame = 1, "停表后不应再推进（实际推了 " n " 帧）")
        AnimTweenStop(tw)                      ; 幂等
        Yunit.Assert(tw.stopped, "重复停表不应出错")
        AnimTweenStep(0)                       ; 传 0 也应是空操作
    }
}

; ---- 运行入口（单跑或被 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_anim.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(AnimUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

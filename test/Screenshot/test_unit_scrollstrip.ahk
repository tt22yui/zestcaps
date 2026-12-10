; ==================================================================
; 单元测试：滚动截图右侧缩略进度条的几何 ScrollStripFit（纯函数）
; 覆盖：短图（宽约束生效，缩略图贴底）/ 长图（高约束生效，整图入条，上方内容可见）、
;       当前页蓝框与缩略图共用同一个 scale、几何不变量（多组参数）、
;       pos 递增时蓝框单调下移、极端长宽比（命中 1px 下界）、非法输入返回 0
; 说明：纯几何单测 —— 不建窗口、不建位图，因此无需看门狗；
;       include 链与 Main.ahk 完全一致（Config → DebugLog → Screenshot）：
;       ScrollStripFit 定义在 src\Screenshot\Scroll\ScrollUI.ahk，
;       而 Screenshot.ahk 第 29 行 #Include "Scroll\ScrollCapture.ahk"，
;       ScrollCapture.ahk 第 20 行 #Include "ScrollUI.ahk" —— 顺着这条链就能拿到，
;       故此处不额外 include，以免与正式加载顺序分叉。
;       单跑：AutoHotkey64 test\Screenshot\test_unit_scrollstrip.ahk
; ==================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#ErrorStdOut
#Warn All, StdOut

#Include "..\lib\Yunit\Yunit.ahk"
#Include "..\lib\Yunit\Stdout.ahk"
#Include "..\lib\Yunit\JUnit.ahk"
#Include "..\..\src\Config\Config.ahk"
DEBUG_LOG_ENABLED := false     ; 屏蔽日志写入，避免污染正式日志
#Include "..\..\src\DebugLog\DebugLog.ahk"
#Include "..\..\src\Screenshot\Screenshot.ahk"

; ------------------------------------------------------------------
; 测试辅助
; ------------------------------------------------------------------

; 浮点近似相等：scale 是浮点、top/bot 也可能带小数，不能用 = 直接比
ScrollStripNear(a, b, tol := 1e-9) {
    return Abs(a - b) <= tol
}

; 取几何对象；非法输入（返回 0）时给出可读断言而不是让后面报「对象无此属性」
ScrollStripGet(cvW, cvRows, cvPos, cvH, tw, th) {
    fit := ScrollStripFit(cvW, cvRows, cvPos, cvH, tw, th)
    Yunit.Assert(IsObject(fit)
        , Format("ScrollStripFit({1},{2},{3},{4},{5},{6}) 应返回几何对象，实际返回 0"
            , cvW, cvRows, cvPos, cvH, tw, th))
    return fit
}

; ------------------------------------------------------------------
; 测试用例
; ------------------------------------------------------------------
class ScrollStripUnitTest {
    ; 短图：宽约束生效 —— 缩略图铺满条宽，高度不足则贴底（y > 0），水平居中后 x == 0
    test_短图_宽约束贴底() {
        fit := ScrollStripGet(400, 300, 0, 300, 90, 900)
        if !IsObject(fit)
            return
        Yunit.Assert(ScrollStripNear(fit.scale, 90 / 400)
            , "短图 scale 应取宽约束 Min(tw/cvW, th/cvRows) = 90/400，实际 " fit.scale)
        Yunit.Assert(fit.w = 90, "短图缩略图应铺满条宽 90，实际 " fit.w)
        Yunit.Assert(ScrollStripNear(fit.h, 300 * fit.scale, 1)
            , "短图缩略图高度应约为 cvRows*scale ≈ 67.5，实际 " fit.h)
        Yunit.Assert(fit.h < 900, "短图缩略图高度应小于条高 900，实际 " fit.h)
        Yunit.Assert(fit.y = 900 - fit.h, "短图应底部对齐 y == th - h，实际 y=" fit.y " h=" fit.h)
        Yunit.Assert(fit.y > 0, "短图应贴底（y > 0），实际 " fit.y)
        Yunit.Assert(fit.x = 0, "宽约束生效时水平居中后 x 应为 0，实际 " fit.x)
        ; 首帧（pos=0）蓝框应贴在缩略图顶部，且不越出条底
        ; Round 半值远离零（67.5 → 68）⇒ y == 832、bot == 832 + 67.5 == 899.5，无夹取
        Yunit.Assert(ScrollStripNear(fit.top, fit.y, 0.01)
            , "首帧蓝框上边应等于缩略图顶部，实际 top=" fit.top " y=" fit.y)
        Yunit.Assert(ScrollStripNear(fit.bot, fit.y + 300 * fit.scale, 0.01)
            , "首帧蓝框下边应等于 y + cvH*scale，实际 " fit.bot)
        Yunit.Assert(fit.bot <= 900, "蓝框下边不应越出条底 900，实际 " fit.bot)
        ; 竖直方向必须用与缩略图同一个 scale（宽约束 0.225），不能用 th/cvRows(=3)：
        ; cvH=200 ⇒ 蓝框高恰好 200*0.225 == 45（无四舍五入噪声）
        fit2 := ScrollStripGet(400, 300, 0, 200, 90, 900)
        if IsObject(fit2) {
            Yunit.Assert(ScrollStripNear(fit2.bot - fit2.top, 45, 0.01)
                , "蓝框高应为 cvH*scale == 45（同一比例尺），实际 " fit2.bot - fit2.top)
            Yunit.Assert(ScrollStripNear(fit2.bot, fit2.y + 45, 0.01)
                , "蓝框下边应为 y + 45，实际 " fit2.bot)
        }
    }

    ; 长图：高约束生效 —— 整图缩进条内（h == th、y == 0），宽度不足故水平居中
    test_长图_高约束整图入条() {
        fit := ScrollStripGet(400, 5000, 4000, 500, 90, 900)
        if !IsObject(fit)
            return
        Yunit.Assert(ScrollStripNear(fit.scale, 900 / 5000, 1e-9)
            , "长图 scale 应取高约束 th/cvRows = 0.18，实际 " fit.scale)
        Yunit.Assert(fit.h = 900, "长图缩略图应占满条高 900，实际 " fit.h)
        Yunit.Assert(fit.y = 0, "长图缩略图应从条顶开始（整图上方向下铺），实际 " fit.y)
        Yunit.Assert(fit.w = 72, "长图缩略图宽度应为 Round(400*0.18) = 72，实际 " fit.w)
        Yunit.Assert(fit.x = 9, "长图缩略图应水平居中 x == (90-72)//2 == 9，实际 " fit.x)
        Yunit.Assert(ScrollStripNear(fit.top, 720, 0.01)
            , "pos=4000 时蓝框上边应约为 4000*0.18 = 720，实际 " fit.top)
        Yunit.Assert(ScrollStripNear(fit.bot, 810, 0.01)
            , "pos=4000 时蓝框下边应约为 (4000+500)*0.18 = 810，实际 " fit.bot)
    }

    ; 需求回归：「预览比较长时上方不显示」—— 长图首帧必须落在条顶，不能被裁掉
    test_长图首帧从条顶开始() {
        fit := ScrollStripGet(400, 5000, 0, 500, 90, 900)
        if !IsObject(fit)
            return
        Yunit.Assert(fit.y = 0, "长图整图入条，缩略图 y 应为 0，实际 " fit.y)
        Yunit.Assert(fit.top = 0, "长图首帧蓝框上边应为 0（上方内容可见），实际 " fit.top)
        Yunit.Assert(ScrollStripNear(fit.bot, 90, 0.01)
            , "长图首帧蓝框下边应约为 500*0.18 = 90，实际 " fit.bot)
    }

    ; 同一 scale：蓝框位置必须由缩略图同一个 scale 换算，否则对不上
    test_蓝框与缩略图同一比例尺() {
        cvW := 400, cvRows := 5000, cvH := 500, tw := 90, th := 900
        prevTop := -1
        for pos in [0, 1000, 2000, 4000, 4500] {
            fit := ScrollStripGet(cvW, cvRows, pos, cvH, tw, th)
            if !IsObject(fit)
                return
            Yunit.Assert(ScrollStripNear(fit.top, fit.y + pos * fit.scale, 0.01)
                , Format("pos={1} 时 top 应等于 y + pos*scale，实际 top={2} y={3} scale={4}"
                    , pos, fit.top, fit.y, fit.scale))
            Yunit.Assert(ScrollStripNear(fit.bot - fit.top, cvH * fit.scale, 0.5)
                , Format("pos={1} 时蓝框高度应约为 cvH*scale，实际 {2}", pos, fit.bot - fit.top))
            Yunit.Assert(fit.top >= prevTop, Format("pos={1} 时 top 应不小于上一档 {2}", pos, prevTop))
            prevTop := fit.top
        }
    }

    ; 几何不变量：多组参数下 w/h/x/top/bot 都必须落在合法区间
    test_几何不变量() {
        cases := [
            [400, 300, 0, 300, 90, 900],
            [400, 300, 299, 300, 90, 900],
            [400, 5000, 0, 500, 90, 900],
            [400, 5000, 4000, 500, 90, 900],
            [400, 5000, 5000, 500, 90, 900],
            [60, 5000, 4999, 120, 90, 120],
            [4000, 6, 3, 6, 90, 900],
            [1, 1, 0, 1, 90, 900],
            [1920, 1080, 540, 1080, 180, 600],
            [100, 101, 50, 33, 137, 971],
        ]
        for i, c in cases {
            cvW := c[1], cvRows := c[2], cvPos := c[3], cvH := c[4], tw := c[5], th := c[6]
            tag := Format("case#{1}({2},{3},{4},{5},{6},{7})", i, cvW, cvRows, cvPos, cvH, tw, th)
            fit := ScrollStripGet(cvW, cvRows, cvPos, cvH, tw, th)
            if !IsObject(fit)
                continue
            Yunit.Assert(fit.w >= 1 && fit.w <= tw, tag " w 应在 [1, tw]，实际 " fit.w)
            Yunit.Assert(fit.h >= 1 && fit.h <= th, tag " h 应在 [1, th]，实际 " fit.h)
            Yunit.Assert(fit.x >= 0 && fit.x <= tw - fit.w, tag " x 应在 [0, tw-w]，实际 " fit.x)
            Yunit.Assert(fit.y >= 0 && fit.y = th - fit.h, tag " y 应为 th-h 且非负，实际 " fit.y)
            Yunit.Assert(fit.top >= 0 && fit.top <= fit.bot, tag " 应有 0 <= top <= bot，实际 " fit.top "/" fit.bot)
            Yunit.Assert(fit.bot <= th, tag " bot 不应越出条底 th，实际 " fit.bot)
        }
    }

    ; 单调性：同一组参数下 pos 递增 → top/bot 都不减（用户往下滚，蓝框只能往下走）
    test_pos递增蓝框单调下移() {
        cvW := 400, cvRows := 5000, cvH := 500, tw := 90, th := 900
        prevTop := -1, prevBot := -1
        pos := 0
        while (pos <= 4500) {
            fit := ScrollStripGet(cvW, cvRows, pos, cvH, tw, th)
            if !IsObject(fit)
                return
            Yunit.Assert(fit.top >= prevTop
                , Format("pos={1} 时 top 不应回退：本次 {2}，上一档 {3}", pos, fit.top, prevTop))
            Yunit.Assert(fit.bot >= prevBot
                , Format("pos={1} 时 bot 不应回退：本次 {2}，上一档 {3}", pos, fit.bot, prevBot))
            prevTop := fit.top, prevBot := fit.bot
            pos += 500
        }
    }

    ; 极端比例：极窄长（60×5000 进 90×120）宽度命中 Max(1,·) 下界，绝不能是 0
    test_极端比例_极窄长() {
        fit := ScrollStripGet(60, 5000, 4999, 120, 90, 120)
        if !IsObject(fit)
            return
        Yunit.Assert(ScrollStripNear(fit.scale, 120 / 5000, 1e-9)
            , "极窄长 scale 应取高约束 120/5000 = 0.024，实际 " fit.scale)
        Yunit.Assert(fit.w = 1, "极窄长时宽度应被 Max(1,·) 兜成 1，实际 " fit.w)
        Yunit.Assert(fit.w != 0, "缩略图宽度不能为 0（GDI+ 会当非法参数）")
        Yunit.Assert(fit.h = 120, "极窄长时高度应占满条高 120，实际 " fit.h)
        Yunit.Assert(fit.y = 0, "极窄长时 y 应为 0，实际 " fit.y)
        Yunit.Assert(fit.x = (90 - 1) // 2, "极窄长时 x 应为 (90-1)//2 = 44，实际 " fit.x)
    }

    ; 极端比例：极扁宽（4000×6 进 90×900）高度命中 Max(1,·) 下界 == 1
    test_极端比例_极扁宽() {
        fit := ScrollStripGet(4000, 6, 3, 6, 90, 900)
        if !IsObject(fit)
            return
        Yunit.Assert(ScrollStripNear(fit.scale, 90 / 4000, 1e-9)
            , "极扁宽 scale 应取宽约束 90/4000 = 0.0225，实际 " fit.scale)
        Yunit.Assert(fit.h = 1, "极扁宽时高度应被 Max(1,·) 兜成 1，实际 " fit.h)
        Yunit.Assert(fit.h != 0, "缩略图高度不能为 0（GDI+ 会当非法参数）")
        Yunit.Assert(fit.w = 90, "极扁宽时宽度应铺满条宽 90，实际 " fit.w)
        Yunit.Assert(fit.y = 899, "极扁宽时 y == th - 1 == 899，实际 " fit.y)
        Yunit.Assert(fit.x = 0, "极扁宽时 x 应为 0，实际 " fit.x)
    }

    ; 非法输入：任一边长/尺寸 <= 0 一律返回 0，调用方据此跳过绘制
    test_非法输入返回0() {
        bad := [
            [0, 5000, 0, 500, 90, 900],      ; cvW = 0
            [400, 0, 0, 500, 90, 900],       ; cvRows = 0
            [400, 5000, 0, 500, 0, 900],     ; tw = 0
            [400, 5000, 0, 500, 90, 0],      ; th = 0
            [-5, 5000, 0, 500, 90, 900],     ; cvW < 0
            [400, -1, 0, 500, 90, 900],      ; cvRows < 0
            [400, 5000, 0, 500, -90, 900],   ; tw < 0
            [400, 5000, 0, 500, 90, -900],   ; th < 0
            [-1, -1, -1, -1, -1, -1],        ; 全负
        ]
        for i, b in bad {
            fit := ScrollStripFit(b[1], b[2], b[3], b[4], b[5], b[6])
            Yunit.Assert(!IsObject(fit) && fit = 0
                , Format("case#{1} 非法输入应返回 0，实际 {2}"
                    , i, IsObject(fit) ? "几何对象" : fit))
        }
    }

    ; pos 越界（理论不可达，但契约要求夹在 [0, th]）：负值贴顶、超出贴底
    test_pos越界夹在条内() {
        fitLo := ScrollStripGet(400, 5000, -100, 500, 90, 900)
        if !IsObject(fitLo)
            return
        Yunit.Assert(fitLo.top = 0, "pos 为负时 top 应夹到 0，实际 " fitLo.top)
        Yunit.Assert(fitLo.bot >= fitLo.top, "pos 为负时 bot 不应小于 top，实际 " fitLo.bot)
        fitHi := ScrollStripGet(400, 5000, 999999, 500, 90, 900)
        if !IsObject(fitHi)
            return
        Yunit.Assert(fitHi.top <= 900, "pos 极大时 top 应夹到 th 以内，实际 " fitHi.top)
        Yunit.Assert(fitHi.bot <= 900, "pos 极大时 bot 应夹到 th 以内，实际 " fitHi.bot)
    }

    ; 单行画布 / 恰好等于条高的画布：边界值不该出 0 尺寸
    test_边界尺寸画布() {
        fit1 := ScrollStripGet(400, 1, 0, 1, 90, 900)
        if IsObject(fit1) {
            Yunit.Assert(fit1.h = 1 && fit1.w >= 1, "cvRows=1 时缩略图至少 1×1，实际 " fit1.w "×" fit1.h)
            Yunit.Assert(fit1.y = 899, "cvRows=1 时应贴底 y == 899，实际 " fit1.y)
        }
        fit2 := ScrollStripGet(90, 900, 0, 900, 90, 900)
        if IsObject(fit2) {
            Yunit.Assert(fit2.w = 90 && fit2.h = 900, "恰好等尺寸时应 1:1 铺满，实际 " fit2.w "×" fit2.h)
            Yunit.Assert(fit2.x = 0 && fit2.y = 0, "恰好等尺寸时不应偏移，实际 " fit2.x "," fit2.y)
            Yunit.Assert(fit2.top = 0 && fit2.bot = 900, "恰好等尺寸时蓝框应覆盖整条，实际 " fit2.top "~" fit2.bot)
        }
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_scrollstrip.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(ScrollStripUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

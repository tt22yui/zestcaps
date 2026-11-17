; ==================================================================
; 单元测试：滚动截图拼接引擎 ScrollCanvas（哈希投票定位 + 只追加画布）
; 覆盖：首帧、纯垂直位移（两帧/三帧）、固定底栏剔除（含超过帧高 1/3 的高底栏）、
;       静止帧不重复拼接、往回滚不追加、内容完全对不上时返回 lost
; 说明：用合成位图（内容由 (x,y) 决定，纹理丰富）验证，不创建任何窗口（无需看门狗）；
;       include 链与 Main.ahk 一致（Config → DebugLog → Screenshot）。单跑：
;       AutoHotkey64 test\Screenshot\test_unit_scroll.ahk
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
; 测试辅助（合成位图工具）
; ------------------------------------------------------------------

; 生成虚拟长页面：每像素颜色由 (x, y) 决定
ScrollTestPage(pageW, pageH, seed := 0) {
    p := Gdip_CreateBitmap(pageW, pageH)
    stride := 0, scan0 := 0, bd := 0
    Gdip_LockBits(p, 0, 0, pageW, pageH, &stride, &scan0, &bd, 3, 0x26200A)
    py := 0
    while (py < pageH) {
        px := 0
        while (px < pageW) {
            ; 每行先混一个「行种子」：否则三通道都是 py 的线性函数，
            ; 行间位移为 256 时会整行重复（页面自带 256 行周期），投票会出现等强候选 ——
            ; 那是测试数据的问题，不是引擎的问题（引擎会正确地拒绝猜测）
            hs := ((py * 2654435761) & 0xFFFFFFFF) >> 15
            cr := (px * 7 + (hs >> 9) + seed) & 0xFF
            cg := (px * 3 + (hs >> 5) + 17 + seed * 3) & 0xFF
            cb := (px + (hs >> 1) + 31 + seed * 7) & 0xFF
            Gdip_SetLockBitPixel(0xFF000000 | (cr << 16) | (cg << 8) | cb, scan0, px, py, stride)
            px++
        }
        py++
    }
    Gdip_UnlockBits(p, &bd)
    return p
}

; 从虚拟页面裁一帧：内容 page[pageY .. pageY + frameH - footH)，底部补固定底栏
ScrollTestFrame(page, pageW, pageY, frameH, footH) {
    contentH := frameH - footH
    p := Gdip_CreateBitmap(pageW, frameH)
    g := Gdip_GraphicsFromImage(p)
    Gdip_SetCompositingMode(g, 1)
    Gdip_SetInterpolationMode(g, 5)
    Gdip_DrawImage(g, page, 0, 0, pageW, contentH, 0, pageY, pageW, contentH)
    if (footH > 0) {
        br := Gdip_BrushCreateSolid(0xFF3A3A3A)
        Gdip_FillRectangle(g, br, 0, contentH, pageW, footH)
        Gdip_DeleteBrush(br)
    }
    Gdip_DeleteGraphics(g)
    return p
}

; 期望结果：page[0 .. contentRows) + 固定底栏
ScrollTestExpected(page, pageW, contentRows, footH) {
    p := Gdip_CreateBitmap(pageW, contentRows + footH)
    g := Gdip_GraphicsFromImage(p)
    Gdip_SetCompositingMode(g, 1)
    Gdip_SetInterpolationMode(g, 5)
    Gdip_DrawImage(g, page, 0, 0, pageW, contentRows, 0, 0, pageW, contentRows)
    if (footH > 0) {
        br := Gdip_BrushCreateSolid(0xFF3A3A3A)
        Gdip_FillRectangle(g, br, 0, contentRows, pageW, footH)
        Gdip_DeleteBrush(br)
    }
    Gdip_DeleteGraphics(g)
    return p
}

ScrollTestDispose(bitmaps) {
    for bmp in bitmaps
        if bmp
            Gdip_DisposeImage(bmp)
}

; 把一帧推进引擎，返回引擎状态字符串（"first"/"same"/"ok"/"lost"/"full"）
ScrollTestPush(cv, pBmp) {
    w := Gdip_GetImageWidth(pBmp), h := Gdip_GetImageHeight(pBmp)
    stride := 0, bits := 0, bd := 0
    if Gdip_LockBits(pBmp, 0, 0, w, h, &stride, &bits, &bd, 1, 0x26200A)
        return "lockfail"
    st := cv.Push(bits, stride)
    Gdip_UnlockBits(pBmp, &bd)
    return st
}

; 收尾：传入最后一帧，让引擎把「被扣下的固定底栏」补到末尾
ScrollTestFinish(cv, pBmp) {
    w := Gdip_GetImageWidth(pBmp), h := Gdip_GetImageHeight(pBmp)
    stride := 0, bits := 0, bd := 0
    if Gdip_LockBits(pBmp, 0, 0, w, h, &stride, &bits, &bd, 1, 0x26200A)
        return cv.Finish()
    r := cv.Finish(bits, stride)
    Gdip_UnlockBits(pBmp, &bd)
    return r
}

; 两张位图逐行字节相同（尺寸 + 内容）
ScrollTestSame(a, b) {
    if !a || !b
        return false
    wa := Gdip_GetImageWidth(a), ha := Gdip_GetImageHeight(a)
    wb := Gdip_GetImageWidth(b), hb := Gdip_GetImageHeight(b)
    if (wa != wb || ha != hb)
        return false
    sa := 0, pa := 0, bda := 0, sb := 0, pb := 0, bdb := 0
    if Gdip_LockBits(a, 0, 0, wa, ha, &sa, &pa, &bda, 1, 0x26200A)
        return false
    if Gdip_LockBits(b, 0, 0, wb, hb, &sb, &pb, &bdb, 1, 0x26200A) {
        Gdip_UnlockBits(a, &bda)
        return false
    }
    same := true
    y := 0
    while (y < ha) {
        if !ScrollBytesEqual(pa + y * sa, pb + y * sb, wa * 4) {
            same := false
            break
        }
        y++
    }
    Gdip_UnlockBits(a, &bda)
    Gdip_UnlockBits(b, &bdb)
    return same
}

; ------------------------------------------------------------------
; 测试用例
; ------------------------------------------------------------------
class ScrollUnitTest {
    test_首帧() {
        page := ScrollTestPage(80, 200)
        fA := ScrollTestFrame(page, 80, 0, 100, 0)
        cv := ScrollCanvas(80, 100)
        st := ScrollTestPush(cv, fA)
        Yunit.Assert(st = "first", "首帧状态应为 first，实际 " st)
        Yunit.Assert(cv.rows = 100, "首帧后画布高度应为帧高，实际 " cv.rows)
        r := cv.Finish()
        Yunit.Assert(ScrollTestSame(r, fA), "首帧收尾应得到与原帧一致的长图")
        ScrollTestDispose([page, fA, r])
    }

    test_两帧位移() {
        page := ScrollTestPage(80, 400)
        fA := ScrollTestFrame(page, 80, 0, 150, 0)
        fB := ScrollTestFrame(page, 80, 60, 150, 0)
        expected := ScrollTestExpected(page, 80, 210, 0)
        cv := ScrollCanvas(80, 150)
        ScrollTestPush(cv, fA)
        st := ScrollTestPush(cv, fB)
        Yunit.Assert(st = "ok", "第二帧状态应为 ok，实际 " st)
        r := cv.Finish()
        Yunit.Assert(cv.rows = 210, "两帧后高度应为 150+60=210，实际 " cv.rows)
        Yunit.Assert(ScrollTestSame(r, expected), "两帧应按垂直位移拼成长图")
        ScrollTestDispose([page, fA, fB, expected, r])
    }

    test_三帧位移() {
        page := ScrollTestPage(80, 600)
        fA := ScrollTestFrame(page, 80, 0, 150, 0)
        fB := ScrollTestFrame(page, 80, 60, 150, 0)
        fC := ScrollTestFrame(page, 80, 120, 150, 0)
        expected := ScrollTestExpected(page, 80, 270, 0)
        cv := ScrollCanvas(80, 150)
        ScrollTestPush(cv, fA)
        ScrollTestPush(cv, fB)
        st := ScrollTestPush(cv, fC)
        Yunit.Assert(st = "ok", "第三帧状态应为 ok，实际 " st)
        r := cv.Finish()
        Yunit.Assert(ScrollTestSame(r, expected), "三帧应按累积位移拼成长图")
        ScrollTestDispose([page, fA, fB, fC, expected, r])
    }

    test_固定底栏剔除() {
        page := ScrollTestPage(80, 600)
        footH := 80
        fA := ScrollTestFrame(page, 80, 0, 300, footH)
        fB := ScrollTestFrame(page, 80, 100, 300, footH)
        ; 内容行 = (300-80) + 100 = 320，底栏只在最末尾出现一次
        expected := ScrollTestExpected(page, 80, 320, footH)
        cv := ScrollCanvas(80, 300)
        ScrollTestPush(cv, fA)
        st := ScrollTestPush(cv, fB)
        Yunit.Assert(st = "ok", "固定底栏帧状态应为 ok，实际 " st)
        r := ScrollTestFinish(cv, fB)
        Yunit.Assert(ScrollTestSame(r, expected), "固定底栏应被剔除，只在长图末尾出现一次")
        ScrollTestDispose([page, fA, fB, expected, r])
    }

    test_高底栏仍可剔除() {
        ; 底栏 150px = 帧高 400 的 37.5%：旧实现按「帧高/3」封顶会漏检
        page := ScrollTestPage(80, 800)
        footH := 150
        fA := ScrollTestFrame(page, 80, 0, 400, footH)
        fB := ScrollTestFrame(page, 80, 50, 400, footH)
        expected := ScrollTestExpected(page, 80, 300, footH)   ; (400-150)+50 = 300
        cv := ScrollCanvas(80, 400)
        ScrollTestPush(cv, fA)
        st := ScrollTestPush(cv, fB)
        Yunit.Assert(st = "ok", "高底栏帧状态应为 ok，实际 " st)
        r := ScrollTestFinish(cv, fB)
        Yunit.Assert(ScrollTestSame(r, expected), "底栏超过帧高 1/3 时仍应剔除并正确拼接")
        ScrollTestDispose([page, fA, fB, expected, r])
    }

    test_静止帧不重复拼接() {
        page := ScrollTestPage(80, 400)
        f := ScrollTestFrame(page, 80, 0, 150, 0)
        cv := ScrollCanvas(80, 150)
        ScrollTestPush(cv, f)
        st := ScrollTestPush(cv, f)
        Yunit.Assert(st = "same", "同一帧再推应返回 same，实际 " st)
        Yunit.Assert(cv.rows = 150, "静止帧不应改变画布高度，实际 " cv.rows)
        ScrollTestDispose([page, f])
    }

    test_往回滚不追加() {
        page := ScrollTestPage(80, 500)
        fA := ScrollTestFrame(page, 80, 0, 150, 0)
        fB := ScrollTestFrame(page, 80, 60, 150, 0)
        cv := ScrollCanvas(80, 150)
        ScrollTestPush(cv, fA)
        ScrollTestPush(cv, fB)
        st := ScrollTestPush(cv, fA)      ; 用户往回滚到顶
        Yunit.Assert(st = "ok", "往回滚仍应能定位，实际 " st)
        Yunit.Assert(cv.rows = 210, "往回滚不应再追加内容，实际高度 " cv.rows)
        Yunit.Assert(cv.pos = 0, "往回滚后帧顶应回到第 0 行，实际 " cv.pos)
        ScrollTestDispose([page, fA, fB])
    }

    test_对不上返回lost() {
        p1 := ScrollTestPage(80, 300)
        p2 := ScrollTestPage(80, 300, 99)   ; 另一种内容（不同 seed）
        fA := ScrollTestFrame(p1, 80, 0, 150, 0)
        fB := ScrollTestFrame(p2, 80, 0, 150, 0)   ; 内容完全无关的另一页
        cv := ScrollCanvas(80, 150)
        ScrollTestPush(cv, fA)
        st := ScrollTestPush(cv, fB)
        Yunit.Assert(st = "lost", "内容对不上时应返回 lost，实际 " st)
        Yunit.Assert(cv.rows = 150, "定位失败不应往画布追加，实际 " cv.rows)
        ScrollTestDispose([p1, p2, fA, fB])
    }
}

; ---- 运行入口（单跑或由 run_all_tests.ahk 调用）----
YunitJUnit.OutputFile := A_ScriptDir "\junit_unit_scroll.xml"
tester := Yunit.Use(YunitStdOut, YunitJUnit)
tester.Test(ScrollUnitTest)
YunitJUnit.Last.WriteXml()   ; ExitApp 不触发 __Delete，需显式落盘 XML
ExitApp YunitJUnit.Last.tests.fail ? 1 : 0

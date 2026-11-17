; ==================================================================
; 滚动截图拼接引擎：只追加的画布 + 每行每竖条的哈希 + 投票定位
;
; 为什么换掉原算法（ShareX 式「在结果底部逐行 memcmp 找最长重叠」）：
;   1) 每帧都要把整张结果位图重建一遍（Gdip_CreateBitmap + DrawImage 全图），
;      长图越长越慢，滚到后面明显掉帧；
;   2) 「最长连续重叠」对页面里的固定头/底栏、懒加载占位、动画很敏感 —— 一旦匹配偏了
;      就整张错位，而且没有任何「我拿不准」的表达，用户只能事后发现图坏了。
;
; 现在的做法（移植 sniplite 的 scroll.c，MIT）：
;   - 画布只追加：新内容只会长在末尾，固定表头自然只出现一次；
;   - 每一行按 STRIPS 条竖带各算一个哈希（左右边距剔掉：滚动条自己会动）；
;   - 定位靠投票：帧里「上一帧没有、画布上又稀有」的行，为「它该落在画布第几行」投票，
;     票数最高且领先次高两倍才采纳；背景行到处都是、固定头尾两帧一样，都不投票；
;   - 拿不准就返回 lost，由界面提示「往回滚一点」，而不是硬拼一张错图；
;   - 底部固定栏：整帧其余部分都上移、只有末尾几行没动时，先把它们扣下，收尾时再补。
;
; 与 sniplite 的差异（AHK 侧的成本取舍）：
;   - 只让「画布窗口内唯一」的行投票（出现 2 次以上直接不投），省掉每行 2~3 行的槽位记录；
;   - tick 由 30ms 放宽到 100ms（哈希 + 投票在 AHK 里约 10~20ms，见 README 里的实测）。
; ==================================================================

class ScrollCanvas {
    ; 竖带数：8 条与 sniplite 一致。少了容易被局部动态内容（广告/计时器）带偏，
    ; 多了哈希调用次数线性增加（每行每条一次 RtlComputeCrc32）。
    static STRIPS := 8

    w := 0, h := 0              ; 选区宽、帧高
    rows := 0                   ; 已拼接行数
    pos := 0                    ; 上一帧顶部在画布上的行号
    first := true
    lost := false               ; 上一帧无法定位（界面提示往回滚）
    full := false               ; 到达行数/内存上限
    x0 := 0, sw := 0            ; 竖带起点与带宽
    strips := 0                 ; 实际竖带数（窄选区时自动减少，保证每条 ≥40px）
    maxRows := 0, capRows := 0
    buf := 0                    ; 画布像素（BGRA），按需翻倍扩容
    chash := 0, fhash := 0, phash := 0
    vote := 0

    __New(w, h) {
        this.w := w, this.h := h
        ; 左右各剔掉 1/16（滚动条、边缘阴影），剩余宽度均分给竖带。
        ; 每条至少约 40px：窄选区若硬分 8 条，单条只有几像素，哈希重复率极高，
        ; 投票会几乎全被判成「重复行不投票」，定位直接失效。
        this.x0 := Max(1, w // 16)
        strips := Max(2, Min(ScrollCanvas.STRIPS, w // 40))
        this.strips := strips
        this.sw := Max(1, (w - 2 * this.x0) // strips)
        ; 上限与 sniplite 同量级（约 4000 万像素），再按宽度换算成行数
        this.maxRows := Max(2 * h, Min(32000, 40000000 // Max(w, 1)))
        this.capRows := Min(this.maxRows, Max(4 * h, 512))
        this.buf := Buffer(this.capRows * w * 4, 0)
        this.chash := Buffer(this.maxRows * strips * 4, 0)
        this.fhash := Buffer(h * strips * 4, 0)
        this.phash := Buffer(h * strips * 4, 0)
        this.vote := Buffer((2 * h + 1) * 4, 0)
    }

    ; ------------------------------------------------------------------
    ; 推进一帧。pBits/stride：当前帧的 32bpp BGRA 像素（来自 Gdip_LockBits）
    ; 返回："first" 首帧 | "same" 画面没变 | "ok" 已拼入 | "lost" 定位失败 | "full" 已满
    ; ------------------------------------------------------------------
    Push(pBits, stride) {
        strips := this.strips
        this.HashFrame(pBits, stride)
        if this.first {
            this.first := false
            this.Append(pBits, stride, 0, this.h)
            this.SwapHash()
            return "first"
        }
        ; 整帧逐字节相同 = 用户没滚（或页面在动但内容一样）：比逐条比较快，也直接对应用户操作
        if ScrollBytesEqual(this.fhash, this.phash, this.h * strips * 4)
            return "same"

        at := 0
        ok := this.Place(&at)
        this.lost := !ok
        if (ok && at != this.pos) {
            ; 底部固定行：整帧其余部分都上移了，只有末尾这几行没动 → 别当新内容拼进去
            foot := this.FootRows()
            keep := this.pos + this.h - foot
            if (foot && this.rows > keep && this.rows <= this.pos + this.h && keep > 0)
                this.rows := keep          ; 之前把它们当内容拼进去了，退回来
            this.pos := at
            if (at + this.h - foot > this.rows && this.rows - at >= 0)
                this.Append(pBits, stride, this.rows - at, at + this.h - foot - this.rows)
        }
        this.SwapHash()
        if this.full
            return "full"
        return ok ? "ok" : "lost"
    }

    ; ------------------------------------------------------------------
    ; 收尾：把最后一帧里还没并进画布的行补上（被扣下的固定底栏在这里补）
    ; 返回拼好的位图（调用方接管）；pBits/stride 传最后一帧，传 0 表示不补尾
    ; ------------------------------------------------------------------
    Finish(pBits := 0, stride := 0) {
        if (pBits && !this.lost) {
            rest := this.rows - this.pos
            if (rest >= 0 && rest < this.h)
                this.Append(pBits, stride, rest, this.h - rest)
        }
        if (this.rows < 1)
            return 0
        pBmp := Gdip_CreateBitmap(this.w, this.rows)
        if !pBmp
            return 0
        s := 0, p := 0, bd := 0
        if Gdip_LockBits(pBmp, 0, 0, this.w, this.rows, &s, &p, &bd, 3, 0x26200A) {
            Gdip_DisposeImage(pBmp)
            return 0
        }
        rowBytes := this.w * 4
        if (s = rowBytes) {
            DllCall("RtlMoveMemory", "Ptr", p, "Ptr", this.buf.Ptr, "UPtr", this.rows * rowBytes)
        } else {
            y := 0
            while (y < this.rows) {
                DllCall("RtlMoveMemory", "Ptr", p + y * s, "Ptr", this.buf.Ptr + y * rowBytes, "UPtr", rowBytes)
                y++
            }
        }
        Gdip_UnlockBits(pBmp, &bd)
        return pBmp
    }

    ; ------------------------------------------------------------------
    ; 内部：整帧哈希（每行 STRIPS 条竖带各一个 CRC32）
    ; ------------------------------------------------------------------
    HashFrame(pBits, stride) {
        strips := this.strips, sw := this.sw, x0 := this.x0
        y := 0
        while (y < this.h) {
            base := pBits + y * stride + x0 * 4
            s := 0
            while (s < strips) {
                v := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Ptr", base + s * sw * 4, "UInt", sw * 4, "UInt")
                NumPut("UInt", v, this.fhash, (y * strips + s) * 4)
                s++
            }
            y++
        }
    }

    ; ------------------------------------------------------------------
    ; 内部：投票定位这一帧的顶部应落在画布第几行
    ; ------------------------------------------------------------------
    Place(&at) {
        strips := this.strips, h := this.h
        base := this.pos - h
        nbin := 2 * h + 1
        DllCall("RtlZeroMemory", "Ptr", this.vote, "UPtr", nbin * 4)
        lo := Max(this.pos - h, 0)
        hi := Min(this.pos + 2 * h, this.rows)
        s := 0
        while (s < strips) {
            ; 该竖带上「画布行 → 行号」的表；出现两次以上的哈希记为 -1（背景/重复行不投票）
            t := Map()
            r := lo
            while (r < hi) {
                key := NumGet(this.chash, (r * strips + s) * 4, "UInt")
                if t.Has(key)
                    t[key] := -1
                else
                    t[key] := r
                r++
            }
            y := 0
            while (y < h) {
                key := NumGet(this.fhash, (y * strips + s) * 4, "UInt")
                prev := NumGet(this.phash, (y * strips + s) * 4, "UInt")
                if (key != prev) {                 ; 与上一帧相同 = 没动，不说明页面滚了多远
                    row := t.Has(key) ? t[key] : -1
                    if (row >= 0) {
                        bin := row - y - base
                        if (bin >= 0 && bin < nbin)
                            NumPut("Int", NumGet(this.vote, bin * 4, "Int") + 1, this.vote, bin * 4)
                    }
                }
                y++
            }
            s++
        }
        ; 最高票与次高票
        most := 0, bestI := -1, next := 0
        i := 0
        while (i < nbin) {
            v := NumGet(this.vote, i * 4, "Int")
            if (v > most)
                most := v, bestI := i
            i++
        }
        i := 0
        while (i < nbin) {
            if (i != bestI) {
                v := NumGet(this.vote, i * 4, "Int")
                if (v > next)
                    next := v
            }
            i++
        }
        ; 门槛：票数够多，且明显领先（避免两张候选各占一半时瞎选）
        need := Max(16, h // 8)
        if (most >= need && most >= 2 * next) {
            at := base + bestI
            return true
        }
        ; 定位不了：如果这一帧和画布在上一位置看起来一致（页面没动、只是局部在变），就当原地
        same := 0, all := 0
        y := Max(0, -this.pos)
        while (y < h && this.pos + y < this.rows) {
            s2 := 0
            while (s2 < strips) {
                if (NumGet(this.fhash, (y * strips + s2) * 4, "UInt") = NumGet(this.chash, ((this.pos + y) * strips + s2) * 4, "UInt"))
                    same++
                s2++
            }
            all += strips
            y++
        }
        at := this.pos
        return all && same * 4 >= all
    }

    ; 内部：末尾有多少行与上一帧完全一致（固定底栏高度），上限为帧高一半
    FootRows() {
        strips := this.strips, h := this.h
        foot := 0
        while (foot < h // 2) {
            y := h - 1 - foot
            s := 0
            while (s < strips) {
                if (NumGet(this.fhash, (y * strips + s) * 4, "UInt") != NumGet(this.phash, (y * strips + s) * 4, "UInt"))
                    return foot
                s++
            }
            foot++
        }
        return foot
    }

    ; 内部：把帧的 y 起 n 行追加到画布末尾
    Append(pBits, stride, y, n) {
        n := Min(n, this.maxRows - this.rows)
        if (n <= 0) {
            this.full := true
            return
        }
        this.EnsureCap(this.rows + n)
        strips := this.strips
        rowBytes := this.w * 4
        DllCall("RtlMoveMemory", "Ptr", this.buf.Ptr + this.rows * rowBytes
            , "Ptr", pBits + y * stride, "UPtr", n * rowBytes)
        DllCall("RtlMoveMemory", "Ptr", this.chash.Ptr + this.rows * strips * 4
            , "Ptr", this.fhash.Ptr + y * strips * 4, "UPtr", n * strips * 4)
        this.rows += n
        if (this.rows >= this.maxRows)
            this.full := true
    }

    ; 内部：画布按需翻倍扩容（总拷贝量约为最终大小的两倍，可接受）
    EnsureCap(need) {
        if (need <= this.capRows)
            return
        cap := Min(this.maxRows, Max(this.capRows * 2, need))
        rowBytes := this.w * 4
        newBuf := Buffer(cap * rowBytes, 0)
        DllCall("RtlMoveMemory", "Ptr", newBuf.Ptr, "Ptr", this.buf.Ptr, "UPtr", this.rows * rowBytes)
        this.buf := newBuf
        this.capRows := cap
    }

    ; 内部：交换本帧/上帧哈希（避免每次都拷贝）
    SwapHash() {
        tmp := this.fhash
        this.fhash := this.phash
        this.phash := tmp
    }
}

## 密な長方形の割当問題。小さい側の全要素を異なる相手に対応させる。
when not declared HungarianModule:
    const HungarianModule* = true
    import std/algorithm
    when defined(cpp):
        import ../math/int128

    type HungarianResult*[T] = object
        cost*: T
        rowToCol*, colToRow*: seq[int] # 0始まり。割り当てのない要素は -1。

    {.push overflowChecks: on.}
    proc hungarian*[Row](cost: openArray[Row], minimize = true): auto =
        when Row is array:
            static: doAssert low(Row) == 0, "column indices must start at zero"
        type Element = typeof(cost[0][0])
        when Element is SomeFloat:
            type Total = float64
            type Wide = float64
            template widen(x: untyped): Wide = float64(x)
        elif Element is SomeSignedInt:
            type Total = int64
            when defined(cpp):
                type Wide = Int128
                template widen(x: untyped): Wide = initInt128(x)
            else:
                type Wide = int64
                template widen(x: untyped): Wide = int64(x)
        else:
            {.error: "expected signed integer or floating-point costs".}

        let rows = cost.len
        let cols = if rows == 0: 0 else: cost[0].len
        for row in cost:
            if row.len != cols: raise newException(ValueError, "ragged cost matrix")
            when Element is SomeFloat:
                for x in row:
                    if not (abs(float64(x)) < Inf):
                        raise newException(ValueError, "cost must be finite")
        var answer = HungarianResult[Total](rowToCol: newSeq[int](rows), colToRow: newSeq[int](cols))
        answer.rowToCol.fill(-1)
        answer.colToRow.fill(-1)
        let n = min(rows, cols)
        let m = max(rows, cols)
        if n == 0: return answer

        # 縦長の行列は参照する添字だけ交換する。0列は増加路の始点。
        template value(i, j: int): Wide =
            (if rows <= cols: widen(cost[i-1][j-1]) else: widen(cost[j-1][i-1]))
        var u = newSeq[Wide](n+1)
        var v = newSeq[Wide](m+1)
        var slack = newSeq[Wide](m+1)
        var matched = newSeq[int](m+1)
        var previous = newSeq[int](m+1)
        var used = newSeq[bool](m+1)
        for start in 1..n:
            matched[0] = start
            used.fill(false)
            var col = 0
            while matched[col] != 0:
                used[col] = true
                let row = matched[col]
                var next = 0
                for j in 1..m:
                    if used[j]: continue
                    let weight = value(row, j)
                    let reduced = (if minimize: weight else: -weight) - u[row] - v[j]
                    # 最初の行で全列を初期化し、無限大の番兵を使わない。
                    if col == 0 or reduced < slack[j]:
                        slack[j] = reduced
                        previous[j] = col
                    if next == 0 or slack[j] < slack[next]: next = j
                let delta = slack[next]
                when Element is SomeFloat:
                    if not (abs(delta) < Inf):
                        raise newException(ValueError, "non-finite assignment potential")
                for j in 0..m:
                    if used[j]:
                        u[matched[j]] += delta
                        if j != 0: v[j] -= delta
                    else:
                        slack[j] -= delta
                col = next
            # 空き列から始点まで交互路をたどり、対応を1組増やす。
            while col != 0:
                let prev = previous[col]
                matched[col] = matched[prev]
                col = prev

        var total = widen(0)
        for j in 1..m:
            let i = matched[j]
            if i == 0: continue
            let (r, c) = if rows <= cols: (i-1, j-1) else: (j-1, i-1)
            answer.rowToCol[r] = c
            answer.colToRow[c] = r
            total += value(i, j)
        when Element is SomeFloat:
            if not (abs(total) < Inf): raise newException(ValueError, "non-finite total cost")
        when Element is SomeSignedInt and defined(cpp):
            if total < widen(int64.low) or widen(int64.high) < total:
                raise newException(ValueError, "total cost exceeds int64")
            answer.cost = toInt[int64](total)
        else:
            answer.cost = total
        answer
    {.pop.}

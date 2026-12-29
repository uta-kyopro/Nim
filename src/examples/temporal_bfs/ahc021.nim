# AHC021: 小さい球から順に確定し、未確定の球同士の交換を既存の操作列に挿入する。
import std/strutils
import ../../lib/search/temporal_bfs

const
    N = 30
    Cells = N * (N+1) div 2

type
    Action* = tuple[u, v: int]
    Edit = tuple[at: int, action: Action]
    Solver* = object
        initial, pos: array[Cells, int]
        coord: array[Cells, tuple[y, x: int]]
        fixed: array[Cells, bool]
        adj: array[Cells, seq[int]]
        plan*: seq[Action]
        buffer: seq[Action]
        timeline: Timeline[int]
        search: TemporalSearch[int, Edit, int, TemporalMode.zeroOneBfs]
        edits: seq[Edit]

proc index(y, x: int): int = y * (y+1) div 2 + x

proc prepare*(s: var Solver, values: openArray[string]) =
    s.plan.setLen(0)
    for y in 0..<N:
        for x in 0..y:
            let u = index(y, x)
            s.fixed[u] = false
            s.adj[u].setLen(0)
            s.coord[u] = (y, x)
            s.initial[u] = values[u].parseInt()
            s.pos[s.initial[u]] = u
            for (dy, dx) in [(-1,-1), (-1,0), (0,-1), (0,1), (1,0), (1,1)]:
                let ny = y+dy
                let nx = x+dx
                if ny < N and nx in 0..ny:
                    s.adj[u].add(index(ny, nx))

proc applyEdits(s: var Solver) =
    s.search.restore(s.edits)
    s.buffer.setLen(0)
    var i = 0
    for e in s.edits:
        while i < e.at:
            s.buffer.add(s.plan[i])
            inc i
        s.buffer.add(e.action)
    while i < s.plan.len:
        s.buffer.add(s.plan[i])
        inc i
    swap(s.plan, s.buffer)

proc canStop(s: Solver, board: openArray[int], u, ball: int): bool =
    # 最終盤面でこれ以上上げられないマスならどこでもよい。
    for v in s.adj[u]:
        if s.coord[v].y < s.coord[u].y:
            if board[v] >= ball or not s.fixed[board[v]]: return false
        elif s.coord[v].y > s.coord[u].y:
            # 部分削除後は、下に残した確定済みの小さい球も保護する。
            if s.fixed[board[v]] and board[v] < ball: return false
    true

proc insert*(s: var Solver, ball: int, budget = int.high): bool =
    ## 未確定の球を小さい順に入れる。失敗時は操作列と確定状態を変えない。
    if s.fixed[ball] or budget < 0: return false
    # 区間には既存の操作列をそのまま実行したときの球の番号を持たせる。
    template tl: untyped = s.timeline
    tl.reset(Cells, s.plan.len)
    var board = s.initial
    for u, value in board: tl.init(u, value)
    for t, a in s.plan:
        swap(board[a.u], board[a.v])
        tl.addEvent(a.u, t+1, board[a.u])
        tl.addEvent(a.v, t+1, board[a.v])
    tl.build()

    let root = tl.intervalAt(s.pos[ball], 0)
    s.search.beginSearch(tl.len, root, root, earliest = true)
    for n in s.search.states():
        let a = tl[n.state]
        let u = a.id
        let stop = n.stop(a.last)
        if stop == s.plan.len:
            if s.canStop(board, u, ball):
                s.applyEdits()
                s.fixed[ball] = true
                return true
        elif stop == a.last:
            # このマスが次に交換されると、球は相手側に移る。
            let op = s.plan[stop]
            let dest = tl.intervalAt(op.u + op.v - u, stop+1)
            s.search.push(dest, dest, stop+1, 0)

        # 確定済みの球の軌跡は変えない。未確定の球は入れ替わっても区別不要。
        if n.cost >= budget: continue
        for v in s.adj[u]:
            for w in tl.overlaps(v, n.time, stop):
                if not s.fixed[tl[w.slot].state]:
                    s.search.push(w.slot, w.slot, w.first, 1, (w.first, (u, v)))

proc remove*(s: var Solver, balls: varargs[int]) =
    ## 指定した球を未確定に戻し、未確定同士の交換を取り除く。
    ## 完成解から1個だけ外すと全交換に確定球が残るため、短縮には複数個を外す。
    for ball in balls: s.fixed[ball] = false
    var board = s.initial
    var size = 0
    for a in s.plan:
        if s.fixed[board[a.u]] or s.fixed[board[a.v]]:
            swap(board[a.u], board[a.v])
            s.plan[size] = a
            inc size
    s.plan.setLen(size)

proc solve*(s: var Solver) =
    # 昇順なら末尾で未確定の親へ d 手上がる経路が必ずある。到達マス以下の
    # 深さ d の三角形は全て未確定なので、残り r 個に対して (d+1)(d+2)/2 <= r。
    # r = 1..465 での d の上限の和は 8555。最短経路はこの手数以内に収まる。
    for ball in 0..<Cells:
        if not s.insert(ball): raise newException(ValueError, "no valid position")

when isMainModule:
    var solver: Solver
    solver.prepare(stdin.readAll().splitWhitespace())
    solver.solve()
    echo solver.plan.len
    for a in solver.plan:
        let (y, x) = solver.coord[a.u]
        let (ny, nx) = solver.coord[a.v]
        echo y, " ", x, " ", ny, " ", nx

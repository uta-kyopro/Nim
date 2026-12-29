# AHC076: 山の高さが変わらない区間をまとめ、プレゼントを1個ずつ挿入する。
import std/strutils
import ../../lib/search/temporal_bfs

const
    N = 20
    Cells = N * N
    Directions = "URDL"
    Step = [-N, 1, N, -1]

type
    Action* = tuple[u, k, d: int]
    Stack = tuple[height, offset: int]
    Position = tuple[slot, level: int] # level は挿入する荷物の下にある個数
    Edit = tuple[at, u, d: int] # d = -1 は既存操作の運搬個数を1増やす
    Solver* = object
        goal: array[Cells, int]
        adj: array[Cells, seq[tuple[v, d: int]]]
        used: array[Cells, bool]
        plan*: seq[Action]
        buffer: seq[Action]
        timeline: Timeline[Stack]
        search: TemporalSearch[Position, Edit, int, TemporalMode.zeroOneBfs]
        edits: seq[Edit]

proc prepare*(s: var Solver, values: openArray[string]) =
    s.plan.setLen(0)
    for u in 0..<Cells:
        s.goal[u] = values[2*u+1].parseInt * N + values[2*u+2].parseInt
        s.used[u] = false
        s.adj[u].setLen(0)
        let y = u div N
        let x = u mod N
        for d, valid in [y > 0, x+1 < N, y+1 < N, x > 0]:
            if valid: s.adj[u].add((u + Step[d], d))

proc buildTimeline(s: var Solver): int =
    # 高さ h の山には下から 0..h の h+1 通りの挿入位置がある。
    var height: array[Cells, int]
    s.timeline.reset(Cells, s.plan.len)
    for u in 0..<Cells:
        height[u] = ord(s.used[u])
        s.timeline.init(u, (height[u], result))
        result += height[u] + 1
    for t, a in s.plan:
        let v = a.u + Step[a.d]
        height[a.u] -= a.k
        height[v] += a.k
        for u in [a.u, v]:
            s.timeline.addEvent(u, t+1, (height[u], result))
            result += height[u] + 1
    s.timeline.build()

proc applyEdits(s: var Solver) =
    s.search.restore(s.edits)
    s.buffer.setLen(0)
    var i = 0
    for e in s.edits:
        while i < e.at:
            s.buffer.add(s.plan[i])
            inc i
        if e.d < 0:
            inc s.plan[i].k
        else:
            s.buffer.add((e.u, 1, e.d))
    while i < s.plan.len:
        s.buffer.add(s.plan[i])
        inc i
    swap(s.plan, s.buffer)

proc insert*(s: var Solver, src: int, budget = int.high): bool =
    ## 初期マス src の荷物を追加する。既に挿入済み、または予算超過なら解を変えない。
    if s.used[src] or budget < 0: return false
    let count = s.buildTimeline()
    template tl: untyped = s.timeline
    template key(slot, level: int): int = tl[slot].state.offset + level
    let root = tl.intervalAt(src, 0)
    s.search.beginSearch(count, (root, 0), key(root, 0), earliest = true)
    for n in s.search.states():
        let (slot, level) = n.state
        let a = tl[slot]
        let stop = n.stop(a.last)
        if a.id == s.goal[src] and stop == s.plan.len:
            s.applyEdits()
            s.used[src] = true
            return true

        # 区間末尾でのみ既存操作に進む。切れ目では残留・同乗のどちらも可能。
        if stop == a.last and stop < s.plan.len:
            let op = s.plan[stop]
            let after = tl.nextInterval(slot)
            let cut = tl[after].state.height
            if a.id != op.u or level <= cut:
                s.search.push((after, level), key(after, level), stop+1, 0)
            if a.id == op.u and level >= cut:
                let ride = tl.intervalAt(op.u + Step[op.d], stop+1)
                let dest = tl[ride].state.height - (a.state.height - level)
                s.search.push((ride, dest), key(ride, dest), stop+1, 0, (stop, op.u, -1))

        # 山の一番上からのみ単独で移動できる。移動先の区間ごとに最初の時刻だけ試す。
        if level != a.state.height or n.cost >= budget: continue
        for (v, d) in s.adj[a.id]:
            for w in tl.overlaps(v, n.time, stop):
                let top = tl[w.slot].state.height
                s.search.push((w.slot, top), key(w.slot, top), w.first, 1, (w.first, a.id, d))

proc remove*(s: var Solver, src: int) =
    ## 指定した荷物だけを外す。複数個を順に外してから別の順で insert してもよい。
    if not s.used[src]: return
    # 上にある荷物の個数を追い、この荷物を運んだ操作だけ k を減らす。
    var pos = src
    var above = 0
    var size = 0
    for op in s.plan:
        var a = op
        let v = a.u + Step[a.d]
        if pos == a.u:
            if above < a.k:
                pos = v
                dec a.k
            else:
                above -= a.k
        elif pos == v:
            above += a.k
        if a.k > 0:
            s.plan[size] = a
            inc size
    s.plan.setLen(size)
    s.used[src] = false

proc solve*(s: var Solver) =
    # 蛇行順で全ての荷物を挿入する。末尾で最短路を移動しても1個あたり最大38手。
    for i in 0..<Cells:
        let x = i div N
        let y = if x mod 2 == 0: i mod N else: N-1 - i mod N
        if not s.insert(y*N + x): raise newException(ValueError, "unreachable destination")

when isMainModule:
    var solver: Solver
    solver.prepare(stdin.readAll().splitWhitespace())
    solver.solve()
    var output = ""
    for a in solver.plan:
        output.add($(a.u div N) & " " & $(a.u mod N) & " " & $a.k & " " & Directions[a.d] & "\n")
    stdout.write(output)

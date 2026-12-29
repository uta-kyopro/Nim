# AHC021: 小さい球から順に確定し、未確定の球同士の交換を既存の操作列に挿入する。
## 時刻 t は元の操作を t 個実行した直後。挿入では t を進めない。
## 元の列の長さを L とし、末尾を含む 0..L を閉区間で扱う。
import std/[algorithm, deques, heapqueue, strutils]

# ========================================
# 1. Timeline（時間区間管理）
# ========================================

type
    TimeInterval*[T] = object
        id*, first*, last*: int
        state*: T
    TimeEvent[T] = tuple[time: int, state: T]
    TimeTrack[T] = object
        events: seq[TimeEvent[T]]
        unsorted: bool
        base, past: int
    Timeline*[T] = object
        tracks: seq[TimeTrack[T]]
        spans: seq[TimeInterval[T]]
        lastTime: int
        built: bool

proc reset*[T](tl: var Timeline[T], idCount, last: int) =
    ## マス・辺などの対象を 0..<idCount に番号付けする。バッファは再利用する。
    doAssert idCount >= 0 and last in 0..<int.high
    tl.tracks.setLen(idCount)
    for track in tl.tracks.mitems:
        track.events.setLen(0)
        track.unsorted = false
    tl.spans.setLen(0)
    tl.lastTime = last
    tl.built = false

proc initTimeline*[T](idCount, last: int): Timeline[T] =
    result.reset(idCount, last)

proc init*[T](tl: var Timeline[T], id: int, state: T) =
    ## この対象のイベントを消し、初期状態を登録する。
    template track: untyped = tl.tracks[id]
    track.events.setLen(0)
    track.events.add((0, state))
    track.unsorted = false
    tl.built = false

proc addEvent*[T](tl: var Timeline[T], id, t: int, state: T) =
    ## t 以降の状態を登録する。同時刻では最後の登録が有効。
    template track: untyped = tl.tracks[id]
    assert track.events.len > 0 and t in 0..tl.lastTime
    if t < track.events[^1].time: track.unsorted = true
    track.events.add((t, state))
    tl.built = false

proc build*[T](tl: var Timeline[T]) =
    ## T の == で隣接区間を併合する。同値でも境界が必要なら状態に更新番号を含める。
    ## 各対象で時刻順なら全体で O(対象数 + イベント数)。区間IDは再構築まで有効。
    tl.spans.setLen(0)
    for id, track in tl.tracks.mpairs:
        doAssert track.events.len > 0, "call init for each id"
        if track.unsorted:
            track.events.sort(proc(a, b: TimeEvent[T]): int = cmp(a.time, b.time))
            track.unsorted = false
        track.base = tl.spans.len
        for i, e in track.events:
            if i < track.events.high and e.time == track.events[i+1].time: continue
            if tl.spans.len > track.base:
                if tl.spans[^1].state == e.state: continue
                tl.spans[^1].last = e.time - 1
            tl.spans.add(TimeInterval[T](id: id, first: e.time, last: tl.lastTime, state: e.state))
        track.past = tl.spans.len
    tl.built = true

template len*[T](tl: Timeline[T]): int = tl.spans.len

template `[]`*[T](tl: Timeline[T], slot: int): untyped = tl.spans[slot]

proc intervalAt*[T](tl: Timeline[T], id, t: int): int =
    ## 時刻 t を含む区間ID (0..<tl.len)。範囲外の時刻は -1。
    assert tl.built
    if t < 0 or t > tl.lastTime: return -1
    var lo = tl.tracks[id].base
    var hi = tl.tracks[id].past - 1
    if t <= tl[lo].last: return lo
    if t >= tl[hi].first: return hi
    while lo < hi:
        let mid = (lo + hi) shr 1
        if tl[mid].last < t: lo = mid + 1
        else: hi = mid
    lo

proc nextInterval*[T](tl: Timeline[T], slot: int): int =
    ## 同じ対象の次の区間ID。末尾なら -1。
    if tl[slot].last == tl.lastTime: -1 else: slot + 1

iterator overlaps*[T](tl: Timeline[T], id, first, last: int): tuple[slot, first, last: int] =
    ## 指定範囲と交わる区間を交差部分に切り詰めて列挙する。
    let lo = max(first, 0)
    let hi = min(last, tl.lastTime)
    if lo <= hi:
        var slot = tl.intervalAt(id, lo)
        while true:
            let stop = min(hi, tl[slot].last)
            yield (slot, max(lo, tl[slot].first), stop)
            if stop == hi: break
            inc slot

iterator commonIntervals*[T](tl: Timeline[T], ids: openArray[int], first, last: int,
        slots: var openArray[int]): tuple[first, last: int] =
    ## 各対象の状態が同時に一定の範囲。slots[i] に ids[i] の区間IDを返す。
    ## slots は呼び出し側で用意し、列挙中は読み取り専用とする。
    doAssert slots.len == ids.len
    var start = max(first, 0)
    let hi = min(last, tl.lastTime)
    if start <= hi:
        for i, id in ids: slots[i] = tl.intervalAt(id, start)
        while true:
            var stop = hi
            for slot in slots: stop = min(stop, tl[slot].last)
            yield (start, stop)
            if stop == hi: break
            for slot in slots.mitems:
                if tl[slot].last == stop: inc slot
            start = stop + 1

iterator commonIntervals*[T; N: static[int]](tl: Timeline[T], ids: array[N, int],
        first, last: int): tuple[first, last: int, slots: array[N, int]] =
    ## 固定個数の対象なら作業配列を省略できる。
    var slots: array[N, int]
    for (a, b) in tl.commonIntervals(ids, first, last, slots):
        yield (a, b, slots)

# ========================================
# 2. History（経路復元）
# ========================================

type History*[A] = object
    links: seq[tuple[parent: int, action: A]]

const NoHistory* = -1

template clear*[A](history: var History[A]) = history.links.setLen(0)

proc add*[A](history: var History[A], parent: int, action: A): int =
    ## 根は NoHistory。戻り値を親に指定して分岐できる。
    assert parent in NoHistory..<history.links.len
    history.links.add((parent, action))
    history.links.high

proc restore*[A](history: History[A], head: int, path: var seq[A]) =
    path.setLen(0)
    var i = head
    while i != NoHistory:
        path.add(history.links[i].action)
        i = history.links[i].parent
    path.reverse()

proc restore*[A](history: History[A], head: int): seq[A] =
    history.restore(head, result)

# ========================================
# 3. TemporalSearch（探索管理）
# ========================================

type
    TemporalMode* {.pure.} = enum
        bfs, zeroOneBfs, dijkstra
    TemporalVisit*[S, C] = object
        state*: S
        time*: int
        cost*: C
        latest: int
    TemporalEntry[S, A, C] = object
        state: S
        key, time, parent: int
        cost: C
        record: bool
        action: A
    TemporalSearch*[S, A, C; mode: static[TemporalMode] = TemporalMode.zeroOneBfs] = object
        when mode == TemporalMode.dijkstra:
            queue: HeapQueue[tuple[cost: C, index: int]]
            entries: seq[TemporalEntry[S, A, C]]
            free: int
        else:
            queue: Deque[TemporalEntry[S, A, C]]
        history: History[A]
        head, time: int
        cost: C
        earliest: seq[int]
        useEarliest: bool

proc pushHeap[S, A, C](q: var TemporalSearch[S, A, C, TemporalMode.dijkstra],
        entry: sink TemporalEntry[S, A, C]) =
    # ヒープではコストと添字だけを移動する。使用済み要素の key で空き位置をつなぐ。
    var i = q.free
    if i < 0:
        i = q.entries.len
        q.entries.add(entry)
    else:
        q.free = q.entries[i].key
        q.entries[i] = entry
    q.queue.push((q.entries[i].cost, i))

template stop*[S, C](visit: TemporalVisit[S, C], last: int): int =
    ## 今回展開すべき時刻は visit.time..visit.stop(区間末尾)。
    min(last, visit.latest)

proc beginSearch*[S, A, C; M: static[TemporalMode]](q: var TemporalSearch[S, A, C, M],
        keyCount: int, start: S, key: int, time = 0, earliest = false) =
    ## key は 0..<keyCount。通常は時刻も含め、同じキーを一度だけ展開する。
    ## earliest=true は同じキーの早い到着から遅い到着まで無料で待てる場合のみ。
    ## この場合は区間IDもキーに含め、stop までのゴール・遷移を全て調べる。
    doAssert key in 0..<keyCount and time in 0..<int.high
    q.queue.clear()
    q.history.clear()
    q.head = NoHistory
    q.useEarliest = earliest
    q.earliest.setLen(keyCount)
    q.earliest.fill(int.high)
    let root = TemporalEntry[S, A, C](state: start, key: key, time: time, parent: NoHistory)
    when M == TemporalMode.dijkstra:
        q.entries.setLen(0)
        q.free = -1
        q.pushHeap(root)
    else:
        q.queue.addLast(root)

iterator states*[S, A, C; M: static[TemporalMode]](
        q: var TemporalSearch[S, A, C, M]): TemporalVisit[S, C] =
    ## コストの昇順に取り出す。最初のゴールで restore して終了できる。
    while q.queue.len > 0:
        when M == TemporalMode.dijkstra:
            let i = q.queue.pop().index
            let n = move(q.entries[i])
            q.entries[i].key = q.free
            q.free = i
        else:
            let n = q.queue.popFirst()
        # 未確定の候補は後から安い経路で到着できるので、取り出し時に確定する。
        let limit = q.earliest[n.key]
        if limit <= n.time: continue
        q.earliest[n.key] = if q.useEarliest: n.time else: 0
        q.head = n.parent
        if n.record: q.head = q.history.add(n.parent, n.action)
        q.cost = n.cost
        q.time = n.time
        let latest = if q.useEarliest: limit - 1 else: n.time
        yield TemporalVisit[S, C](state: n.state, time: n.time, cost: n.cost, latest: latest)

proc enqueue[S, A, C; M: static[TemporalMode]](q: var TemporalSearch[S, A, C, M],
        state: S, key, time: int, delta: C, record: bool, action: A) =
    assert time in q.time..<int.high and key in 0..<q.earliest.len
    when M == TemporalMode.bfs:
        assert delta == C(1)
    elif M == TemporalMode.zeroOneBfs:
        assert delta == C(0) or delta == C(1)
    else:
        doAssert delta >= C(0)
    if q.earliest[key] <= time: return
    when C is SomeInteger:
        assert delta <= high(C) - q.cost
    let n = TemporalEntry[S, A, C](state: state, key: key, time: time, cost: q.cost + delta,
        parent: q.head, record: record, action: action)
    when M == TemporalMode.dijkstra:
        q.pushHeap(n)
    elif M == TemporalMode.zeroOneBfs:
        if delta == C(0): q.queue.addFirst(n)
        else: q.queue.addLast(n)
    else:
        q.queue.addLast(n)

template push*[S, A, C; M: static[TemporalMode]](q: var TemporalSearch[S, A, C, M],
        state: S, key, time: int, delta: C, action: A) =
    ## states 内で遷移後の状態・キー・時刻、差分コスト、復元用データを渡す。
    ## BFS は 1、0-1 BFS は 0/1、Dijkstra は非負。コストは C に収める。
    enqueue(q, state, key, time, delta, true, action)

template push*[S, A, C; M: static[TemporalMode]](q: var TemporalSearch[S, A, C, M],
        state: S, key, time: int, delta: C) =
    ## action を省略した遷移は履歴に残さない。
    enqueue(q, state, key, time, delta, false, default(A))

proc restore*[S, A, C; M: static[TemporalMode]](q: TemporalSearch[S, A, C, M], path: var seq[A]) =
    q.history.restore(q.head, path)

proc restore*[S, A, C; M: static[TemporalMode]](q: TemporalSearch[S, A, C, M]): seq[A] =
    q.restore(result)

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

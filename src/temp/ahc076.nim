# AHC076: 山の高さが変わらない区間をまとめ、プレゼントを1個ずつ挿入する。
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

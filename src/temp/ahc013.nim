# AHC013: 配線を塞ぐPCの移動だけを抜き、空き時間区間上で退避経路を再挿入する。
## 時刻 t は元の操作を t 個実行した直後。挿入では t を進めない。
## 元の列の長さを L とし、末尾を含む 0..L を閉区間で扱う。
import std/[algorithm, deques, heapqueue, sequtils, strutils]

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

type
    Mode = enum direct, adjacent, temporal
    Edge = tuple[u,v: int]
    Edit = tuple[at: int, step: Edge]
    Solution = object
        moves, wires: seq[Edge]
        score: int
    Forest = object
        parent: seq[int]
    Router = object
        time: Timeline[bool]
        search: TemporalSearch[int,Edit,int,TemporalMode.bfs]

var
    n, budget: int
    initial: string
    neighbors: seq[seq[int]]

iterator inside(e: Edge): int =
    let step = if e.u div n == e.v div n: 1 else: n
    for p in countup(e.u+step,e.v-1,step): yield p

proc root(f: var Forest, x: int): int =
    if f.parent[x] < 0: return x
    f.parent[x] = f.root(f.parent[x])
    f.parent[x]

proc gain(f: var Forest, e: Edge): int =
    let (u,v) = (f.root(e.u),f.root(e.v))
    if u != v: result = f.parent[u]*f.parent[v]

proc connect(f: var Forest, sol: var Solution, reserved: var seq[bool], e: Edge) =
    sol.score += f.gain(e)
    let (u,v) = (f.root(e.u),f.root(e.v))
    f.parent[u] += f.parent[v]
    f.parent[v] = u
    for p in e.inside: reserved[p] = true
    sol.wires.add(e)

proc reroute(r: var Router, grid: var string, moves: var seq[Edge], blocked: seq[bool],
        cell: int, maxMoves: int): bool =
    # 既存の移動を逆再生して、このPCだけが存在しない操作列を作る。
    var src = cell
    var base: seq[Edge]
    for t in countdown(moves.high,0):
        if moves[t].v == src: src = moves[t].u
        else: base.add(moves[t])
    base.reverse()
    r.time.reset(initial.len,base.len)
    for p,c in initial: r.time.init(p,c == '0' or p == src)
    for t,a in base:
        r.time.addEvent(a.u,t+1,true)
        r.time.addEvent(a.v,t+1,false)
    r.time.build()
    let start = r.time.intervalAt(src,0)
    r.search.beginSearch(r.time.len,start,start,earliest = true)
    for node in r.search.states():
        if base.len+node.cost > maxMoves: break
        let span = r.time[node.state]
        let u = span.id
        if span.last == base.len and not blocked[u]:
            moves.setLen(0)
            var i = 0
            for edit in r.search.restore():
                while i < edit.at:
                    moves.add(base[i])
                    inc i
                moves.add(edit.step)
            while i < base.len:
                moves.add(base[i])
                inc i
            swap(grid[cell],grid[u])
            return true
        for v in neighbors[u]:
            for w in r.time.overlaps(v,node.time,node.stop(span.last)):
                if r.time[w.slot].state:
                    r.search.push(w.slot,w.slot,w.first,1,(w.first,(u,v)))

proc fillHole(r: var Router, grid: var string, moves: var seq[Edge], blocked: seq[bool],
        cell: int, focus: char, maxMoves: int): bool =
    # 密集時は逆向きの時間軸で、空けたいマスから隣のPCへ空きの要求を伝える。
    let last = moves.len
    if last >= maxMoves: return false
    r.time.reset(grid.len,last)
    for u,c in grid: r.time.init(u,c != '0' and c != focus)
    for t in 0..<last:
        let a = moves[last-1-t]
        r.time.addEvent(a.u,t+1,true)
        r.time.addEvent(a.v,t+1,false)
    r.time.build()
    let start = r.time.intervalAt(cell,0)
    r.search.beginSearch(r.time.len,start,start,earliest = true)
    for node in r.search.states():
        if last+node.cost >= maxMoves: break
        let span = r.time[node.state]
        let u = span.id
        for v in neighbors[u]:
            if grid[v] == '0' and not blocked[v] and node.time <= r.time[r.time.intervalAt(v,0)].last:
                # 未来側から挿入すると、同時刻の移動も空き側から順に実行される。
                for e in r.search.restore(): moves.insert(e.step,last-e.at)
                moves.insert((u,v),last-node.time)
                grid = initial
                for a in moves: swap(grid[a.u],grid[a.v])
                return true
            for w in r.time.overlaps(v,node.time,node.stop(span.last)):
                if r.time[w.slot].state:
                    r.search.push(w.slot,w.slot,w.first,1,(w.first,(u,v)))

proc pairs(grid: string, focus: char): seq[Edge] =
    # 主色の候補では他色を退避可能とみなす。仕上げの接続では視線が通るものだけ。
    var ranked: seq[(int,int,Edge)]
    for u,c in grid:
        if c == '0' or (focus != '0' and c != focus): continue
        for step in [1,n]:
            var v = u+step
            var obstacles = 0
            while v < grid.len and (step == n or v div n == u div n):
                if grid[v] == c:
                    ranked.add((obstacles,(v-u) div step,(u,v)))
                    break
                if grid[v] != '0':
                    if focus == '0': break
                    inc obstacles
                v += step
    ranked.sort()
    for x in ranked: result.add(x[2])

proc solve(focus: char, mode: Mode, r: var Router): Solution =
    var grid = initial
    var f = Forest(parent: newSeqWith(grid.len,-1))
    var reserved = newSeq[bool](grid.len)
    for e in pairs(grid,focus):
        if f.gain(e) == 0: continue
        if result.moves.len+result.wires.len >= budget: break
        var ok = true
        for p in e.inside:
            if reserved[p] or (mode == direct and grid[p] != '0'): ok = false
        if not ok: continue
        for p in e.inside: reserved[p] = true
        let oldMoves = result.moves
        let oldGrid = grid
        for p in e.inside:
            if grid[p] == '0': continue
            let limit = budget-result.wires.len-1
            if mode == adjacent:
                ok = false
                for v in neighbors[p]:
                    if grid[v] == '0' and not reserved[v] and result.moves.len < limit:
                        swap(grid[p],grid[v])
                        result.moves.add((p,v))
                        ok = true
                        break
            else:
                ok = r.reroute(grid,result.moves,reserved,p,limit) or
                    r.fillHole(grid,result.moves,reserved,p,focus,limit)
            if not ok: break
        if ok:
            f.connect(result,reserved,e)
        else:
            grid = oldGrid
            result.moves = oldMoves
            for p in e.inside: reserved[p] = false

    # 残りの操作で、増分得点が最大になる同色の直線を順に結ぶ。
    let edges = pairs(grid,'0')
    while result.moves.len+result.wires.len < budget:
        var best = 0
        var pick: Edge
        for e in edges:
            let score = f.gain(e)
            if score <= best: continue
            var free = true
            for p in e.inside:
                if reserved[p]: free = false
            if free: (best,pick) = (score,e)
        if best == 0: break
        f.connect(result,reserved,pick)

when isMainModule:
    let data = stdin.readAll.splitWhitespace
    let k = data[1].parseInt
    n = data[0].parseInt
    budget = 100*k
    initial = data[2..^1].join("")
    neighbors.setLen(initial.len)
    for u in 0..<initial.len:
        for v in [u-1,u+1,u-n,u+n]:
            if v in 0..<initial.len and abs(u div n-v div n)+abs(u mod n-v mod n) == 1:
                neighbors[u].add(v)
    const lastMode = when defined(greedy): adjacent else: temporal
    var answer: Solution
    var router: Router
    for color in 1..k:
        for mode in direct..lastMode:
            let candidate = solve(char(ord('0')+color),mode,router)
            if candidate.score > answer.score: answer = candidate
    for operations in [answer.moves,answer.wires]:
        echo operations.len
        for (u,v) in operations: echo u div n," ",u mod n," ",v div n," ",v mod n

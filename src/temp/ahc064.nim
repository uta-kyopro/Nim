# AHC064: 1両を除外し、既存列車への連結・並行移動・単独移動を探索する。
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

const
    R = 10
    Cars = R*R
    Lines = R*2
    Levels = 21

type
    Board = array[Lines, seq[int]] # 両側とも連結側を末尾にそろえる
    Move = tuple[src, dst, count: int]
    Turn = seq[Move]
    Plan = seq[Turn]
    Gap = tuple[line, level: int]
    Edit = tuple[at, src, dst: int, extra: bool]
    Heights = array[Lines,int]

var initial: Board
var origin: array[Cars,Gap]

template limit(u: int): int = (if u < R: 15 else: 20)
template mainLine(a: Move): int = min(a.src,a.dst)
template siding(a: Move): int = max(a.src,a.dst)-R
template rank(id: int): int = id mod R*R + id div R

proc fits(turn: Turn, u,v: int): bool =
    let (i,j) = (min(u,v),max(u,v)-R)
    for a in turn:
        if (i-a.mainLine)*(j-a.siding) <= 0: return false
    return true

proc pack(plan: Plan): Plan =
    # 同じ線上での順序を保ちつつ、交差しない最初のターンへ詰める。
    var next: Heights
    for turn in plan:
        for a in turn:
            var t = max(next[a.src],next[a.dst])
            while t < result.len and not result[t].fits(a.src,a.dst): inc t
            if t == result.len: result.add(newSeq[Move]())
            result[t].add(a)
            next[a.src] = t+1
            next[a.dst] = t+1

proc greedyPlan(): Plan =
    var b = initial
    var serial: Plan
    template transfer(u,v,k: int) =
        block:
            let a: Move = (u,v,k)
            serial.add(@[a])
            for _ in 0..<a.count: b[a.dst].add(b[a.src].pop())
    for i in 0..<R: transfer(i,R+i,R)
    for index in 0..<Cars:
        let car = rank(index)
        for u in R..<Lines:
            let pos = b[u].find(car)
            if pos < 0: continue
            while b[u].high > pos:
                var mid = 0
                for i in 1..<R:
                    if (b[i].len,abs(i+R-u)) < (b[mid].len,abs(mid+R-u)): mid = i
                var dest, best = -1
                for v in R..<Lines:
                    if u == v or b[v].len >= limit(v): continue
                    var first = Cars
                    for id in b[v]: first = min(first,rank(id))
                    if first > best: (dest,best) = (v,first)
                let cnt = min(b[u].high-pos,min(limit(mid)-b[mid].len,limit(dest)-b[dest].len))
                transfer(u,mid,cnt)
                transfer(mid,dest,cnt)
            transfer(u,car div R,1)
            break
    result = serial.pack()

proc remove(plan: Plan, car: int): Plan =
    var b = initial
    for turn in plan:
        var kept: Turn
        for a in turn:
            var k = a.count
            for _ in 0..<a.count:
                let id = b[a.src].pop()
                if id == car: dec k
                b[a.dst].add(id)
            if k > 0: kept.add((a.src,a.dst,k))
        if kept.len > 0: result.add(kept)

template key(t,u,d: int): int = ((t)*Lines+(u))*Levels+(d)

proc reinsert(plan: Plan, car: int, search: var TemporalSearch[Gap,Edit,int]): Plan =
    var base = plan.remove(car)
    let last = base.len
    var h = newSeq[Heights](last+1)
    let root = origin[car]
    for u in 0..<R: h[0][u] = R
    dec h[0][root.line]
    for t,turn in base:
        h[t+1] = h[t]
        for a in turn:
            h[t+1][a.src] -= a.count
            h[t+1][a.dst] += a.count
    search.beginSearch(key(last+1,0,0),root,key(0,root.line,root.level))
    for node in search.states():
        let (u,d) = node.state
        let t = node.time
        if t == last and (u,d) == (car div R,car mod R):
            var i = 0
            for e in search.restore():
                while i < e.at:
                    result.add(base[i])
                    inc i
                if e.extra:
                    result.add(@[(e.src,e.dst,1)])
                elif e.dst < 0:
                    for a in base[i].mitems:
                        if a.src == e.src: inc a.count
                else:
                    base[i].add((e.src,e.dst,1))
            while i < last:
                result.add(base[i])
                inc i
            return result.pack()
        if t < last:
            if d <= h[t+1][u] and h[t+1][u] < limit(u):
                search.push((u,d),key(t+1,u,d),t+1,0)
            for a in base[t]:
                let v = a.dst
                if a.src != u or d < h[t+1][u] or h[t+1][v] >= limit(v): continue
                # 編成を反対側から数え直すので、元の上側の台数が下側に来る。
                let level = h[t][v] + h[t][u]-d
                search.push((v,level),key(t+1,v,level),t+1,0,(t,u,-1,false))
        if d != h[t][u]: continue
        let first = if u < R: R else: 0
        for v in first..<first+R:
            let level = h[t][v]
            if level >= limit(v): continue
            if t < last and base[t].fits(u,v):
                search.push((v,level),key(t+1,v,level),t+1,0,(t,u,v,false))
            search.push((v,level),key(t,v,level),t,1,(t,u,v,true))
    result = plan

proc quality(plan: Plan): (int,int) =
    result[0] = plan.len
    for turn in plan: result[1] += turn.len

when isMainModule:
    let data = stdin.readAll.splitWhitespace.mapIt(it.parseInt)
    for i in 0..<Cars:
        initial[i div R].add(data[i+1])
        origin[data[i+1]] = (i div R,i mod R)
    var plan = greedyPlan()
    when not defined(greedy):
        var search: TemporalSearch[Gap,Edit,int]
        for pass in 0..<3:
            for i in 0..<Cars:
                let car = if pass mod 2 == 0: i else: Cars-1-i
                let cand = reinsert(plan,car,search)
                if cand.quality <= plan.quality: plan = cand
    echo plan.len
    for turn in plan:
        echo turn.len
        for a in turn:
            echo ord(a.src >= R)," ",a.mainLine," ",a.siding," ",a.count

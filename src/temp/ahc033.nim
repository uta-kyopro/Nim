# AHC033: 大クレーンの貪欲経路を予約し、小クレーンに同時搬出を割り当てる。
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
    N = 5
    Cells = N*N
    Horizon = 24
    Commands = ".UDLR"
    Steps = [0,-N,N,-1,1]

type
    Board = array[Cells,int]
    Job = tuple[src,dst: int]
    State = tuple[pos: int, loaded: bool]
    Schedule = array[Horizon+1, array[Cells,int]]
    Route = seq[char]

var
    adj: array[Cells,seq[int]]
    search: TemporalSearch[State,char,int,TemporalMode.bfs]

template distance(u,v: int): int = abs(u div N-v div N)+abs(u mod N-v mod N)

template key(t,p: int,loaded: bool): int = ((t)*Cells+(p))*2+ord(loaded)

proc route(start: int, job: Job, board: Board, plan: Schedule, big: bool,
        duration, bound: int): Route =
    # 空きクレーンも、予約された経路から退避する経路を探索する。
    let idle = job.src < 0
    search.beginSearch(key(Horizon+1,0,false),(start,false),key(0,start,false))
    for node in search.states():
        let (p,loaded) = node.state
        let t = node.time
        if idle and t == duration:
            return search.restore()
        if t >= bound: continue
        if not idle and plan[t+1][p] == 0:
            if not loaded and p == job.src:
                search.push((p,true),key(t+1,p,true),t+1,1,'P')
            if loaded and p == job.dst:
                var free = true
                for s in t+2..duration:
                    if plan[s][p] != 0: free = false
                if free:
                    search.restore(result)
                    result.add('Q')
                    return
        for d in adj[p]:
            let v = p+Steps[d]
            if plan[t+1][v] != 0: continue
            if plan[t][v] != 0 and plan[t][v] == plan[t+1][p]: continue
            if loaded and not big and p != v and board[v] >= 0: continue
            search.push((v,loaded),key(t+1,v,loaded),t+1,1,Commands[d])

proc reserve(plan: var Schedule, crane: int, pos: var int, path: Route) =
    for t in 0..Horizon:
        plan[t][pos] = crane+1
        if t < path.len:
            let d = Commands.find(path[t])
            if d > 0: pos += Steps[d]

proc solve(data: openArray[int]): array[N,string] =
    var
        board: Board
        head, pos, delivered: array[N,int]
    for i in 0..<Cells: board[i] = -1
    # 最後の行に退避用の空きマスを一つ残して、先頭の箱を並べる。
    for i in 0..<N:
        pos[i] = i*N
        for x in countdown(3,1):
            if i == N-1 and x == 1:
                result[i].add("....")
                continue
            result[i].add("P" & repeat('R',x) & "Q" & repeat('L',x))
            board[i*N+x] = data[1+i*N+head[i]]
            inc head[i]
        board[i*N] = data[1+i*N+head[i]]
        inc head[i]

    var left = Cells
    while left > 0:
        var jobs: seq[Job]
        for u,id in board:
            if id >= 0 and delivered[id div N] == id mod N:
                jobs.add((u,id div N*N+N-1))
        if jobs.len == 0:
            # 次の搬出対象が全て搬入口の奥なら、手前の箱を一時退避する。
            var best = int.high
            var tmp: Job
            for i in 0..<N:
                for j in head[i]..<N:
                    let id = data[1+i*N+j]
                    if delivered[id div N] != id mod N: continue
                    for p,value in board:
                        if value >= 0 or p mod N == N-1: continue
                        let cost = (j-head[i])*100 + distance(pos[0],i*N) + distance(i*N,p)
                        if cost < best:
                            best = cost
                            tmp = (i*N,p)
            doAssert best < int.high
            jobs.add(tmp)

        var plan: Schedule
        var paths: array[N,Route]
        var selected: seq[Job]
        var duration = 0
        for crane in 0..<N:
            if pos[crane] < 0: continue
            when defined(greedy):
                if crane > 0:
                    paths[crane] = @['B']
                    pos[crane] = -1
                    continue
            var pick = -1
            var bound = if crane == 0: Horizon else: min(Horizon,duration+3)
            for j,job in jobs:
                let dist = distance(pos[crane],job.src)+distance(job.src,job.dst)+2
                if dist > bound: continue
                let path = route(pos[crane],job,board,plan,crane == 0,duration,bound)
                if path.len == 0: continue
                pick = j
                paths[crane] = path
                bound = path.len-1
            if pick >= 0:
                selected.add(jobs[pick])
                jobs.delete(pick)
                duration = max(duration,paths[crane].len)
            else:
                doAssert crane > 0
                paths[crane] = route(pos[crane],(-1,-1),board,plan,false,duration,duration)
                if paths[crane].len == 0:
                    paths[crane] = @['B']
                    pos[crane] = -1
                    continue
            plan.reserve(crane,pos[crane],paths[crane])
        for i,path in paths:
            for c in path: result[i].add(c)
            result[i].add(repeat('.',duration-path.len))
        for (u,v) in selected:
            if v mod N == N-1:
                inc delivered[v div N]
                dec left
            else:
                board[v] = board[u]
            board[u] = -1
            let row = u div N
            if u mod N == 0 and head[row] < N:
                board[u] = data[1+row*N+head[row]]
                inc head[row]

when isMainModule:
    let data = stdin.readAll.splitWhitespace.mapIt(it.parseInt)
    for p in 0..<Cells:
        for d,step in Steps:
            let v = p+step
            if v in 0..<Cells and distance(p,v) <= 1: adj[p].add(d)
    for s in solve(data): echo s

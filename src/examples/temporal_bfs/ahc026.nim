# AHC026: 箱の移動に掛かる追加体力を Dijkstra で最小化する。
import std/[strutils, sequtils, algorithm]
import ../../lib/search/temporal_bfs

const
    N = 200
    M = 10

type
    Board = array[M, seq[int]]
    Move = tuple[src, dst, count: int] # dst < 0 は搬出
    Gap = tuple[slot, level: int]
    Edit = tuple[at, src, dst: int] # dst = -2 は既存移動への同乗

var initial: Board
var origin: array[N+1, int]

proc apply(b: var Board, a: Move) =
    let cut = b[a.src].len - a.count
    if a.dst >= 0:
        for i in cut..<b[a.src].len: b[a.dst].add(b[a.src][i])
    b[a.src].setLen(cut)

proc greedyPlan(): seq[Move] =
    # 邪魔な箱をまとめて、次の搬出が最も遅い山へ移す。
    var b = initial
    for box in 1..N:
        for u in 0..<M:
            let i = b[u].find(box)
            if i < 0: continue
            let k = b[u].high - i
            if k > 0:
                var dest, best = -1
                for v in 0..<M:
                    if u == v: continue
                    let first = if b[v].len == 0: N+1 else: min(b[v])
                    if first > best: (dest, best) = (v, first)
                result.add((u, dest, k))
                b.apply(result[^1])
            result.add((u, -1, 1))
            discard b[u].pop()
            break

proc cost(plan: openArray[Move]): int =
    for a in plan:
        if a.dst >= 0: result += a.count+1

proc construct(): seq[Move] =
    # 小さい番号から構築するので、既存の搬出を全て終えた時点で最上段ならよい。
    var tl: Timeline[int]
    var search: TemporalSearch[Gap, Edit, int, TemporalMode.dijkstra]
    var path: seq[Edit]
    var merged: seq[Move]
    for box in 1..N:
        let start = origin[box]
        var depth = 0
        for b in initial[start]:
            if b == box: break
            if b < box: inc depth
        tl.reset(M, result.len)
        var height: array[M, int]
        for u in 0..<M:
            for b in initial[u]:
                if b < box: inc height[u]
            tl.init(u, height[u])
        for t,a in result:
            height[a.src] -= a.count
            tl.addEvent(a.src, t+1, height[a.src])
            if a.dst >= 0:
                height[a.dst] += a.count
                tl.addEvent(a.dst, t+1, height[a.dst])
        tl.build()
        var base = newSeq[int](tl.len+1)
        for i in 0..<tl.len: base[i+1] = base[i] + tl[i].state + 1
        let root = tl.intervalAt(start, 0)
        search.beginSearch(base[^1], (root,depth), base[root]+depth, earliest = true)
        var goal = -1
        for n in search.states():
            let (slot, level) = n.state
            let span = tl[slot]
            let u = span.id
            let t = n.stop(span.last)
            if t == result.len and level == span.state:
                goal = u
                search.restore(path)
                break
            if t == span.last and t < result.len:
                let a = result[t]
                let after = tl.nextInterval(slot)
                let cut = tl[after].state
                if u != a.src or level <= cut:
                    search.push((after,level),base[after]+level,t+1,0)
                if u == a.src and a.dst >= 0 and level >= cut:
                    let target = tl.intervalAt(a.dst, t+1)
                    let pos = tl[target].state - (span.state - level)
                    search.push((target,pos),base[target]+pos,t+1,1,(t,u,-2))
            if level != span.state: continue
            for v in 0..<M:
                if u == v: continue
                for w in tl.overlaps(v, n.time, t):
                    let pos = tl[w.slot].state
                    search.push((w.slot,pos),base[w.slot]+pos,w.first,2,(w.first,u,v))
        doAssert goal >= 0
        merged.setLen(0)
        var i = 0
        for e in path:
            while i < e.at:
                merged.add(result[i])
                inc i
            if e.dst == -2: inc result[i].count
            else: merged.add((e.src,e.dst,1))
        while i < result.len:
            merged.add(result[i])
            inc i
        merged.add((goal,-1,1))
        swap(result,merged)

when isMainModule:
    let data = stdin.readAll.splitWhitespace.mapIt(it.parseInt)
    for i in 0..<N:
        let u = i div (N div M)
        initial[u].add(data[2+i])
        origin[data[2+i]] = u
    var plan = greedyPlan()
    when not defined(greedy):
        let candidate = construct()
        if candidate.cost < plan.cost: plan = candidate
    var b = initial
    for a in plan:
        echo b[a.src][^a.count], " ", a.dst+1
        b.apply(a)

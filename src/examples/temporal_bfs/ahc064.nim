# AHC064: 1両を除外し、既存列車への連結・並行移動・単独移動を探索する。
import std/[strutils, sequtils]
import ../../lib/search/temporal_bfs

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

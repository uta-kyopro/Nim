# AHC013: 配線を塞ぐPCの移動だけを抜き、空き時間区間上で退避経路を再挿入する。
import std/[strutils, algorithm, sequtils]
import ../../lib/search/temporal_bfs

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

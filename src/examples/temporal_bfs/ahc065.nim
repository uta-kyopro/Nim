# AHC065: 縦横の2列幅の環状コンベアで、既存回転に次の箱を同乗させる。
import std/[strutils, sequtils]
import ../../lib/search/temporal_bfs

const
    N = 20
    Cells = N*N
    Exit = N div 2
    Window = when defined(greedy): 0 else: 128

type
    Turn = tuple[belt, dir: int]
    Grid = array[Cells, int]

var
    belts: array[N, seq[int]]
    next: array[N, array[Cells, array[2, int]]]
    initial: Grid

template incident(p: int): untyped = [p div N div 2, N div 2 + p mod N div 2]

proc prepare() =
    let values = stdin.readAll.splitWhitespace.mapIt(it.parseInt)
    for i in 0..<Cells: initial[i] = values[i+1]
    for i in 0..<N div 2:
        for x in 0..<N:
            belts[i].add(2*i*N+x)
            belts[i+N div 2].add(x*N+2*i)
        for x in countdown(N-1,0):
            belts[i].add((2*i+1)*N+x)
            belts[i+N div 2].add(x*N+2*i+1)
    for b, line in belts:
        for i, p in line:
            next[b][p] = [line[(i+line.high) mod line.len],line[(i+1) mod line.len]]

proc execute(a: var Grid, op: Turn, done: var int) =
    var carry = a[belts[op.belt][0]]
    let length = belts[op.belt].len
    for j in 1..length:
        let i = if op.dir == 1: j mod length else: length-j
        swap(carry, a[belts[op.belt][i]])
    if a[Exit] == done:
        a[Exit] = -1
        inc done

proc solve(): seq[Turn] =
    var search: TemporalSearch[int, Turn, int]
    var blocked: array[Window+1, array[N, bool]]
    var first = ord(initial[Exit] == 0)
    if first == 1: initial[Exit] = -1
    for target in first..<Cells:
        let start = max(0,result.len-Window)
        var board = initial
        var done = first
        for t in 0..<start: board.execute(result[t], done)
        let src = board.find(target)
        doAssert src >= 0
        # 各時刻に未搬出の先行箱を含むベルトは、新しく回転させない。
        for t in start..result.len:
            let time = t-start
            blocked[time] = default(array[N,bool])
            if t == result.len: break
            for p, id in board:
                if id >= done and id < target:
                    for b in incident(p): blocked[time][b] = true
            board.execute(result[t], done)
        doAssert done == target
        let last = result.len-start
        search.beginSearch((last+1)*Cells,src,src)
        var found = false
        for node in search.states():
            let p = node.state
            let t = node.time
            if p == Exit and t == last:
                result.setLen(start)
                result.add(search.restore())
                found = true
                break
            if t < last:
                let op = result[start+t]
                let v = if op.belt in incident(p): next[op.belt][p][op.dir] else: p
                search.push(v,(t+1)*Cells+v,t+1,0,op)
            for b in incident(p):
                if blocked[t][b]: continue
                for dir in 0..1:
                    let v = next[b][p][dir]
                    search.push(v,t*Cells+v,t,1,(b,dir))
        doAssert found

when isMainModule:
    prepare()
    let plan = solve()
    echo N
    for line in belts:
        stdout.write(line.len)
        for p in line: stdout.write(" ", p div N, " ", p mod N)
        stdout.write("\n")
    echo plan.len
    for op in plan: echo op.belt, " ", 2*op.dir-1

# AHC072: 反転する塔のすき間を追跡し、先に帰すスライムのジャンプに同乗する。
import std/[strutils, algorithm]
import ../../lib/search/temporal_bfs

const Window = when defined(greedy): 0 else: 48
type
    Jump = tuple[src, dst, count: int] # 上から動かす数
    Gap = tuple[cell, level: int]
    Stack = seq[char]
    Board = seq[Stack]

var
    n, size: int
    cells: string
    paths: seq[array[4,seq[int]]]
    initial: Board
    order: seq[int]

template distance(u,v: int): int = abs(u div n-v div n)+abs(u mod n-v mod n)

proc apply(b: var Board, a: Jump) =
    for _ in 0..<a.count: b[a.dst].add(b[a.src].pop())
    for u in [a.src,a.dst]:
        while b[u].len > 0 and b[u][^1] == cells[u]: discard b[u].pop()

proc solve(): seq[Jump] =
    var search: TemporalSearch[Gap,Jump,int]
    var heights = newSeq[int](size*(Window+1))
    var path: seq[Jump]
    for start in order:
        # 未処理の個体は初期マスの底にいる。踏み台として必要な最後の跳躍までは残す。
        var b = initial
        var first = max(0,result.len-Window)
        for t,a in result:
            if t >= first and a.src == start and distance(a.src,a.dst) > b[start].len-a.count:
                first = t+1
            b.apply(a)
        b = initial
        for i in 0..<first: b.apply(result[i])
        let color = b[start][0]
        b[start].delete(0)
        let last = result.len-first
        template height(t,u: int): int = heights[(t)*size+(u)]
        for t in 0..last:
            for u in 0..<size: height(t,u) = b[u].len
            if t < last: b.apply(result[first+t])
        let done = (last+1)*size*9
        template key(t,u,d: int): int = ((t)*size+(u))*9+(d)
        search.beginSearch(done+1,(start,0),key(0,start,0))
        var found = false
        for node in search.states():
            let t = node.time
            let (u,d) = node.state
            if u < 0:
                search.restore(path)
                for j in first+t..<result.len: path.add(result[j])
                result.setLen(first)
                result.add(path)
                found = true
                break
            if t < last:
                let a = result[first+t]
                let cut = height(t,a.src)-a.count
                let landing = height(t,a.dst)+a.count
                # 既存の帰巣を妨げる挿入は不可。同色ならまとめて帰巣できる。
                template forward(dest,level: int, op: Jump) =
                    block:
                        let v = dest
                        let gap = level
                        let h = height(t+1,v)
                        if gap >= h and cells[v] == color:
                            search.push((-1,0),done,t+1,0,op)
                        elif gap <= h:
                            search.push((v,gap),key(t+1,v,gap),t+1,0,op)
                if u == a.src:
                    if d <= cut: forward(u,d,a)
                    if d >= cut and landing < 8:
                        forward(a.dst,height(t,a.dst)+height(t,u)-d,(u,a.dst,a.count+1))
                elif u != a.dst or landing < 8:
                    forward(u,d,a)
            if d != height(t,u): continue
            for ray in paths[u]:
                for j,v in ray:
                    if j > d: break
                    let h = height(t,v)
                    if h >= 8: continue
                    if cells[v] == color:
                        search.push((-1,0),done,t,1,(u,v,1))
                    else:
                        search.push((v,h),key(t,v,h),t,1,(u,v,1))
        doAssert found

when isMainModule:
    let data = stdin.readAll.splitWhitespace
    n = data[0].parseInt
    size = n*n
    cells = data[2..^1].join("")
    let steps = [-n,1,n,-1]
    initial.setLen(size)
    paths.setLen(size)
    for p,c in cells:
        if c in 'a'..'z':
            initial[p].add(c.toUpperAscii)
            order.add(p)
        for d,step in steps:
            var v = p
            for _ in 1..8:
                if (d == 1 and v mod n == n-1) or (d == 3 and v mod n == 0): break
                v += step
                if v notin 0..<size or cells[v] == '#': break
                paths[p][d].add(v)
    order.sort(proc(a,b: int): int = cmp((cells[a],a),(cells[b],b)))
    var board = initial
    for a in solve():
        let (u,v) = (a.src,a.dst)
        let length = distance(u,v)
        let d = steps.find((v-u) div length)
        echo u div n," ",u mod n," ",board[u].len-a.count," ","URDL"[d]," ",length
        board.apply(a)

# AHC068: 確定した数字を動かさず、既存の長方形交換を利用して次の数字を運ぶ。
import std/[strutils, algorithm]
import ../../lib/search/temporal_bfs

const
    N = 20
    Cells = N*N
    Window = when defined(greedy): 0 else: 32

type
    Strip = tuple[start, step, half: int]
    Mask = array[Cells, bool]

var
    board: array[Cells, int]
    open: array[2, Mask]

proc prepare(): seq[int] =
    let data = stdin.readAll.splitWhitespace
    for u in 0..<Cells:
        board[u] = data[1+u].parseInt
        let (y,x) = (u div N,u mod N)
        open[0][u] = x+1 < N and data[1+Cells+y][x] == '0'
        open[1][u] = y+1 < N and data[1+Cells+N+y][x] == '0'
    # BFS 木の葉側から確定させ、未確定部分の連結性を保つ。
    var seen: Mask
    result.add(0)
    seen[0] = true
    var i = 0
    while i < result.len:
        let p = result[i]
        inc i
        for axis, step in [1,N]:
            for u in [p-step,p]:
                if u < 0 or not open[axis][u]: continue
                let v = 2*u+step-p
                if not seen[v]:
                    seen[v] = true
                    result.add(v)
    result.reverse()

proc apply[T](values: var array[Cells,T], a: Strip) =
    for j in 0..<a.half:
        let p = a.start+j*a.step
        swap(values[p],values[p+a.half*a.step])

proc after(p: int, a: Strip): int =
    let d = p-a.start
    if d < 0 or d >= 2*a.half*a.step or d mod a.step != 0: return p
    if d < a.half*a.step: p + a.half*a.step
    else: p - a.half*a.step

iterator candidates(p: int, fixed: Mask): tuple[dest: int, op: Strip] =
    for axis, step in [1,N]:
        var lo,hi = 0
        while p+lo*step >= step and open[axis][p+(lo-1)*step] and not fixed[p+(lo-1)*step]:
            dec lo
        while open[axis][p+hi*step] and not fixed[p+(hi+1)*step]:
            inc hi
        # 同じ位置に飛べる交換は一つだけ調べる。
        for k in 1..(hi-lo+1) div 2:
            let right = max(lo,1-k)
            let left = max(lo,1-2*k)
            if right+2*k-1 <= hi:
                yield (p+step*k,(p+step*right,step,k))
            if left <= -k and left+2*k-1 <= hi:
                yield (p-step*k,(p+step*left,step,k))

proc solve(order: seq[int]): seq[Strip] =
    var search: TemporalSearch[int,Strip,int]
    var fixed: Mask
    var locked: array[Window+1, Mask]
    var added: array[Window+1, Mask]
    var path: seq[Strip]
    for goal in order:
        let last = min(Window,result.len)
        let start = result.len-last
        locked[last] = fixed
        for t in countdown(last-1,0):
            let a = result[start+t]
            board.apply(a)
            locked[t] = locked[t+1]
            locked[t].apply(a)
        let src = board.find(goal)
        added = default(typeof(added))
        search.beginSearch((last+1)*Cells,src,src)
        for n in search.states():
            let (p,t) = (n.state,n.time)
            if t == last and p == goal:
                search.restore(path)
                result.setLen(start)
                for a in path:
                    board.apply(a)
                    result.add(a)
                break
            if t < last:
                let op = result[start+t]
                let v = p.after(op)
                search.push(v,(t+1)*Cells+v,t+1,0,op)
            for (v,a) in candidates(p,locked[t]):
                if added[t][v]: continue
                added[t][v] = true
                search.push(v,t*Cells+v,t,1,a)
        doAssert board[goal] == goal
        fixed[goal] = true

when isMainModule:
    let order = prepare()
    for a in solve(order):
        let (r,c) = (a.start div N,a.start mod N)
        if a.step == 1: echo "H ",r," ",c," 1 ",2*a.half
        else: echo "V ",r," ",c," ",2*a.half," 1"

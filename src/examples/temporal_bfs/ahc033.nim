# AHC033: 大クレーンの貪欲経路を予約し、小クレーンに同時搬出を割り当てる。
import std/[strutils, sequtils]
import ../../lib/search/temporal_bfs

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

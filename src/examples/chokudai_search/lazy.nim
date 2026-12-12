{.define: chokudaiLazy.}
import ../../lib/search/chokudai_search

# 原点から全地点を1回ずつ訪れる。帰り道は不要。距離はマンハッタン距離。
const points = [(0, 0), (4, 0), (0, 3), (4, 3), (1, 0)]
type
    State = object
        pos, cost: int
        visited: uint64
        isFinished: bool
    Action = int
    Frontier = ChokudaiFrontier[Action, int]

template evaluate(s: State): int = s.cost
template bit(i: int): uint64 = 1'u64 shl i

proc distance(i, j: int): int =
    abs(points[i][0]-points[j][0]) + abs(points[i][1]-points[j][1])

# 初期状態以外では、キューから取り出して展開する時だけ適用する。
proc moveForward(s: var State, dest: Action) =
    doAssert (s.visited and bit(dest)) == 0
    s.cost += distance(s.pos, dest)
    s.pos = dest
    s.visited = s.visited or bit(dest)

proc expand(s: var State, f: var Frontier) =
    for dest in 1..<points.len:
        if (s.visited and bit(dest)) != 0: continue
        # 評価値とキーを親から直接求める。仮適用も巻き戻しも不要。
        let cost = s.cost + distance(s.pos, dest)
        let key = (s.visited or bit(dest)) * uint64(points.len) + uint64(dest)
        f.push(dest, cost, key)

defineChokudaiSearch(search, State, Action, int)

when isMainModule:
    let initial = State(visited: bit(0))
    let ans = search(initial, maxTurns = points.len-1, width = 2, capacity = 16,
        timeLimitSec = Inf, maxRounds = 10)
    echo ans.score, " ", ans.actions
    # 最終層の手は探索中に適用されないが、復元した操作列には含まれる。
    var replay = initial
    for action in ans.actions: replay.moveForward(action)
    doAssert replay.visited == bit(points.len)-1
    doAssert replay.cost == ans.score and ans.score == 11

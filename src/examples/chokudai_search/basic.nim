# 遅延生成を使う場合は次の行を有効化する。
# {.define: chokudaiLazy.}
import ../../lib/search/chokudai_search

# 初手では安い経路が、最後まで進むと高くなる例。
type
    Action = int
    State = object
        pos, cost: int
        isFinished: bool
    Frontier = ChokudaiFrontier[Action, int]

const edges = [(src: 0, dst: 1, cost: 1), (0, 2, 3), (1, 3, 9), (2, 3, 1)]
template evaluate(s: State): int = s.cost
template getHash(s: State): uint64 = uint64(s.pos)

proc moveForward(s: var State, action: Action) =
    let e = edges[action]
    doAssert s.pos == e.src
    s.pos = e.dst
    s.cost += e.cost
    s.isFinished = s.pos == 3

proc moveBackward(s: var State, action: Action) =
    let e = edges[action]
    doAssert s.pos == e.dst
    s.pos = e.src
    s.cost -= e.cost
    s.isFinished = false

proc expand(s: var State, frontier: var Frontier) =
    for action, e in edges:
        if e.src == s.pos: s.pushCandidate(frontier, action)

defineChokudaiSearch(search, State, Action, int)

when isMainModule:
    let first = search(State(), maxTurns = 2, maxRounds = 1, timeLimitSec = Inf)
    let best = search(State(), maxTurns = 2, maxRounds = 2, timeLimitSec = Inf)
    echo first.score, " ", first.actions # 10 @[0, 2]
    echo best.score, " ", best.actions   # 4 @[1, 3]
    doAssert first.score == 10 and first.stop == chokudaiRoundLimit
    doAssert best.finished and best.score == 4 and best.actions == @[1, 3]

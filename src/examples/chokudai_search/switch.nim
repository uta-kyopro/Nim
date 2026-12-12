# どれか1行だけ有効化する。全てコメントなら差分移動のChokudaiサーチ。
# {.define: chokudaiLazy.}
# {.define: useTourBeam.}
# {.define: useSkipTourBeam.}

# 問題ごとの型。3手で目標値に近づける。
type
    CostType = int
    HashType = uint64
    Action = int
    State = object
        pos, target: int
        isFinished: bool # 固定ターンなのでfalseのまま。

when (defined(useTourBeam) and defined(useSkipTourBeam)) or
        (defined(chokudaiLazy) and (defined(useTourBeam) or defined(useSkipTourBeam))):
    {.error: "choose one search engine".}
when defined(useTourBeam):
    import ../../lib/search/tour_beam_core
    type Frontier = TourBeamFrontier[Action, CostType, HashType]
elif defined(useSkipTourBeam):
    import ../../lib/search/skip_tour_beam_core
    type Frontier = SkipTourBeamFrontier[Action, CostType, HashType]
else:
    import ../../lib/search/chokudai_search
    type Frontier = ChokudaiFrontier[Action, CostType]

# 問題ごとに編集する5関数。方式を切り替えてもそのまま使う。
template evaluate(s: State): CostType = abs(s.target-s.pos)
template getHash(s: State): HashType = uint64(s.pos)

proc moveForward(s: var State, action: Action) =
    s.pos += action

proc moveBackward(s: var State, action: Action) =
    s.pos -= action

proc expand(s: var State, frontier: var Frontier) =
    for action in [1, 4, 6]:
        s.pushCandidate(frontier, action)

# 探索条件。ビーム幅と1周の展開数は別に指定する。
when defined(useTourBeam):
    defineTourBeam(tourBeam, State, Action, CostType, HashType)
    template search(initial: State, turns: int): untyped =
        tourBeam(initial, beamWidth = 16, maxTurns = turns)
elif defined(useSkipTourBeam):
    defineSkipTourBeam(skipTourBeam, State, Action, CostType, HashType)
    template search(initial: State, turns: int): untyped =
        skipTourBeam(initial, beamWidth = 16, maxTurns = turns)
else:
    defineChokudaiSearch(chokudaiSearch, State, Action, CostType)
    template search(initial: State, turns: int): untyped =
        chokudaiSearch(initial, maxTurns = turns, width = 2, capacity = 16,
            maxRounds = 10, timeLimitSec = Inf)

when isMainModule:
    let initial = State(target: 11)
    let answer = search(initial, 3)
    var replay = initial
    for action in answer.actions: replay.moveForward(action)
    doAssert answer.turns == 3 and replay.pos == 11 and answer.score == 0
    echo answer.score, " ", answer.actions

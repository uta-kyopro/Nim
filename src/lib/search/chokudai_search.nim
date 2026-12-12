## ターン別の優先度付きキューを浅い順に何周も巡回する。盤面の遅延生成と差分移動に対応。
include ../header

when not declared ChokudaiSearchModule:
    const ChokudaiSearchModule* = true
    # import前の {.define: chokudaiLazy.} または -d:chokudaiLazy で遅延生成を選ぶ。
    const ChokudaiLazyDefault* = defined(chokudaiLazy)

    type
        ChokudaiStop* = enum
            chokudaiExhausted, chokudaiRoundLimit, chokudaiTimeout
        ChokudaiResult*[Action, Score] = object
            actions*: seq[Action]
            score*: Score
            turns*, rounds*, expanded*: int
            finished*: bool
            stop*: ChokudaiStop
        ChokudaiPath[A] = ref object
            parent: ChokudaiPath[A]
            action: A
            depth: int # 消費ターン数と区別し、共通祖先を探す際に使う。
        ChokudaiBoard[T] = ref object of RootObj
            state: T
        ChokudaiEntry[A, S] = object
            path: ChokudaiPath[A]
            # 盤面は未展開の間だけ必要。解復元用の親リンクには含めない。
            source: RootRef
            score: S
            order: int
            minimize, keyed: bool
            key: uint64

    template chokudaiBetter(a, b, minimize: typed): bool =
        (if minimize: a < b else: b < a)

    proc `<`[A, S](a, b: ChokudaiEntry[A, S]): bool =
        if chokudaiBetter(a.score, b.score, a.minimize): return true
        if chokudaiBetter(b.score, a.score, a.minimize): return false
        a.order < b.order

    include ../collections/interval_heap

    type
        ChokudaiLayer[A, S] = object
            queue: IntervalHeap[ChokudaiEntry[A, S]]
            pending: Table[uint64, tuple[score: S, order: int]]
            count: int
        ChokudaiFrontier*[Action, Score] = object
            layers: seq[ChokudaiLayer[Action, Score]]
            current, best: ChokudaiPath[Action]
            board: RootRef
            turn, last, capacity, serial, bestTurn: int
            minimize, finished: bool
            bestScore: Score

    proc remainingTurns*[A, S](f: ChokudaiFrontier[A, S]): int =
        f.layers.high - f.turn

    # 同じキーを改善した場合、古い項目は取り出し時に無視する。
    proc live[A, S](layer: ChokudaiLayer[A, S], entry: ChokudaiEntry[A, S]): bool =
        not entry.keyed or layer.pending.getOrDefault(entry.key).order == entry.order

    proc take[A, S](layer: var ChokudaiLayer[A, S], worst: static[bool]): ChokudaiEntry[A, S] =
        while true:
            when worst: result = layer.queue.popMax()
            else: result = layer.queue.popMin()
            if layer.live(result): break
        if result.keyed: layer.pending.del(result.key)
        dec layer.count
        # 改善前の無効な候補だけが残っても、親の盤面を保持し続けない。
        if layer.count == 0: layer.queue.data.setLen(0)

    proc offer[A, S](f: var ChokudaiFrontier[A, S], action: A, score: S,
            key: uint64, keyed, finished: bool, step: int): bool =
        if step <= 0: raise newException(ValueError, "step must be positive")
        if step > f.remainingTurns: return false
        let turn = f.turn + step
        template makePath(): untyped =
            ChokudaiPath[A](parent: f.current, action: action, depth: f.current.depth+1)
        # 完了解を優先する。未完了の場合は最も先のターンでの最良解を保持する。
        let improve =
            if finished:
                not f.finished or chokudaiBetter(score, f.bestScore, f.minimize)
            else:
                not f.finished and (turn > f.bestTurn or
                    (turn == f.bestTurn and chokudaiBetter(score, f.bestScore, f.minimize)))
        if finished or turn == f.layers.high:
            if improve:
                f.finished = finished
                f.bestTurn = turn
                f.bestScore = score
                f.best = makePath()
            return improve

        template layer: untyped = f.layers[turn]
        var old: tuple[score: S, order: int]
        if keyed: old = layer.pending.getOrDefault(key)
        if old.order != 0:
            if not chokudaiBetter(score, old.score, f.minimize): return false
        elif f.capacity > 0 and layer.count == f.capacity:
            while not layer.live(layer.queue.getMax()): layer.queue.popMax()
            if not chokudaiBetter(score, layer.queue.getMax().score, f.minimize): return false
            discard layer.take(true)
        if old.order == 0: inc layer.count
        inc f.serial
        let path = makePath()
        if keyed: layer.pending[key] = (score, f.serial)
        layer.queue.push(ChokudaiEntry[A, S](path: path, source: f.board, score: score, order: f.serial,
            minimize: f.minimize, keyed: keyed, key: key))
        # キーの改善が多くても無効な経路を無制限に保持しない。
        if layer.queue.data.len > 2*layer.count + 16:
            var fresh = initIntervalHeap[ChokudaiEntry[A, S]]()
            for entry in layer.queue.data:
                if layer.live(entry): fresh.push(entry)
            swap(fresh, layer.queue)
        f.last = max(f.last, turn)
        if improve:
            f.best = path
            f.bestTurn = turn
            f.bestScore = score
        true

    proc push*[A, S](f: var ChokudaiFrontier[A, S], action: A, score: S,
            key: uint64, finished = false, step = 1): bool {.discardable.} =
        f.offer(action, score, key, true, finished, step)

    proc push*[A, S](f: var ChokudaiFrontier[A, S], action: A, score: S,
            finished = false, step = 1): bool {.discardable.} =
        f.offer(action, score, 0, false, finished, step)

    proc pushCandidate*[T, A, S](state: var T, f: var ChokudaiFrontier[A, S],
            action: A, step = 1): bool {.discardable.} =
        mixin moveForward, moveBackward, evaluate, getHash
        if step <= 0: raise newException(ValueError, "step must be positive")
        if step > f.remainingTurns: return false
        state.moveForward(action)
        let score = state.evaluate()
        let finished = state.isFinished
        when compiles(state.getHash()):
            let key = state.getHash()
            state.moveBackward(action)
            f.push(action, score, key, finished, step)
        else:
            state.moveBackward(action)
            f.push(action, score, finished, step)

    # 現在地と移動先を同じ深さにそろえ、共通祖先を経由して差分だけ適用する。
    proc moveChokudai[T, A](state: var T, current: var ChokudaiPath[A],
            target: ChokudaiPath[A], stack: var seq[ChokudaiPath[A]]) =
        mixin moveForward, moveBackward
        var dest = target
        stack.setLen(0)
        while current != dest:
            if current.depth >= dest.depth:
                state.moveBackward(current.action)
                current = current.parent
            else:
                stack.add(dest)
                dest = dest.parent
        for i in countdown(stack.high, 0): state.moveForward(stack[i].action)
        current = target

    proc runChokudaiSearch*[State, Action, Score](initial: State, maxTurns: int,
            width = 1, timeLimitSec = 1.9, maxRounds = int.high, capacity = 0,
            minimize = true, lazy: static[bool] = ChokudaiLazyDefault): ChokudaiResult[Action, Score] =
        mixin evaluate, expand, moveForward, copyState
        if maxTurns < 0 or maxTurns == int.high or width <= 0 or capacity < 0 or
                maxRounds < 0 or not (timeLimitSec >= 0):
            raise newException(ValueError, "invalid Chokudai search limits")
        let started = getMonoTime()
        when lazy:
            template cloneBoard(s: untyped): untyped =
                when compiles(s.copyState()): s.copyState()
                else: s
            let initialBoard = ChokudaiBoard[State](state: cloneBoard(initial))
            template state: untyped = initialBoard.state
        else:
            var state = initial
            var stack: seq[ChokudaiPath[Action]]
        result.score = state.evaluate()
        result.finished = state.isFinished
        if result.finished or maxTurns == 0: return
        let root = ChokudaiPath[Action]()
        var f = ChokudaiFrontier[Action, Score](current: root, best: root,
            bestScore: result.score, capacity: capacity, minimize: minimize,
            layers: newSeq[ChokudaiLayer[Action, Score]](maxTurns+1))
        f.layers[0].queue.push(ChokudaiEntry[Action, Score](path: root, score: result.score,
            minimize: minimize))
        f.layers[0].count = 1
        var first = 0
        block search:
            while first <= f.last:
                if result.rounds == maxRounds:
                    result.stop = chokudaiRoundLimit
                    break
                inc result.rounds
                f.turn = first
                # 展開で先の層が増えるため、巡回中も上限を読み直す。
                while f.turn <= f.last:
                    for _ in 0..<width:
                        if f.layers[f.turn].count == 0: break
                        if timeLimitSec != Inf and float(getMonoTime().ticks-started.ticks) * 1e-9 >= timeLimitSec:
                            result.stop = chokudaiTimeout
                            break search
                        let entry = f.layers[f.turn].take(false)
                        when lazy:
                            # 同じ親の全候補で盤面を共有し、取り出した子だけを実体化する。
                            f.current = entry.path
                            var board: ChokudaiBoard[State]
                            if f.turn == 0:
                                board = initialBoard
                            else:
                                let parent = ChokudaiBoard[State](entry.source)
                                board = ChokudaiBoard[State](state: cloneBoard(parent.state))
                                board.state.moveForward(entry.path.action)
                            f.board = board
                            board.state.expand(f)
                            f.board = nil
                        else:
                            state.moveChokudai(f.current, entry.path, stack)
                            state.expand(f)
                        inc result.expanded
                    if first == f.turn and f.layers[first].count == 0: inc first
                    inc f.turn
        result.score = f.bestScore
        result.turns = f.bestTurn
        result.finished = f.finished
        result.actions = newSeq[Action](f.best.depth)
        var node = f.best
        for i in countdown(result.actions.high, 0):
            result.actions[i] = node.action
            node = node.parent

    template defineChokudaiSearch*(name, State, Action, Score: untyped) =
        template name(initial: State, maxTurns: int, width = 1, timeLimitSec = 1.9,
                maxRounds = int.high, capacity = 0, minimize = true,
                lazy: static[bool] = ChokudaiLazyDefault): ChokudaiResult[Action, Score] =
            runChokudaiSearch[State, Action, Score](initial, maxTurns, width,
                timeLimitSec, maxRounds, capacity, minimize, lazy)

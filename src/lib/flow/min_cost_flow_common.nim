
include ../header

# 記号:
#   V = 頂点数, E = addEdgeで追加した辺数, I = 増加路を流した回数
#   1回の増加でボトルネック容量まで流すため、Iは要求流量以下になる。
# 共通API:
#   init: O(V), addEdge: amortized O(1), getEdge: O(1), edges: O(E)
# 計算量: initialPotential は O(VE)、1回の augment は O(V)。
when not declared MinCostFlowCommonModule:
    const MinCostFlowCommonModule = true

    type
        FlowCap = int
        FlowCost = int
        FlowResult = tuple[flow: FlowCap, cost: FlowCost]

        MinCostFlowEdge = object
            src, dst: int
            capacity, flow: FlowCap
            cost: FlowCost

        # 逆辺やポテンシャル差は int の範囲を超えるため、内部では int の倍幅で計算する。
        FlowDistance = object
            upper: int
            lower: uint
        FlowAugmentation = tuple[flow: FlowCap, unitCost: FlowDistance]
        ResidualCostEdge = object
            dst, rev: int
            cap: FlowCap
            cost: FlowDistance

        MinCostFlowData = object
            graph: seq[seq[ResidualCostEdge]]
            positions: seq[(int, int)]

    const
        FlowCostInf = high(FlowCost)
        FlowZero = FlowDistance()
        FlowDistanceInf = FlowDistance(upper: high(int), lower: high(uint))

    proc flowDistance(cost: FlowCost): FlowDistance =
        FlowDistance(upper: -ord(cost < 0), lower: cast[uint](cost))

    proc `<`(a, b: FlowDistance): bool =
        if a.upper != b.upper: a.upper < b.upper else: a.lower < b.lower

    proc `+`(a, b: FlowDistance): FlowDistance =
        result.lower = a.lower + b.lower
        result.upper = a.upper + b.upper + ord(result.lower < a.lower)

    proc `-`(a, b: FlowDistance): FlowDistance =
        result.lower = a.lower - b.lower
        result.upper = a.upper - b.upper - ord(a.lower < b.lower)

    proc initMinCostFlowData(nodeCount: Natural): MinCostFlowData =
        result.graph = newSeq[seq[ResidualCostEdge]](nodeCount)

    proc len(self: MinCostFlowData): int = self.graph.len

    proc addEdge(self: var MinCostFlowData, src, dst: int,
        capacity: FlowCap, cost: FlowCost): int =
        when defined(debug):
            assert src in 0..<self.len and dst in 0..<self.len
            assert capacity >= 0, "min-cost-flow capacity must be nonnegative"
        result = self.positions.len
        let srcIndex = self.graph[src].len
        let dstIndex = self.graph[dst].len + ord(src == dst)
        self.positions.add((src, srcIndex))
        self.graph[src].add(ResidualCostEdge(
            dst: dst, rev: dstIndex, cap: capacity, cost: flowDistance(cost)))
        self.graph[dst].add(ResidualCostEdge(
            dst: src, rev: srcIndex, cap: 0, cost: FlowZero - flowDistance(cost)))

    proc getEdge(self: MinCostFlowData, edgeIndex: int): MinCostFlowEdge =
        when defined(debug):
            assert edgeIndex in 0..<self.positions.len
        let (src, index) = self.positions[edgeIndex]
        let edge = self.graph[src][index]
        let reverse = self.graph[edge.dst][edge.rev]
        result = MinCostFlowEdge(src: src, dst: edge.dst,
            capacity: edge.cap + reverse.cap, flow: reverse.cap,
            cost: cast[FlowCost](edge.cost.lower))

    proc edges(self: MinCostFlowData): seq[MinCostFlowEdge] =
        result = newSeqOfCap[MinCostFlowEdge](self.positions.len)
        for i in 0..<self.positions.len: result.add(self.getEdge(i))

    proc augment(self: var MinCostFlowData, parentNode, parentEdge: seq[int],
        src, dst: int, limit: FlowCap): FlowAugmentation =
        var amount = limit
        var node = dst
        var unitCost = FlowZero
        while node != src:
            let prev = parentNode[node]
            let edgeIndex = parentEdge[node]
            amount = min(amount, self.graph[prev][edgeIndex].cap)
            unitCost = unitCost + self.graph[prev][edgeIndex].cost
            node = prev
        node = dst
        while node != src:
            let prev = parentNode[node]
            let edgeIndex = parentEdge[node]
            let reverseIndex = self.graph[prev][edgeIndex].rev
            self.graph[prev][edgeIndex].cap -= amount
            self.graph[node][reverseIndex].cap += amount
            node = prev
        (amount, unitCost)

    proc initialPotential(self: MinCostFlowData, src: int): seq[FlowDistance] =
        # 到達可能な負コスト辺に対応するためBellman–Fordを一度実行する。
        var hasNegativeEdge = false
        for adjacency in self.graph:
            for edge in adjacency:
                if edge.cap > 0 and edge.cost < FlowZero:
                    hasNegativeEdge = true
                    break
            if hasNegativeEdge: break
        if not hasNegativeEdge:
            return newSeq[FlowDistance](self.len)
        result = newSeqWith(self.len, FlowDistanceInf)
        result[src] = FlowZero
        for iteration in 0..<self.len:
            var updated = false
            for node in 0..<self.len:
                if result[node] == FlowDistanceInf: continue
                for edge in self.graph[node]:
                    if edge.cap <= 0: continue
                    let nextDistance = result[node] + edge.cost
                    if nextDistance < result[edge.dst]:
                        result[edge.dst] = nextDistance
                        updated = true
                        when defined(debug):
                            assert iteration + 1 < self.len,
                                "negative cost cycle is reachable from source"
            if not updated: break
        for value in result.mitems:
            if value == FlowDistanceInf: value = FlowZero

    # 各折れ点の累積費用は int に収まること。差分だけが範囲を超える場合も
    # 下位ワードの積和を uint で求めれば、最終的な符号付きの値を復元できる。
    proc appendSlopePoint(points: var seq[FlowResult], previousUnitCost: var FlowDistance,
            amount: FlowAugmentation) =
        let old = points[^1]
        when defined(debug):
            let negative = amount.unitCost < FlowZero
            let magnitude = if negative: FlowZero - amount.unitCost else: amount.unitCost
            let available = if negative: cast[uint](old.cost) - cast[uint](low(FlowCost))
                else: uint(high(FlowCost)) - cast[uint](old.cost)
            doAssert magnitude.upper == 0 and magnitude.lower <= available div uint(amount.flow),
                "cumulative flow cost exceeds int"
        let cost = cast[uint](old.cost) + amount.unitCost.lower * uint(amount.flow)
        let next = (flow: old.flow + amount.flow, cost: cast[FlowCost](cost))
        if points.len >= 2 and previousUnitCost == amount.unitCost:
            points[^1] = next
        else:
            points.add(next)
        previousUnitCost = amount.unitCost

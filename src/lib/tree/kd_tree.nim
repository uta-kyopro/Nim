
include ../header

# 静的次元の点集合に対するKD-tree。
# 点は構築後不変で、検索結果には入力時のindexを返す。
# 計算量（平均）: 構築 O(n log n)、最近傍 O(log n)、k近傍 O(log n + k log k)。
# 半径・直方体検索は走査後に結果 m 件を O(m log m) でソートする。
# 整数座標の距離比較には整数を使い、返り値の距離二乗だけを float64 に丸める。
when not declared KdTreeModule:
    const KdTreeModule = true

    type
        KdPoint[K: static[int], T] = array[K, T]

        KdNode[K: static[int], T] = object
            point: KdPoint[K, T]
            originalIndex: int
            left, right: int
            axis: int

        KdTree[K: static[int], T: SomeNumber] = object
            nodes: seq[KdNode[K, T]]
            root: int

        KdNeighbor = tuple[index: int, distanceSquared: float64]
        # 64bit座標の差の二乗は最大128bit。K軸分の加算の繰り上がりも保持する。
        KdIntegerDistance = tuple[top, hi, lo: uint64]
        KdHeapItem[D] = object
            distance: D
            index: int

    proc `<`[D](a, b: KdHeapItem[D]): bool =
        # 最も遠い点を先頭に置き、同距離では入力順の遅い点から取り除く。
        if a.distance == b.distance: a.index > b.index
        else: a.distance > b.distance

    proc kdSquare(x: uint64): KdIntegerDistance =
        let a = x shr 32
        let b = x and 0xffffffff'u64
        let low = b * b
        if a == 0: return (0'u64, 0'u64, low)
        let cross = a * b
        result.lo = low + (cross shl 33)
        result.hi = a * a + (cross shr 31) + uint64(result.lo < low)

    proc kdRadiusBound(radius: float64): KdIntegerDistance =
        # 整数距離との比較には floor(radius²) を使う。仮数を先に二乗して
        # 境界のすぐ外側にある点が丸めによって含まれるのを防ぐ。
        if radius < 1.0: return
        if radius >= 18446744073709551616.0 * 4294967296.0:
            return (high(uint64), high(uint64), high(uint64))
        let (fraction, exponent) = frexp(radius)
        result = kdSquare(uint64(fraction * 9007199254740992.0))
        for _ in 0..<2 * (53 - exponent):
            result.lo = (result.lo shr 1) or (result.hi shl 63)
            result.hi = result.hi shr 1
        for _ in 0..<2 * (exponent - 53):
            result.top = (result.top shl 1) or (result.hi shr 63)
            result.hi = (result.hi shl 1) or (result.lo shr 63)
            result.lo = result.lo shl 1

    proc kdAxisSquared[T](a, b: T): auto =
        when T is SomeInteger:
            # 大小を元の型で判定し、符号をまたぐ差も符号なしで正確に取る。
            let x = cast[uint64](a)
            let y = cast[uint64](b)
            kdSquare(if a < b: y - x else: x - y)
        else:
            let d = float64(a) - float64(b)
            d * d

    proc kdDistance[K, T](a, b: KdPoint[K, T]): auto =
        var total: typeof(kdAxisSquared(a[0], b[0]))
        for axis in 0..<K:
            let term = kdAxisSquared(a[axis], b[axis])
            when T is SomeInteger:
                total.lo += term.lo
                let carry = uint64(total.lo < term.lo)
                let upper = term.hi + carry
                total.hi += upper
                total.top += uint64(total.hi < upper)
            else:
                total += term
        total

    proc kdFloat(d: KdIntegerDistance): float64 =
        const base = 18446744073709551616.0
        (float64(d.top) * base + float64(d.hi)) * base + float64(d.lo)

    template kdFloat(d: float64): float64 = d

    proc squaredDistance[K, T](a, b: KdPoint[K, T]): float64 =
        kdFloat(kdDistance(a, b))

    proc pointLess[K, T](points: openArray[KdPoint[K, T]],
        a, b, axis: int): bool =
        if points[a][axis] != points[b][axis]:
            points[a][axis] < points[b][axis]
        else:
            a < b

    proc selectKth[K, T](points: openArray[KdPoint[K, T]],
        indices: var seq[int], first, last, kth, axis: int) =
        # [first,last)のkthへquickselect。median-of-threeでpivotを選ぶ。
        var left = first
        var right = last
        while right - left > 1:
            let middle = (left + right) shr 1
            if points.pointLess(indices[middle], indices[left], axis):
                swap(indices[middle], indices[left])
            if points.pointLess(indices[right-1], indices[left], axis):
                swap(indices[right-1], indices[left])
            if points.pointLess(indices[right-1], indices[middle], axis):
                swap(indices[right-1], indices[middle])
            let pivotIndex = indices[middle]
            swap(indices[middle], indices[right-1])
            var store = left
            for i in left..<right-1:
                if points.pointLess(indices[i], pivotIndex, axis):
                    swap(indices[store], indices[i])
                    store.inc
            swap(indices[store], indices[right-1])
            if store == kth: return
            if kth < store: right = store
            else: left = store + 1

    proc initKdTree[K: static[int], T: SomeNumber](
        points: openArray[KdPoint[K, T]]): KdTree[K, T] =
        static: doAssert K > 0, "KD-tree dimension must be positive"
        result.root = -1
        if points.len == 0: return
        let storedPoints = @points
        var builtNodes = newSeqOfCap[KdNode[K, T]](points.len)
        var indices = (0..<points.len).toSeq()

        proc build(first, last, depth: int): int =
            if first >= last: return -1
            let axis = depth mod K
            let middle = (first + last) shr 1
            storedPoints.selectKth(indices, first, last, middle, axis)
            result = builtNodes.len
            builtNodes.add(KdNode[K, T](
                point: storedPoints[indices[middle]],
                originalIndex: indices[middle], left: -1, right: -1,
                axis: axis))
            let left = build(first, middle, depth + 1)
            let right = build(middle + 1, last, depth + 1)
            builtNodes[result].left = left
            builtNodes[result].right = right

        result.root = build(0, points.len, 0)
        result.nodes = move(builtNodes)

    proc len[K, T](self: KdTree[K, T]): int = self.nodes.len

    proc nearest[K, T](self: KdTree[K, T],
        query: KdPoint[K, T]): KdNeighbor =
        if self.root < 0: return (-1, Inf)
        result = (-1, Inf)
        type D = typeof(kdDistance(query, query))
        var best: D
        var stack = @[(self.root, default(D))]
        while stack.len > 0:
            let (node, lowerBound) = stack.pop()
            if node < 0 or (result.index >= 0 and lowerBound > best): continue
            let current = self.nodes[node]
            let distance = kdDistance(current.point, query)
            if result.index < 0 or distance < best or
                    (distance == best and current.originalIndex < result.index):
                best = distance
                result.index = current.originalIndex
            let axis = current.axis
            let leftFirst = query[axis] < current.point[axis]
            let bound = kdAxisSquared(query[axis], current.point[axis])
            if bound <= best:
                stack.add(((if leftFirst: current.right else: current.left), bound))
            stack.add(((if leftFirst: current.left else: current.right), default(D)))
        result.distanceSquared = kdFloat(best)

    proc kNearest[K, T](self: KdTree[K, T], query: KdPoint[K, T],
        count: Natural): seq[KdNeighbor] =
        if count == 0 or self.root < 0: return
        let limit = min(count, self.nodes.len)
        type D = typeof(kdDistance(query, query))
        var heap = initHeapQueue[KdHeapItem[D]]()
        var stack = @[(self.root, default(D))]
        while stack.len > 0:
            let (node, lowerBound) = stack.pop()
            if node < 0 or (heap.len == limit and lowerBound > heap[0].distance): continue
            let current = self.nodes[node]
            let candidate = KdHeapItem[D](distance: kdDistance(current.point, query),
                index: current.originalIndex)
            if heap.len < limit:
                heap.push(candidate)
            elif candidate > heap[0]:
                discard heap.pop()
                heap.push(candidate)
            let axis = current.axis
            let leftFirst = query[axis] < current.point[axis]
            let bound = kdAxisSquared(query[axis], current.point[axis])
            if heap.len < limit or bound <= heap[0].distance:
                stack.add(((if leftFirst: current.right else: current.left), bound))
            stack.add(((if leftFirst: current.left else: current.right), default(D)))
        result.setLen(heap.len)
        for i in countdown(heap.len-1, 0):
            let item = heap.pop()
            result[i] = (item.index, kdFloat(item.distance))

    proc radiusSearch[K, T](self: KdTree[K, T], query: KdPoint[K, T],
        radius: SomeNumber): seq[KdNeighbor] =
        if not (radius >= 0) or self.root < 0: return
        type D = typeof(kdDistance(query, query))
        when T is SomeInteger:
            when typeof(radius) is SomeInteger:
                let radiusSquared = kdSquare(uint64(radius))
            else:
                let radiusSquared = kdRadiusBound(float64(radius))
        else:
            let radiusSquared = float64(radius) * float64(radius)
        var matches: seq[(D, int)]
        var stack = @[self.root]
        while stack.len > 0:
            let node = stack.pop()
            if node < 0: continue
            let current = self.nodes[node]
            let distance = kdDistance(current.point, query)
            if distance <= radiusSquared: matches.add((distance, current.originalIndex))
            let axis = current.axis
            let crosses = kdAxisSquared(query[axis], current.point[axis]) <= radiusSquared
            if crosses or query[axis] < current.point[axis]: stack.add(current.left)
            if crosses or query[axis] >= current.point[axis]: stack.add(current.right)
        matches.sort()
        result = newSeqOfCap[KdNeighbor](matches.len)
        for (distance, index) in matches: result.add((index, kdFloat(distance)))

    proc rangeSearch[K, T](self: KdTree[K, T],
        lower, upper: KdPoint[K, T]): seq[int] =
        # 各軸についてlower <= point <= upperの閉区間検索。
        var stack = @[self.root]
        while stack.len > 0:
            let node = stack.pop()
            if node < 0: continue
            let current = self.nodes[node]
            var inside = true
            for axis in 0..<K:
                if current.point[axis] < lower[axis] or
                    current.point[axis] > upper[axis]:
                    inside = false
                    break
            if inside: result.add(current.originalIndex)
            let axis = current.axis
            if lower[axis] <= current.point[axis]: stack.add(current.left)
            if current.point[axis] <= upper[axis]: stack.add(current.right)
        result.sort()

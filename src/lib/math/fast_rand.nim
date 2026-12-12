## AHC用のスカラー乱数器。seed 0も有効。暗号用途には使わない。
when not declared FastRandModule:
    const FastRandModule* = true
    import std/tables

    type FastRng* = object
        state: uint64

    template initFastRng*(seed: uint64 = 0): FastRng = FastRng(state: seed)

    # SplitMix64。符号なし演算は 2^64 を法とする。
    proc nextUint64*(rng: var FastRng): uint64 =
        rng.state += 0x9E3779B97F4A7C15'u64
        var z = rng.state
        z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
        z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
        z xor (z shr 31)

    template nextUint32*(rng: var FastRng): uint32 =
        uint32(rng.nextUint64() shr 32)

    template randFloat*(rng: var FastRng): float64 =
        float64(rng.nextUint64() shr 11) * (1.0 / 9007199254740992.0)

    proc chance*(rng: var FastRng, probability: float64): bool =
        if not (probability >= 0.0 and probability <= 1.0):
            raise newException(ValueError, "probability must be in [0, 1]")
        rng.randFloat() < probability

    proc fastBelow(rng: var FastRng, width: uint64): uint64 =
        if width == 1: return 0
        if width == 0: return rng.nextUint64() # int64.low..int64.high の全域
        if width <= (1'u64 shl 32):
            # 64bit積の上位32bitを使い、各値への対応数が揃わない余りだけを棄却する。
            var product = uint64(rng.nextUint32()) * width
            const mask = 0xFFFFFFFF'u64
            if (product and mask) < width:
                let threshold = (1'u64 shl 32) mod width
                while (product and mask) < threshold:
                    product = uint64(rng.nextUint32()) * width
            return product shr 32
        var x = rng.nextUint64()
        let threshold = (0'u64 - width) mod width
        while x < threshold: x = rng.nextUint64()
        x mod width

    # randrange(n) は上端を含まず、rand(n) と rand(a..b) は上端を含む。
    proc randrange*(rng: var FastRng, n: int): int =
        if n <= 0: raise newException(ValueError, "n must be positive")
        int(rng.fastBelow(uint64(n)))

    proc rand*(rng: var FastRng, maximum: int): int =
        if maximum < 0: raise newException(ValueError, "maximum must be nonnegative")
        int(rng.fastBelow(uint64(maximum) + 1))

    proc rand*(rng: var FastRng, bounds: Slice[int]): int =
        if bounds.a > bounds.b: raise newException(ValueError, "empty range")
        let first = cast[uint](bounds.a)
        let width = uint64(cast[uint](bounds.b) - first) + 1
        cast[int](first + uint(rng.fastBelow(width)))

    # 交換近傍用。0..<n から相異なる2添字を順序付きで引く。
    proc distinctPair*(rng: var FastRng, n: int): tuple[a, b: int] =
        if n < 2: raise newException(ValueError, "need at least two indices")
        result.a = rng.randrange(n)
        result.b = rng.randrange(n-1)
        if result.b >= result.a: inc result.b

    proc shuffle*[T](rng: var FastRng, values: var openArray[T]) =
        for i in countdown(values.high, 1):
            let j = rng.rand(i)
            swap(values[i], values[j])

    # 部分Fisher-Yates。入れ替えた位置だけを記録し、期待O(k)時間・O(k)領域。
    proc sampleIndices*(rng: var FastRng, n, k: int): seq[int] =
        if k < 0 or k > n: raise newException(ValueError, "require 0 <= k <= n")
        result = newSeq[int](k)
        var moved = initTable[int, int](k)
        for i in 0..<k:
            let last = n-1-i
            let j = rng.rand(last)
            result[i] = moved.getOrDefault(j, j)
            moved[j] = moved.getOrDefault(last, last)

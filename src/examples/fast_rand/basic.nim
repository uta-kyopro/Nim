import ../../lib/math/fast_rand

when isMainModule:
    var rng = initFastRng(42)
    var route = [0, 1, 2, 3, 4, 5]
    rng.shuffle(route)
    let (i, j) = rng.distinctPair(route.len)
    if rng.chance(0.5): swap(route[i], route[j])
    echo route
    echo rng.sampleIndices(1000, 4)
    echo rng.rand(-10..10)
    echo rng.randrange(10)
    echo rng.randFloat()

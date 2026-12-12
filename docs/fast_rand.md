# 高速乱数

[実装](../src/lib/math/fast_rand.nim) / [使用例](../src/examples/fast_rand/basic.nim)

SplitMix64を使うスカラー乱数器。AVX2は不要。seedの既定値は0で、同じseed・同じ呼び出し順なら再現できる。
状態は `uint64` 1個。コピーすれば続きの乱数列も同じになる。暗号用途には使わない。

```nim
import lib/math/fast_rand

var rng = initFastRng(42)
var route = @[2, 4, 1, 0, 3]
rng.shuffle(route)
let (i, j) = rng.distinctPair(route.len)
swap(route[i], route[j])
if rng.chance(0.1):
    echo rng.sampleIndices(100, 3)
```

| 呼び出し | 返り値・操作 |
|---|---|
| `rng.nextUint64()` / `rng.nextUint32()` | 64bit値 / 64bit値の上位32bit |
| `rng.randrange(n)` | `0..<n`。nは正 |
| `rng.rand(n)` | `0..n`。nは0以上 |
| `rng.rand(a..b)` | 両端を含む整数。負数も可 |
| `rng.randFloat()` | 上位53bitから作る0以上1未満の実数 |
| `rng.chance(p)` | `randFloat() < p`。pは0以上1以下 |
| `rng.distinctPair(n)` | `0..<n` の異なる2添字。nは2以上。割り当て不要 |
| `rng.sampleIndices(n, k)` | `0..<n` の異なるk添字を抽出順に返す。期待時間・領域O(k) |
| `rng.shuffle(a)` | 配列またはseqをその場で並べ替える。O(n) |

範囲の条件に違反すると `ValueError`。候補が1通りの整数生成は乱数を消費しない。
幅が2の32乗以下なら乗算の上位を使い、偏りを生む端数を棄却する。それより広い範囲では64bitの棄却法を使う。
2添字だけが必要な交換近傍では `distinctPair`、多数の添字を選ぶときは `sampleIndices` を使う。

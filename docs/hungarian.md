# Hungarian法

[実装](../src/lib/flow/hungarian.nim) / [使用例](../src/examples/hungarian/basic.nim)

人と仕事、駒と目標地点など、各要素を高々1回ずつ使う密な割当に向く。
行数をR、列数をCとすると、必ず `min(R, C)` 組を選ぶ。

```nim
import lib/flow/hungarian

let cost = @[@[4, 1, 3], @[2, 0, 5]]
let a = hungarian(cost)
echo a.cost       # 3
echo a.rowToCol   # @[1, 0]
echo a.colToRow   # @[1, 0, -1]
let b = hungarian(cost, minimize = false)
echo b.cost       # 9
```

- 行・列番号は0始まり。対応がない要素は `-1`。縦長でも入力と同じ向きで返す。
- 各行は長さが等しい0始まりの配列またはseq。空の行列・0列は合計0。行の長さが異なる場合は `ValueError`。
- 負の費用も指定できる。符号付き整数の合計は `int64`。推奨の `nim cpp` では[内部の128bit整数](int128.md)で費用差や合計を計算し、合計が範囲外なら `ValueError`。Cバックエンドでは中間値も `int64` に収める。
- 実数は有限値を入力し、合計は `float64`。中間値も有限の範囲で使う。丸め誤差を避けたい場合は単位をそろえて整数化する。
- 禁止辺や複数個の容量を直接指定する場合は最小費用流を使う。未割当にも費用を付けるなら、必要数のダミー行・列を足す。

小さい側を1要素ずつ増やし、ポテンシャルを更新しながら空き列までの増加路を探す。
時間は `O(min(R,C)^2 × max(R,C))`、補助領域は `O(R+C)`。転置行列のコピーは作らない。

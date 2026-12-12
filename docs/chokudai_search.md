# Chokudaiサーチ

[探索エンジン](../src/lib/search/chokudai_search.nim) / [差分移動の最小例](../src/examples/chokudai_search/basic.nim) / [遅延生成の巡回経路例](../src/examples/chokudai_search/lazy.nim)

ターンごとに未展開候補を残し、浅い層から順に各層の上位 `width` 件を展開する。
1周目に選ばなかった候補は2周目以降も試せる。初手の評価があまり当てにならず、まず1解を作ってから別の経路を試したいときに向く。

差分移動の最小例では、初手のコスト1と3のうち、1周目は1の方を選んで合計10になる。
2周目は残った3の方を選び、次の1を加えて合計4に改善する。

## プラグマで切り替える

遅延生成を使う場合は、最初の `import` より前に次の1行を置く。コメントアウトすると差分移動に戻る。

```nim
{.define: chokudaiLazy.}
import lib/search/chokudai_search
```

コンパイル時に `-d:chokudaiLazy` を付けても同じ。型を固定する `defineChokudaiSearch` と直接呼び出す `runChokudaiSearch` の両方に効く。
同一ビルド内で比較したい場合は、呼び出し時に `lazy = true` または `lazy = false` と明示して上書きできる。

### Tour系と同じ問題コードを使う

[切り替え用の例](../src/examples/chokudai_search/switch.nim)では先頭のプラグマを1行だけ有効化する。

| 設定 | 選ぶ探索 |
|---|---|
| 指定なし | Chokudaiサーチ・差分移動 |
| `{.define: chokudaiLazy.}` | Chokudaiサーチ・遅延生成 |
| `{.define: useTourBeam.}` | tourBeam |
| `{.define: useSkipTourBeam.}` | skipTourBeam |

`useTourBeam` と `useSkipTourBeam` はこの例でインポート先・`Frontier`・探索呼び出しを選ぶためのフラグ。
`State`（`isFinished: bool`）、`Action`、`evaluate`、`getHash`、`moveForward`、`moveBackward`、`expand` は4方式で共有できる。
`expand` 内では `s.pushCandidate(frontier, action)` または `frontier.push(action, score, key)` を使う。

共通例では1ターン遷移と `uint64` のHashを使用する。Tour系の `getLeaf`・`loadLeaf`・`moveBoardForward`・`moveBoardBackward` やグループ選抜はChokudaiサーチでは使わない。
`step` はskipTourBeamとChokudaiサーチで指定できる。探索順、途中完了の扱い、同点で選ぶ手順は方式ごとに異なる。

## 呼び出し

```nim
import lib/search/chokudai_search

# State、Action、evaluate、moveForward、moveBackward、expand を定義する。
defineChokudaiSearch(search, State, Action, int)
let answer = search(initial, maxTurns = 200, width = 2, capacity = 64,
    timeLimitSec = 1.8, minimize = false)
echo answer.score
echo answer.actions
```

型を固定せず `runChokudaiSearch[State, Action, Score](initial, ...)` と直接呼んでもよい。

| 引数 | 既定値 | 意味 |
|---|---:|---|
| `maxTurns` | 必須 | 消費ターン数の上限。0なら初期状態を返す |
| `width` | 1 | 1周につき各ターンで展開する最大件数。正の整数 |
| `capacity` | 0 | 各ターンの保留件数上限。0は無制限。満杯なら最悪候補をより良い候補で置換 |
| `timeLimitSec` | 1.9 | 探索開始からの秒数。0なら展開なし。`Inf` で時間判定を無効化 |
| `maxRounds` | `int.high` | 周回数の上限。比較実験では `timeLimitSec = Inf, maxRounds = 10` のように固定する |
| `minimize` | true | falseで最大化。同点は登録の早い候補を優先 |
| `lazy` | `defined(chokudaiLazy)` | 指定したときだけプラグマの設定を上書きするコンパイル時定数 |

時間は各候補の展開に入る前に確認する。移動や `expand` の途中では中断しないため、重い展開や出力の分だけ余裕を取る。
大きな分岐数では `capacity` を指定する。1周目の探索幅を狭くしても、保留件数は別に増える。

## 盤面の持ち方

### 遅延生成（`chokudaiLazy` を定義）

兄弟の候補は同じ親盤面を参照する。キューから取り出して展開する時にだけ、親を複製して `moveForward` を1回呼ぶ。
完了候補・最終ターンの候補は操作列に残せるが、展開しないため子の盤面は作らない。
候補の評価値を親から計算できるなら、次のように直接登録すると `moveBackward` は不要。

```nim
proc expand(s: var State, f: var ChokudaiFrontier[Action, int]) =
    for action in legalActions(s):
        let score = s.cost + deltaCost(s, action)
        f.push(action, score)
```

`pushCandidate` も使用可能。この場合は評価用の仮適用と巻き戻しが各候補で発生する。
親盤面は兄弟で共有するので `expand` を抜けるまでに元に戻す。
初期盤面と展開時の複製には通常の代入を使う。変更するref・ptrの参照先は `copyState(s: State): State` を定義して独立に複製する。
操作履歴と親盤面を分けて管理するため、解の復元用に全世代の盤面を残す必要はない。
ただし、保留中の候補が参照する親の数に応じてメモリが増える。固定の入力や長い巻き戻し履歴をStateに入れない方がよい。

### 差分移動（既定）

探索中に使う盤面は1つ。次の候補の共通祖先まで `moveBackward` で戻り、`moveForward` で進む。
1周に1件ずつ同じ枝をたどる場合や、盤面の複製が重い場合に向く。離れた枝を頻繁に行き来すると移動回数が増える。

## 問題ごとの実装

- `State` に `isFinished: bool` を持たせる。固定ターンなら常にfalseでよい。
- `evaluate(s)` は現在の評価値を返す。異なるターンで完了する解同士もこの値で比較するため、完了時には実際の目的値を返す。
- `moveForward(s, action)` で1操作進める。差分移動または `pushCandidate` を使う場合は `moveBackward(s, action)` で評価値、完了フラグ、Hashを含めて完全に戻す。
- `expand(s: var State, f: var ChokudaiFrontier[Action, Score])` で合法手を列挙し、`s.pushCandidate(f, action, step = 1)` を呼ぶ。仮適用・評価・巻き戻しを自動で行う。
- `getHash(s): uint64` を定義すると、同じ到達ターンに保留中の同じキーを1件に絞る。改善時は新しい候補へ置換する。取り出した後は同じキーを再登録できる。省略時は重複除去しない。
- 遷移後の情報を直接計算できる場合は `f.push(action, score, key, finished = done, step = 2)` で登録できる。キーを省略すれば重複除去しない。どちらの形式も `expand` 終了時に元の状態を保つ。
- `step` は正の消費ターン数。残りの `f.remainingTurns()` を超える候補は登録しない。

## 戻り値

完了した候補を見つけても探索は続く。完了解があればその最良、なければ最も先のターンに到達した候補の中で最良のものを返す。
最終ターンの候補と完了解は展開しない。途中解を提出できない問題では `finished` や `turns` を確認する。

- `score`、`actions`、`turns` は評価値、初期状態からの操作列、消費ターン数の合計。複数ターン遷移では `actions.len` と `turns` が異なる。
- `finished` は返した状態の完了フラグ。`stop` は候補切れ `chokudaiExhausted`、周回上限 `chokudaiRoundLimit`、時間切れ `chokudaiTimeout` のいずれか。
- `rounds` は開始した周回数、`expanded` は `expand` の呼び出し回数。

保留候補の管理には両端ヒープを使う。重複改善前の古い項目は取り出す際に捨て、溜まった場合はヒープを再構築する。

## AHC021での比較

公式入力0000〜0004を使い、1手・2手の混合遷移を最大2,600ターンまで探索した。
各行内で盤面と探索条件をそろえ、展開数、展開順の評価値・Hash・交換数から作ったダイジェスト、出力が両方式で一致した。
小さい盤面では座標と球番号を小さい整数型で保持し、巻き戻し履歴を外に出した。大きい盤面では履歴も含めてコピーした。

| State | 幅 | 周回数 | 各層の上限 | 差分移動 | 遅延生成 | 最大ワーキングセット（差分 / 遅延） |
|---:|---:|---:|---:|---:|---:|---:|
| 2,776 B | 2 | 8 | 16 | 179.66 ms | 88.97 ms | 27.9 / 120.5 MiB |
| 2,776 B | 1 | 8 | 16 | 31.67 ms | 44.80 ms | 25.0 / 81.4 MiB |
| 62,696 B | 2 | 2 | 4 | 38.53 ms | 141.86 ms | 17.7 / 383.2 MiB |

Windows x64、Nim 2.2.4、`nim cpp -d:release`。CPUを固定し、実行順を交互に変更。
小さい盤面は各4回、大きい盤面は各2回。探索時間は入力ごとの中央値の平均で、展開順のダイジェスト計算を含む。
メモリはプロセス全体の最大値。幅だけで優劣は決まらないため、実際のStateと遷移で比較する。

# チートシート

- [共通ヘッダーの入力](input.md)：整数・文字列・配列・タプルの読み込み
- [Segment Tree](segtree.md)：1点更新・区間集約
- [Lazy Segment Tree](lazysegtree.md)：区間更新・区間集約（頻出6パターン）
- [Wavelet Matrix](wavelet_matrix.md)：静的配列の区間順位・個数・前後検索（自作・座標圧縮対応）
- [Range Query](range_query.md)：AOJ DSL_2_A〜Iの全操作と使い分け
- [Hungarian法](hungarian.md)：長方形行列の最小費用割当・最大利益割当
- [高速乱数](fast_rand.md)：整数・実数・確率判定・近傍用の添字抽出
- [Chokudaiサーチ](chokudai_search.md)：ターン別の候補を繰り返し展開。盤面の遅延生成・差分移動に対応
- [Skip Beam Search](skip_beam.md)：regacyへ退避した差分更新ビームサーチ
- [Tour Beam Search](tour_beam.md)：経路配列を巡回する1ターン遷移専用の差分更新ビームサーチ（AHC073例）
- [Skip Tour Beam Search](skip_tour_beam.md)：ツアー配列で待機経路を保持する世代スキップ対応ビームサーチ（AHC021例）
- [Beam Search](beam_search.md)：regacyへ退避した通常のビームサーチ（AHC073例）
- [Simulated Annealing](simulated_annealing.md)：焼きなましの編集用テンプレートと順列ソートの例
- [外部ライブラリ](external_libraries.md)：bigints・bignum・regex・SATの使用例、再現した不具合と回避方法
- [128bit整数](int128.md)：C++のInt128・UInt128、入出力・型変換・debug時の検査
- [ビット盤面BFS](bitboard_bfs.md)：uint64・UInt128で行う4近傍・複数始点BFS

今後のビームサーチ改善対象はTour Beam Search・Skip Tour Beam Searchとする。

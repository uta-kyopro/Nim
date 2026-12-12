import ../../lib/flow/hungarian

when isMainModule:
    # 2人に3つの仕事から1つずつ割り当てる。余った仕事の担当者は -1。
    let cost = @[@[4, 1, 3], @[2, 0, 5]]
    let best = hungarian(cost)
    echo best.cost        # 3
    echo best.rowToCol    # @[1, 0]
    echo best.colToRow    # @[1, 0, -1]
    doAssert best.cost == 3 and best.rowToCol == @[1, 0]
    let profit = [[4.0, 2.0], [1.0, 0.0], [3.0, 5.0]]
    let maximum = hungarian(profit, minimize = false)
    doAssert maximum.cost == 9.0 and maximum.rowToCol == @[0, -1, 1]

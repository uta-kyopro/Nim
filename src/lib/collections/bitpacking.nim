
include ../header

# bit区切りでuintに複数値を格納, 取り出し
# 計算量: 固定幅フィールドの取得・更新はいずれも O(1)。
when not declared BitPackingModule:
    const BitPackingModule = true
    # n は下位から数えた 0 始まりのフィールド番号。幅 0 の値は常に 0。
    # 幅が int と同じときはビット列を符号付き int として返す。
    proc fieldMask[T: SomeUnsignedInt](n, bit: int): T =
        const width = sizeof(T) * 8
        when defined(debug):
            doAssert bit in 0..width and n >= 0
            doAssert bit == 0 or n < width div bit, "bit field exceeds storage"
        if bit == 0: return T(0)
        high(T) shr (width - bit)

    proc `[]`[T: SomeUnsignedInt](b: T, n, bit: int): int =
        let mask = fieldMask[T](n, bit)
        cast[int]((b shr (n * bit)) and mask)

    proc `[]=`[T: SomeUnsignedInt](b: var T, n, bit, v: int) =
        let mask = fieldMask[T](n, bit)
        let offset = n * bit
        b = (b and not (mask shl offset)) or ((cast[T](v) and mask) shl offset)

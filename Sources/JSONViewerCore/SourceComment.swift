enum SourceComment {
    static func end<Units: RandomAccessCollection>(in units: Units, from start: Int) -> Int?
    where Units.Element: FixedWidthInteger, Units.Index == Int {
        guard start + 1 < units.endIndex, units[start] == Units.Element(Byte.slash) else { return nil }
        var index = start + 2
        switch units[start + 1] {
        case Units.Element(Byte.slash):
            while index < units.endIndex, units[index] != Units.Element(Byte.lineFeed) { index += 1 }
            return index
        case Units.Element(Byte.asterisk):
            while index + 1 < units.endIndex {
                if units[index] == Units.Element(Byte.asterisk), units[index + 1] == Units.Element(Byte.slash) {
                    return index + 2
                }
                index += 1
            }
            return units.endIndex
        default:
            return nil
        }
    }
}

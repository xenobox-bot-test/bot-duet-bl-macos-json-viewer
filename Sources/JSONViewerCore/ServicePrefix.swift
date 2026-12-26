struct ServicePrefix {
    static let key = "service"
    private static let longestName = 64
    private static let bar = UInt8(ascii: "|")

    let text: String
    let end: Int

    init?(_ line: UnsafeBufferPointer<UInt8>) {
        let nameEnd = line.prefix(ServicePrefix.longestName + 1).firstIndex { !ServicePrefix.isNameByte($0) }
        guard let nameEnd, nameEnd > 0 else { return nil }
        var index = nameEnd
        while index < line.count, line[index] == Byte.space { index += 1 }
        guard index > nameEnd, index < line.count, line[index] == ServicePrefix.bar else { return nil }
        index += 1
        while index < line.count, line[index] == Byte.space { index += 1 }
        text = String(decoding: UnsafeBufferPointer(rebasing: line[..<nameEnd]), as: UTF8.self)
        end = index
    }

    private static func isNameByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), Byte.zero...Byte.nine,
             Byte.underscore, Byte.period, Byte.minus:
            return true
        default:
            return false
        }
    }
}

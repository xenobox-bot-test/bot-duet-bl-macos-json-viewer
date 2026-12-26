struct TimePrefix {
    static let key = "time"
    private static let dateLength = 10
    private static let shortestLength = 19
    private static let longestLength = 40

    let text: String
    let end: Int

    init?(_ line: UnsafeBufferPointer<UInt8>) {
        guard line.count > TimePrefix.shortestLength, (Byte.zero...Byte.nine).contains(line[0]),
              line[4] == Byte.minus, line[7] == Byte.minus else { return nil }
        let searchStart = line[TimePrefix.dateLength] == Byte.space ? TimePrefix.dateLength + 1 : TimePrefix.dateLength
        let searchEnd = min(line.count, TimePrefix.longestLength)
        guard let textEnd = line[searchStart..<searchEnd].firstIndex(of: Byte.space),
              textEnd >= TimePrefix.shortestLength else { return nil }
        let text = String(decoding: UnsafeBufferPointer(rebasing: line[..<textEnd]), as: UTF8.self)
        guard LogTime(text) != nil else { return nil }
        var index = textEnd
        while index < line.count, line[index] == Byte.space { index += 1 }
        self.text = text
        end = index
    }
}

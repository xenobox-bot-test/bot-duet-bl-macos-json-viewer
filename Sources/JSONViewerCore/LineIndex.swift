import Foundation

public struct LineIndex: Sendable {
    private struct Mark: Equatable {
        var offset: Int
        var breaks: Int
    }

    static let spacing = 65_536
    private static let bufferLength = 16_384
    private static let lineFeed: UInt16 = 10

    private var marks = [Mark(offset: 0, breaks: 0)]
    private var end = Mark(offset: 0, breaks: 0)

    public init() {}

    public var length: Int {
        end.offset
    }

    public var lineCount: Int {
        end.breaks + 1
    }

    public mutating func replace(_ range: Range<Int>, withLength newLength: Int, in content: NSString) {
        let growth = newLength - range.count
        let firstIndex = markIndex { $0.offset <= range.lowerBound }
        let first = marks[firstIndex]
        let nextIndex = marks[firstIndex...].firstIndex { $0.offset >= range.upperBound && $0.offset > first.offset }
        let next = nextIndex.map { marks[$0] } ?? end
        var scanned = [first]
        var breaks = first.breaks
        LineIndex.scan(first.offset..<(next.offset + growth), in: content) { offset, isLineFeed in
            if offset - scanned[scanned.count - 1].offset >= LineIndex.spacing {
                scanned.append(Mark(offset: offset, breaks: breaks))
            }
            if isLineFeed { breaks += 1 }
            return true
        }
        let addedBreaks = breaks - next.breaks
        let following = nextIndex.map { marks[$0...] } ?? []
        let moved = following.map { Mark(offset: $0.offset + growth, breaks: $0.breaks + addedBreaks) }
        marks.replaceSubrange(firstIndex..., with: scanned + moved)
        end = Mark(offset: end.offset + growth, breaks: end.breaks + addedBreaks)
    }

    public func line(at offset: Int, in content: NSString) -> Int {
        let offset = min(max(offset, 0), length)
        let mark = marks[markIndex { $0.offset <= offset }]
        var breaks = mark.breaks
        LineIndex.scan(mark.offset..<offset, in: content) { _, isLineFeed in
            if isLineFeed { breaks += 1 }
            return true
        }
        return breaks + 1
    }

    public func range(ofLine line: Int, in content: NSString) -> Range<Int> {
        let start = start(ofLine: min(max(line, 1), lineCount), in: content)
        var lineEnd = length
        LineIndex.scan(start..<length, in: content) { offset, isLineFeed in
            if isLineFeed { lineEnd = offset }
            return !isLineFeed
        }
        return start..<lineEnd
    }

    private func start(ofLine line: Int, in content: NSString) -> Int {
        guard line > 1 else { return 0 }
        let mark = marks[markIndex { $0.breaks < line - 1 }]
        var breaks = mark.breaks
        var start = length
        LineIndex.scan(mark.offset..<length, in: content) { offset, isLineFeed in
            guard isLineFeed else { return true }
            breaks += 1
            guard breaks == line - 1 else { return true }
            start = offset + 1
            return false
        }
        return start
    }

    private func markIndex(lastWhere isBefore: (Mark) -> Bool) -> Int {
        var low = 0
        var high = marks.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if isBefore(marks[middle]) {
                low = middle
            } else {
                high = middle
            }
        }
        return low
    }

    private static func scan(_ range: Range<Int>, in content: NSString, visit: (Int, Bool) -> Bool) {
        guard !range.isEmpty else { return }
        withUnsafeTemporaryAllocation(of: UInt16.self, capacity: min(bufferLength, range.count)) { buffer in
            guard let characters = buffer.baseAddress else { return }
            var start = range.lowerBound
            while start < range.upperBound {
                let count = min(buffer.count, range.upperBound - start)
                content.getCharacters(characters, range: NSRange(location: start, length: count))
                for index in 0..<count where !visit(start + index, characters[index] == lineFeed) { return }
                start += count
            }
        }
    }
}

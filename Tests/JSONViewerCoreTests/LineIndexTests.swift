import XCTest
@testable import JSONViewerCore

final class LineIndexTests: XCTestCase {
    private func check(_ index: LineIndex, _ content: NSString, _ name: String) {
        let lines = (content as String).components(separatedBy: "\n")
        XCTAssertEqual(index.length, content.length, name)
        XCTAssertEqual(index.lineCount, lines.count, name)
        var start = 0
        let step = max(1, lines.count / 10)
        for (number, line) in lines.enumerated() {
            let length = (line as NSString).length
            if number % step == 0 || number == lines.count - 1 {
                XCTAssertEqual(index.range(ofLine: number + 1, in: content), start..<(start + length), name)
                XCTAssertEqual(index.line(at: start, in: content), number + 1, name)
                XCTAssertEqual(index.line(at: start + length, in: content), number + 1, name)
            }
            start += length + 1
        }
    }

    func testCountsLines() {
        for text in ["", "a", "\n", "a\nb", "a\r\nb\n", "가나\n🙂\n\n끝"] {
            var index = LineIndex()
            let content = text as NSString
            index.replace(0..<0, withLength: content.length, in: content)
            check(index, content, text)
        }
    }

    func testClampsLinesOutsideText() {
        let content = "one\ntwo" as NSString
        var index = LineIndex()
        index.replace(0..<0, withLength: content.length, in: content)
        XCTAssertEqual(index.range(ofLine: 0, in: content), 0..<3)
        XCTAssertEqual(index.range(ofLine: 99, in: content), 4..<7)
        XCTAssertEqual(index.line(at: 99, in: content), 2)
        XCTAssertEqual(index.line(at: -1, in: content), 1)
    }

    func testFollowsEdits() {
        var generator = SystemRandomNumberGenerator()
        let content = NSMutableString()
        var index = LineIndex()
        for step in 0..<24 {
            let start = Int.random(in: 0...content.length, using: &generator)
            let longest = step % 3 == 0 ? content.length - start : min(20, content.length - start)
            let old = NSRange(location: start, length: Int.random(in: 0...longest, using: &generator))
            let lineLength = [3, 700, 90_000][step % 3]
            let line = String(repeating: "x", count: lineLength) + "\n"
            let text = String(repeating: line, count: Int.random(in: 0...(400_000 / lineLength).clamped(to: 0...400), using: &generator))
            content.replaceCharacters(in: old, with: text)
            index.replace(old.location..<NSMaxRange(old), withLength: (text as NSString).length, in: content)
            check(index, content, "step \(step), \(old), \(text.utf16.count)")
        }
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

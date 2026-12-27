import AppKit
import JSONViewerCore
import XCTest
@testable import JSONViewerUI

@MainActor
final class LogHighlightTests: XCTestCase {
    private func makeLog() throws -> LogModel {
        try XCTUnwrap(DocumentModel(text: "20:00:01 INFO user 42 paid\n20:00:02 WARN user 7 waits\n").log)
    }

    private func colored(_ string: NSAttributedString) -> [String] {
        var parts: [String] = []
        string.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            if value != nil { parts.append(string.attributedSubstring(from: range).string) }
        }
        return parts
    }

    func testGivesWordsTheirOwnColors() throws {
        let log = try makeLog()
        for word in ["user", " paid ", "user", "", "한글", "a", "b", "c", "d"] { log.highlight(word) }
        XCTAssertEqual(log.highlights.map(\.text), ["user", "paid", "한글", "a", "b", "c", "d"])
        XCTAssertEqual(log.highlights.map(\.colorIndex), [0, 1, 2, 3, 4, 5, 0])
        log.removeHighlight(log.highlights[1])
        log.highlight("again")
        XCTAssertEqual(log.highlights.last?.colorIndex, 1)
        for number in 0..<20 { log.highlight("word \(number)") }
        XCTAssertEqual(log.highlights.count, LogHighlight.limit)
    }

    func testTurnsTheKeywordIntoAColor() async throws {
        let log = try makeLog()
        log.keyword = "paid"
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.count, 1)
        log.highlightKeyword()
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.count, 2)
        XCTAssertEqual(log.highlights.map(\.text), ["paid"])
        let other = try makeLog()
        other.settings = log.settings
        XCTAssertEqual(other.highlights, log.highlights)
    }

    func testColorsEveryPlace() throws {
        let log = try makeLog()
        log.highlight("USER")
        log.highlight(#"/\d+/"#)
        let matchers = HighlightMatchers(log.highlights)
        let string = NSAttributedString(string: "한글 user 42, User 7 paid")
        XCTAssertEqual(colored(matchers.apply(to: string)), ["user", "42", "User", "7"])
        XCTAssertEqual(colored(matchers.apply(to: NSAttributedString(string: "none"))), [])
        XCTAssertEqual(colored(HighlightMatchers().apply(to: string)), [])
    }
}

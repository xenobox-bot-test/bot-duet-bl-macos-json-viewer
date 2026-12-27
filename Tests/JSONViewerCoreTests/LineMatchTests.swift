import XCTest
@testable import JSONViewerCore

final class LineMatchTests: XCTestCase {
    private func text(of match: LineMatch, in text: String) -> String {
        String(decoding: Array(text.utf8)[match.range], as: UTF8.self)
    }

    func testFindsLinesWithTheirPlaces() {
        let text = "{\n  \"이름\": \"Kim\",\n  \"port\": 80\n}\r\nkim 한글 KIM\n"
        let matches = KeywordMatcher("kim").lineMatches(in: text, limit: 10)
        XCTAssertEqual(matches.map(\.line), [2, 5])
        XCTAssertEqual(matches.map { self.text(of: $0, in: text) }, ["Kim", "kim"])
        XCTAssertEqual(matches[0].excerpt.map(\.text), ["\"이름\": \"", "Kim", "\","])
        XCTAssertEqual(matches[0].excerpt.map(\.isMatch), [false, true, false])
        XCTAssertEqual(KeywordMatcher("한글").lineMatches(in: text, limit: 10).map(\.line), [5])
        XCTAssertEqual(KeywordMatcher("/po.t|^kim/").lineMatches(in: text, limit: 10).map(\.line), [3, 5])
        XCTAssertEqual(KeywordMatcher("/x*/").lineMatches(in: text, limit: 10), [])
        XCTAssertEqual(KeywordMatcher("").lineMatches(in: text, limit: 10), [])
        XCTAssertEqual(KeywordMatcher("a").lineMatches(in: "", limit: 10), [])
    }

    func testFindsSeveralPlacesInALongLine() throws {
        let part = String(repeating: "가", count: 300) + "needle"
        let text = String(repeating: part, count: 5)
        let matches = KeywordMatcher("NEEDLE").lineMatches(in: text, limit: 4)
        XCTAssertEqual(matches.map(\.line), [1, 1, 1, 1])
        XCTAssertEqual(matches.map(\.range.lowerBound), [900, 1_806, 2_712, 3_618])
        let excerpt = try XCTUnwrap(matches.first).excerpt.map(\.text)
        XCTAssertEqual(excerpt[0], "…" + String(repeating: "가", count: 40))
        XCTAssertEqual(excerpt[2], String(repeating: "가", count: 160) + "…")
        let range = try XCTUnwrap(TextSearch.utf16Range(ofUTF8: matches[1].range, in: text))
        XCTAssertEqual((text as NSString).substring(with: NSRange(range)), "needle")
        XCTAssertNil(TextSearch.utf16Range(ofUTF8: 0..<100, in: "short"))
    }

    func testStopsAtTheLimit() {
        let text = String(repeating: "x\n", count: 50)
        XCTAssertEqual(KeywordMatcher("x").lineMatches(in: text, limit: 20).map(\.line), Array(1...20))
    }
}

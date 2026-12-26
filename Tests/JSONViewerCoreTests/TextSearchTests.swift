import XCTest
@testable import JSONViewerCore

final class TextSearchTests: XCTestCase {
    private func describe(_ text: String, _ query: String) -> [String] {
        TextSearch.segments(of: text, matching: query).map { $0.isMatch ? "<\($0.text)>" : $0.text }
    }

    func testSplitsAroundMatches() {
        XCTAssertEqual(describe("Error: no error", "error"), ["<Error>", ": no ", "<error>"])
        XCTAssertEqual(describe("한글 로그", "로그"), ["한글 ", "<로그>"])
        XCTAssertEqual(describe("aaa", "a"), ["<a>", "<a>", "<a>"])
        XCTAssertEqual(describe("none", "x"), ["none"])
        XCTAssertEqual(describe("none", ""), ["none"])
        XCTAssertEqual(describe("", "x"), [""])
    }

    func testMatchesRegularExpressionsBetweenSlashes() {
        func matcher(_ query: String) -> KeywordMatcher {
            KeywordMatcher(query)
        }
        XCTAssertTrue(matcher("/time(d )?out|refused/").matches("Connection Timed out"))
        XCTAssertTrue(matcher("/time(d )?out|refused/").matches("connection REFUSED"))
        XCTAssertFalse(matcher("/^refused/").matches("connection refused"))
        XCTAssertTrue(matcher(#"/\b5\d\d\b/"#).matches("한글 status 503"))
        XCTAssertTrue(matcher("/api/").matches("GET /api/users"))
        XCTAssertFalse(matcher("/api/").matches("GET api"))
        XCTAssertFalse(matcher("/a|b/").hasInvalidExpression)
        XCTAssertTrue(matcher("/(/").hasInvalidExpression)
        XCTAssertTrue(matcher("/(/").matches("text /(/ text"))
        let segments = matcher(#"/\d+|x*/"#).segments(of: "한글 12 and 345")
        XCTAssertEqual(segments.map { $0.isMatch ? "<\($0.text)>" : $0.text }, ["한글 ", "<12>", " and ", "<345>"])
    }

    func testFindsKeysAndScalarsInDocumentOrder() throws {
        let root = try JSONParser().parse(#"{"user":{"name":"Ann","id":7},"list":["USER-1",null,true]}"#)
        XCTAssertEqual(TreeSearch(query: "user").paths(in: root), [[0], [1, 0]])
        XCTAssertEqual(TreeSearch(query: "7").paths(in: root), [[0, 1]])
        XCTAssertEqual(TreeSearch(query: "nu").paths(in: root), [[1, 1]])
        XCTAssertEqual(TreeSearch(query: "").paths(in: root), [])
        XCTAssertEqual(TreeSearch(query: "/^(id|ann)$/").paths(in: root), [[0, 0], [0, 1]])
        XCTAssertEqual(TreeSearch(query: "u", limit: 1).paths(in: root).count, 1)
    }

    func testMatchesKeywordsAcrossCaseAndScripts() {
        let cases: [(query: String, text: String, isMatch: Bool)] = [
            ("time", "Payment TIMEOUT", true),
            ("TIMEOUT", "payment timeout", true),
            ("timeouts", "payment timeout", false),
            ("aab", "aaab", true),
            ("[a", "x{A", false),
            ("처리", "요청 처리 완료", true),
            ("처리", "plain text", false),
            ("ÉCOLE", "une école", true),
            ("가", "\u{1100}\u{1161}", true),
            ("", "anything", true),
            ("x", "", false)
        ]
        for item in cases {
            XCTAssertEqual(KeywordMatcher(item.query).matches(item.text), item.isMatch, item.query)
        }
    }
}

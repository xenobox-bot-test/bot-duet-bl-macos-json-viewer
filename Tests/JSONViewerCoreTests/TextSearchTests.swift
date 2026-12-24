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

    func testFindsKeysAndScalarsInDocumentOrder() throws {
        let root = try JSONParser().parse(#"{"user":{"name":"Ann","id":7},"list":["USER-1",null,true]}"#)
        XCTAssertEqual(TreeSearch(query: "user").paths(in: root), [[0], [1, 0]])
        XCTAssertEqual(TreeSearch(query: "7").paths(in: root), [[0, 1]])
        XCTAssertEqual(TreeSearch(query: "nu").paths(in: root), [[1, 1]])
        XCTAssertEqual(TreeSearch(query: "").paths(in: root), [])
        XCTAssertEqual(TreeSearch(query: "u", limit: 1).paths(in: root).count, 1)
    }
}

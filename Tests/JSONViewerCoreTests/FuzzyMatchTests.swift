import XCTest
@testable import JSONViewerCore

final class FuzzyMatchTests: XCTestCase {
    private func best(_ query: String, of paths: [String]) -> String? {
        paths.compactMap { path in FuzzyMatch(query, in: path).map { (path, $0.score) } }.max { $0.1 < $1.1 }?.0
    }

    func testFindsLettersInOrder() {
        XCTAssertEqual(FuzzyMatch("slg", in: "logs/server.log")?.offsets, [5, 12, 14])
        XCTAssertEqual(FuzzyMatch("SER ver", in: "logs/server.log")?.offsets, [5, 6, 7, 8, 9, 10])
        XCTAssertEqual(FuzzyMatch("주문", in: "주문 목록.json")?.offsets, [0, 1])
        XCTAssertNil(FuzzyMatch("gol", in: "server"))
        XCTAssertNil(FuzzyMatch("serverr", in: "server"))
        XCTAssertEqual(FuzzyMatch("", in: "server")?.score, 0)
    }

    func testPrefersNamesAndWordStarts() {
        XCTAssertEqual(best("order", of: ["order/a.json", "in/order.json"]), "in/order.json")
        XCTAssertEqual(best("ol", of: ["old.json", "order-list.json", "tool.json"]), "old.json")
        XCTAssertEqual(best("oli", of: ["outline.json", "orderList.json"]), "orderList.json")
    }
}

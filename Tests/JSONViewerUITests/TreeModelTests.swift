import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class TreeModelTests: XCTestCase {
    private func makeTree() throws -> TreeModel {
        try XCTUnwrap(DocumentModel(text: #"{"a":{"id":"one"},"b":[{"id":"two"},3.50]}"#).tree)
    }

    func testStepsThroughMatchesAndRevealsThem() async throws {
        let tree = try makeTree()
        tree.searchText = "ID"
        await tree.waitForSearch()
        XCTAssertEqual(tree.matches, [[0, 0], [1, 0, 0]])
        XCTAssertEqual(tree.selection, [0, 0])
        XCTAssertEqual(tree.searchSummary, "1 of 2")
        tree.selectNextMatch()
        XCTAssertEqual(tree.selection, [1, 0, 0])
        XCTAssertTrue(tree.outline.rows.contains { $0.id == [1, 0, 0] })
        tree.selectNextMatch()
        XCTAssertEqual(tree.selection, [0, 0])
        tree.selectPreviousMatch()
        XCTAssertEqual(tree.selection, [1, 0, 0])
    }

    func testClearsMatches() async throws {
        let tree = try makeTree()
        tree.searchText = "zzz"
        await tree.waitForSearch()
        XCTAssertEqual(tree.searchSummary, "No matches")
        tree.selectNextMatch()
        tree.selectPreviousMatch()
        XCTAssertNil(tree.currentMatch)
        tree.searchText = "one"
        await tree.waitForSearch()
        tree.searchText = ""
        await tree.waitForSearch()
        XCTAssertTrue(tree.matches.isEmpty)
        XCTAssertNil(tree.currentMatch)
    }

    func testProvidesTextForCopying() throws {
        let tree = try makeTree()
        XCTAssertEqual(tree.valueText(at: [0, 0]), "one")
        XCTAssertEqual(tree.valueText(at: [1, 1]), "3.50")
        XCTAssertEqual(tree.valueText(at: [0]), "{\n  \"id\": \"one\"\n}")
        XCTAssertEqual(tree.keyText(at: [0, 0]), "id")
        XCTAssertNil(tree.keyText(at: [1, 1]))
        XCTAssertEqual(tree.pathText(at: [1, 0, 0]), "$.b[0].id")
        XCTAssertNil(tree.valueText(at: [9]))
    }

    func testCopiesToPasteboard() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        Clipboard.copy("first", to: pasteboard)
        Clipboard.copy("두 번째", to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "두 번째")
    }

    func testHighlightsMatches() {
        let text = HighlightedText.attributed(
            "payment timeout", matching: "TIME", font: .systemFont(ofSize: 12), color: .labelColor
        )
        var highlighted: [String] = []
        text.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: text.length)) { color, range, _ in
            if color != nil { highlighted.append(text.attributedSubstring(from: range).string) }
        }
        XCTAssertEqual(text.string, "payment timeout")
        XCTAssertEqual(highlighted, ["time"])
    }
}

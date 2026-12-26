import XCTest
@testable import JSONViewerCore

final class TreeOutlineTests: XCTestCase {
    private func outline(_ text: String, depth: Int = 1) throws -> TreeOutline {
        TreeOutline(root: try JSONParser().parse(text), expandedDepth: depth)
    }

    private func texts(_ outline: TreeOutline) -> [String] {
        outline.rows.map { row in
            switch row.label {
            case .root:
                return "$ \(row.text)"
            case .key(let key):
                return "\(key) \(row.text)"
            case .index(let index):
                return "\(index) \(row.text)"
            }
        }
    }

    private let sample = #"{"a":[1,{"b":null}],"c":"x","d":{}}"#

    func testFindsRepeatedKeys() throws {
        let value = try JSONParser().parse(#"{"a":1,"b":{"c":1,"d":2,"c":{"x":1,"x":2}},"a":[{"y":1},{"y":1,"y":2,"y":3}]}"#)
        XCTAssertEqual(value.duplicateKeys(), [[1, 2], [1, 2, 1], [2], [2, 1, 1], [2, 1, 2]])
        XCTAssertEqual(value.duplicateKeys(limit: 2), [[1, 2], [1, 2, 1]])
        XCTAssertEqual(try JSONParser().parse(sample).duplicateKeys(), [])
    }

    func testExpandsAnotherDocumentAlike() throws {
        var old = try outline(#"{"a":[1,{"b":[2]}],"c":{"d":{"e":1}},"f":{}}"#)
        old.reveal([0, 1, 0, 0])
        old.toggle([1])
        var new = try outline(#"{"new":[0],"c":{"d":{"e":2}},"a":[1,{"b":[2,3]},{"b":[4]}]}"#)
        new.expand(like: try XCTUnwrap(old.expansion))
        XCTAssertEqual(
            texts(new),
            ["$ {3}", "new [1]", "c {1}", "d {1}", "a [3]", "0 1", "1 {1}", "b [2]", "0 2", "1 3", "2 {1}"]
        )
        old.collapseAll()
        XCTAssertNil(old.expansion)
    }

    func testShowsOnlyMatches() throws {
        var outline = try outline(#"{"a":[1,{"b":null,"c":2},3],"c":{"x":1,"y":[2]},"d":{}}"#, depth: 2)
        let everything = texts(outline)
        outline.showOnly([[1], [0, 1, 1], [1, 0]])
        XCTAssertEqual(texts(outline), ["$ {3}", "a [3]", "1 {2}", "c 2", "c {2}"])
        outline.toggle([1])
        XCTAssertEqual(texts(outline).suffix(3), ["c {2}", "x 1", "y [1]"])
        XCTAssertEqual(outline.rowIndex(of: [0, 1, 1]), 3)
        XCTAssertNil(outline.rowIndex(of: [2]))
        outline.showOnly([])
        XCTAssertEqual(texts(outline), ["$ {3}"])
        outline.showOnly([[]])
        XCTAssertEqual(texts(outline), ["$ {3}", "a [3]", "c {2}", "d {0}"])
        outline.showEverything()
        XCTAssertFalse(outline.isFiltered)
        XCTAssertEqual(texts(outline), everything)
    }

    func testShowsFirstLevelByDefault() throws {
        let outline = try outline(sample)
        XCTAssertEqual(texts(outline), ["$ {3}", "a [2]", "c \"x\"", "d {0}"])
        XCTAssertEqual(outline.rows.map(\.depth), [0, 1, 1, 1])
        XCTAssertEqual(outline.rows.map(\.isExpandable), [true, true, false, false])
    }

    func testTogglesInPlaceAndRemembersNestedState() throws {
        var outline = try outline(sample)
        outline.toggle([0])
        outline.toggle([0, 1])
        let expanded = ["$ {3}", "a [2]", "0 1", "1 {1}", "b null", "c \"x\"", "d {0}"]
        XCTAssertEqual(texts(outline), expanded)
        outline.toggle([0])
        XCTAssertEqual(texts(outline), ["$ {3}", "a [2]", "c \"x\"", "d {0}"])
        XCTAssertFalse(outline.rows[1].isExpanded)
        outline.toggle([0])
        XCTAssertEqual(texts(outline), expanded)
    }

    func testIgnoresTogglesOnLeavesAndUnknownPaths() throws {
        var outline = try outline(sample)
        let before = outline.rows
        outline.toggle([1])
        outline.toggle([2])
        outline.toggle([9, 9])
        XCTAssertEqual(outline.rows, before)
    }

    func testExpandsAndCollapsesEverything() throws {
        var outline = try outline(sample)
        outline.expandAll()
        XCTAssertEqual(outline.rows.count, 7)
        outline.collapseAll()
        XCTAssertEqual(texts(outline), ["$ {3}"])
    }

    func testExpandAllStopsAtRowLimit() throws {
        var outline = try outline("[[1,2,3],[4,5,6],[7,8,9]]")
        outline.expandAll(rowLimit: 8)
        XCTAssertEqual(outline.rows.count, 7)
        XCTAssertTrue(outline.isExpanded([0]))
        XCTAssertFalse(outline.isExpanded([1]))
    }

    func testExpandAllKeepsRowsThatAreAlreadyOpen() throws {
        var outline = try outline("[[1,2,3],[4,5,6]]")
        outline.expandAll(rowLimit: 2)
        XCTAssertEqual(outline.rows.count, 3)
        XCTAssertTrue(outline.isExpanded([]))
    }

    func testExpandsAndCollapsesOnePart() throws {
        var outline = try outline(#"{"a":{"b":{"c":{"d":1}}},"e":{"f":{"g":2}}}"#)
        outline.expandAll(in: [0])
        XCTAssertEqual(outline.rows.map(\.id), [[], [0], [0, 0], [0, 0, 0], [0, 0, 0, 0], [1]])
        outline.setExpanded(true, at: [1])
        outline.collapseAll(in: [0])
        XCTAssertEqual(outline.rows.map(\.id), [[], [0], [1], [1, 0]])
        outline.setExpanded(true, at: [0])
        XCTAssertEqual(outline.rows.map(\.id), [[], [0], [0, 0], [1], [1, 0]])
        outline.expandAll(in: [0], rowLimit: 6)
        XCTAssertEqual(outline.rows.map(\.id), [[], [0], [0, 0], [0, 0, 0], [1], [1, 0]])
        outline.expandAll(in: [0], rowLimit: 4)
        XCTAssertEqual(outline.rows.count, 6)
        outline.expandAll(in: [0, 0, 0, 0])
        XCTAssertEqual(outline.rows.count, 6)
    }

    func testExpandsToALevel() throws {
        var outline = try outline(#"{"a":{"b":{"c":{"d":1}}},"e":{"f":{"g":2}}}"#)
        outline.expandAll()
        outline.expandAll(levels: 2)
        XCTAssertEqual(outline.rows.map(\.id), [[], [0], [0, 0], [1], [1, 0]])
        outline.expandAll(levels: 1)
        XCTAssertEqual(outline.rows.map(\.id), [[], [0], [1]])
        outline.expandAll(levels: 9)
        XCTAssertEqual(outline.rows.count, 8)
    }

    func testFindsRowsByPath() throws {
        var outline = try outline(sample)
        outline.expandAll()
        for (index, row) in outline.rows.enumerated() {
            XCTAssertEqual(outline.rowIndex(of: row.id), index)
        }
        XCTAssertNil(outline.rowIndex(of: [0, 9]))
        XCTAssertNil(outline.rowIndex(of: [99]))
    }

    func testRevealsDeepPath() throws {
        var outline = try outline(sample, depth: 0)
        outline.reveal([0, 1, 0])
        XCTAssertTrue(outline.rows.contains { $0.id == [0, 1, 0] })
        XCTAssertEqual(outline.location(of: [0, 1, 0])?.description, "$.a[1].b")
        XCTAssertEqual(outline.value(at: [0, 1, 0]), .null)
        XCTAssertNil(outline.value(at: [0, 7]))
        XCTAssertNil(outline.location(of: [7]))
    }

    func testTruncatesLongStrings() throws {
        let long = String(repeating: "x", count: 500)
        let outline = try outline("\"\(long)\"")
        XCTAssertEqual(outline.rows[0].text, "\"" + String(repeating: "x", count: 300) + "\"…")
    }
}

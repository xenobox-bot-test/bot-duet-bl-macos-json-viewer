import XCTest
@testable import JSONViewerUI

@MainActor
final class DocumentModelTests: XCTestCase {
    func testLoadsInitialText() {
        let model = DocumentModel(text: #"{"a":[1,2]}"#)
        XCTAssertEqual(model.tree?.outline.rows.count, 2)
        XCTAssertNil(model.error)
    }

    func testReparsesAfterEditing() async {
        let model = DocumentModel(text: "[1]")
        model.tree?.selection = [0]
        XCTAssertEqual(model.activeTree?.selectedLocation?.description, "$[0]")
        model.text = "[1, 2"
        model.text = "[1, 2,"
        await model.waitForParse()
        XCTAssertEqual(model.error?.column, 7)
        XCTAssertNil(model.tree)
        model.text = " \n"
        await model.waitForParse()
        XCTAssertNil(model.error)
        XCTAssertNil(model.document)
    }

    func testOpensLineRecordsAsLog() {
        let model = DocumentModel(text: "{\"a\":1}\n{\"a\":2}\nboom")
        XCTAssertNil(model.tree)
        XCTAssertEqual(model.log?.entries.count, 3)
        XCTAssertNil(model.activeTree)
        model.log?.selection = 2
        XCTAssertEqual(model.activeTree?.outline.rows.map(\.text), ["{1}", "2"])
        model.log?.selection = 3
        XCTAssertEqual(model.activeTree?.outline.rows.map(\.text), ["\"boom\""])
    }

    func testExpandsSelection() throws {
        let tree = try XCTUnwrap(DocumentModel(text: #"{"a":[1,2]}"#).tree)
        tree.selection = [0]
        tree.setSelectionExpanded(true)
        XCTAssertEqual(tree.outline.rows.count, 4)
        tree.collapseAll()
        XCTAssertEqual(tree.outline.rows.count, 1)
        tree.expandAll()
        XCTAssertEqual(tree.outline.rows.count, 4)
    }

    func testFormatsOnlyWhenShown() async {
        let model = DocumentModel(text: #"{"b":1,"a":[]}"#)
        XCTAssertEqual(model.formattedText, "")
        model.mode = .formatted
        await model.waitForParse()
        XCTAssertEqual(model.formattedText, "{\n  \"b\": 1,\n  \"a\": []\n}")
        model.formatter = .init(style: .compact, sortsKeys: true)
        await model.waitForParse()
        XCTAssertEqual(model.formattedText, #"{"a":[],"b":1}"#)
        model.text = "[ 3 ]"
        await model.waitForParse()
        XCTAssertEqual(model.formattedText, "[3]")
    }
}

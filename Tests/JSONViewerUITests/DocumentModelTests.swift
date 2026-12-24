import XCTest
@testable import JSONViewerUI

@MainActor
final class DocumentModelTests: XCTestCase {
    func testLoadsInitialText() {
        let model = DocumentModel(text: #"{"a":[1,2]}"#)
        XCTAssertEqual(model.outline?.rows.count, 2)
        XCTAssertNil(model.error)
    }

    func testReparsesAfterEditing() async {
        let model = DocumentModel(text: "[1]")
        model.selection = [0]
        XCTAssertEqual(model.selectedLocation?.description, "$[0]")
        model.text = "[1, 2"
        model.text = "[1, 2,"
        await model.waitForParse()
        XCTAssertEqual(model.error?.column, 7)
        XCTAssertNil(model.outline)
        XCTAssertNil(model.selection)
        model.text = " \n"
        await model.waitForParse()
        XCTAssertNil(model.error)
        XCTAssertNil(model.document)
    }

    func testShowsLineRecordsAsArray() {
        let model = DocumentModel(text: "{\"a\":1}\n{\"a\":2}\nboom")
        XCTAssertEqual(model.outline?.rows.map(\.text), ["[3]", "{1}", "{1}", "\"boom\""])
    }

    func testExpandsSelection() {
        let model = DocumentModel(text: #"{"a":[1,2]}"#)
        model.selection = [0]
        model.setSelectionExpanded(true)
        XCTAssertEqual(model.outline?.rows.count, 4)
        model.collapseAll()
        XCTAssertEqual(model.outline?.rows.count, 1)
        model.expandAll()
        XCTAssertEqual(model.outline?.rows.count, 4)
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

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

    private func temporaryFile(_ name: String, _ data: Data) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testOpensFilesByExtension() async throws {
        let model = DocumentModel()
        XCTAssertEqual(model.title, "JSON Viewer")
        await model.open(try temporaryFile("data.json", Data(#"{"a":1}"#.utf8)))
        XCTAssertEqual(model.title, "data.json")
        XCTAssertEqual(model.text, #"{"a":1}"#)
        XCTAssertNotNil(model.tree)
        await model.open(try temporaryFile("server.log", Data("INFO started\n".utf8)))
        XCTAssertNil(model.tree)
        XCTAssertEqual(model.log?.entries.first?.level?.rawValue, "info")
        model.text = "INFO started\nERROR failed\n"
        await model.waitForParse()
        XCTAssertEqual(model.log?.entries.count, 2)
    }

    func testKeepsDocumentWhenFileIsMissing() async {
        let model = DocumentModel(text: "[1]")
        await model.open(URL(fileURLWithPath: "/missing/nothing.json"))
        XCTAssertEqual(model.fileError?.hasPrefix("nothing.json"), true)
        XCTAssertNotNil(model.tree)
        model.dismissFileError()
        XCTAssertNil(model.fileError)
    }

    func testReportsInvalidEncodingWithLocation() async throws {
        let model = DocumentModel()
        await model.open(try temporaryFile("bad.json", Data([0x5B, 0x0A, 0x22, 0xFF, 0x22, 0x5D])))
        XCTAssertEqual(model.error?.reason, .invalidUTF8)
        XCTAssertEqual(model.error?.line, 2)
        XCTAssertEqual(model.error?.column, 2)
    }

    func testRevealsErrorInRawView() {
        let model = DocumentModel(text: "[1,]")
        model.revealError()
        XCTAssertEqual(model.mode, .raw)
        XCTAssertEqual(model.errorFocusRequest, 1)
        let valid = DocumentModel(text: "[1]")
        valid.revealError()
        XCTAssertEqual(valid.mode, .tree)
    }
}

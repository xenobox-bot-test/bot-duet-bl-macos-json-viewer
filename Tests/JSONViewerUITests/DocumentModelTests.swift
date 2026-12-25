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

    func testComparesWithSecondFile() async throws {
        let model = DocumentModel(text: #"{"a":1,"b":2}"#)
        model.mode = .diff
        await model.openDropped(try temporaryFile("other.json", Data(#"{"a":1,"b":3}"#.utf8)))
        XCTAssertEqual(model.comparison?.title, "other.json")
        XCTAssertEqual(model.comparison?.diff.changes.map(\.location.description), ["$.b"])
        XCTAssertNil(model.fileURL)
        model.text = #"{"a":1,"b":3}"#
        await model.waitForParse()
        XCTAssertEqual(model.comparison?.diff.changes.count, 0)
    }

    func testComparesWithOtherTabsAndClipboard() async throws {
        let tabs = DocumentTabs()
        await tabs.open([
            try temporaryFile("old.json", Data(#"{"a":1}"#.utf8)),
            try temporaryFile("new.json", Data(#"{"a":2}"#.utf8))
        ])
        let (old, new) = (tabs.tabs[0], tabs.tabs[1])
        tabs.add()
        XCTAssertEqual(tabs.comparable(with: old).map(\.title), ["new.json"])
        await old.compare(with: new)
        XCTAssertEqual(old.mode, .diff)
        XCTAssertEqual(old.comparison?.title, "new.json")
        XCTAssertEqual(old.comparison?.diff.changes.map(\.location.description), ["$.a"])
        await old.compare(withPasted: #"{"a":1,"b":3}"#)
        XCTAssertEqual(old.comparison?.title, "Clipboard")
        XCTAssertEqual(old.comparison?.diff.changes.map(\.location.description), ["$.b"])
        await old.compare(withPasted: nil)
        XCTAssertEqual(old.fileError, "Clipboard: There is nothing in it to compare")
        XCTAssertEqual(old.comparison?.diff.changes.count, 1)
    }

    func testMatchesComparedItemsByID() async throws {
        let model = DocumentModel(text: #"[{"id":1,"a":1},{"id":2,"a":2}]"#)
        let pasted = #"[{"id":2,"a":2},{"id":1,"a":5}]"#
        await model.compare(withPasted: pasted)
        XCTAssertNotEqual(model.comparison?.diff.changes.map(\.location.description), ["$[1].a"])
        model.matchComparedItemsByID(true)
        await model.waitForParse()
        XCTAssertEqual(model.comparison?.diff.changes.map(\.location.description), ["$[1].a"])
        await model.compare(withPasted: pasted)
        XCTAssertEqual(model.comparison?.matchesByID, true)
        XCTAssertEqual(model.comparison?.diff.changes.count, 1)
    }

    func testReportsUnreadableComparison() async throws {
        let model = DocumentModel(text: "[1]")
        await model.compare(with: try temporaryFile("broken.json", Data("[1,".utf8)))
        XCTAssertNil(model.comparison)
        XCTAssertEqual(model.mode, .tree)
        XCTAssertEqual(model.fileError, "broken.json: 1:4 Unexpected end of input")
        await model.compare(with: try temporaryFile("empty.json", Data()))
        XCTAssertEqual(model.fileError, "empty.json: There is nothing in it to compare")
    }

    func testDroppedFileReplacesDocumentOutsideDiff() async throws {
        let model = DocumentModel(text: "[1]")
        await model.openDropped(try temporaryFile("next.json", Data("[1,2]".utf8)))
        XCTAssertEqual(model.title, "next.json")
        XCTAssertNil(model.comparison)
    }
}

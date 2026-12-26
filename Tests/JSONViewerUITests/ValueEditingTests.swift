import XCTest
@testable import JSONViewerCore
@testable import JSONViewerUI

@MainActor
final class ValueEditingTests: XCTestCase {
    private func edit(_ path: TreePath, to source: String, in model: DocumentModel, _ undoManager: UndoManager? = nil) async throws {
        let found = await model.draft(at: path)
        var draft = try XCTUnwrap(found)
        draft.source = source
        await model.apply(draft, undoManager: undoManager)
        await model.waitForParse()
    }

    func testChangesOnlyTheValue() async throws {
        let model = DocumentModel(text: "{ \"이름\" : \"😀\",\n  \"tags\": [ 1, null ] }")
        let draft = await model.draft(at: [0])
        XCTAssertEqual(draft, ValueDraft(path: [0], place: "$.이름", source: "\"😀\""))
        model.tree?.show([1, 1])
        try await edit([0], to: "새 이름", in: model)
        XCTAssertEqual(model.text, "{ \"이름\" : \"새 이름\",\n  \"tags\": [ 1, null ] }")
        XCTAssertEqual(model.jsonValue?["이름"], .string("새 이름"))
        XCTAssertTrue(model.isEdited)
        XCTAssertEqual(model.tree?.selection, [1, 1])
        try await edit([1, 1], to: " {\"a\": true} ", in: model)
        XCTAssertEqual(model.text, "{ \"이름\" : \"새 이름\",\n  \"tags\": [ 1, {\"a\": true} ] }")
        XCTAssertEqual(model.tree?.outline.rows.last?.id, [1, 1])
    }

    func testUndoesAndRedoes() async throws {
        let model = DocumentModel(text: "[1, 2]")
        let undoManager = UndoManager()
        try await edit([1], to: "\"둘\"", in: model, undoManager)
        XCTAssertEqual(undoManager.undoActionName, "Edit Value")
        undoManager.undo()
        XCTAssertEqual(model.text, "[1, 2]")
        XCTAssertTrue(undoManager.canRedo)
        undoManager.redo()
        XCTAssertEqual(model.text, "[1, \"둘\"]")
        model.text = "[3]"
        undoManager.undo()
        XCTAssertEqual(model.text, "[3]")
    }

    func testRefusesBrokenValues() async throws {
        let model = DocumentModel(text: "[1, 2]")
        try await edit([0], to: "[1, ", in: model)
        XCTAssertEqual(model.text, "[1, 2]")
        XCTAssertEqual(model.fileError, "$[0]: [1,  is not a JSON value")
        XCTAssertFalse(model.isEdited)
    }

    func testRenamesKeys() async throws {
        let model = DocumentModel(text: "{\"a\\n\": 1, \"b\" : [2]}")
        let undoManager = UndoManager()
        let found = await model.draft(at: [0], part: .key)
        var draft = try XCTUnwrap(found)
        XCTAssertEqual(draft.source, "a\n")
        draft.source = "b"
        await model.apply(draft, undoManager: undoManager)
        XCTAssertEqual(model.fileError, "\(draft.place): the object already has the key \"b\"")
        XCTAssertFalse(undoManager.canUndo)
        draft.source = "the \"name\""
        await model.apply(draft, undoManager: undoManager)
        await model.waitForParse()
        XCTAssertEqual(model.text, "{\"the \\\"name\\\"\": 1, \"b\" : [2]}")
        XCTAssertEqual(undoManager.undoActionName, "Rename Key")
        let index = await model.draft(at: [1, 0], part: .key)
        XCTAssertNil(index)
    }

    func testRemovesAndDuplicatesItems() async throws {
        let text = "{\n  \"list\": [1, {\"a\": 2}],\n  \"last\": null\n}"
        let model = DocumentModel(text: text)
        let undoManager = UndoManager()
        await model.duplicateItem(at: [0, 1], undoManager: undoManager)
        XCTAssertEqual(model.text, "{\n  \"list\": [1, {\"a\": 2}, {\"a\": 2}],\n  \"last\": null\n}")
        await model.waitForParse()
        await model.removeItem(at: [1], undoManager: undoManager)
        XCTAssertEqual(model.text, "{\n  \"list\": [1, {\"a\": 2}, {\"a\": 2}]\n}")
        await model.waitForParse()
        XCTAssertEqual(model.jsonValue?.childCount, 1)
        XCTAssertEqual(undoManager.undoActionName, "Delete Item")
    }

    func testAppliesTheLayoutToTheText() async throws {
        let text = "{\"b\":3.50,\"a\":[1]}\n"
        let model = DocumentModel(text: text)
        let undoManager = UndoManager()
        model.formatter = JSONFormatter(style: .pretty(indent: "\t"), sortsKeys: true)
        await model.applyFormat(undoManager: undoManager)
        XCTAssertEqual(model.text, "{\n\t\"a\": [\n\t\t1\n\t],\n\t\"b\": 3.50\n}\n")
        XCTAssertTrue(model.isEdited)
        undoManager.undo()
        XCTAssertEqual(model.text, text)
        model.text = "{\"a\":"
        await model.applyFormat(undoManager: undoManager)
        XCTAssertEqual(model.text, "{\"a\":")
    }

    func testOffersEditingOnlyForJSON() async {
        let log = DocumentModel(text: "20:00:01 INFO one\n20:00:02 INFO two\n")
        XCTAssertFalse(log.canShowInRaw)
        let draft = await log.draft(at: [0])
        XCTAssertNil(draft)
    }
}

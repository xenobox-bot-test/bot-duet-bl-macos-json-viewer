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

    func testOffersEditingOnlyForJSON() async {
        let log = DocumentModel(text: "20:00:01 INFO one\n20:00:02 INFO two\n")
        XCTAssertFalse(log.canShowInRaw)
        let draft = await log.draft(at: [0])
        XCTAssertNil(draft)
    }
}

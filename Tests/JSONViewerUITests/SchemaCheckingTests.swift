import Foundation
import JSONViewerCore
import XCTest
@testable import JSONViewerUI

@MainActor
final class SchemaCheckingTests: XCTestCase {
    func testChecksAgainAfterEveryChange() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let schemaURL = folder.appending(path: "user.schema.json")
        try Data(#"{"required": ["id"], "properties": {"id": {"type": "integer"}}}"#.utf8).write(to: schemaURL)
        let listURL = folder.appending(path: "list.json")
        try Data("[1]".utf8).write(to: listURL)

        let model = DocumentModel()
        XCTAssertFalse(model.canCheckSchema)
        model.text = #"{"id": "7"}"#
        await model.waitForParse()
        await model.checkSchema(at: schemaURL)
        await model.schemaChecking?.waitForReport()
        XCTAssertEqual(model.schemaChecking?.title, "1 schema problem")
        let problem = try XCTUnwrap(model.schemaChecking?.report?.problems.first)
        model.showInTree(problem.path)
        XCTAssertEqual(model.tree?.selection, [0])

        model.text = #"{"id": 7}"#
        await model.waitForParse()
        await model.schemaChecking?.waitForReport()
        XCTAssertEqual(model.schemaChecking?.title, "Fits user.schema.json")

        await model.checkSchema(at: listURL)
        XCTAssertEqual(model.fileError, "list.json is not a JSON Schema")
        XCTAssertEqual(model.schemaChecking?.name, "user.schema.json")
        await model.checkSchema(withPasted: "{\"type\":\"array\"}")
        await model.schemaChecking?.waitForReport()
        XCTAssertEqual(model.schemaChecking?.report?.problems.map(\.message), ["should be array, not object"])
        await model.checkSchema(withPasted: nil)
        XCTAssertEqual(model.fileError, "Clipboard is not a JSON Schema")
        await model.open(listURL)
        XCTAssertNil(model.schemaChecking)
    }

    func testFindsTheSchemaNamedInTheDocument() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(#"{"required":["port"]}"#.utf8).write(to: folder.appending(path: "config.schema.json"))
        let url = folder.appending(path: "config.json")
        try Data(#"{"$schema":"./config.schema.json"}"#.utf8).write(to: url)
        let model = DocumentModel()
        await model.open(url)
        let schemaURL = try XCTUnwrap(model.declaredSchemaURL)
        await model.checkSchema(at: schemaURL)
        await model.schemaChecking?.waitForReport()
        XCTAssertEqual(model.schemaChecking?.title, "1 schema problem")
        let declared: [String: String?] = [
            #"{"$schema":"https://json.schemastore.org/tsconfig"}"#: "https://json.schemastore.org/tsconfig",
            #"{"$schema":"https://json-schema.org/draft/2020-12/schema"}"#: nil,
            #"{"$schema":"./config.schema.json"}"#: nil,
            #"{"$schema":7}"#: nil,
            "[]": nil,
        ]
        for (text, expected) in declared {
            XCTAssertEqual(DocumentModel(text: text).declaredSchemaURL?.absoluteString, expected, text)
        }
    }
}

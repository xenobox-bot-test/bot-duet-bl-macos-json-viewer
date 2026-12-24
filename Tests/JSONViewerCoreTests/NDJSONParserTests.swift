import XCTest
@testable import JSONViewerCore

final class NDJSONParserTests: XCTestCase {
    func testParsesLinesAndSkipsBlankOnes() {
        let records = NDJSONParser().parse("{\"a\":1}\r\n\n  \n[2]\n")
        XCTAssertEqual(records.map(\.lineNumber), [1, 4])
        XCTAssertEqual(records.map(\.rawText), ["{\"a\":1}", "[2]"])
        XCTAssertEqual(records[0].value?["a"], .number(JSONNumber(literal: "1")))
        XCTAssertNil(records[0].error)
    }

    func testKeepsInvalidLinesWithLocation() throws {
        let records = NDJSONParser().parse("{\"a\":1}\n{\"a\":}\nplain text\n{\"a\":2}")
        XCTAssertEqual(records.count, 4)
        let error = try XCTUnwrap(records[1].error)
        XCTAssertEqual(error.reason, .unexpectedCharacter("}"))
        XCTAssertEqual(error.line, 2)
        XCTAssertEqual(error.column, 6)
        XCTAssertEqual(error.offset, 13)
        XCTAssertEqual(records[2].rawText, "plain text")
        XCTAssertNil(records[2].value)
        XCTAssertNotNil(records[3].value)
    }

    func testReturnsNothingForEmptyInput() {
        XCTAssertTrue(NDJSONParser().parse("").isEmpty)
        XCTAssertTrue(NDJSONParser().parse("\n\n").isEmpty)
    }
}

final class ViewerDocumentTests: XCTestCase {
    private func document(_ text: String, _ format: ViewerDocument.Format = .automatic) throws -> ViewerDocument {
        try ViewerDocument(data: Data(text.utf8), format: format)
    }

    func testDetectsSingleDocument() throws {
        XCTAssertEqual(try document("[1,\n2]"), .json(.array([
            .number(JSONNumber(literal: "1")),
            .number(JSONNumber(literal: "2"))
        ])))
    }

    func testDetectsNewlineDelimitedRecords() throws {
        guard case .lines(let records) = try document("{\"a\":1}\n{\"a\":2}\noops") else {
            return XCTFail("expected lines")
        }
        XCTAssertEqual(records.count, 3)
    }

    func testReportsOriginalErrorForBrokenDocument() {
        XCTAssertThrowsError(try document("{\n  \"a\": 1,\n  \"b\"\n}")) { error in
            XCTAssertEqual((error as? JSONParseError)?.line, 4)
        }
    }

    func testChoosesFormatFromFileExtension() throws {
        XCTAssertEqual(ViewerDocument.Format(fileExtension: "LOG"), .lines)
        XCTAssertEqual(ViewerDocument.Format(fileExtension: "jsonl"), .lines)
        XCTAssertEqual(ViewerDocument.Format(fileExtension: "json"), .automatic)
        guard case .lines(let records) = try document("server started", .lines) else {
            return XCTFail("expected lines")
        }
        XCTAssertNotNil(records.first?.error)
    }
}

import XCTest
@testable import JSONViewerCore

final class SourceExcerptTests: XCTestCase {
    private func error(in text: String) throws -> JSONParseError {
        do {
            _ = try JSONParser().parse(text)
        } catch let error as JSONParseError {
            return error
        }
        throw CocoaError(.featureUnsupported)
    }

    func testMarksOffendingCharacter() throws {
        let text = "{\n  \"이름\": oops,\n  \"b\": 1\n}"
        let excerpt = SourceExcerpt(error: try error(in: text), in: text)
        XCTAssertEqual(excerpt.line, 2)
        XCTAssertEqual(excerpt.leading, "  \"이름\": ")
        XCTAssertEqual(excerpt.marked, "o")
        XCTAssertEqual(excerpt.trailing, "ops,")
    }

    func testShortensLongLines() throws {
        let text = "[" + String(repeating: "1,", count: 100) + "x" + String(repeating: "y", count: 100) + "]"
        let excerpt = SourceExcerpt(error: try error(in: text), in: text, radius: 4)
        XCTAssertEqual(excerpt.leading, "…1,1,")
        XCTAssertEqual(excerpt.marked, "x")
        XCTAssertEqual(excerpt.trailing, "yyyy…")
    }

    func testHandlesEndOfInput() throws {
        let text = "[1, 2"
        let error = try error(in: text)
        let excerpt = SourceExcerpt(error: error, in: text)
        XCTAssertEqual(excerpt.leading, "[1, 2")
        XCTAssertEqual(excerpt.marked, "")
        XCTAssertEqual(error.utf16Range(in: text), 4..<5)
    }

    func testConvertsOffsetsToUTF16() throws {
        let text = "[\"😀한\", ?]"
        XCTAssertEqual(try error(in: text).utf16Range(in: text), 8..<9)
    }
}

import XCTest
@testable import JSONViewerCore

final class JSONParserTests: XCTestCase {
    private let parser = JSONParser()

    private func number(_ literal: String) -> JSONValue {
        .number(JSONNumber(literal: literal))
    }

    private func assertFailure(
        _ text: String,
        _ reason: JSONParseError.Reason,
        line: Int,
        column: Int,
        file: StaticString = #filePath,
        sourceLine: UInt = #line
    ) {
        XCTAssertThrowsError(try parser.parse(text), file: file, line: sourceLine) { error in
            guard let error = error as? JSONParseError else {
                return XCTFail("\(error)", file: file, line: sourceLine)
            }
            XCTAssertEqual(error.reason, reason, file: file, line: sourceLine)
            XCTAssertEqual(error.line, line, file: file, line: sourceLine)
            XCTAssertEqual(error.column, column, file: file, line: sourceLine)
        }
    }

    func testParsesScalars() throws {
        XCTAssertEqual(try parser.parse("null"), .null)
        XCTAssertEqual(try parser.parse(" true "), .bool(true))
        XCTAssertEqual(try parser.parse("false"), .bool(false))
        XCTAssertEqual(try parser.parse("\"hi\""), .string("hi"))
        XCTAssertEqual(try parser.parse("\"\""), .string(""))
    }

    func testPreservesNumberLiterals() throws {
        for literal in ["0", "-0", "42", "-1.50", "1e10", "2.5E-3", "12345678901234567890123"] {
            XCTAssertEqual(try parser.parse(literal), number(literal))
        }
        XCTAssertEqual(JSONNumber(literal: "2.5E-3").doubleValue, 0.0025)
    }

    func testPreservesMemberOrderAndDuplicateKeys() throws {
        let value = try parser.parse(#"{"z": 1, "a": 2, "z": 3}"#)
        XCTAssertEqual(value, .object([
            JSONMember(key: "z", value: number("1")),
            JSONMember(key: "a", value: number("2")),
            JSONMember(key: "z", value: number("3"))
        ]))
        XCTAssertEqual(value["z"], number("3"))
        XCTAssertNil(value["missing"])
    }

    func testParsesNestedContainers() throws {
        let value = try parser.parse(#"{"items": [ {"id": 1}, [], {} ]}"#)
        XCTAssertEqual(value["items"]?.childCount, 3)
        XCTAssertEqual(value["items"]?[0]?["id"], number("1"))
        XCTAssertEqual(value["items"]?[1], .array([]))
        XCTAssertEqual(value["items"]?[2], .object([]))
        XCTAssertNil(value["items"]?[3])
    }

    func testDecodesEscapes() throws {
        XCTAssertEqual(try parser.parse(#""a\"\\\/\b\f\n\r\tz""#), .string("a\"\\/\u{8}\u{c}\n\r\tz"))
        XCTAssertEqual(try parser.parse(#""\uD55C\uae00""#), .string("한글"))
        XCTAssertEqual(try parser.parse(#""\uD83D\uDE00""#), .string("😀"))
    }

    func testReplacesLoneSurrogates() throws {
        XCTAssertEqual(try parser.parse(#""\uD83Dx""#), .string("\u{FFFD}x"))
        XCTAssertEqual(try parser.parse(#""\uDE00""#), .string("\u{FFFD}"))
        XCTAssertEqual(try parser.parse(#""\uD83D\u0041""#), .string("\u{FFFD}A"))
    }

    func testParsesUnescapedUnicodeAndByteOrderMark() throws {
        XCTAssertEqual(try parser.parse("\"한글 😀\""), .string("한글 😀"))
        XCTAssertEqual(try parser.parse(Data([0xEF, 0xBB, 0xBF, 0x31])), number("1"))
    }

    func testReportsErrorLocations() {
        assertFailure("", .unexpectedEnd, line: 1, column: 1)
        assertFailure("{\n  \"a\": 1,\n  b: 2\n}", .expected("a quoted key"), line: 3, column: 3)
        assertFailure("{\"a\" 1}", .expected("':'"), line: 1, column: 6)
        assertFailure("[1 2]", .expected("',' or ']'"), line: 1, column: 4)
        assertFailure("{\"a\": 1", .unexpectedEnd, line: 1, column: 8)
        assertFailure("[\"한글\", ?]", .unexpectedCharacter("?"), line: 1, column: 8)
        assertFailure("{} {}", .trailingContent, line: 1, column: 4)
        assertFailure("[tru]", .expected("'true'"), line: 1, column: 2)
        assertFailure("\"a\nb\"", .unescapedControlCharacter, line: 1, column: 3)
        assertFailure(#""\x""#, .invalidEscape, line: 1, column: 2)
        assertFailure(#""\u12G4""#, .invalidEscape, line: 1, column: 2)
        assertFailure("[1,]", .unexpectedCharacter("]"), line: 1, column: 4)
    }

    func testRejectsInvalidNumbers() {
        for literal in ["01", "-", "1.", "1e", "1e+", "-x"] {
            assertFailure(literal, .invalidNumber, line: 1, column: 1)
        }
    }

    func testRejectsInvalidUTF8() {
        for bytes in [[0x22, 0xFF, 0x22], [0x22, 0xC0, 0x80, 0x22], [0x22, 0xED, 0xA0, 0x80, 0x22], [0x22, 0xE2, 0x82]] as [[UInt8]] {
            XCTAssertThrowsError(try parser.parse(Data(bytes))) { error in
                XCTAssertEqual((error as? JSONParseError)?.reason, .invalidUTF8)
                XCTAssertEqual((error as? JSONParseError)?.offset, 1)
            }
        }
    }

    func testLimitsNestingDepth() {
        let limited = JSONParser(maximumDepth: 3)
        XCTAssertNoThrow(try limited.parse("[[[1]]]"))
        XCTAssertThrowsError(try limited.parse("[[[[1]]]]")) { error in
            XCTAssertEqual((error as? JSONParseError)?.reason, .nestingTooDeep(limit: 3))
            XCTAssertEqual((error as? JSONParseError)?.column, 4)
        }
    }

    func testDefaultDepthFitsBackgroundThreadStack() {
        let depth = JSONParser.defaultMaximumDepth
        let text = String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
        let finished = expectation(description: "parsed")
        let thread = Thread {
            XCTAssertNoThrow(try JSONParser().parse(text))
            finished.fulfill()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        wait(for: [finished], timeout: 10)
    }
}

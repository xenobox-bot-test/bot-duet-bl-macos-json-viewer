import XCTest
@testable import JSONViewerCore

final class SyntaxTokenizerTests: XCTestCase {
    func testMarksComments() {
        let text = #"{"a": "x//y", // "one" 2"# + "\n/* 3 */ 4}"
        func kinds(_ allowsComments: Bool) -> [SyntaxToken.Kind] {
            SyntaxTokenizer.tokens(in: text, allowsComments: allowsComments).map(\.kind).filter { $0 != .punctuation }
        }
        XCTAssertEqual(kinds(true), [.key, .string, .comment, .comment, .number])
        XCTAssertEqual(kinds(false), [.key, .string, .string, .number, .number, .number])
    }

    private func describe(_ text: String) -> [String] {
        let units = Array(text.utf16)
        return SyntaxTokenizer.tokens(in: text).map { token in
            "\(token.kind) \(String(decoding: units[token.range], as: UTF16.self))"
        }
    }

    func testClassifiesEveryTokenKind() {
        XCTAssertEqual(describe(#"{"k" : ["v", -1.5e+3, true, null]}"#), [
            "punctuation {", "key \"k\"", "punctuation :", "punctuation [", "string \"v\"", "punctuation ,",
            "number -1.5e+3", "punctuation ,", "literal true", "punctuation ,", "literal null",
            "punctuation ]", "punctuation }"
        ])
    }

    func testUsesUTF16Offsets() {
        let tokens = SyntaxTokenizer.tokens(in: "[\"😀한\",1]")
        XCTAssertEqual(tokens.map(\.range), [0..<1, 1..<6, 6..<7, 7..<8, 8..<9])
    }

    func testHandlesEscapesAndUnterminatedStrings() {
        XCTAssertEqual(describe(#""a\"b" 1"#), [#"string "a\"b""#, "number 1"])
        XCTAssertEqual(describe("\"open\n2"), ["string \"open", "number 2"])
        XCTAssertEqual(describe(#""end\"#), [#"string "end\"#])
    }

    func testSkipsPlainWords() {
        XCTAssertEqual(describe("server42 trueish 7"), ["number 7"])
    }
}

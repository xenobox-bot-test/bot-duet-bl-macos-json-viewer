import XCTest
@testable import JSONViewerCore

final class TextDifferenceTests: XCTestCase {
    private func changed(_ side: TextDifference.Side) -> String {
        String(decoding: Array(side.text.utf16)[side.changed], as: UTF16.self)
    }

    func testFindsTheChangedPart() throws {
        let cases = [
            ("https://a.example.com/v1/users", "https://a.example.com/v2/users", "1", "2"),
            ("version 1.2", "version 1.2.3", "", ".3"),
            ("hello world", "hello", " world", ""),
            ("aaaa", "aaaaaa", "", "aa"),
            ("줄 하나\n끝", "줄 둘\n끝", "하나", "둘"),
            ("say 👩‍💻 now", "say 👨‍💻 now", "👩‍💻", "👨‍💻"),
            ("tab\there", "tab\"here", "\\t", "\\\""),
        ]
        for (before, after, removed, added) in cases {
            let difference = try XCTUnwrap(TextDifference(before, after), before)
            XCTAssertEqual(changed(difference.before), removed)
            XCTAssertEqual(changed(difference.after), added)
            let formatter = JSONFormatter(style: .compact)
            XCTAssertEqual(difference.before.text, formatter.string(from: .string(before)))
            XCTAssertEqual(difference.after.text, formatter.string(from: .string(after)))
        }
    }

    func testLeavesUnlikeTextsAlone() {
        XCTAssertNil(TextDifference("old", "new"))
        XCTAssertNil(TextDifference("same", "same"))
        XCTAssertNil(TextDifference("", "added"))
        XCTAssertNil(TextDifference(String(repeating: "a", count: 60_000), "aaaa"))
    }

    func testShowsAChangeFarInsideALongText() throws {
        let start = String(repeating: "0123456789", count: 30)
        let difference = try XCTUnwrap(TextDifference("\(start)old\(start)", "\(start)new one\(start)"))
        XCTAssertTrue(difference.before.text.hasPrefix("…4567890123456789old0123"), difference.before.text)
        XCTAssertTrue(difference.after.text.hasSuffix("6789…"), difference.after.text)
        XCTAssertEqual(changed(difference.after), "new one")
        let long = try XCTUnwrap(TextDifference("abc", "abc" + start))
        XCTAssertEqual(long.after.text, "\"abc\(start.prefix(200))…")
    }
}

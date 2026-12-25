import XCTest
@testable import JSONViewerCore

final class JSONSourceTests: XCTestCase {
    private func source(of path: TreePath, in text: String) -> String? {
        JSONSource.utf16Range(of: path, in: text).map { range in
            String(decoding: Array(text.utf16)[range], as: UTF16.self)
        }
    }

    func testFindsValuesInText() {
        let text = " {\"이름\" : \"😀 \\\"a\\\\\", \"b\":[ 1 ,-2.5e3,{\"c\":[]} ],\n\"b\": null, \"d\":{\"x]\":\"}\", \"y\":true}} "
        XCTAssertEqual(source(of: [], in: text), String(text.dropFirst().dropLast()))
        XCTAssertEqual(source(of: [0], in: text), "\"😀 \\\"a\\\\\"")
        XCTAssertEqual(source(of: [1], in: text), "[ 1 ,-2.5e3,{\"c\":[]} ]")
        XCTAssertEqual(source(of: [1, 0], in: text), "1")
        XCTAssertEqual(source(of: [1, 1], in: text), "-2.5e3")
        XCTAssertEqual(source(of: [1, 2, 0], in: text), "[]")
        XCTAssertEqual(source(of: [2], in: text), "null")
        XCTAssertEqual(source(of: [3, 1], in: text), "true")
    }

    func testFindsEveryRowOfTheTree() throws {
        let text = #"{"a":[1,{"b":null,"c":[[],{}]}],"d":"x"}"#
        var outline = TreeOutline(root: try JSONParser().parse(text))
        outline.expandAll()
        for row in outline.rows {
            let found = try XCTUnwrap(source(of: row.id, in: text))
            XCTAssertEqual(try JSONParser().parse(found), outline.value(at: row.id))
        }
    }

    func testReportsMissingPlaces() {
        XCTAssertNil(source(of: [2], in: "[1,2]"))
        XCTAssertNil(source(of: [0], in: "[ ]"))
        XCTAssertNil(source(of: [0], in: "{}"))
        XCTAssertNil(source(of: [0, 0], in: "[1]"))
        XCTAssertNil(source(of: [], in: "  "))
        XCTAssertNil(source(of: [1], in: "{\"a\":\"open"))
    }
}

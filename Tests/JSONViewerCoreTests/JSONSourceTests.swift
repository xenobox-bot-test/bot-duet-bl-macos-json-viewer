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

    func testSkipsComments() throws {
        let text = """
        // top {
        {
          "a": 1, // one "quoted" ]
          /* [ */ "b": [ /* , */ true, // last
          ],
          "c": {
            // nothing
          }
        }
        """
        XCTAssertEqual(source(of: [0], in: text), "1")
        XCTAssertEqual(source(of: [1, 0], in: text), "true")
        XCTAssertEqual(source(of: [1], in: text), "[ /* , */ true, // last\n  ]")
        func inserted(_ key: String?, after count: Int, at path: TreePath) throws -> String {
            let edit = try XCTUnwrap(JSONSource.insertion(of: "9", key: key, afterItems: count, at: path, in: text))
            var edited = Array(text.utf8)
            edited.replaceSubrange(edit.range, with: Array(edit.source.utf8))
            return String(decoding: edited, as: UTF8.self)
        }
        func value(_ text: String) throws -> JSONValue? {
            try JSONParser().parseWithComments(Data(text.utf8))
        }
        let original = #""a":1,"b":[true],"c":"#
        XCTAssertEqual(try value(try inserted("d", after: 3, at: [])), try JSONParser().parse("{\(original){},\"d\":9}"))
        XCTAssertEqual(try value(try inserted(nil, after: 1, at: [1])), try JSONParser().parse(#"{"a":1,"b":[true,9],"c":{}}"#))
        let filled = try inserted("e", after: 0, at: [2])
        XCTAssertEqual(try value(filled), try JSONParser().parse("{\(original){\"e\":9}}"))
        XCTAssertTrue(filled.contains("// nothing"))
        for path in [[0], [1], [2]] {
            let item = try XCTUnwrap(JSONSource.item(at: path, in: text))
            var edited = Array(text.utf8)
            edited.removeSubrange(item.removal)
            XCTAssertEqual(try value(String(decoding: edited, as: UTF8.self))?.childCount, 2)
        }
    }

    func testReadsTypedValues() {
        XCTAssertEqual(JSONSource.value(from: " 1.50 "), "1.50")
        XCTAssertEqual(JSONSource.value(from: "null"), "null")
        XCTAssertEqual(JSONSource.value(from: "[1, 2]"), "[1, 2]")
        XCTAssertEqual(JSONSource.value(from: "it's \"done\""), "\"it's \\\"done\\\"\"")
        XCTAssertEqual(JSONSource.value(from: "007"), "\"007\"")
        XCTAssertNil(JSONSource.value(from: "{\"a\":"))
        XCTAssertNil(JSONSource.value(from: "\"open"))
        XCTAssertNil(JSONSource.value(from: "  "))
    }

    private func removing(_ path: TreePath, from text: String) -> String? {
        JSONSource.item(at: path, in: text).map { item in
            JSONSource.text(in: 0..<item.removal.lowerBound, of: text)
                + JSONSource.text(in: item.removal.upperBound..<text.utf8.count, of: text)
        }
    }

    func testFindsItemsWithTheirSeparators() throws {
        XCTAssertEqual(removing([0], from: "[1, 2, 3]"), "[2, 3]")
        XCTAssertEqual(removing([1], from: "[1, 2, 3]"), "[1, 3]")
        XCTAssertEqual(removing([2], from: "[1, 2 , 3 ]"), "[1, 2 ]")
        XCTAssertEqual(removing([0], from: "[ 1 ]"), "[  ]")
        XCTAssertEqual(removing([1, 0], from: "{\"가\":1,\n \"나\" : {\"b\":[], \"c\":2}}"), "{\"가\":1,\n \"나\" : {\"c\":2}}")
        XCTAssertNil(removing([], from: "[1]"))
        XCTAssertNil(removing([3], from: "[1]"))
        let text = "{\"a\": 1,\n  \"b\" : 2}"
        let first = try XCTUnwrap(JSONSource.item(at: [0], in: text))
        XCTAssertEqual(JSONSource.text(in: first.separator, of: text), "\n  ")
        XCTAssertEqual(JSONSource.text(in: first.whole, of: text), "\"a\": 1")
        let second = try XCTUnwrap(JSONSource.item(at: [1], in: text))
        XCTAssertEqual(second.key.map { JSONSource.text(in: $0, of: text) }, "\"b\"")
        XCTAssertEqual(JSONSource.text(in: second.whole, of: text), "\"b\" : 2")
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

import XCTest
@testable import JSONViewerCore

final class JSONReferenceTests: XCTestCase {
    func testFindsTheItemOfAReference() throws {
        let root = try JSONParser().parse(#"{"a/b":[{"c~d":1},{"e f":2}],"text":"x"}"#)
        func path(_ text: String) -> TreePath? {
            JSONReference.path(from: .string(text), in: root)
        }
        XCTAssertEqual(path("#/a~1b/0/c~0d"), [0, 0, 0])
        XCTAssertEqual(path("#/a~1b/1/e%20f"), [0, 1, 0])
        XCTAssertEqual(path("#/text"), [1])
        for text in ["", "#", "/text", "#/none", "#/a~1b/2", "#/a~1b/-1", "#/text/0", "other.json#/text"] {
            XCTAssertNil(path(text), text)
        }
        let object = JSONValue.object([JSONMember(key: "$ref", value: .string("#/text"))])
        XCTAssertEqual(JSONReference.path(from: object, in: root), [1])
        XCTAssertNil(JSONReference.path(from: nil, in: root))
        XCTAssertNil(JSONReference.path(from: .bool(true), in: root))
    }
}

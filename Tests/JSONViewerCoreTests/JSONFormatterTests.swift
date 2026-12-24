import XCTest
@testable import JSONViewerCore

final class JSONFormatterTests: XCTestCase {
    private func parse(_ text: String) throws -> JSONValue {
        try JSONParser().parse(text)
    }

    func testPrettyPrintsNestedContainers() throws {
        let value = try parse(#"{"b":[1,{"c":null}],"a":{},"e":[]}"#)
        XCTAssertEqual(JSONFormatter().string(from: value), """
        {
          "b": [
            1,
            {
              "c": null
            }
          ],
          "a": {},
          "e": []
        }
        """)
    }

    func testCompactRemovesWhitespace() throws {
        let value = try parse("{ \"a\" : [ 1 , true ] , \"b\" : \"x y\" }")
        XCTAssertEqual(JSONFormatter(style: .compact).string(from: value), #"{"a":[1,true],"b":"x y"}"#)
    }

    func testSortsKeysAtEveryLevel() throws {
        let value = try parse(#"{"b":{"d":1,"c":2},"a":3}"#)
        let formatter = JSONFormatter(style: .compact, sortsKeys: true)
        XCTAssertEqual(formatter.string(from: value), #"{"a":3,"b":{"c":2,"d":1}}"#)
    }

    func testUsesCustomIndent() throws {
        let value = try parse("[1]")
        XCTAssertEqual(JSONFormatter(style: .pretty(indent: "\t")).string(from: value), "[\n\t1\n]")
    }

    func testEscapesControlCharactersAndKeepsUnicode() {
        XCTAssertEqual(
            JSONFormatter.quoted("q\"\\\n\r\t\u{8}\u{c}\u{1}\u{1f}한😀/"),
            #""q\"\\\n\r\t\b\f\u0001\u001f한😀/""#
        )
    }

    func testRoundTripsThroughEveryStyle() throws {
        let value = try parse(#"{"n":-1.50e+3,"s":"a\u0000\"b","l":[[],{},[false,null]],"n":2}"#)
        for style in [JSONFormatter.Style.compact, .pretty(indent: "    ")] {
            XCTAssertEqual(try parse(JSONFormatter(style: style).string(from: value)), value)
        }
    }
}

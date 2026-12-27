import XCTest
@testable import JSONViewerCore

final class TypeSketchTests: XCTestCase {
    private func code(_ text: String, _ language: TypeSketch.Language, named name: String = "Root") throws -> String {
        TypeSketch(of: try JSONParser().parse(text), named: name).code(in: language)
    }

    private let orders = #"""
    {
      "id": 7,
      "user_name": "jiu",
      "class": null,
      "items": [
        {"price": 10, "tags": ["a"], "note": null},
        {"price": 2.5, "tags": [], "note": "x", "gift": true}
      ]
    }
    """#

    func testWritesSwift() throws {
        XCTAssertEqual(try code(orders, .swift), #"""
        struct Root: Codable {
            let id: Int
            let userName: String
            let `class`: JSONValue
            let items: [Item]

            enum CodingKeys: String, CodingKey {
                case id
                case userName = "user_name"
                case `class`
                case items
            }
        }

        struct Item: Codable {
            let price: Double
            let tags: [String]
            let note: String?
            let gift: Bool?
        }


        """# + SwiftTypeWriter.anyValue + "\n")
    }

    func testWritesTypeScript() throws {
        XCTAssertEqual(try code(orders, .typeScript), """
        export interface Root {
          id: number;
          user_name: string;
          class: null;
          items: Item[];
        }

        export interface Item {
          price: number;
          tags: string[];
          note: string | null;
          gift?: boolean;
        }

        """)
    }

    func testWritesGo() throws {
        XCTAssertEqual(try code(orders, .go), """
        type Root struct {
        \tId       int64  `json:"id"`
        \tUserName string `json:"user_name"`
        \tClass    any    `json:"class"`
        \tItems    []Item `json:"items"`
        }

        type Item struct {
        \tPrice float64  `json:"price"`
        \tTags  []string `json:"tags"`
        \tNote  *string  `json:"note"`
        \tGift  *bool    `json:"gift,omitempty"`
        }

        """)
        XCTAssertEqual(try code("[1, null]", .go, named: "scores"), "type Scores []*int64\n")
        XCTAssertEqual(try code(#"{"이름":"a"}"#, .go), "type Root struct {\n\tField이름 string `json:\"이름\"`\n}\n")
    }

    func testWritesKotlin() throws {
        XCTAssertEqual(try code(orders, .kotlin), """
        @Serializable
        data class Root(
            val id: Long,
            @SerialName("user_name")
            val userName: String,
            val `class`: JsonElement?,
            val items: List<Item>,
        )

        @Serializable
        data class Item(
            val price: Double,
            val tags: List<String>,
            val note: String?,
            val gift: Boolean? = null,
        )

        """)
        XCTAssertEqual(try code("[{}]", .kotlin), "typealias Root = List<RootItem>\n\n@Serializable\nclass RootItem\n")
        XCTAssertTrue(try code(#"{"$a":1}"#, .kotlin).contains(#"@SerialName("\$a")"#))
    }

    func testWritesASchemaThatTheDocumentMeets() throws {
        let schema = try JSONParser().parse(try code(orders, .schema))
        let checker = try XCTUnwrap(JSONSchema(root: schema))
        XCTAssertEqual(checker.report(on: try JSONParser().parse(orders)), SchemaReport())
        let item = schema["properties"]?["items"]?["items"]
        XCTAssertEqual(
            item.map { JSONFormatter(style: .compact).string(from: $0) },
            #"{"type":"object","properties":{"price":{"type":"number"},"tags":{"type":"array","items":{"type":"string"}},"#
                + #""note":{"type":["string","null"]},"gift":{"type":"boolean"}},"required":["price","tags","note"]}"#
        )
        let wrong = try JSONParser().parse(#"{"id":"7","user_name":"jiu","class":null,"items":[]}"#)
        XCTAssertEqual(checker.report(on: wrong).problems.map(\.location.description), ["$.id"])
    }

    func testNamesListsAndMixedValues() throws {
        XCTAssertEqual(try code(#"[{"a-b": 1}, {"a-b": "x"}]"#, .typeScript), """
        export type Root = RootItem[];

        export interface RootItem {
          "a-b": string | number;
        }

        """)
        XCTAssertEqual(try code("[1, null]", .swift, named: "scores"), "typealias Scores = [Int?]\n")
        XCTAssertEqual(try code("[1, null]", .typeScript, named: "scores"), "export type Scores = (number | null)[];\n")
        XCTAssertTrue(try code("[1, true]", .swift).hasPrefix("typealias Root = [JSONValue]\n\nenum JSONValue: Codable {"))
        XCTAssertEqual(try code("[]", .typeScript), "export type Root = unknown[];\n")
    }

    func testKeepsNamesApart() throws {
        let text = #"{"item": {"x": 1}, "items": [{"y": 2}], "string": {"z": 3}, "1st": 1, "": 2, "a b": 3, "aB": 4}"#
        let swift = try code(text, .swift)
        for line in [
            "let item: Item", "let items: [Item2]", "let string: String2", "let value1st: Int", "let value: Int",
            "let aB: Int", "let aB2: Int", "case aB2 = \"aB\"", "struct Item2: Codable {", "struct String2: Codable {"
        ] {
            XCTAssertTrue(swift.contains(line), "\(line) in\n\(swift)")
        }
    }

    func testCountsRepeatedKeyOnce() throws {
        XCTAssertEqual(try code(#"[{"a":1,"a":2},{}]"#, .typeScript), """
        export type Root = RootItem[];

        export interface RootItem {
          a?: number;
        }

        """)
    }
}

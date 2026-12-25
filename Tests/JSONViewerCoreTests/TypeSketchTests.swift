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

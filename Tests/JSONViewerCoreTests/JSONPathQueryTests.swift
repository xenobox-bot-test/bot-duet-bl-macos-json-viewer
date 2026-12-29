import XCTest
@testable import JSONViewerCore

final class JSONPathQueryTests: XCTestCase {
    private let store = """
    {
      "store": {
        "book": [
          {"title": "A", "price": 8.95, "tags": ["x"]},
          {"title": "B", "price": 12.99},
          {"title": "C", "price": 8.99, "isbn": "1"},
          {"title": "D", "price": 22.99, "isbn": "2"}
        ],
        "bike": {"color": "red", "price": 19.95}
      },
      "limit": 10,
      "odd key": {"it's": true}
    }
    """

    private func locations(_ query: String, in text: String? = nil) throws -> [String] {
        let value = try JSONParser().parse(text ?? store)
        return try JSONPathQuery(query).evaluate(value).map(\.location.description)
    }

    func testSelectsRootAndChildren() throws {
        XCTAssertEqual(try locations("$"), ["$"])
        XCTAssertEqual(try locations("$.store.bike.color"), ["$.store.bike.color"])
        XCTAssertEqual(try locations("store.bike.color"), ["$.store.bike.color"])
        XCTAssertEqual(try locations("$['odd key'][\"it's\"]"), ["$['odd key']['it\\'s']"])
        XCTAssertEqual(try locations("$.missing.deeper"), [])
    }

    func testSelectsIndicesAndSlices() throws {
        let array = "[0,1,2,3,4]"
        XCTAssertEqual(try locations("$[1]", in: array), ["$[1]"])
        XCTAssertEqual(try locations("$[-1]", in: array), ["$[4]"])
        XCTAssertEqual(try locations("$[9]", in: array), [])
        XCTAssertEqual(try locations("$[1:3]", in: array), ["$[1]", "$[2]"])
        XCTAssertEqual(try locations("$[-2:]", in: array), ["$[3]", "$[4]"])
        XCTAssertEqual(try locations("$[::2]", in: array), ["$[0]", "$[2]", "$[4]"])
        XCTAssertEqual(try locations("$[::-2]", in: array), ["$[4]", "$[2]", "$[0]"])
        XCTAssertEqual(try locations("$[0,3]", in: array), ["$[0]", "$[3]"])
        XCTAssertEqual(try locations("$[:]", in: "[]"), [])
        XCTAssertEqual(try locations("$[::-1]", in: "[]"), [])
    }

    func testSelectsWildcardsAndDescendants() throws {
        XCTAssertEqual(try locations("$.store.*"), ["$.store.book", "$.store.bike"])
        XCTAssertEqual(try locations("$..isbn"), ["$.store.book[2].isbn", "$.store.book[3].isbn"])
        XCTAssertEqual(try locations("$..price").count, 5)
        XCTAssertEqual(try locations("$..[0]"), ["$.store.book[0]", "$.store.book[0].tags[0]"])
    }

    func testFiltersByComparison() throws {
        XCTAssertEqual(try locations("$.store.book[?(@.price < 10)].title"), ["$.store.book[0].title", "$.store.book[2].title"])
        XCTAssertEqual(try locations("$.store.book[?@.price >= 12.990]"), ["$.store.book[1]", "$.store.book[3]"])
        XCTAssertEqual(try locations("$.store.book[?(@.title == 'B')]"), ["$.store.book[1]"])
        XCTAssertEqual(try locations("$.store.book[?(@.price < $.limit)]").count, 2)
    }

    func testFiltersByExistenceAndLogic() throws {
        XCTAssertEqual(try locations("$.store.book[?(@.isbn)]"), ["$.store.book[2]", "$.store.book[3]"])
        XCTAssertEqual(try locations("$.store.book[?(!@.isbn && @.price > 9)]"), ["$.store.book[1]"])
        XCTAssertEqual(try locations("$.store.book[?(@.title=='A' || (@.isbn && @.price > 20))]"), ["$.store.book[0]", "$.store.book[3]"])
    }

    func testComparesMissingAndMixedTypes() throws {
        let array = #"[{"a":null},{"a":"1"},{"a":1.0},{}]"#
        XCTAssertEqual(try locations("$[?(@.a == null)]", in: array), ["$[0]"])
        XCTAssertEqual(try locations("$[?(@.a == 1)]", in: array), ["$[2]"])
        XCTAssertEqual(try locations("$[?(@.a != 1)]", in: array), ["$[0]", "$[1]", "$[3]"])
        XCTAssertEqual(try locations("$[?(@.a > 0)]", in: array), ["$[2]"])
    }

    func testReportsSyntaxErrorsWithPosition() {
        let cases: [(String, Int)] = [
            ("", 0), ("$.", 2), ("$[", 2), ("$[1", 3), ("$['a]", 2),
            ("$.a b", 4), ("$[a]", 2), ("$[::0]", 5), ("$[?(@.a == )]", 11), ("$[?(1)]", 5)
        ]
        for (query, position) in cases {
            XCTAssertThrowsError(try JSONPathQuery(query), query) { error in
                XCTAssertEqual((error as? JSONPathError)?.position, position, query)
            }
        }
    }

    func testStopsAtTheLimit() throws {
        let value = try JSONParser().parse(#"{"a":[1,2,[3,4]],"b":{"a":[5]}}"#)
        for limit in 0...4 {
            XCTAssertEqual(try JSONPathQuery("$..a[*]").evaluate(value, limit: limit).count, limit)
        }
        XCTAssertEqual(try JSONPathQuery("$..*").evaluate(value, limit: 3), Array(try JSONPathQuery("$..*").evaluate(value).prefix(3)))
        XCTAssertTrue(try JSONPathQuery("$.b.a[0]").hasMatch(in: value))
        XCTAssertFalse(try JSONPathQuery("$.b.a[1]").hasMatch(in: value))
    }

    func testTurnsLocationsIntoTreePaths() throws {
        let value = try JSONParser().parse(#"{"x":1,"a":[{"k":1,"b":2}],"x":3}"#)
        let paths = try ["$.a[0].b", "$.x", "$"].map { try JSONPathQuery($0).evaluate(value).first?.location.path(in: value) }
        XCTAssertEqual(paths, [[1, 0, 1], [2], []])
        XCTAssertNil(JSONLocation(components: [.index(0)]).path(in: value))
        XCTAssertNil(JSONLocation(components: [.key("a"), .index(1)]).path(in: value))
    }

    func testLocationDescriptionRoundTrips() throws {
        let value = try JSONParser().parse(#"{"a\\b":{"it's":[{"9x":1}]}}"#)
        let deepest = try XCTUnwrap(JSONPathQuery("$..['9x']").evaluate(value).first)
        let repeated = try JSONPathQuery(deepest.location.description).evaluate(value)
        XCTAssertEqual(repeated, [deepest])
    }

    func testWritesPathsForJQ() {
        let paths: [([PathComponent], String)] = [
            ([], "."), ([.index(2)], ".[2]"), ([.key("a_1"), .index(0), .key("b")], ".a_1[0].b"),
            ([.key("x-y"), .key("c")], ".[\"x-y\"].c"), ([.key("a"), .key("1b"), .key("한글"), .key("")], ".a[\"1b\"][\"한글\"][\"\"]"),
            ([.key("a \"b\"\\")], ".[\"a \\\"b\\\"\\\\\"]"),
        ]
        for (components, filter) in paths {
            XCTAssertEqual(JSONLocation(components: components).jqFilter, filter)
        }
    }
}

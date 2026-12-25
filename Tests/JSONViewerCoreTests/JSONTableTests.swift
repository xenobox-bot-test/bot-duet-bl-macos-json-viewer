import XCTest
@testable import JSONViewerCore

final class JSONTableTests: XCTestCase {
    private func value(_ text: String) throws -> JSONValue {
        try JSONParser().parse(text)
    }

    private func table(_ text: String) throws -> JSONTable {
        try XCTUnwrap(JSONTable(try value(text)))
    }

    func testCollectsColumnsFromEveryRow() throws {
        let table = try table("""
        [{"id":1,"http":{"status":200}},{"id":2,"http":null,"tags":["a","b"]},{"http":{"path":"/x","status":504},"note":{}},{}]
        """)
        XCTAssertEqual(table.columns.map(\.name), ["id", "http.status", "http.path", "tags", "note"])
        let rows = table.elements.indices.map { row in table.columns.map { table.text(row: row, column: $0) } }
        XCTAssertEqual(rows, [
            ["1", "200", "", "", ""], ["2", "", "", "a, b", ""], ["", "504", "/x", "", "0 fields"], ["", "", "", "", ""]
        ])
    }

    func testShowsScalarsBesideObjects() throws {
        let table = try table(#"[{"a":1},"text",[1,2]]"#)
        XCTAssertEqual(table.columns.map(\.name), ["Value", "a"])
        XCTAssertEqual((0..<3).map { table.text(row: $0, column: table.columns[0]) }, ["", "text", "1, 2"])
        XCTAssertNil(JSONTable(try value("[]")))
        XCTAssertNil(JSONTable(try value("{}")))
    }

    func testLimitsColumns() throws {
        let members = (0..<130).map { "\"k\($0)\":\($0)" }.joined(separator: ",")
        let table = try table("[{\(members)}]")
        XCTAssertEqual(table.columns.count, 100)
        XCTAssertEqual(table.hiddenColumnCount, 30)
    }

    func testSortsAndKeepsEmptyCellsLast() throws {
        let table = try table(#"[{"v":10},{"v":"b"},{},{"v":9.5},{"v":null},{"v":"a"},{"v":10}]"#)
        XCTAssertEqual(table.order(by: table.columns[0], ascending: true), [3, 0, 6, 5, 1, 4, 2])
        XCTAssertEqual(table.order(by: table.columns[0], ascending: false), [1, 5, 0, 6, 3, 4, 2])
    }

    func testFindsRowsByTheirValues() throws {
        let table = try table(#"[{"name":"Kim","tags":["vip"]},{"name":"lee","age":31},{"kim":null},{"in":{"x":"KIM"}}]"#)
        XCTAssertEqual(table.rows(0..<4, containing: "kim"), [0, 3])
        XCTAssertEqual(table.rows([3, 1, 0], containing: "i"), [3, 0])
        XCTAssertEqual(table.rows(0..<4, containing: "31"), [1])
    }

    func testWritesCSV() throws {
        let table = try table(#"[{"a":"x, \"y\"","b":{"c":[1,2]}},{"a":"line\nbreak","b":null},{"a":true}]"#)
        XCTAssertEqual(
            table.csv(rows: [1, 0, 2]),
            "a,b.c\r\n\"line\nbreak\",\r\n\"x, \"\"y\"\"\",\"[1,2]\"\r\ntrue,\r\n"
        )
    }

    func testFindsListsOfObjects() throws {
        let root = try value(#"{"name":"x","ids":[1,2],"data":{"users":[{"id":1}],"my list":[{"id":2},{"id":3}]}}"#)
        let sources = JSONTableSource.sources(in: root)
        XCTAssertEqual(sources.map(\.location.description), ["$.data.users", "$.data['my list']"])
        XCTAssertEqual(sources.map(\.path), [[2, 0], [2, 1]])
        XCTAssertEqual(sources.map(\.count), [1, 2])
        XCTAssertEqual(sources[1].value(in: root), try value(#"[{"id":2},{"id":3}]"#))
        XCTAssertTrue(JSONTableSource.sources(in: try value("[1,2]")).isEmpty)
    }
}

import XCTest
@testable import JSONViewerCore

final class JSONTableTests: XCTestCase {
    private func value(_ text: String) throws -> JSONValue {
        try JSONParser().parse(text)
    }

    private func table(_ text: String) throws -> JSONTable {
        try XCTUnwrap(JSONTable(try value(text)))
    }

    func testSummarizesColumn() throws {
        let table = try table(#"[{"n":1,"s":"a"},{"n":2.5,"s":"b"},{"n":null,"s":"a"},{"s":"a"},{"n":"x"},{"n":-1200}]"#)
        let numbers = JSONColumnSummary(of: table.columns[0], in: table, rows: table.elements.indices)
        XCTAssertEqual(numbers.valueCount, 4)
        XCTAssertEqual(numbers.emptyCount, 2)
        XCTAssertEqual(numbers.numbers.count, 3)
        XCTAssertEqual(
            numbers.text,
            "4 values, 4 different, min -1,200, median 1, max 2.5, average -398.833, sum -1,196.5, 2 empty"
        )
        let texts = JSONColumnSummary(of: table.columns[1], in: table, rows: [0, 1, 2])
        XCTAssertEqual(texts.text, "3 values, 2 different, most often a (2 times)")
        XCTAssertEqual(JSONColumnSummary(of: table.columns[1], in: table, rows: [0]).text, "1 value, 1 different")
        XCTAssertEqual(JSONColumnSummary(of: table.columns[1], in: table, rows: []).text, "0 values, 0 different")
    }

    func testGroupsRowsByTheValueOfAColumn() throws {
        let table = try table("""
        [{"host":"a","ms":10,"note":"x","http":{"size":1}},{"host":"b","ms":4},{"host":"a","ms":21,"note":3},
         {"ms":null},{"host":"a","ms":1.5,"http":{"size":2}}]
        """)
        let expected = """
        [{"host":"a","count":3,"ms":{"average":10.833,"median":10,"max":21,"sum":32.5},\
        "http.size":{"average":1.5,"median":1.5,"max":2,"sum":3}},
         {"host":"b","count":1,"ms":{"average":4,"median":4,"max":4,"sum":4},"http.size":null},
         {"host":null,"count":1,"ms":null,"http.size":null}]
        """
        let host = try XCTUnwrap(table.columns.first { $0.name == "host" })
        let groups = table.grouped(by: host, rows: Array(table.elements.indices))
        XCTAssertEqual(groups, try value(expected))
        XCTAssertEqual(
            JSONTable(groups)?.columns.map(\.name).prefix(4),
            ["host", "count", "ms.average", "ms.median"]
        )
        XCTAssertEqual(table.grouped(by: host, rows: [1]), try value("""
        [{"host":"b","count":1,"ms":{"average":4,"median":4,"max":4,"sum":4}}]
        """))
        let counts = try self.table(#"[{"count":2},{"count":2}]"#)
        XCTAssertEqual(counts.grouped(by: counts.columns[0], rows: [0, 1]), try value(#"[{"count":2,"rows":2}]"#))
    }

    func testCountsNumbersInEqualSteps() throws {
        let numbers = try XCTUnwrap(NumberDistribution([10, 1, 2, 2, 3, .infinity]))
        XCTAssertEqual(numbers.bins.count, 19)
        XCTAssertEqual(numbers.bins.first?.range, 1..<1.5)
        XCTAssertEqual(numbers.bins.last?.range, 10..<10.5)
        XCTAssertEqual(numbers.bins.filter { $0.count > 0 }.map(\.count), [1, 2, 1, 1])
        let tail = try XCTUnwrap(NumberDistribution((0..<100).map(Double.init) + [10_000]))
        XCTAssertEqual(tail.bins.map(\.count), Array(repeating: 5, count: 20) + [1])
        XCTAssertEqual(tail.bins.last?.range, 100..<Double.infinity)
        XCTAssertEqual(tail.bins.filter(\.isOpen).count, 1)
        XCTAssertNil(NumberDistribution([]))
        XCTAssertNil(NumberDistribution([4, 4]))
        XCTAssertNil(NumberDistribution([-Double.greatestFiniteMagnitude, .greatestFiniteMagnitude]))
        let small = try XCTUnwrap(NumberDistribution([0.1, 0.2, 0.3]))
        XCTAssertEqual(small.bins.reduce(0) { $0 + $1.count }, 3)
    }

    func testKeepsRowsWithNumbersInARange() throws {
        let table = try table(#"[{"n":1},{"n":5},{"n":"5"},{},{"n":9.5},{"n":10}]"#)
        let distribution = try XCTUnwrap(table.distribution(of: table.columns[0], rows: Array(table.elements.indices)))
        XCTAssertEqual(distribution.bins.reduce(0) { $0 + $1.count }, 4)
        func rows(_ range: Range<Double>) -> [Int] {
            table.rows(table.elements.indices, meeting: [JSONTable.Condition(column: table.columns[0], range: range)])
        }
        XCTAssertEqual(rows(5..<10), [1, 4])
        XCTAssertEqual(rows(5..<Double.infinity), [1, 4, 5])
        for bin in distribution.bins { XCTAssertEqual(rows(bin.range).count, bin.count) }
    }

    func testKeepsRowsWithAValue() throws {
        let table = try table(#"[{"n":1,"s":"a"},{"n":1.0,"s":"b"},{"n":null,"s":"a"},{"s":"a"},{"n":"1","s":""}]"#)
        func rows(_ value: JSONValue, isEqual: Bool = true) -> [Int] {
            let condition = JSONTable.Condition(column: table.columns[0], value: value, isEqual: isEqual)
            return table.rows(table.elements.indices, meeting: [condition])
        }
        XCTAssertEqual(rows(.number(JSONNumber(literal: "1"))), [0, 1])
        XCTAssertEqual(rows(.number(JSONNumber(literal: "1")), isEqual: false), [2, 3, 4])
        XCTAssertEqual(rows(.null), [2, 3])
        XCTAssertEqual(rows(.string("1")), [4])
        let both = [
            JSONTable.Condition(column: table.columns[0], value: .null, isEqual: false),
            JSONTable.Condition(column: table.columns[1], value: .string("a"), isEqual: true)
        ]
        XCTAssertEqual(table.rows([4, 3, 1, 0], meeting: both), [0])
        XCTAssertEqual(table.rows([4, 3], meeting: []), [4, 3])
        let values = LogFieldValues(of: table.columns[1], in: table, rows: [0, 1, 2, 4])
        XCTAssertEqual(values.items.map(\.value), [.string("a"), .string("b"), .string("")])
        XCTAssertEqual(values.items.map(\.count), [2, 1, 1])
        XCTAssertEqual(LogFieldValues(of: table.columns[0], in: table, rows: [2, 3]).items.map(\.count), [2])
    }

    func testSummarizesSpread() throws {
        let rows = (1...40).map { "{\"ms\":\($0 == 40 ? 9000 : $0),\"ok\":\($0 % 4 > 0)}" }
        let table = try table("[\(rows.joined(separator: ","))]")
        let times = JSONColumnSummary(of: table.columns[0], in: table, rows: table.elements.indices.reversed())
        XCTAssertEqual(times.numbers.median, 20.5)
        XCTAssertEqual(times.numbers.percentile95, 38)
        XCTAssertNil(times.mostFrequent)
        XCTAssertTrue(times.text.contains("median 20.5, p95 38, max 9,000"), times.text)
        let flags = JSONColumnSummary(of: table.columns[1], in: table, rows: table.elements.indices)
        XCTAssertEqual(flags.text, "40 values, 2 different, most often true (30 times)")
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

    func testFollowsAnEarlierOrderForEqualCells() throws {
        let table = try table(#"[{"s":2,"t":3},{"s":1,"t":2},{"s":2,"t":1},{"s":1,"t":4},{"t":0}]"#)
        let byTime = table.order(by: table.columns[1], ascending: false)
        XCTAssertEqual(byTime, [3, 0, 1, 2, 4])
        XCTAssertEqual(table.order(by: table.columns[0], ascending: true, after: byTime), [3, 1, 0, 2, 4])
        XCTAssertEqual(table.order(by: table.columns[0], ascending: false, after: byTime), [0, 2, 3, 1, 4])
    }

    func testFindsRowsByTheirValues() throws {
        let table = try table(#"[{"name":"Kim","tags":["vip"]},{"name":"lee","age":31},{"kim":null},{"in":{"x":"KIM"}}]"#)
        XCTAssertEqual(table.rows(0..<4, containing: "kim"), [0, 3])
        XCTAssertEqual(table.rows([3, 1, 0], containing: "i"), [3, 0])
        XCTAssertEqual(table.rows(0..<4, containing: "31"), [1])
        XCTAssertEqual(table.rows(0..<4, containing: "/^(kim|31)$/"), [0, 1, 3])
    }

    func testWritesCSV() throws {
        let table = try table(#"[{"a":"x, \"y\"","b":{"c":[1,2]}},{"a":"line\nbreak","b":null},{"a":true}]"#)
        XCTAssertEqual(
            table.csv(rows: [1, 0, 2]),
            "a,b.c\r\n\"line\nbreak\",\r\n\"x, \"\"y\"\"\",\"[1,2]\"\r\ntrue,\r\n"
        )
    }

    func testWritesMarkdownAndJSON() throws {
        let table = try table(#"[{"a":"x|y","b":{"c":[1,2]}},{"a":"line\nbreak","b":null}]"#)
        XCTAssertEqual(
            table.text(rows: [1, 0], as: .markdown),
            "| a | b.c |\n| --- | --- |\n| line<br>break |  |\n| x\\|y | [1,2] |\n"
        )
        XCTAssertEqual(try value(table.text(rows: [1], as: .json)), try value(#"[{"a":"line\nbreak","b":null}]"#))
        XCTAssertEqual(table.text(rows: [0], as: .csv), table.csv(rows: [0]))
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

import XCTest
@testable import JSONViewerCore

final class LogFieldValuesTests: XCTestCase {
    private func entries(_ lines: [String]) -> [LogEntry] {
        LogEntry.entries(from: NDJSONParser().parse(Data(lines.joined(separator: "\n").utf8)))
    }

    func testCountsValuesFromMostToLeast() {
        let log = entries([
            #"{"http":{"status":200}}"#, #"{"http":{"status":500}}"#, #"{"http":{"status":404}}"#,
            #"{"http":{"status":500}}"#, #"{"http":{"status":"500"}}"#, #"{"http":{}}"#, #"{"http":{"status":[1]}}"#,
            #"{"http":{"status":null}}"#
        ])
        let values = LogFieldValues(of: LogField(path: ["http", "status"]), in: log)
        XCTAssertEqual(values.items.map(\.count), [2, 1, 1, 1, 1])
        XCTAssertEqual(values.items.compactMap(\.value.scalarText), ["500", "200", "404", "500", "null"])
        XCTAssertEqual(values.distinctCount, 5)
        XCTAssertEqual(values.lineCount, 6)
    }

    func testListsTheMostFrequentValuesOnly() {
        let log = entries((0..<150).map { "{\"id\":\($0)}" } + [#"{"id":149}"#])
        let values = LogFieldValues(of: LogField(path: ["id"]), in: log)
        XCTAssertEqual(values.items.count, 100)
        XCTAssertEqual(values.items.first?.value.scalarText, "149")
        XCTAssertEqual(values.distinctCount, 150)
    }

    func testSumsUpNumbersAndFindsTheLargest() throws {
        let log = entries((1...100).map { "{\"http\":{\"ms\":\($0)},\"s\":\(Double($0) / 8)}" } + [#"{"http":{"ms":"slow"}}"#])
        let field = LogField(path: ["http", "ms"])
        let values = LogFieldValues(of: field, in: log)
        XCTAssertEqual(values.lineCount, 101)
        XCTAssertEqual(values.numbers.text, "min 1, median 50.5, p95 95, max 100, average 50.5, sum 5,050")
        XCTAssertEqual(field.condition(atLeast: values.numbers.percentile95), "@.http.ms >= 95")
        let seconds = LogField(path: ["s"])
        let slowest = seconds.condition(atLeast: LogFieldValues(of: seconds, in: log).numbers.percentile95)
        XCTAssertEqual(slowest, "@.s >= 11.875")
        XCTAssertEqual(LogFilter(condition: try LogFilter.Condition(slowest)).apply(to: log).map(\.id), Array(95...100))
        XCTAssertEqual(LogFieldValues(of: LogField(path: ["none"]), in: log).numbers.count, 0)
    }

    func testWritesConditionsThatFindTheValue() throws {
        let lines = [#"{"a b":{"c":"it's \\ x"},"n":1.50,"ok":true,"none":null}"#, #"{"a b":{"c":"other"},"n":2,"ok":false,"none":1}"#]
        let log = entries(lines)
        for path in [["a b", "c"], ["n"], ["ok"], ["none"]] {
            let field = LogField(path: path)
            let value = try XCTUnwrap(field.value(in: log[0]))
            for (isEqual, line) in [(true, 1), (false, 2)] {
                let text = try XCTUnwrap(field.condition(value, isEqual: isEqual))
                let filter = LogFilter(condition: try LogFilter.Condition(text))
                XCTAssertEqual(filter.apply(to: log).map(\.id), [line], text)
            }
        }
        XCTAssertEqual(LogField(path: ["http", "status"]).condition(.number(JSONNumber(literal: "500"))), "@.http.status == 500")
        XCTAssertNil(LogField(path: ["a"]).condition(.array([])))
        XCTAssertNil(JSONLocation.root.condition(.string("a")))
        let tag = JSONLocation(components: [.key("tags"), .index(1), .key("id")])
        XCTAssertEqual(tag.condition(.string("x"), isEqual: false), "@.tags[1].id != 'x'")
    }
}

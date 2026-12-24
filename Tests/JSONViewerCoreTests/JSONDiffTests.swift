import XCTest
@testable import JSONViewerCore

final class JSONDiffTests: XCTestCase {
    private func diff(_ left: String, _ right: String) throws -> [String] {
        let parser = JSONParser()
        let formatter = JSONFormatter(style: .compact)
        return JSONDiff(left: try parser.parse(left), right: try parser.parse(right)).changes.map { change in
            let left = change.left.map(formatter.string(from:)) ?? "-"
            let right = change.right.map(formatter.string(from:)) ?? "-"
            return "\(change.kind) \(change.location) \(left) \(right)"
        }
    }

    func testIgnoresKeyOrderAndNumberSpelling() throws {
        XCTAssertEqual(try diff(#"{"a":1,"b":[1.0]}"#, #"{"b":[1],"a":1e0}"#), [])
    }

    func testDistinguishesLargeIntegers() throws {
        XCTAssertEqual(try diff("9007199254740993", "9007199254740992").count, 1)
    }

    func testReportsMemberChanges() throws {
        XCTAssertEqual(
            try diff(#"{"a":1,"b":{"c":true},"d":null}"#, #"{"a":2,"b":{"c":true,"e":[]}}"#),
            ["changed $.a 1 2", "added $.b.e - []", "removed $.d null -"]
        )
    }

    func testReportsTypeChangesOnce() throws {
        XCTAssertEqual(try diff(#"{"a":[1,2]}"#, #"{"a":{"b":1}}"#), [#"changed $.a [1,2] {"b":1}"#])
        XCTAssertEqual(try diff("1", "\"1\""), [#"changed $ 1 "1""#])
    }

    func testAlignsInsertedAndRemovedElements() throws {
        XCTAssertEqual(try diff("[1,2,3,4]", "[0,1,2,4]"), ["added $[0] - 0", "removed $[2] 3 -"])
        XCTAssertEqual(try diff("[]", "[1,2]"), ["added $[0] - 1", "added $[1] - 2"])
        XCTAssertEqual(try diff("[1,2]", "[]"), ["removed $[0] 1 -", "removed $[1] 2 -"])
        XCTAssertEqual(try diff("[1,1]", "[1]"), ["removed $[1] 1 -"])
    }

    func testComparesEditedElementsInPlace() throws {
        XCTAssertEqual(
            try diff(#"[{"id":1,"v":"a"},{"id":2,"v":"b"},{"id":3}]"#, #"[{"id":1,"v":"a"},{"id":2,"v":"c"},{"id":3}]"#),
            [#"changed $[1].v "b" "c""#]
        )
    }

    func testCountsChangesByKind() throws {
        let parser = JSONParser()
        let diff = JSONDiff(left: try parser.parse(#"{"a":1,"b":2}"#), right: try parser.parse(#"{"a":3,"c":4}"#))
        XCTAssertEqual(JSONChange.Kind.allCases.map(diff.count(of:)), [1, 1, 1])
    }

    private func numbers(_ range: Range<Int>) -> [JSONValue] {
        range.map { .number(JSONNumber(literal: "\($0)")) }
    }

    func testPairsUnrelatedLargeArraysByPosition() {
        let diff = JSONDiff(left: .array(numbers(0..<3_000)), right: .array(numbers(5_000..<8_000)))
        XCTAssertEqual(diff.count(of: .changed), 3_000)
    }

    func testAlignsLargeArraysAroundUniqueElements() {
        let left = numbers(0..<6_000)
        var right = left
        right.remove(at: 10)
        right[3_000] = .null
        right.insert(.bool(true), at: 5_900)
        let changes = JSONDiff(left: .array(left), right: .array(right)).changes
        XCTAssertEqual(changes.map { "\($0.kind) \($0.location)" }, [
            "removed $[10]", "changed $[3000]", "added $[5900]"
        ])
    }

    func testAlignerKeepsPairsOrdered() {
        var left = Array(0..<5_000)
        let right = Array(0..<5_000)
        left.swapAt(1, 4_998)
        let pairs = SequenceAligner(left: left, right: right).pairs()
        XCTAssertEqual(pairs.count, 4_998)
        XCTAssertTrue(zip(pairs, pairs.dropFirst()).allSatisfy { $0.left < $1.left && $0.right < $1.right })
    }
}

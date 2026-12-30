import XCTest
@testable import JSONViewerCore

final class JSONDiffTests: XCTestCase {
    private func diff(_ left: String, _ right: String, matchesByID: Bool = false) throws -> [String] {
        let parser = JSONParser()
        let formatter = JSONFormatter(style: .compact)
        let diff = JSONDiff(left: try parser.parse(left), right: try parser.parse(right), matchesByID: matchesByID)
        return diff.changes.map { change in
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

    func testMatchesItemsByIDWhateverTheirOrder() throws {
        let left = #"{"users":[{"id":1,"age":30},{"id":2,"age":40},{"id":3,"age":50}]}"#
        let right = #"{"users":[{"id":4,"age":60},{"id":3,"age":50},{"id":1,"age":31}]}"#
        XCTAssertEqual(try diff(left, right, matchesByID: true), [
            "changed $.users[2].age 30 31",
            #"removed $.users[1] {"id":2,"age":40} -"#,
            #"added $.users[0] - {"id":4,"age":60}"#
        ])
        XCTAssertEqual(try diff(#"[{"id":1,"name":"a"},{"id":1,"name":"b"}]"#, #"[{"id":1,"name":"b"},{"id":2,"name":"a"}]"#, matchesByID: true), [
            "changed $[1].id 1 2"
        ])
    }

    func testRemembersWhereValuesWereOnTheLeft() throws {
        let parser = JSONParser()
        let left = try parser.parse(#"[{"id":1,"a":[1]},{"id":2,"a":[1,2]},{"id":3}]"#)
        let right = try parser.parse(#"[{"id":2,"a":[1,5]},{"id":4},{"id":1,"a":[7]}]"#)
        let changes = JSONDiff(left: left, right: right, matchesByID: true).changes
        XCTAssertEqual(changes.map(\.location.description), ["$[2].a[0]", "$[0].a[1]", "$[2]", "$[1]"])
        XCTAssertEqual(changes.map { $0.leftLocation?.description }, ["$[0].a[0]", "$[1].a[1]", "$[2]", nil])
    }

    func testComparesByPositionWithoutDistinctIDs() throws {
        let left = #"[{"id":1,"a":1},{"id":1,"a":2}]"#
        let right = #"[{"id":1,"a":1},{"id":1,"a":3}]"#
        XCTAssertEqual(try diff(left, right, matchesByID: true), ["changed $[1].a 2 3"])
        XCTAssertEqual(try diff("[1,2]", "[2]", matchesByID: true), try diff("[1,2]", "[2]"))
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

    func testFindsChangesByPathAndValue() throws {
        let left = try JSONParser().parse(#"{"user":{"id":1,"tags":["x"]},"port":80}"#)
        let right = try JSONParser().parse(#"{"user":{"id":2,"role":{"name":"Admin"}},"port":8080}"#)
        let diff = JSONDiff(left: left, right: right)
        func found(_ query: String) -> [String] {
            diff.changes(hiding: [], containing: query).map(\.location.description)
        }
        XCTAssertEqual(found("user"), ["$.user.id", "$.user.tags", "$.user.role"])
        XCTAssertEqual(found("admin"), ["$.user.role"])
        XCTAssertEqual(found("80"), ["$.port"])
        XCTAssertEqual(found("x"), ["$.user.tags"])
        XCTAssertEqual(found("none"), [])
        XCTAssertEqual(found("/id$|^admin$/"), ["$.user.id", "$.user.role"])
        XCTAssertEqual(diff.changes(hiding: [.changed], containing: "user").count, 2)
    }

    func testWritesChangesAsMarkdown() throws {
        let long = String(repeating: "x", count: 300)
        let left = try JSONParser().parse(#"{"name":"a|b","gone":[1],"code":"run `ls`"}"#)
        let right = JSONValue.object([
            JSONMember(key: "name", value: .string("new\nname")), JSONMember(key: "code", value: .null),
            JSONMember(key: "long", value: .string(long))
        ])
        let lines = JSONDiff.markdown(of: JSONDiff(left: left, right: right).changes).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.prefix(2), ["| Change | Path | Before | After |", "| --- | --- | --- | --- |"])
        XCTAssertEqual(Set(lines.dropFirst(2)), [
            #"| changed | `$.name` | `"a\|b"` | `"new\nname"` |"#,
            "| removed | `$.gone` | `[1]` |  |",
            "| changed | `$.code` | `` \"run `ls`\" `` | `null` |",
            "| added | `$.long` |  | `\"\(String(repeating: "x", count: 199))…` |"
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

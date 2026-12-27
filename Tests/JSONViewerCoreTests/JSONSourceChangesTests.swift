import XCTest
@testable import JSONViewerCore

final class JSONSourceChangesTests: XCTestCase {
    private struct Numbers {
        private var state: UInt64

        init(seed: UInt64) {
            state = seed
        }

        mutating func next(below limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(limit))
        }
    }

    private func using(_ changes: [JSONChange], in text: String) throws -> String {
        let document = try JSONParser().parse(text)
        let edit = try XCTUnwrap(JSONSource.edit(using: changes, from: document, in: text))
        var bytes = Array(text.utf8)
        bytes.replaceSubrange(edit.range, with: Array(edit.source.utf8))
        return String(decoding: bytes, as: UTF8.self)
    }

    private func usingAll(in text: String, from other: String, matchesByID: Bool = false) throws -> String {
        let diff = JSONDiff(
            left: try JSONParser().parse(text),
            right: try JSONParser().parse(other),
            matchesByID: matchesByID
        )
        return try using(diff.changes, in: text)
    }

    func testKeepsTheLayoutOfTheOtherParts() throws {
        let text = """
        {
          "a": [1,  2],
          "gone": true,
          "list": [
            "x",
            "y",
            "z"
          ]
        }

        """
        let other = #"{"a":[1,2],"list":["w","x","z","v"],"new":{"b":1},"last":0}"#
        XCTAssertEqual(try usingAll(in: text, from: other), """
        {
          "a": [1,  2],
          "list": [
            "w",
            "x",
            "z",
            "v"
          ],
          "new": {
            "b": 1
          },
          "last": 0
        }

        """)
    }

    func testAddsAndRemovesManyItems() throws {
        XCTAssertEqual(try usingAll(in: "[1,2,3,4]", from: "[]"), "[]")
        XCTAssertEqual(try usingAll(in: "[]", from: "[1,2,3]"), "[1,2,3]")
        XCTAssertEqual(try usingAll(in: "[5]", from: "[1,2,5,3,4]"), "[1,2,5,3,4]")
        XCTAssertEqual(try usingAll(in: #"{"a":1,"b":2}"#, from: #"{"c":3,"d":4}"#), #"{"c":3,"d":4}"#)
        let matched = try usingAll(
            in: #"[{"id":1},{"id":2,"a":1},{"id":3}]"#,
            from: #"[{"id":4},{"id":2,"a":2},{"id":5}]"#,
            matchesByID: true
        )
        XCTAssertEqual(matched.filter { $0 == "{" }.count, 3)
        for item in [#"{"id":4}"#, #"{"id":2,"a":2}"#, #"{"id":5}"#] {
            XCTAssertTrue(matched.contains(item), matched)
        }
    }

    func testUsesOnlyTheGivenChanges() throws {
        let text = #"{"a":1,"b":[1,2,3],"c":3}"#
        let diff = JSONDiff(
            left: try JSONParser().parse(text),
            right: try JSONParser().parse(#"{"a":2,"b":[0,1,3],"d":4}"#)
        )
        let added = diff.changes(hiding: [.changed, .removed])
        XCTAssertEqual(try using(added, in: text), #"{"a":1,"b":[0,1,2,3],"c":3,"d":4}"#)
        let removed = diff.changes(hiding: [.changed, .added])
        XCTAssertEqual(try using(removed, in: text), #"{"a":1,"b":[1,3]}"#)
        let stale = try JSONParser().parse(#"{"a":7,"b":[1,2,3],"c":3}"#)
        XCTAssertNil(JSONSource.edit(using: diff.changes, from: stale, in: text))
        XCTAssertNil(JSONSource.edit(using: [], from: stale, in: text))
    }

    func testTurnsRandomDocumentsIntoEachOther() throws {
        var numbers = Numbers(seed: 7)
        for round in 0..<400 {
            let left = randomValue(depth: 3, &numbers)
            let right = randomValue(depth: 3, &numbers)
            let style: JSONFormatter.Style = round.isMultiple(of: 2) ? .compact : .pretty(indent: "  ")
            let text = JSONFormatter(style: style).string(from: left)
            let diff = JSONDiff(left: left, right: right)
            guard !diff.changes.isEmpty else { continue }
            let used = try using(diff.changes, in: text)
            let rest = JSONDiff(left: try JSONParser().parse(used), right: right)
            XCTAssertEqual(rest.changes, [], "\(text) became \(used)")
        }
    }

    func testRefusesTooMuchWork() throws {
        let diff = JSONDiff(left: .array([]), right: .array(Array(repeating: .null, count: 20_000)))
        XCTAssertTrue(JSONSource.canUse(diff.changes, in: "[]"))
        let text = String(repeating: " ", count: 100_000)
        XCTAssertFalse(JSONSource.canUse(diff.changes, in: text))
        XCTAssertTrue(JSONSource.canUse(Array(diff.changes.prefix(1)), in: text))
    }

    private func randomValue(depth: Int, _ numbers: inout Numbers) -> JSONValue {
        switch depth == 0 ? 0 : numbers.next(below: 5) {
        case 1, 2:
            return .array((0..<numbers.next(below: 5)).map { _ in randomValue(depth: depth - 1, &numbers) })
        case 3, 4:
            let keys = ["a", "b", "c", "d", "e"].filter { _ in numbers.next(below: 2) == 0 }
            return .object(keys.map { JSONMember(key: $0, value: randomValue(depth: depth - 1, &numbers)) })
        default:
            return .string(["x", "y", "한글", "\"q\\"][numbers.next(below: 4)])
        }
    }
}

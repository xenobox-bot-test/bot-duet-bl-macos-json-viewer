import XCTest
@testable import JSONViewerCore

final class JSONPatchTests: XCTestCase {
    private func patch(_ left: String, _ right: String) throws -> String {
        let patch = JSONPatch(from: try JSONParser().parse(left), to: try JSONParser().parse(right))
        return JSONFormatter(style: .compact).string(from: patch.value)
    }

    func testWritesOperations() throws {
        XCTAssertEqual(
            try patch(#"{"a/b":1,"c~d":[1],"same":{"x":1.0}}"#, #"{"a/b":2,"same":{"x":1},"new":null}"#),
            #"[{"op":"replace","path":"/a~1b","value":2},{"op":"remove","path":"/c~0d"},{"op":"add","path":"/new","value":null}]"#
        )
        XCTAssertEqual(try patch("1", "[]"), #"[{"op":"replace","path":"","value":[]}]"#)
        XCTAssertEqual(try patch("[1,2]", "[1,2]"), "[]")
    }

    func testTurnsOneDocumentIntoTheOther() throws {
        let pairs = [
            ("[1,2,3,4]", "[2,3,5,6,4]"),
            ("[1,2,3]", "[]"),
            ("[]", "[{\"a\":[]},2]"),
            (#"{"l":[{"i":1,"v":[1,2]},{"i":2},{"i":3}],"k":1}"#, #"{"k":2,"l":[{"i":0},{"i":1,"v":[2,3]},{"i":3}]}"#),
            (#"[[1,2],[3,4],[5]]"#, #"[[5],[1,4,2],[3]]"#),
        ]
        for (left, right) in pairs {
            let source = try JSONParser().parse(left)
            let target = try JSONParser().parse(right)
            for (from, to) in [(source, target), (target, source)] {
                let patched = try JSONPatch(from: from, to: to).operations.reduce(from) { try apply($1, to: $0) }
                XCTAssertTrue(JSONDiff(left: patched, right: to).changes.isEmpty, "\(left) and \(right)")
            }
        }
    }

    private func apply(_ operation: JSONPatch.Operation, to value: JSONValue) throws -> JSONValue {
        switch operation {
        case .add(let path, let added):
            return try edit(value, path.split(separator: "/").map(String.init), .add, added)
        case .remove(let path):
            return try edit(value, path.split(separator: "/").map(String.init), .remove, nil)
        case .replace(let path, let new):
            return try edit(value, path.split(separator: "/").map(String.init), .replace, new)
        }
    }

    private enum Edit {
        case add
        case remove
        case replace
    }

    private func edit(_ value: JSONValue, _ path: [String], _ edit: Edit, _ new: JSONValue?) throws -> JSONValue {
        guard let key = path.first else { return try XCTUnwrap(new) }
        let rest = Array(path.dropFirst())
        switch value {
        case .array(var elements):
            let index = try XCTUnwrap(Int(key))
            if !rest.isEmpty || edit == .replace {
                elements[index] = try self.edit(elements[index], rest, edit, new)
            } else if edit == .add {
                elements.insert(try XCTUnwrap(new), at: index)
            } else {
                elements.remove(at: index)
            }
            return .array(elements)
        case .object(var members):
            let position = members.firstIndex { $0.key == key }
            if !rest.isEmpty || edit == .replace {
                let index = try XCTUnwrap(position)
                members[index] = JSONMember(key: key, value: try self.edit(members[index].value, rest, edit, new))
            } else if edit == .add {
                XCTAssertNil(position)
                members.append(JSONMember(key: key, value: try XCTUnwrap(new)))
            } else {
                members.remove(at: try XCTUnwrap(position))
            }
            return .object(members)
        case .null, .bool, .number, .string:
            XCTFail("cannot edit a scalar")
            return value
        }
    }
}

import JSONViewerCore
import XCTest

final class JSONSchemaTests: XCTestCase {
    private func report(_ schema: String, _ value: String, limit: Int = 100) throws -> SchemaReport {
        let schema = try XCTUnwrap(JSONSchema(root: JSONParser().parse(schema)))
        return try schema.report(on: JSONParser().parse(value), limit: limit)
    }

    private func problems(_ schema: String, _ value: String) throws -> [String] {
        try report(schema, value).problems.map { "\($0.location) \($0.message)" }
    }

    func testPointsAtWhatDoesNotFit() throws {
        let schema = """
        {"type": "object", "required": ["id", "name"], "additionalProperties": false,
         "properties": {"id": {"type": "integer", "minimum": 1}, "name": {"type": "string", "minLength": 2},
          "role": {"enum": ["admin", "user"]}, "tags": {"type": "array", "items": {"type": "string"}, "uniqueItems": true}}}
        """
        XCTAssertEqual(try problems(schema, #"{"id": 7.0, "name": "지우", "role": "user", "tags": ["a", "b"]}"#), [])
        XCTAssertEqual(
            try problems(schema, #"{"id": 0, "role": "guest", "tags": ["a", 1, "a"], "age": 3}"#).sorted(),
            [
                "$ needs the key \"name\"",
                "$.age is a key that the schema does not know",
                "$.id should be at least 1, not 0",
                "$.role should be one of \"admin\", \"user\"",
                "$.tags[1] should be string, not number",
                "$.tags[2] is the same as item 0",
            ]
        )
        XCTAssertEqual(try report(schema, #"{"id": 1, "name": "ab", "tags": ["a", 1]}"#).problems.first?.path, [2, 1])
    }

    func testCombinesSchemas() throws {
        XCTAssertEqual(try problems(#"{"anyOf": [{"type": "string"}, {"type": "null"}]}"#, "1"), ["$ fits none of the 2 allowed forms"])
        XCTAssertEqual(
            try problems(#"{"oneOf": [{"minimum": 1}, {"maximum": 5}]}"#, "3"),
            ["$ fits 2 forms where only one is allowed"]
        )
        XCTAssertEqual(try problems(#"{"allOf": [{"minimum": 1}, {"multipleOf": 0.1}]}"#, "1.3"), [])
        XCTAssertEqual(try problems(#"{"not": {"type": "array"}}"#, "[]"), ["$ has a form that is not allowed"])
        let conditional = #"{"if": {"properties": {"kind": {"const": "file"}}}, "then": {"required": ["path"]}, "else": {"required": ["url"]}}"#
        XCTAssertEqual(try problems(conditional, #"{"kind": "file"}"#), ["$ needs the key \"path\""])
        XCTAssertEqual(try problems(conditional, #"{"kind": "web"}"#), ["$ needs the key \"url\""])
    }

    func testFollowsReferences() throws {
        let tree = ##"{"$id": "https://example.com/tree", "$ref": "#/$defs/node", "$defs": {"node": {"type": "object", "properties": {"left": {"$ref": "#/$defs/node"}, "right": {"$ref": "https://example.com/tree#leaf"}}}, "leaf": {"$anchor": "leaf", "type": "number"}}}"##
        XCTAssertEqual(try problems(tree, #"{"left": {"left": {"right": "x"}}}"#), ["$.left.left.right should be number, not string"])
        XCTAssertEqual(try problems(##"{"$ref": "#"}"##, "1"), [])
        let escaped = ##"{"$ref": "#/$defs/a~1b%20c", "$defs": {"a/b c": {"type": "null"}}}"##
        XCTAssertEqual(try problems(escaped, "1"), ["$ should be null, not number"])
    }

    func testTellsWhatItCannotCheck() throws {
        let report = try report(#"{"properties": {"a": {"format": "email"}, "b": {"$ref": "other.json"}, "c": {"pattern": "("}}}"#, #"{"a": "x", "b": 1, "c": "y"}"#)
        XCTAssertEqual(report.problems, [])
        XCTAssertEqual(report.uncheckedKeywords, ["$ref other.json", "format", "pattern ("])
        XCTAssertNil(JSONSchema(root: .array([])))
    }

    func testChecksListsAndNames() throws {
        XCTAssertEqual(
            try problems(#"{"prefixItems": [{"type": "string"}], "items": {"type": "number"}, "maxItems": 2}"#, #"["a", 1, "b"]"#).sorted(),
            ["$ should have at most 2 items, not 3", "$[2] should be number, not string"]
        )
        XCTAssertEqual(try problems(#"{"contains": {"const": 1.0}}"#, "[1]"), [])
        XCTAssertEqual(
            try problems(#"{"patternProperties": {"^x-": {"type": "string"}}, "additionalProperties": {"type": "number"}}"#, #"{"x-a": 1, "b": 2}"#),
            ["$['x-a'] should be string, not number"]
        )
        XCTAssertEqual(try problems(#"{"pattern": "^[a-z]+$"}"#, #""A1""#), ["$ does not match ^[a-z]+$"])
    }

    func testStopsAtLimit() throws {
        let report = try report(#"{"items": {"type": "string"}}"#, "[1, 2, 3, 4]", limit: 2)
        XCTAssertEqual(report.problems.count, 2)
        XCTAssertTrue(report.isLimited)
    }
}

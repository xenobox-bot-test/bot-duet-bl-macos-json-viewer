import XCTest
@testable import JSONViewerCore

final class YAMLParserTests: XCTestCase {
    private func json(_ text: String) throws -> String {
        JSONFormatter(style: .compact).string(from: try YAMLParser().parse(text))
    }

    private func failure(_ text: String) -> JSONParseError? {
        do {
            _ = try YAMLParser().parse(text)
            return nil
        } catch {
            return error as? JSONParseError
        }
    }

    func testReadsBlocks() throws {
        let expected = [
            "a: 1\nb:\n  - x\n  - y: 2\n    z: 3\n": #"{"a":1,"b":["x",{"y":2,"z":3}]}"#,
            "a:\n- 1\n- 2\nb: c\n": #"{"a":[1,2],"b":"c"}"#,
            "- - a\n  - b\n- c\n": #"[["a","b"],"c"]"#,
            "-\n  a: 1\n-\n  - b\n-\n": #"[{"a":1},["b"],null]"#,
            "a:\nb:\n  c:\n": #"{"a":null,"b":{"c":null}}"#,
            "# top\na:   # note\n  # inside\n  b: x#y # end\n": #"{"a":{"b":"x#y"}}"#,
            "a: x\r\nb:\r\n  - 1\r\n": #"{"a":"x","b":[1]}"#,
            "url: http://x.y:80/z\nneg: -1\nkey with space: v\n": #"{"url":"http://x.y:80/z","neg":-1,"key with space":"v"}"#,
            "a: one\n  two\n\n  three\nb: 2": #"{"a":"one two\nthree","b":2}"#,
            "just text\nmore\n": #""just text more""#,
            "": "null",
            "# only\n": "null"
        ]
        for (text, value) in expected { XCTAssertEqual(try json(text), value, text) }
    }

    func testReadsScalars() throws {
        let text = """
        list: [1, -2.5, 1e3, +4, .5, 0x1F, 0644, 1.2.3, 2026-12-26, 10:05, 1_000, .inf]
        words: [true, False, yes, no, null, ~, "true", '1', !!str 12, a b]
        """
        XCTAssertEqual(
            try json(text),
            #"{"list":[1,-2.5,1e3,4,0.5,31,"0644","1.2.3","2026-12-26","10:05","1_000",".inf"],"#
                + #""words":[true,false,"yes","no",null,null,"true","1","12","a b"]}"#
        )
    }

    func testReadsQuotedText() throws {
        XCTAssertEqual(try json(#"a: 'it''s'"#), #"{"a":"it's"}"#)
        XCTAssertEqual(try YAMLParser().parse(#""x\ty \x41\u00e9\U0001F600 \ud83d\ude00 \/""#), .string("x\ty Aé😀 😀 /"))
        XCTAssertEqual(try json("a: \"x\n  y\n\n  z \\\n  w\"\n"), #"{"a":"x y\nz w"}"#)
        XCTAssertEqual(try json("\"a b\": 1\n'c:d': 2\n"), #"{"a b":1,"c:d":2}"#)
    }

    func testReadsBlockText() throws {
        XCTAssertEqual(try json("a: |\n  x\n   y\n\n  z\n\nb: 1\n"), #"{"a":"x\n y\n\nz\n","b":1}"#)
        XCTAssertEqual(try json("a: >-\n  one\n  two\n\n  three\n    four\n  five\n"), #"{"a":"one two\nthree\n  four\nfive"}"#)
        XCTAssertEqual(try json("a: |+\n  x\n\n\nb: |2\n    y\n   z"), #"{"a":"x\n\n\n","b":"  y\n z"}"#)
        XCTAssertEqual(try json("- |\n a\n- >\n b\n c\n- |-\n"), #"["a\n","b c\n",""]"#)
    }

    func testReadsFlowCollections() throws {
        XCTAssertEqual(
            try json("a: {b: 1, c: [x, y z, {d: e}],}\nf: [1,\n  2, # note\n  3]\ng: [k: v, 'q':1, {h, i: }]\n"),
            #"{"a":{"b":1,"c":["x","y z",{"d":"e"}]},"f":[1,2,3],"g":[{"k":"v"},{"q":1},{"h":null,"i":null}]}"#
        )
        XCTAssertEqual(try json(#"{"a":[1,{"b":null}],"c":"x"}"#), #"{"a":[1,{"b":null}],"c":"x"}"#)
    }

    func testFollowsAnchorsAndMerges() throws {
        XCTAssertEqual(try json("a: &x\n  k: v\nb: *x\nc: &y 1\nd: [*y, *y]\n"), #"{"a":{"k":"v"},"b":{"k":"v"},"c":1,"d":[1,1]}"#)
        XCTAssertEqual(
            try json("base: &b {x: 1, y: 2}\nmore: &m {y: 3, z: 4}\none:\n  <<: *b\n  y: 9\ntwo:\n  <<: [*b, *m]\n"),
            #"{"base":{"x":1,"y":2},"more":{"y":3,"z":4},"one":{"x":1,"y":9},"two":{"x":1,"y":2,"z":4}}"#
        )
        var bomb = "a0: &a0 [x, x, x, x, x, x, x, x, x, x]\n"
        for level in 1...9 {
            bomb += "a\(level): &a\(level) [" + Array(repeating: "*a\(level - 1)", count: 10).joined(separator: ", ") + "]\n"
        }
        XCTAssertEqual(failure(bomb)?.reason, .tooManyAliases)
    }

    func testReadsSeveralDocuments() throws {
        XCTAssertEqual(try json("%YAML 1.2\n---\na: 1\n---\n- b\n...\n"), #"[{"a":1},["b"]]"#)
        XCTAssertEqual(try json("--- text\n"), #""text""#)
        XCTAssertEqual(try json("---\n---\na: 1\n"), #"[null,{"a":1}]"#)
    }

    func testTellsWhereItFails() {
        let expected: [(String, JSONParseError.Reason, Int, Int)] = [
            ("a:\n\tb: 1\n", .tabIndentation, 2, 1),
            ("a: 1\n  b: 2\n", .badIndentation, 2, 3),
            ("a:\n    b: 1\n  c: 2\n", .badIndentation, 3, 3),
            ("a: *b\n", .unknownAlias("b"), 1, 4),
            ("a: [1, 2\n", .unexpectedEnd, 2, 1),
            ("a: \"x\n", .unexpectedEnd, 1, 4),
            ("a: @x\n", .unexpectedCharacter("@"), 1, 4),
            ("a: \"\\q\"\n", .invalidEscape, 1, 5),
            ("? a\n: b\n", .unsupportedKey, 1, 1),
            ("a: 1\nb\n", .expected("':'"), 2, 1),
            (String(repeating: "[", count: 200), .nestingTooDeep(limit: 128), 1, 129)
        ]
        for (text, reason, line, column) in expected {
            let error = failure(text)
            XCTAssertEqual(error?.reason, reason, text)
            XCTAssertEqual(error?.line, line, text)
            XCTAssertEqual(error?.column, column, text)
        }
    }

    func testReadsWhatTheFormatterWrites() throws {
        let texts = [
            "plain", "null", "~", "- a", "x: y", "x #y", "#z", "'q'", "\"q\"", "tab\there", " lead", "trail ", "*a", "&a",
            "!t", "%d", "@b", "`c`", "{", "[", ">", "|", "?", "1", "1.5", "0x1F", "a\n\nb\n", "\nfirst", " in\nout", "end\n\n",
            "cr\r\nlf", "줄\n바꿈", "emoji 👩‍💻", "\u{1}", "\u{2028}x\ny", "No", "a\\b", "", "---", "a: |\n  b\n"
        ]
        let value = JSONValue.object([
            JSONMember(key: "list", value: .array(texts.map(JSONValue.string))),
            JSONMember(key: "keys", value: .object(texts.map { JSONMember(key: $0, value: .string($0)) })),
            JSONMember(key: "deep", value: .array([.array([.object([JSONMember(key: "t", value: .string("a\nb"))])]), .object([]), .array([])])),
            JSONMember(key: "numbers", value: .array(["0", "-1.50", "1E+9"].map { .number(JSONNumber(literal: $0)) })),
            JSONMember(key: "flags", value: .array([.bool(true), .bool(false), .null]))
        ])
        XCTAssertEqual(try YAMLParser().parse(YAMLFormatter().string(from: value)), value)
    }
}

import XCTest
@testable import JSONViewerCore

final class TOMLParserTests: XCTestCase {
    private func json(_ text: String) throws -> String {
        JSONFormatter(style: .compact).string(from: try TOMLParser().parse(text))
    }

    private func failure(_ text: String) -> JSONParseError? {
        do {
            _ = try TOMLParser().parse(text)
            return nil
        } catch {
            return error as? JSONParseError
        }
    }

    func testReadsTables() throws {
        let expected = [
            "": "{}",
            "\u{FEFF}# note\r\na = 1 # one\r\n\"b c\" = 'x'\r\n": #"{"a":1,"b c":"x"}"#,
            "a.b.c = 1\na.\"b\".d = 2\n3 = true": #"{"a":{"b":{"c":1,"d":2}},"3":true}"#,
            "[a.b]\nx = 1\n[ a . c ]\n[a]\ny = 2\n": #"{"a":{"b":{"x":1},"c":{},"y":2}}"#,
            "[[p]]\nn = 1\n[p.q]\nr = 2\n[[p.s]]\n[[p.s]]\nt = 3\n[[p]]\n": #"{"p":[{"n":1,"q":{"r":2},"s":[{},{"t":3}]},{}]}"#,
            "a = { x = 1, y.z = [ ], }\nb = [\n  1, # one\n  [2, 'three'],\n]\n": #"{"a":{"x":1,"y":{"z":[]}},"b":[1,[2,"three"]]}"#
        ]
        for (text, value) in expected { XCTAssertEqual(try json(text), value, text) }
    }

    func testReadsScalars() throws {
        XCTAssertEqual(
            try json("n = [+1, -2, 1_000, 0xFF, 0o17, 0b101, 3.5, -1e+5, 6.02_2e23, 0, -0.0]"),
            #"{"n":[1,-2,1000,255,15,5,3.5,-1e+5,6.022e23,0,-0.0]}"#
        )
        XCTAssertEqual(
            try json("t = [1979-05-27T07:32:00Z, 1979-05-27 07:32:00.5-07:00, 1979-05-27, 07:32:00, inf, -nan]\nd = 1979-05-27 # day"),
            #"{"t":["1979-05-27T07:32:00Z","1979-05-27 07:32:00.5-07:00","1979-05-27","07:32:00","inf","-nan"],"d":"1979-05-27"}"#
        )
    }

    func testReadsStrings() throws {
        let text = #"""
        a = "tab\t\"q\" \u00e9 \U0001F600 \\"
        b = 'C:\dir'
        c = """
        one
        two \
            three ""quoted"""""
        d = '''
        raw \n 'x''''
        e = ""
        f = """"""
        """#
        let value = try TOMLParser().parse(text)
        XCTAssertEqual(value["a"], .string("tab\t\"q\" é 😀 \\"))
        XCTAssertEqual(value["b"], .string("C:\\dir"))
        XCTAssertEqual(value["c"], .string("one\ntwo three \"\"quoted\"\""))
        XCTAssertEqual(value["d"], .string("raw \\n 'x'"))
        XCTAssertEqual(value["e"], .string(""))
        XCTAssertEqual(value["f"], .string(""))
    }

    func testPointsAtMistakes() {
        let expected: [(String, JSONParseError.Reason, Int, Int)] = [
            ("a = 1\na = 2", .repeatedKey("a"), 2, 1),
            ("[a]\n[b]\n[a]\n", .repeatedKey("a"), 3, 1),
            ("a = {}\n[a.b]\n", .repeatedKey("a"), 2, 1),
            ("[[a]]\n[a]\n", .repeatedKey("a"), 2, 1),
            ("a = 1 2", .unexpectedCharacter("2"), 1, 7),
            ("a = hello", .unexpectedCharacter("h"), 1, 5),
            ("a = 012", .invalidNumber, 1, 5),
            ("a = 1__0", .invalidNumber, 1, 5),
            ("a = \"\\q\"", .invalidEscape, 1, 6),
            ("a = \"b\nc\"", .unescapedControlCharacter, 1, 7),
            ("a = [1,", .unexpectedEnd, 1, 8),
            ("a =", .unexpectedEnd, 1, 4),
            ("= 1", .unexpectedCharacter("="), 1, 1),
            ("[a\nb = 1", .unexpectedCharacter("\n"), 1, 3)
        ]
        for (text, reason, line, column) in expected {
            let failure = failure(text)
            XCTAssertEqual(failure?.reason, reason, text)
            XCTAssertEqual([failure?.line, failure?.column], [line, column], text)
        }
        let deep = "a = " + String(repeating: "[", count: 200)
        XCTAssertEqual(failure(deep)?.reason, .nestingTooDeep(limit: 128))
    }
}

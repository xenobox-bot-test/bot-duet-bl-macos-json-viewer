import XCTest
@testable import JSONViewerCore

final class SettingsParserTests: XCTestCase {
    private func parse(_ text: String) -> String {
        JSONFormatter(style: .compact).string(from: SettingsParser().parse(text))
    }

    func testReadsSections() {
        XCTAssertEqual(parse("""
        ; made by hand
        name = api
        [server]
        host=localhost
        port : 8080

        [remote "origin"] # main
        url = https://a.b/x?y=1#top
        fetch
        [server]
        port = 9090
        """), #"{"name":"api","server":{"host":"localhost","port":"8080","port":"9090"},"remote \"origin\"":{"url":"https://a.b/x?y=1#top","fetch":null}}"#)
        XCTAssertEqual(parse(""), "{}")
        XCTAssertEqual(parse("# only a note\n"), "{}")
    }

    func testReadsEnvironmentFiles() {
        XCTAssertEqual(
            parse("export API_KEY=\"a b\" # note\r\nEMPTY=\r\nQUOTE='it'\r\nTEXT=say \"hi\"\r\nHALF=\"open\r\n"),
            #"{"API_KEY":"a b","EMPTY":"","QUOTE":"it","TEXT":"say \"hi\"","HALF":"\"open"}"#
        )
    }

    func testChoosesTheSeparator() {
        XCTAssertEqual(
            parse("server.port:80\nurl: a?b=c\n//registry/:_token=abc\n: x\n"),
            #"{"server.port":"80","url":"a?b=c","//registry/:_token":"abc","":"x"}"#
        )
    }

    func testReadsProperties() {
        XCTAssertEqual(
            parse("! note\ntitle=\\uC8FC\\uBB38 \\u12\nlist=a,\\\n  b,\\\n  c\npath=C:\\users\\\nnext=1"),
            #"{"title":"주문 \\u12","list":"a,b,c","path":"C:\\users\\","next":"1"}"#
        )
    }
}

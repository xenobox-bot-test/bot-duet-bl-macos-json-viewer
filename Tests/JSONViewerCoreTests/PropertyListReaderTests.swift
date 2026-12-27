import XCTest
@testable import JSONViewerCore

final class PropertyListReaderTests: XCTestCase {
    private func document(_ content: String) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        \(content)
        </plist>
        """.utf8)
    }

    private func json(_ data: Data) throws -> String {
        JSONFormatter(style: .compact).string(from: try PropertyListReader().parse(data))
    }

    func testReadsXMLInItsOrder() throws {
        let data = document("""
        <dict>
            <key>Name</key>
            <string>A &amp; B</string>
            <key>Build</key>
            <integer>12</integer>
            <key>Ratio</key>
            <real>1.5</real>
            <key>On</key>
            <true/>
            <key>Made</key>
            <date>2026-12-26T22:00:00Z</date>
            <key>Blob</key>
            <data>
            AQID
            BA==
            </data>
            <key>List</key>
            <array>
                <dict/>
                <array/>
                <string></string>
                <false/>
            </array>
        </dict>
        """)
        XCTAssertEqual(
            try json(data),
            #"{"Name":"A & B","Build":12,"Ratio":1.5,"On":true,"Made":"2026-12-26T22:00:00Z","Blob":"AQIDBA==","List":[{},[],"",false]}"#
        )
    }

    func testReadsOldStyleText() throws {
        XCTAssertEqual(try json(Data("\"Open\" = \"열기\";\n/* note */\n\"Close\" = \"닫기\";\n".utf8)), #"{"Close":"닫기","Open":"열기"}"#)
    }

    func testTellsWhereXMLFails() {
        let broken = [
            ("<dict>\n<key>a</key>\n<string>x</sting>\n</dict>", 6),
            ("<dict>\n<string>no key</string>\n</dict>", 5),
            ("<dict>\n<key>a</key>\n</dict>", 6),
            ("<array>\n<other/>\n</array>", 5)
        ]
        for (content, line) in broken {
            XCTAssertThrowsError(try PropertyListReader().parse(document(content)), content) { error in
                XCTAssertEqual((error as? JSONParseError)?.reason, .invalidPropertyList)
                XCTAssertEqual((error as? JSONParseError)?.line, line, content)
            }
        }
        XCTAssertThrowsError(try PropertyListReader().parse(Data("<html></html>".utf8)))
    }
}

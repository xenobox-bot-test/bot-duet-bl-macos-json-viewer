import XCTest
@testable import JSONViewerCore

final class XMLReaderTests: XCTestCase {
    private func json(_ text: String) throws -> String {
        JSONFormatter(style: .compact).string(from: try XMLReader().parse(Data(text.utf8)))
    }

    func testReadsAttributesTextAndRepeatedElements() throws {
        let text = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!-- report -->
        <suite name="api" tests="2">
          <case time="0.5" id="007">ok</case>
          <case time="1.25"/>
          <note>한글 &amp; more</note>
          <empty/>
          <script><![CDATA[a < b]]></script>
        </suite>
        """
        XCTAssertEqual(
            try json(text),
            ##"{"suite":{"@name":"api","@tests":2,"case":[{"@id":"007","@time":0.5,"#text":"ok"},{"@time":1.25}],"##
                + ##""note":"한글 & more","empty":null,"script":"a < b"}}"##
        )
    }

    func testKeepsPrefixesAndTextAroundElements() throws {
        XCTAssertEqual(
            try json("<a:list xmlns:a=\"urn:a\"><a:item>1</a:item> one <b/> two</a:list>"),
            ##"{"a:list":{"@xmlns:a":"urn:a","a:item":1,"b":null,"#text":"one  two"}}"##
        )
    }

    func testDoesNotReadOtherFiles() throws {
        let text = "<!DOCTYPE a [<!ENTITY secret SYSTEM \"file:///etc/hosts\">]>\n<a>x&secret;</a>"
        let value = try? XMLReader().parse(Data(text.utf8))
        XCTAssertNotEqual(value?["a"]?.isContainer, true)
        XCTAssertFalse(String(describing: value).contains("localhost"))
    }

    func testTellsWhereItFails() {
        XCTAssertThrowsError(try XMLReader().parse(Data("<a>\n<b>x</c>\n</a>".utf8))) { error in
            let error = error as? JSONParseError
            XCTAssertEqual(error?.reason, .invalidXML)
            XCTAssertEqual(error?.line, 2)
            XCTAssertEqual(error?.offset, 4)
        }
        XCTAssertThrowsError(try XMLReader().parse(Data()))
        XCTAssertThrowsError(try XMLReader().parse(Data("plain text".utf8)))
    }

    func testStopsWhenCancelled() {
        let text = "<a>" + String(repeating: "<b/>", count: 10_000) + "</a>"
        XCTAssertThrowsError(try XMLReader().parse(Data(text.utf8)) { _ in throw CancellationError() }) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }
}

import JSONViewerCore
import XCTest

final class JSONSizesTests: XCTestCase {
    func testCountsTheBytesOfCompactText() throws {
        for text in [
            "{}", "[]", "[null,true,false]", #"{"가":"나\n\t\"\\\b\u0001","n":[-1.5e3,{"a":[]}]}"#, #""plain""#, "12",
        ] {
            let value = try JSONParser().parse(text)
            let written = JSONFormatter(style: .compact).string(from: value).utf8.count
            XCTAssertEqual(value.compactByteCount, written, text)
            XCTAssertEqual(JSONSizes(of: value).byteCount, written, text)
        }
    }

    func testPutsTheLargestItemsFirst() throws {
        let value = try JSONParser().parse(#"{"a":1,"list":[1,2,3],"b":2,"text":"long enough text"}"#)
        let sizes = JSONSizes(of: value, limit: 3)
        XCTAssertEqual(sizes.childCount, 4)
        XCTAssertEqual(sizes.items.map(\.component), [.key("text"), .key("list"), .key("a")])
        XCTAssertEqual(sizes.items.map(\.position), [3, 1, 0])
        XCTAssertEqual(sizes.items.map(\.childCount), [nil, 3, nil])
    }
}

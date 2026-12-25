import XCTest
@testable import JSONViewerCore

final class CSVParserTests: XCTestCase {
    private func compact(_ text: String) throws -> String {
        JSONFormatter(style: .compact).string(from: try CSVParser().parse(text))
    }

    func testReadsRowsWithTypedValues() throws {
        XCTAssertEqual(
            try compact("name,age,ok,score,note\nKim,31,true,-1.5e3,\nLee,007,false,1.,x\n"),
            #"[{"name":"Kim","age":31,"ok":true,"score":-1.5e3,"note":null},"#
                + #"{"name":"Lee","age":"007","ok":false,"score":"1.","note":"x"}]"#
        )
    }

    func testReadsQuotedFields() throws {
        XCTAssertEqual(
            try compact("a,b\r\n\"x, \"\"y\"\"\nz\",\"12\"\r\n\"\",끝"),
            #"[{"a":"x, \"y\"\nz","b":"12"},{"a":"","b":"끝"}]"#
        )
    }

    func testFindsSeparator() throws {
        XCTAssertEqual(try compact("a\tb,c\td\n1\t2\t3\n"), #"[{"a":1,"b,c":2,"d":3}]"#)
        XCTAssertEqual(try compact("a;b;\"c,d,e,f\"\n1;2;3\n"), #"[{"a":1,"b":2,"c,d,e,f":3}]"#)
    }

    func testNamesColumnsWithoutNameAndRepeatedColumns() throws {
        XCTAssertEqual(
            try compact("\u{FEFF}id,,id\n1,2,3,4\n\n5\n"),
            #"[{"id":1,"Column 2":2,"id 2":3,"Column 4":4},{"id":5}]"#
        )
    }

    func testReadsTextWithoutRows() throws {
        XCTAssertEqual(try compact(""), "[]")
        XCTAssertEqual(try compact("a,b\n"), "[]")
    }

    func testReadsExportedTableBack() throws {
        let source = try JSONParser().parse(#"[{"a":"x,\"y\"","b":1},{"a":"줄\n바꿈","b":2.5}]"#)
        let table = try XCTUnwrap(JSONTable(source))
        XCTAssertEqual(try CSVParser().parse(table.csv(rows: table.elements.indices)), source)
    }
}

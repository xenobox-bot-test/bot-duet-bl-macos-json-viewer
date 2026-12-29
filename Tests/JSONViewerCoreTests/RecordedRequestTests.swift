import XCTest
@testable import JSONViewerCore

final class RecordedRequestTests: XCTestCase {
    private let recording = #"""
    {"log": {"entries": [
      {"request": {"method": "GET", "url": "https://api.example.com/v1/items?q=it's", "headers": [
         {"name": ":authority", "value": "api.example.com"}, {"name": "Host", "value": "api.example.com"},
         {"name": "Accept", "value": "application/json"}, {"name": "X-Empty", "value": ""}]},
       "response": {"status": 200, "content": {"size": 1}}},
      {"request": {"method": "put", "url": "http://localhost:80/a", "headers": [], "postData": {"text": "{\"name\":\"a\"}\n"}},
       "response": {"status": 204}},
      {"request": {"method": "POST", "url": "http://localhost/b", "headers": [], "postData": {"text": "a=1"}}},
      {"request": {"method": "HEAD", "url": "http://localhost/c", "headers": []}},
      {"request": {"method": "GET", "url": "data:text/plain,a", "headers": []}}
    ]}}
    """#

    private func curl(_ path: TreePath) throws -> String? {
        RecordedRequest(around: path, in: try JSONParser().parse(recording))?.curl
    }

    func testWritesCurlCommands() throws {
        let first = #"""
        curl 'https://api.example.com/v1/items?q=it'\''s' \
          -H 'Accept: application/json' \
          -H 'X-Empty;' \
          --compressed
        """#
        for path in [[0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0, 2, 1, 0], [0, 0, 0, 1, 1, 0]] {
            XCTAssertEqual(try curl(path), first)
        }
        XCTAssertEqual(try curl([0, 0, 1]), """
        curl 'http://localhost:80/a' \\
          -X 'PUT' \\
          --data-raw '{"name":"a"}
        ' \\
          --compressed
        """)
        XCTAssertEqual(try curl([0, 0, 2]), "curl 'http://localhost/b' \\\n  --data-raw 'a=1' \\\n  --compressed")
        XCTAssertEqual(try curl([0, 0, 3, 0]), "curl 'http://localhost/c' \\\n  --head \\\n  --compressed")
    }

    func testWritesOnlyRequests() throws {
        for path in [[], [0], [0, 0], [0, 0, 4], [0, 0, 9]] {
            XCTAssertNil(try curl(path))
        }
        XCTAssertNil(RecordedRequest(around: [0], in: try JSONParser().parse(#"{"url":"https://a.b","method":"GET"}"#)))
    }
}

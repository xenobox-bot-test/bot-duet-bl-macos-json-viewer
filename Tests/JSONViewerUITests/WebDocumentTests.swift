import Foundation
import JSONViewerCore
import XCTest
@testable import JSONViewerUI

private final class StubServer: URLProtocol {
    struct Answer {
        var status = 200
        var type = "application/json"
        var body = ""
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var currentAnswers: [String: Answer] = [:]

    static var answers: [String: Answer] {
        get { lock.withLock { currentAnswers } }
        set { lock.withLock { currentAnswers = newValue } }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host() == "json-viewer.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    nonisolated(unsafe) private static var received: URLRequest?

    static var lastRequest: URLRequest? {
        lock.withLock { received }
    }

    private static func body(of request: URLRequest) -> Data? {
        guard let stream = request.httpBodyStream else { return request.httpBody }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var bytes = [UInt8](repeating: 0, count: 1_024)
        while case let count = stream.read(&bytes, maxLength: bytes.count), count > 0 { data.append(contentsOf: bytes[..<count]) }
        return data
    }

    override func startLoading() {
        guard let url = request.url else { return }
        var received = request
        received.httpBody = StubServer.body(of: request)
        StubServer.lock.withLock { StubServer.received = received }
        let answer = StubServer.answers[url.path()] ?? Answer(status: 404)
        let response = HTTPURLResponse(
            url: url,
            statusCode: answer.status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": answer.type]
        )
        if let response { client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class WebDocumentTests: XCTestCase {
    override func setUp() async throws {
        URLProtocol.registerClass(StubServer.self)
        StubServer.answers = [:]
    }

    override func tearDown() async throws {
        URLProtocol.unregisterClass(StubServer.self)
    }

    private func url(_ path: String) throws -> URL {
        try XCTUnwrap(URL(string: "https://json-viewer.test\(path)"))
    }

    func testReadsAddresses() {
        XCTAssertEqual(WebDocument.url(from: " api.example.com/users?page=2 ")?.absoluteString, "https://api.example.com/users?page=2")
        XCTAssertEqual(WebDocument.url(from: "localhost:3000/a")?.absoluteString, "http://localhost:3000/a")
        XCTAssertEqual(WebDocument.url(from: "http://example.com")?.absoluteString, "http://example.com")
        for text in ["", "two words", "file:///etc/hosts", "ftp://example.com/a", "https://"] {
            XCTAssertNil(WebDocument.url(from: text), text)
        }
        XCTAssertEqual(WebDocument.suggestedAddress(in: "https://example.com/a.json\n"), "https://example.com/a.json")
        XCTAssertEqual(WebDocument.suggestedAddress(in: "{\"a\": \"https://example.com\"}"), "")
        XCTAssertEqual(WebDocument.suggestedAddress(in: "word"), "")
        XCTAssertEqual(WebDocument.suggestedAddress(in: nil), "")
    }

    func testReadsTheCurlCommandOfARecordedRequest() async throws {
        let model = DocumentModel(text: #"""
        {"log":{"entries":[{"request":{"method":"POST","url":"https://a.b/c?d=it's","headers":[{"name":"Content-Type","value":"text/x"}],"postData":{"text":"e'f"}},"response":{}}]}}
        """#)
        await model.waitForParse()
        let tree = try XCTUnwrap(model.tree)
        XCTAssertNil(tree.request(around: [0]))
        let request = try WebRequest.read(try XCTUnwrap(tree.request(around: [0, 0, 0, 1])).curl)
        XCTAssertEqual(request.url.host(), "a.b")
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers, [.init(name: "Content-Type", value: "text/x")])
        XCTAssertEqual(request.body, Data("e'f".utf8))
    }

    func testReadsCurlCommands() throws {
        let copied = """
        curl 'https://api.example.com/search?q=a&n=1' \\
          -H 'accept: application/json' \\
          -H 'Accept-Encoding: gzip, br' \\
          -H $'x-note: it\\'s \\u00e9' \\
          -b "session=\\"abc\\"" \\
          --compressed --data-raw '{"query":"{ me { id } }"}'
        """
        let request = try WebRequest.read(copied)
        XCTAssertEqual(request.url.absoluteString, "https://api.example.com/search?q=a&n=1")
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.body.map { String(decoding: $0, as: UTF8.self) }, #"{"query":"{ me { id } }"}"#)
        XCTAssertEqual(request.headers.map { "\($0.name): \($0.value)" }, [
            "accept: application/json", "x-note: it's é", "Cookie: session=\"abc\"", "Content-Type: application/x-www-form-urlencoded",
        ])
        let onOneLine = try WebRequest.read(copied.replacing("\n", with: " "))
        XCTAssertEqual(onOneLine, request)
        let short = try WebRequest.read("$ curl -sSLu me:pw -G localhost:8080/a -dq=1 -o out.json")
        XCTAssertEqual(short.url.absoluteString, "http://localhost:8080/a?q=1")
        XCTAssertEqual(short.method, "GET")
        XCTAssertNil(short.body)
        XCTAssertEqual(short.headers, [.init(name: "Authorization", value: "Basic bWU6cHc=")])
        XCTAssertEqual(try WebRequest.read("api.example.com/a"), WebRequest(url: try XCTUnwrap(URL(string: "https://api.example.com/a"))))
        XCTAssertEqual(WebDocument.suggestedAddress(in: " \(copied)\n"), copied)
    }

    func testRefusesCurlCommands() {
        let commands: [(String, WebRequestError?)] = [
            ("curl -s", .address("")), ("curlew.example", nil), ("curl https://a.b -X delete", .method("DELETE")),
            ("curl https://a.b --form a=b", .unknownOption("--form")), ("curl https://a.b -Z", .unknownOption("-Z")),
            ("curl https://a.b -d @secret.json", .bodyFromFile), ("curl 'https://a.b", .openQuote), ("curl https://a.b -H", .missingValue("--header")),
        ]
        for (text, expected) in commands { check(text, expected) }
    }

    private func check(_ text: String, _ expected: WebRequestError?) {
        do {
            _ = try WebRequest.read(text)
            XCTAssertNil(expected, text)
        } catch {
            XCTAssertEqual(error as? WebRequestError, expected, text)
        }
    }

    func testOpensCurlCommandAndKeepsItsHeaders() async throws {
        StubServer.answers["/search"] = .init(body: "{\"a\":1}")
        let tabs = DocumentTabs()
        await tabs.open(try WebRequest.read("curl https://json-viewer.test/search -H 'Authorization: Bearer t' -d q=1"))
        XCTAssertNil(tabs.selected.fileError)
        XCTAssertEqual(tabs.selected.text, "{\"a\":1}")
        XCTAssertFalse(tabs.selected.canAutoReload)
        StubServer.answers["/search"] = .init(body: "{\"a\":2}")
        await tabs.selected.reload()
        XCTAssertEqual(tabs.selected.text, "{\"a\":2}")
        XCTAssertEqual(StubServer.lastRequest?.httpMethod, "POST")
        XCTAssertEqual(StubServer.lastRequest?.httpBody, Data("q=1".utf8))
        XCTAssertEqual(StubServer.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer t")
        await tabs.open(try WebRequest.read("curl https://json-viewer.test/search -H 'Accept: text/csv'"))
        XCTAssertEqual(tabs.tabs.count, 1)
        XCTAssertTrue(tabs.selected.canAutoReload)
        XCTAssertNil(StubServer.lastRequest?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(StubServer.lastRequest?.value(forHTTPHeaderField: "Accept"), "text/csv")
    }

    func testOpensAndReloadsAddress() async throws {
        StubServer.answers["/users"] = .init(body: "{\"a\":1}")
        let tabs = DocumentTabs()
        await tabs.open(try url("/users"))
        let model = tabs.selected
        XCTAssertNil(model.fileError)
        XCTAssertEqual(tabs.tabs.count, 1)
        XCTAssertTrue(model.title.hasPrefix("users"), model.title)
        XCTAssertEqual(model.webURL, try url("/users"))
        XCTAssertNil(model.fileURL)
        XCTAssertTrue(model.canSave)
        XCTAssertFalse(model.canSaveInPlace)
        XCTAssertEqual(model.suggestedFileName, model.title)
        StubServer.answers["/users"] = .init(body: "{\"a\":2}")
        await model.reload()
        XCTAssertEqual(model.text, "{\"a\":2}")
        StubServer.answers["/users"] = .init(status: 500)
        await model.reload()
        XCTAssertEqual(model.text, "{\"a\":2}")
        XCTAssertTrue(model.fileError?.hasPrefix("https://json-viewer.test/users: The server answered 500") == true, model.fileError ?? "")
        await tabs.open(try url("/missing"))
        XCTAssertEqual(tabs.tabs.count, 1)
        XCTAssertTrue(tabs.selected.fileError?.contains("404") == true)
    }

    func testReloadsByItself() async throws {
        func wait(until isDone: () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !isDone(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(isDone())
        }
        StubServer.answers["/state"] = .init(body: "{\"jobs\":{\"left\":2}}")
        let model = DocumentModel()
        XCTAssertFalse(model.canAutoReload)
        await model.open(try url("/state"))
        model.tree?.show([0, 0])
        XCTAssertNil(model.previousVersion)
        model.startAutoReload(every: .milliseconds(20))
        StubServer.answers["/state"] = .init(body: "{\"jobs\":{\"left\":1}}")
        try await wait { model.text.contains("1") }
        XCTAssertTrue(model.isAutoReloading)
        XCTAssertEqual(model.tree?.selection, [0, 0])
        await model.compareWithPreviousVersion()
        XCTAssertEqual(model.comparison?.diff.changes.map(\.location.description), ["$.jobs.left"])
        XCTAssertEqual(model.comparison?.diff.changes.first?.right?.scalarText, "2")
        StubServer.answers["/state"] = .init(status: 503)
        try await wait { !model.isAutoReloading }
        XCTAssertTrue(model.fileError?.contains("503") == true)
        XCTAssertEqual(model.text, "{\"jobs\":{\"left\":1}}")
        model.startAutoReload(every: .seconds(60))
        model.text = "[]"
        XCTAssertFalse(model.isAutoReloading)
        XCTAssertFalse(model.canAutoReload)
    }

    func testKeepsFilterWhenReloadingLog() async throws {
        StubServer.answers["/app.log"] = .init(type: "text/plain", body: "20:00:01 INFO a\n20:00:02 ERROR b\n")
        let model = DocumentModel()
        await model.open(try url("/app.log"))
        XCTAssertEqual(model.title, "app.log")
        model.log?.keyword = "ERROR"
        StubServer.answers["/app.log"]?.body += "20:00:03 ERROR c\n"
        await model.reload()
        XCTAssertEqual(model.log?.entries.count, 3)
        XCTAssertEqual(model.log?.keyword, "ERROR")
        XCTAssertFalse(model.canFollow)
    }
}

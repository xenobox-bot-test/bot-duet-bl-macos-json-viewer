import XCTest
@testable import JSONViewerUI

@MainActor
final class FollowTests: XCTestCase {
    private func logFile(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).log")
        try Data(text.utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func wait(until isDone: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !isDone(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(isDone())
    }

    func testShowsNewLinesThroughActiveFilter() async throws {
        let url = try logFile("ERROR first\nINFO second\n")
        let model = DocumentModel()
        await model.open(url)
        let log = try XCTUnwrap(model.log)
        log.toggle(.error)
        await log.waitForFilter()
        log.selection = 1
        model.startFollowing(interval: .milliseconds(20))
        XCTAssertTrue(model.isFollowing)
        try append("INFO third\nERROR fourth\n", to: url)
        try await wait { log.entries.count == 4 }
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 4])
        XCTAssertEqual(log.levelCounts, [.error: 2, .info: 2])
        XCTAssertEqual(log.selection, 1)
        XCTAssertEqual(model.text, "ERROR first\nINFO second\nINFO third\nERROR fourth\n")
        XCTAssertTrue(model.log === log)
        model.stopFollowing()
        XCTAssertFalse(model.isFollowing)
    }

    func testStartsOverWhenFileIsCleared() async throws {
        let url = try logFile("INFO one\nINFO two\n")
        let model = DocumentModel()
        await model.open(url)
        model.startFollowing(interval: .milliseconds(20))
        try await Task.sleep(for: .milliseconds(100))
        try Data("WARN new\n".utf8).write(to: url)
        try await wait { model.text == "WARN new\n" }
        XCTAssertEqual(model.log?.levelCounts, [.warning: 1])
        model.stopFollowing()
    }

    func testStopsWhenTextIsEditedOrFileDisappears() async throws {
        let url = try logFile("INFO one\n")
        let model = DocumentModel()
        XCTAssertFalse(model.canFollow)
        model.startFollowing()
        XCTAssertFalse(model.isFollowing)
        await model.open(url)
        model.startFollowing(interval: .milliseconds(20))
        model.text += "INFO typed\n"
        XCTAssertFalse(model.isFollowing)
        await model.waitForParse()
        XCTAssertFalse(model.canFollow)
        await model.open(url)
        XCTAssertTrue(model.canFollow)
        model.startFollowing(interval: .milliseconds(20))
        try FileManager.default.removeItem(at: url)
        try await wait { !model.isFollowing }
        XCTAssertNotNil(model.fileError)
    }

    func testKeepsFilterThatIsStillRunning() async throws {
        let log = LogModel(entries: [])
        let source = try XCTUnwrap(DocumentModel(text: "{\"level\":\"info\"}\n{\"level\":\"error\"}\n{\"level\":\"error\"}").log)
        log.replaceEntries(from: 1, with: Array(source.entries.prefix(2)))
        log.toggle(.error)
        log.replaceEntries(from: 3, with: Array(source.entries.suffix(1)))
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [2, 3])
    }

    func testStopsWhenModelIsReleased() async throws {
        let url = try logFile("INFO one\n")
        weak var released: DocumentModel?
        do {
            let model = DocumentModel()
            await model.open(url)
            model.startFollowing(interval: .milliseconds(20))
            released = model
            XCTAssertTrue(model.isFollowing)
        }
        try await wait { released == nil }
    }
}

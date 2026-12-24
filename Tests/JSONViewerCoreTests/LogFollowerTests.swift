import XCTest
@testable import JSONViewerCore

final class LogFollowerTests: XCTestCase {
    private var url = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).log")
        try write("")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: url)
    }

    private func write(_ text: String) throws {
        try Data(text.utf8).write(to: url)
    }

    private func append(_ data: Data) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    private func append(_ text: String) throws {
        try append(Data(text.utf8))
    }

    func testReturnsOnlyNewLines() throws {
        try append("{\"a\":1}\n\n{\"a\":2}\n")
        var follower = LogFollower(url: url)
        let first = try XCTUnwrap(follower.readChanges())
        XCTAssertTrue(first.restartsFile)
        XCTAssertEqual(first.records.map(\.lineNumber), [1, 3])
        XCTAssertNil(try follower.readChanges())
        try append("{\"a\":3}\nbroken\n")
        let second = try XCTUnwrap(follower.readChanges())
        XCTAssertFalse(second.restartsFile)
        XCTAssertEqual(second.firstLine, 4)
        XCTAssertEqual(second.records.map(\.lineNumber), [4, 5])
        XCTAssertEqual(second.keptTextLength, 17)
        XCTAssertEqual(second.text, "{\"a\":3}\nbroken\n")
        XCTAssertEqual(second.records.last?.error?.offset, 25)
    }

    func testReplacesUnfinishedLine() throws {
        try append("{\"a\":1}\n{\"b\":")
        var follower = LogFollower(url: url)
        let first = try XCTUnwrap(follower.readChanges())
        XCTAssertNotNil(first.records.last?.error)
        try append("2}\n")
        let second = try XCTUnwrap(follower.readChanges())
        XCTAssertEqual(second.firstLine, 2)
        XCTAssertEqual(second.records.map(\.rawText), ["{\"b\":2}"])
        XCTAssertNil(second.records.last?.error)
    }

    func testJoinsCharacterSplitAcrossWrites() throws {
        let bytes = Data("한\n".utf8)
        try append(bytes.prefix(2))
        var follower = LogFollower(url: url)
        _ = try follower.readChanges()
        try append(bytes.dropFirst(2))
        XCTAssertEqual(try follower.readChanges()?.records.map(\.rawText), ["한"])
    }

    func testRestartsAfterTruncationAndReplacement() throws {
        try append("one\ntwo\n")
        var follower = LogFollower(url: url)
        _ = try follower.readChanges()
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data("new\n".utf8))
        try handle.close()
        let truncated = try XCTUnwrap(follower.readChanges())
        XCTAssertTrue(truncated.restartsFile)
        XCTAssertEqual(truncated.records.map(\.rawText), ["new"])
        let replacement = url.appendingPathExtension("next")
        try Data("rotated file\nwith more text\n".utf8).write(to: replacement)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: replacement)
        let replaced = try XCTUnwrap(follower.readChanges())
        XCTAssertTrue(replaced.restartsFile)
        XCTAssertEqual(replaced.records.count, 2)
    }

    func testFailsWhenFileDisappears() throws {
        var follower = LogFollower(url: url)
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try follower.readChanges())
    }
}

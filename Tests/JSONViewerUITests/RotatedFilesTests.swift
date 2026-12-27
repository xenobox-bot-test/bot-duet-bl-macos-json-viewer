import Foundation
import JSONViewerCore
import XCTest
@testable import JSONViewerUI

@MainActor
final class RotatedFilesTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String, to name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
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

    func testAddsOlderFilesAndKeepsThemWhenTheLogRotates() async throws {
        _ = try write("INFO one\n\nERROR two\n", to: "app.log.2")
        _ = try write("", to: "app.log.3")
        let previous = try write("INFO three\n", to: "app.log.1")
        _ = try write("INFO other\n", to: "worker.log.1")
        let url = try write("INFO four\n", to: "app.log")
        let model = DocumentModel()
        await model.open(url)
        model.log?.keyword = "o"
        await model.addRotatedFiles()
        XCTAssertNil(model.fileError)
        XCTAssertEqual(model.title, "app.log +3")
        XCTAssertFalse(model.canAddRotatedFiles)
        let log = try XCTUnwrap(model.log)
        XCTAssertEqual(log.keyword, "o")
        XCTAssertEqual(log.sourceNames, ["app.log.3", "app.log.2", "app.log.1", "app.log"])
        XCTAssertEqual(log.entries.last?.source, 3)
        let earlier = model.text
        XCTAssertTrue(earlier.hasSuffix("ERROR two\nINFO three\nINFO four\n"))
        let count = log.entries.count
        XCTAssertTrue(model.canFollow)
        model.startFollowing(interval: .milliseconds(20))
        try append("INFO fi", to: url)
        try await wait { log.entries.count == count + 1 }
        try append("ve\nINFO six\n", to: url)
        try await wait { log.entries.count == count + 2 }
        XCTAssertEqual(model.text, earlier + "INFO five\nINFO six\n")
        try FileManager.default.removeItem(at: previous)
        try FileManager.default.moveItem(at: url, to: previous)
        _ = try write("INFO seven\n", to: "app.log")
        try await wait { log.entries.count == count + 3 }
        try append("INFO eight\n", to: url)
        try await wait { log.entries.count == count + 4 }
        XCTAssertEqual(model.text, earlier + "INFO five\nINFO six\nINFO seven\nINFO eight\n")
        XCTAssertEqual(log.entries.map(\.id), Array(1...log.entries.count))
        model.stopFollowing()
    }

    func testTellsWhenThereAreNoOlderFiles() async throws {
        let model = DocumentModel()
        await model.open(try write("INFO one\n", to: "app.log"))
        _ = try write("INFO one\n", to: "job.log.1")
        await model.addRotatedFiles()
        XCTAssertEqual(model.fileError, "app.log: No rotated files such as app.log.1 or app.log.2.gz were found next to this log.")
        XCTAssertEqual(model.title, "app.log")
        XCTAssertEqual(model.log?.entries.count, 1)
    }
}

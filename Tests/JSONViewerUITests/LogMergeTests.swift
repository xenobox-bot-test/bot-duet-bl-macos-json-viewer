import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class LogMergeTests: XCTestCase {
    private func temporaryFile(_ path: String, _ text: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testMergesFilesAndKeepsFilter() async throws {
        let model = DocumentModel()
        let api = try temporaryFile("api.log", "20:00:01 INFO api one\n20:00:03 ERROR api two\n")
        await model.open(api)
        model.log?.levels = [.error]
        await model.merge(with: try temporaryFile("worker.log", "20:00:02 ERROR worker one\n20:00:04 INFO worker two\n"))
        XCTAssertNil(model.fileError)
        XCTAssertEqual(model.title, "api.log + worker.log")
        XCTAssertEqual(model.text, "20:00:01 INFO api one\n20:00:02 ERROR worker one\n20:00:03 ERROR api two\n20:00:04 INFO worker two\n")
        XCTAssertTrue(model.canFollow)
        let log = try XCTUnwrap(model.log)
        XCTAssertEqual(log.sourceNames, ["api.log", "worker.log"])
        XCTAssertEqual(log.levelCounts, [.info: 2, .error: 2])
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.source), [1, 0])
        await model.exportLog(to: api)
        XCTAssertNotNil(model.exportError)
        XCTAssertEqual(try String(contentsOf: api, encoding: .utf8), "20:00:01 INFO api one\n20:00:03 ERROR api two\n")
        XCTAssertEqual(model.exportName, "merged-filtered.log")
    }

    func testTellsFilesWithTheSameNameApart() async throws {
        let model = DocumentModel()
        await model.open(try temporaryFile("one/server.log", "20:00:01 INFO a\n"))
        await model.merge(with: try temporaryFile("two/server.log", "20:00:02 INFO b\n"))
        await model.merge(with: try temporaryFile("jobs.log", "20:00:00 INFO c\n"))
        let log = try XCTUnwrap(model.log)
        XCTAssertEqual(log.sourceNames, ["one/server.log", "two/server.log", "jobs.log"])
        XCTAssertEqual(log.entries.map(\.source), [2, 0, 1])
        XCTAssertTrue(model.canFollow)
        await model.open(try temporaryFile("plain.log", "20:00:00 INFO c\n"))
        XCTAssertEqual(model.title, "plain.log")
        XCTAssertEqual(model.log?.sourceNames, [])
        XCTAssertTrue(model.canFollow)
    }

    func testKeepsTheLogWhenFilesDoNotFit() async throws {
        let model = DocumentModel()
        await model.open(try temporaryFile("api.log", "20:00:01 INFO one\n"))
        await model.merge(with: try temporaryFile("data.json", "{\"a\":1}"))
        XCTAssertEqual(model.fileError, "data.json: Only log files can be merged.")
        await model.merge(with: try temporaryFile("dated.log", "2026-12-24 20:00:01 INFO one\n"))
        XCTAssertEqual(model.fileError?.hasPrefix("dated.log: One log writes dates"), true)
        XCTAssertEqual(model.title, "api.log")
        XCTAssertEqual(model.log?.entries.count, 1)
    }

    func testReadsMergedLogAgainAfterEditing() async throws {
        let model = DocumentModel()
        await model.open(try temporaryFile("api.log", "20:00:01 INFO one\n"))
        await model.merge(with: try temporaryFile("worker.log", "20:00:02 INFO two\n"))
        model.text += "20:00:03 INFO three\n"
        await model.waitForParse()
        XCTAssertEqual(model.log?.entries.map(\.message), ["INFO one", "INFO two", "INFO three"])
    }
}

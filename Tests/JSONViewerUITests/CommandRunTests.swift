import AppKit
import JSONViewerCore
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class CommandRunTests: XCTestCase {
    private func wait(atMost seconds: Double, until isDone: () -> Bool) async throws {
        let start = ContinuousClock.now
        while !isDone(), start.duration(to: .now) < .seconds(seconds) {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func testOpensJSONThatACommandPrints() async throws {
        let tabs = DocumentTabs()
        tabs.run("  echo '{\"a\":[1,2]}' ")
        let model = tabs.selected
        XCTAssertEqual(tabs.tabs.count, 1)
        XCTAssertFalse(model.isBlank)
        await model.waitForCommand()
        XCTAssertEqual(model.commandRun?.state, .finished(status: 0))
        XCTAssertEqual(model.jsonValue?["a"]?.childCount, 2)
        XCTAssertEqual(tabs.title(of: model), "echo '{\"a\":[1,2]}'")
        XCTAssertEqual(tabs.lastCommand, "echo '{\"a\":[1,2]}'")
        XCTAssertNil(model.fileURL)
        XCTAssertTrue(model.canSave)
        XCTAssertFalse(model.canSaveInPlace)
        await model.reload()
        XCTAssertNil(model.jsonValue)
        await model.waitForCommand()
        XCTAssertEqual(model.jsonValue?["a"]?.childCount, 2)
    }

    func testShowsLinesThatLookLikeJSONAsALog() async throws {
        let outputs = [
            #"printf '[main] one\n[main] two\n'"#: 2,
            #"printf '{"msg":"one"}\nplain\nplain\n'"#: 3,
            #"printf '{"msg":"one"}\n{"msg":"two"}\n'"#: 2
        ]
        for (command, count) in outputs {
            let model = DocumentModel()
            model.run(command)
            await model.waitForCommand()
            XCTAssertEqual(model.log?.entries.count, count, command)
        }
        let model = DocumentModel()
        model.run(#"printf '{\n"a":\n'"#)
        await model.waitForCommand()
        XCTAssertNil(model.log)
        XCTAssertNotNil(model.error)
    }

    func testShowsLinesAsTheyArePrinted() async throws {
        let model = DocumentModel()
        model.run("for i in 1 2 3 4 5 6 7 8; do echo \"INFO line $i\"; sleep 0.4; done; printf 'ERROR last'")
        try await wait(atMost: 20) { model.log?.entries.isEmpty == false }
        XCTAssertTrue(model.isFollowing)
        XCTAssertEqual(model.commandRun?.isRunning, true)
        XCTAssertLessThan(model.log?.entries.count ?? 0, 9)
        XCTAssertEqual(CommandBanner.summary(of: try XCTUnwrap(model.commandRun)).prefix(8), "Running ")
        model.log?.keyword = "INFO"
        await model.waitForCommand()
        XCTAssertFalse(model.isFollowing)
        XCTAssertEqual(model.log?.entries.count, 9)
        XCTAssertEqual(model.log?.keyword, "INFO")
        XCTAssertEqual(model.log?.errorCount, 1)
        XCTAssertTrue(model.text.hasSuffix("ERROR last"))
    }

    func testTellsHowACommandFailed() async throws {
        let model = DocumentModel()
        model.run("echo oops >&2; exit 3")
        await model.waitForCommand()
        let run = try XCTUnwrap(model.commandRun)
        XCTAssertEqual(run.state, .finished(status: 3))
        XCTAssertTrue(CommandBanner.hasFailed(run))
        XCTAssertEqual(CommandBanner.summary(of: run), "echo oops >&2; exit 3 ended with status 3")
        XCTAssertEqual(model.text, "oops\n")
    }

    func testStopsTheCommandAndWhatItStarted() async throws {
        let model = DocumentModel()
        model.run("(sleep 47.25; echo late) | cat & echo begun; wait")
        try await wait(atMost: 20) { model.log?.entries.isEmpty == false }
        let run = try XCTUnwrap(model.commandRun)
        run.stop()
        await model.waitForCommand()
        XCTAssertEqual(run.state, .stopped)
        XCTAssertEqual(model.text, "begun\n")
        try await wait(atMost: 5) { !self.isRunning("sleep 47.25") }
        XCTAssertFalse(isRunning("sleep 47.25"))
        let folder = run.outputURL.deletingLastPathComponent()
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        model.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertNil(model.commandRun)
    }

    func testMergesTheOutputWithALog() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).log")
        try Data("20:00:02 INFO file\n".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = DocumentModel()
        model.run("echo '20:00:01 INFO one'; echo '20:00:03 INFO three'")
        await model.waitForCommand()
        XCTAssertTrue(model.canFollow)
        await model.merge(with: url)
        XCTAssertEqual(model.log?.entries.map(\.message), ["INFO one", "INFO file", "INFO three"])
        XCTAssertNil(model.commandRun)
        XCTAssertFalse(model.canFollow)
    }

    private func isRunning(_ command: String) -> Bool {
        let search = Process()
        search.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        search.arguments = ["-fx", command]
        search.standardOutput = FileHandle.nullDevice
        guard (try? search.run()) != nil else { return false }
        search.waitUntilExit()
        return search.terminationStatus == 0
    }
}

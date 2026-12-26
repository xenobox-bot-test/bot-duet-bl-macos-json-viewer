import AppKit
import JSONViewerCore
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class FollowPerformanceTests: XCTestCase {
    private struct Session {
        var readSeconds = 0.0
        var showSeconds = 0.0
        var slowestShow = 0.0
        var settleSeconds = 0.0
        var updates = 0

        var averageRead: Double { readSeconds / Double(updates) }
        var averageShow: Double { showSeconds / Double(updates) }
        var averageSettle: Double { settleSeconds / Double(updates) }

        func report(_ name: String) {
            Measurement.report(name, String(
                format: "%d updates, read %.2f ms, main thread %.2f ms, slowest %.2f ms, background %.2f ms",
                updates, averageRead * 1000, averageShow * 1000, slowestShow * 1000, averageSettle * 1000
            ))
        }
    }

    override func setUpWithError() throws {
        try Measurement.requireOptimizedBuild()
    }

    private func logFile(lines: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).log")
        try LargeInput.makeLines(0..<lines).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func elapsed(since start: ContinuousClock.Instant) -> Double {
        let duration = start.duration(to: .now)
        return Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private func follow(
        _ model: DocumentModel,
        _ follower: inout LogFollower,
        startingAt firstLine: Int,
        batches: Int,
        linesPerBatch: Int,
        afterUpdate: () -> Void = {}
    ) async throws -> Session {
        let handle = try FileHandle(forWritingTo: follower.url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        var session = Session()
        for batch in 0..<batches {
            let start = firstLine + batch * linesPerBatch
            try handle.write(contentsOf: LargeInput.makeLines(start..<start + linesPerBatch))
            var clock = ContinuousClock.now
            let update = try XCTUnwrap(follower.readChanges())
            session.readSeconds += elapsed(since: clock)
            XCTAssertEqual(update.records.count, linesPerBatch)
            clock = .now
            model.show(update)
            afterUpdate()
            let seconds = elapsed(since: clock)
            session.showSeconds += seconds
            session.slowestShow = max(session.slowestShow, seconds)
            clock = .now
            await model.waitForParse()
            session.settleSeconds += elapsed(since: clock)
            session.updates += 1
        }
        return session
    }

    private func openLog(_ url: URL, mode: ViewMode) async throws -> (DocumentModel, LogFollower) {
        let model = DocumentModel()
        await model.open(url)
        model.mode = mode
        await model.waitForParse()
        var follower = LogFollower(url: url)
        model.show(try XCTUnwrap(follower.readChanges()))
        await model.waitForParse()
        return (model, follower)
    }

    func testUpdateCostDoesNotDependOnLogSize() async throws {
        for mode in [ViewMode.tree, .formatted] {
            let (model, initial) = try await openLog(try logFile(lines: 80_000), mode: mode)
            var follower = initial
            let log = try XCTUnwrap(model.log)
            log.showsTimeline = true
            log.showsGroups = true
            await log.waitForSummaries()
            let session = try await follow(model, &follower, startingAt: 80_000, batches: 60, linesPerBatch: 50)
            XCTAssertEqual(log.timeline?.total(of: 0...0).lines, 83_000)
            XCTAssertEqual(log.groups.map(\.lines.count).reduce(0, +), 83_000)
            session.report("follow 80000 lines as \(mode.rawValue)")
            XCTAssertEqual(model.log?.entries.count, 83_000)
            XCTAssertLessThan(session.averageRead, 0.002)
            XCTAssertLessThan(session.averageShow, 0.002)
            XCTAssertLessThan(session.averageSettle, 0.002)
        }
    }

    func testFollowsLargeMergedLogs() async throws {
        func lines(_ seconds: Range<Int>) -> Data {
            Data(seconds.map {
                String(format: "2026-12-24 %02d:%02d:%02d INFO request %d done\n", $0 / 3600, $0 / 60 % 60, $0 % 60, $0)
            }.joined().utf8)
        }
        let urls = [try logFile(lines: 0), try logFile(lines: 0)]
        for url in urls { try lines(0..<80_000).write(to: url) }
        let model = DocumentModel()
        await model.open(urls[0])
        await model.merge(with: urls[1])
        XCTAssertNil(model.fileError)
        let log = try XCTUnwrap(model.log)
        XCTAssertEqual(log.entries.count, 160_000)
        var follower = MergedLogFollower(urls: urls, merged: log.entries)
        XCTAssertNil(try follower.readChanges())
        let handle = try FileHandle(forWritingTo: urls[0])
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: lines(80_000..<80_050))
        let (update, readSeconds) = try Measurement.seconds("read new lines of merged log") { try follower.readChanges() }
        let (_, showSeconds) = Measurement.seconds("show new lines of merged log") { update.map(model.show) }
        XCTAssertEqual(update?.records.count, 50)
        XCTAssertEqual(log.entries.count, 160_050)
        XCTAssertLessThan(readSeconds, 1)
        XCTAssertLessThan(showSeconds, 0.05)
    }

    func testLongSessionHoldsNoMoreMemoryThanOpeningTheFile() async throws {
        let linesPerBatch = 100
        let url = try logFile(lines: 20_000)
        let base = try await Measurement.settledBytes()
        let (model, initial) = try await openLog(url, mode: .tree)
        var follower = initial
        var lines = 20_000
        for batches in [600, 600, 1_200] {
            let session = try await follow(
                model,
                &follower,
                startingAt: lines,
                batches: batches,
                linesPerBatch: linesPerBatch
            )
            lines += batches * linesPerBatch
            session.report("follow up to \(lines) lines")
            let atOnce = Measurement.allocatedBytes() - base
            let followed = try await Measurement.settledBytes() - base
            let opened = try await memoryAfterOpening(url, comparedWith: model)
            Measurement.report("memory at \(lines) lines before settling", String(format: "%.1f MB", Measurement.megabytes(atOnce)))
            Measurement.report("memory at \(lines) lines", String(
                format: "%.1f MB, opening the same file %.1f MB, ratio %.2f",
                Measurement.megabytes(followed), Measurement.megabytes(opened), Double(followed) / Double(opened)
            ))
            XCTAssertEqual(model.log?.entries.count, lines)
            XCTAssertLessThan(Double(followed), Double(opened) * 1.6)
        }
    }

    private func memoryAfterOpening(_ url: URL, comparedWith followed: DocumentModel) async throws -> Int {
        let base = try await Measurement.settledBytes()
        let opened = DocumentModel()
        await opened.open(url)
        let atOnce = Measurement.allocatedBytes() - base
        let used = try await Measurement.settledBytes() - base
        Measurement.report("memory right after opening", String(format: "%.1f MB", Measurement.megabytes(atOnce)))
        XCTAssertEqual(opened.text, followed.text)
        XCTAssertEqual(opened.log?.entries, followed.log?.entries)
        return used
    }

    func testWindowKeepsUpWithGrowingLog() async throws {
        for mode in [ViewMode.tree, .formatted, .raw] {
            let (model, initial) = try await openLog(try logFile(lines: 80_000), mode: mode)
            var follower = initial
            _ = NSApplication.shared
            let size = NSSize(width: 900, height: 600)
            let hosting = NSHostingView(rootView: ContentView(model: model).frame(width: size.width, height: size.height))
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            window.orderFrontRegardless()
            model.log?.showsTimeline = true
            await model.log?.waitForSummaries()
            draw(window)
            let session = try await follow(model, &follower, startingAt: 80_000, batches: 30, linesPerBatch: 50) {
                self.draw(window)
            }
            window.close()
            session.report("follow 80000 lines in a window as \(mode.rawValue)")
            XCTAssertLessThan(session.averageShow, 0.05)
        }
    }

    private func draw(_ window: NSWindow) {
        RunLoop.main.run(until: Date())
        window.layoutIfNeeded()
        window.displayIfNeeded()
    }
}

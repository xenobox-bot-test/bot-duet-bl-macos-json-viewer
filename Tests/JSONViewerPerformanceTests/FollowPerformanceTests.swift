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
        _ url: URL,
        startingAt firstLine: Int,
        batches: Int,
        linesPerBatch: Int,
        afterUpdate: () -> Void = {}
    ) async throws -> Session {
        var follower = LogFollower(url: url)
        model.show(try XCTUnwrap(follower.readChanges()))
        await model.waitForParse()
        let handle = try FileHandle(forWritingTo: url)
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

    private func openLog(lines: Int, mode: ViewMode) async throws -> (DocumentModel, URL) {
        let url = try logFile(lines: lines)
        let model = DocumentModel()
        await model.open(url)
        model.mode = mode
        await model.waitForParse()
        return (model, url)
    }

    func testUpdateCostDoesNotDependOnLogSize() async throws {
        for mode in [ViewMode.tree, .formatted] {
            let (model, url) = try await openLog(lines: 80_000, mode: mode)
            let session = try await follow(model, url, startingAt: 80_000, batches: 60, linesPerBatch: 50)
            session.report("follow 80000 lines as \(mode.rawValue)")
            XCTAssertEqual(model.log?.entries.count, 83_000)
            XCTAssertLessThan(session.averageRead, 0.002)
            XCTAssertLessThan(session.averageShow, 0.002)
            XCTAssertLessThan(session.averageSettle, 0.002)
        }
    }

    func testLongSessionHoldsNoMoreMemoryThanOpeningTheFile() async throws {
        let base = Measurement.allocatedBytes()
        var followed: DocumentModel?
        let (model, url) = try await openLog(lines: 20_000, mode: .tree)
        followed = model
        let session = try await follow(model, url, startingAt: 20_000, batches: 600, linesPerBatch: 100)
        session.report("follow for 600 updates")
        XCTAssertEqual(followed?.log?.entries.count, 80_000)
        let afterFollowing = Measurement.allocatedBytes() - base
        let beforeOpening = Measurement.allocatedBytes()
        let opened = DocumentModel()
        await opened.open(url)
        let afterOpening = Measurement.allocatedBytes() - beforeOpening
        XCTAssertEqual(opened.text, followed?.text)
        XCTAssertEqual(opened.log?.entries, followed?.log?.entries)
        Measurement.report("memory after following", String(
            format: "%.1f MB, opening the same file %.1f MB",
            Measurement.megabytes(afterFollowing), Measurement.megabytes(afterOpening)
        ))
        XCTAssertLessThan(Double(afterFollowing), Double(afterOpening) * 1.6)
        followed = nil
    }

    func testWindowKeepsUpWithGrowingLog() async throws {
        for mode in [ViewMode.tree, .formatted, .raw] {
            let (model, url) = try await openLog(lines: 80_000, mode: mode)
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
            draw(window)
            let session = try await follow(model, url, startingAt: 80_000, batches: 30, linesPerBatch: 50) {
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

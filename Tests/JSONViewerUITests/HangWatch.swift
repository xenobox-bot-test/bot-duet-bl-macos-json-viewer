import Foundation
import XCTest

final class HangWatch: NSObject, XCTestObservation, @unchecked Sendable {
    private static let limit: TimeInterval = 60
    private static let shownLines = 160
    private static let shared = HangWatch()

    private let lock = NSLock()
    private var running: (name: String, start: Date)?
    private var isStarted = false

    static func start() {
        shared.start()
    }

    private func start() {
        lock.lock()
        defer { lock.unlock() }
        guard !isStarted else { return }
        isStarted = true
        XCTestObservationCenter.shared.addTestObserver(self)
        Thread.detachNewThread { [self] in
            while true {
                Thread.sleep(forTimeInterval: 1)
                if let name = hangingTest() { report(name) }
            }
        }
    }

    func testCaseWillStart(_ testCase: XCTestCase) {
        lock.lock()
        defer { lock.unlock() }
        running = (testCase.name, Date())
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        lock.lock()
        defer { lock.unlock() }
        running = nil
    }

    private func hangingTest() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let running, Date().timeIntervalSince(running.start) > HangWatch.limit else { return nil }
        return running.name
    }

    private func report(_ name: String) {
        print("[hang] \(name) did not end in \(Int(HangWatch.limit)) seconds")
        let apps = MacState.output(of: "/usr/bin/pgrep", ["-x", "JSONViewer"]).split(separator: "\n").map(String.init)
        for process in ["\(getpid())"] + apps {
            let file = NSTemporaryDirectory() + "sample-\(process).txt"
            _ = MacState.output(of: "/usr/bin/sample", [process, "1", "-file", file])
            let text = (try? String(contentsOfFile: file, encoding: .utf8)) ?? "no sample"
            print("[hang] process \(process)")
            let calls = text.components(separatedBy: "Total number in stack")[0]
            print(calls.split(separator: "\n").prefix(HangWatch.shownLines).joined(separator: "\n"))
        }
        fflush(stdout)
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 40)
            exit(1)
        }
        MacState.report()
        print("[hang] end")
        fflush(stdout)
        exit(1)
    }
}

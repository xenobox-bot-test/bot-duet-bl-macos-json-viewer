import Darwin
import Foundation
import XCTest

enum LargeInput {
    static let recordCount = 80_000

    static let lines = makeLines(0..<recordCount)

    static func makeLines(_ range: Range<Int>) -> Data {
        Data(range.map { record($0) + "\n" }.joined().utf8)
    }

    static let plainLines: Data = {
        let levels = ["INFO ", "DEBUG", "WARN ", "ERROR"]
        let lines = (0..<recordCount).map { index in
            index % 10 == 7
                ? "\tat com.example.api.Handler.run(Handler.java:\(index))\n"
                : "2026-12-24 20:00:00,\(index % 1_000) \(levels[index % 4]) [worker-\(index % 8)] c.e.Api - 요청 \(index) done\n"
        }
        return Data(lines.joined().utf8)
    }()

    static let document: Data = {
        var data = Data("[\n".utf8)
        for index in 0..<recordCount {
            if index > 0 { data.append(contentsOf: ",\n".utf8) }
            data.append(contentsOf: record(index).utf8)
        }
        data.append(contentsOf: "\n]".utf8)
        return data
    }()

    private static func record(_ index: Int) -> String {
        let level = ["info", "debug", "warn", "error"][index % 4]
        return """
        {"timestamp":"2026-12-24T20:00:00.\(index)Z","level":"\(level)","message":"request \(index) 처리 완료 \\"ok\\"",\
        "http":{"method":"GET","path":"/v1/items/\(index)","status":\(200 + index % 400),"durationMs":\(index % 977).25},\
        "tags":["api","seoul",null,true]}
        """
    }
}

enum Measurement {
    static func requireOptimizedBuild() throws {
        #if DEBUG
        throw XCTSkip("Performance limits apply to release builds")
        #endif
    }

    static func megabytes(_ count: Int) -> Double {
        Double(count) / 1_048_576
    }

    static func allocatedBytes() -> Int {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return Int(statistics.size_in_use)
    }

    static func settledBytes() async throws -> Int {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        var previous = allocatedBytes()
        var steadyReadings = 0
        while steadyReadings < 12, ContinuousClock.now < deadline {
            malloc_zone_pressure_relief(nil, 0)
            try await Task.sleep(for: .milliseconds(100))
            let current = allocatedBytes()
            steadyReadings = abs(current - previous) < 1_048_576 ? steadyReadings + 1 : 0
            previous = current
        }
        return previous
    }

    @discardableResult
    static func seconds<Result>(_ name: String, _ work: () throws -> Result) rethrows -> (Result, Double) {
        let start = ContinuousClock.now
        let result = try work()
        let elapsed = start.duration(to: .now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        report(name, String(format: "%.3f s", seconds))
        return (result, seconds)
    }

    static func report(_ name: String, _ value: String) {
        print("[measured] \(name): \(value)")
    }
}

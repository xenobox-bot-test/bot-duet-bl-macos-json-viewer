import Darwin
import Foundation
import XCTest

enum LargeInput {
    static let recordCount = 80_000

    static let lines: Data = {
        var data = Data()
        for index in 0..<recordCount {
            data.append(contentsOf: record(index).utf8)
            data.append(0x0A)
        }
        return data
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

    static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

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

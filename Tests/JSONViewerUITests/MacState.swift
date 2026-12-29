import Foundation

enum MacState {
    private static let shownCalls = 60

    static func report() {
        print("[mac] \(output(of: "/usr/bin/uptime", []).trimmingCharacters(in: .whitespacesAndNewlines))")
        let processes = output(of: "/bin/ps", ["-axo", "pid,etime,time,state,%cpu,%mem,comm"]).split(separator: "\n")
        for line in processes where line.hasSuffix("WindowServer") || line.hasSuffix("loginwindow") {
            print("[mac] \(line)")
        }
        let reports = output(of: "/bin/ls", ["-lt", "/Library/Logs/DiagnosticReports"]).split(separator: "\n")
        for line in reports.prefix(6) { print("[mac] report \(line)") }
        let calls = output(of: "/usr/bin/sudo", ["-n", "/usr/bin/sample", "WindowServer", "1", "-mayDie"])
        for line in calls.components(separatedBy: "Total number in stack")[0].split(separator: "\n").prefix(shownCalls) {
            print("[mac] \(line)")
        }
        fflush(stdout)
    }

    static func output(of path: String, _ arguments: [String]) -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

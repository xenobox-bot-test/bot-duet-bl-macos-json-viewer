import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class CommandRun {
    enum State: Equatable {
        case running
        case finished(status: Int32)
        case stopped
    }

    let command: String
    let outputURL: URL
    private(set) var state = State.running
    @ObservationIgnored private let process = Process()
    @ObservationIgnored private var quitObserver: NSObjectProtocol?

    init(_ command: String) throws {
        self.command = command
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("JSONViewer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        outputURL = folder.appendingPathComponent("output.log")
        try Data().write(to: outputURL)
        let output = try FileHandle(forWritingTo: outputURL)
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        process.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            Task { @MainActor in self?.finish(status: status) }
        }
        do {
            try process.run()
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        try? output.close()
        quitObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    var isRunning: Bool {
        state == .running
    }

    func stop() {
        guard isRunning else { return }
        state = .stopped
        let identifier = process.processIdentifier
        if identifier > 0, getpgid(identifier) == identifier {
            kill(-identifier, SIGTERM)
        } else {
            process.terminate()
        }
    }

    func end() {
        stop()
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        quitObserver = nil
        try? FileManager.default.removeItem(at: outputURL.deletingLastPathComponent())
    }

    func waitForEnd(atMost limit: Duration? = nil) async {
        let start = ContinuousClock.now
        while isRunning, !Task.isCancelled, limit.map({ start.duration(to: .now) < $0 }) ?? true {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    var outputSize: Int {
        let values = try? FileManager.default.attributesOfItem(atPath: outputURL.path)
        return (values?[.size] as? NSNumber)?.intValue ?? 0
    }

    private func finish(status: Int32) {
        if isRunning { state = .finished(status: status) }
    }
}

struct CommandBanner: View {
    let model: DocumentModel
    let run: CommandRun

    var body: some View {
        HStack(spacing: 8) {
            if run.isRunning {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: "terminal")
                    .foregroundStyle(.secondary)
            }
            Text(CommandBanner.summary(of: run))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(run.command)
            Spacer()
            if run.isRunning {
                Button("Stop") { run.stop() }
                    .help("End the command and keep what it has printed")
            } else {
                Button("Run Again") { model.run(run.command) }
                    .disabled(model.isEdited)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(CommandBanner.hasFailed(run) ? Color.red.opacity(0.14) : Color.secondary.opacity(0.08))
    }

    static func hasFailed(_ run: CommandRun) -> Bool {
        guard case .finished(let status) = run.state else { return false }
        return status != 0
    }

    static func summary(of run: CommandRun) -> String {
        switch run.state {
        case .running:
            return localized("Running \(run.command)")
        case .finished(status: 0):
            return localized("\(run.command) has finished")
        case .finished(let status):
            return localized("\(run.command) ended with status \(Int(status))")
        case .stopped:
            return localized("\(run.command) was stopped")
        }
    }
}

struct CommandAlert: ViewModifier {
    private static let example = "docker compose logs -f"

    let tabs: DocumentTabs
    @State private var command = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: tabs.isAskingForCommand) { _, isAsking in
                if isAsking { command = tabs.lastCommand }
            }
            .alert("Run Command", isPresented: Binding(
                get: { tabs.isAskingForCommand },
                set: { tabs.isAskingForCommand = $0 }
            )) {
                TextField(text: $command, prompt: Text(verbatim: Self.example)) { Text("Command") }
                Button("Run") { tabs.run(command) }
                    .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Runs the command in your shell and shows what it prints, line by line as it comes.")
            }
    }
}

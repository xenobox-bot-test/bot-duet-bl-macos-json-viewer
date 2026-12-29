import JSONViewerCore
import SwiftUI

public enum LogLandmark: Sendable {
    case error
    case mark
}

extension LogModel {
    public var hasErrors: Bool {
        levelCounts[.error] != nil || levelCounts[.fatal] != nil
    }

    public func goToNext(_ landmark: LogLandmark) {
        let count = visibleEntries.count
        let start = selection.flatMap(visibleRow(of:)).map { $0 + 1 } ?? 0
        go(to: row(of: landmark, in: start..<count) ?? row(of: landmark, in: 0..<start))
    }

    public func goToPrevious(_ landmark: LogLandmark) {
        let count = visibleEntries.count
        let end = selection.flatMap(visibleRow(of:)) ?? count
        go(to: row(of: landmark, in: (0..<end).reversed()) ?? row(of: landmark, in: (end..<count).reversed()))
    }

    private func go(to row: Int?) {
        guard let row else { return }
        reveal(visibleEntries[row].id)
    }

    private func row(of landmark: LogLandmark, in rows: some Sequence<Int>) -> Int? {
        let entries = visibleEntries
        switch landmark {
        case .error:
            return rows.first { row in
                let entry = entries[row]
                return !entry.isContinuation && (entry.level == .error || entry.level == .fatal)
            }
        case .mark:
            guard !marks.isEmpty else { return nil }
            return rows.first { marks.contains(entries[$0].id) }
        }
    }
}

struct LogNavigationButtons: View {
    let log: LogModel

    var body: some View {
        ControlGroup {
            Button("Previous Error", systemImage: "chevron.up") { log.goToPrevious(.error) }
                .help("Go to the previous error")
            Button("Next Error", systemImage: "chevron.down") { log.goToNext(.error) }
                .help("Go to the next error")
        }
        .labelStyle(.iconOnly)
        .fixedSize()
        .disabled(!log.hasErrors || log.showsGroups)
    }
}

extension LogModel {
    func summary(named name: String) async -> String {
        let entries = matchingEntries
        return await Task.detached(priority: .userInitiated) { LogSummary(of: entries, named: name).markdown }.value
    }
}

public struct LogCommands: Commands {
    @FocusedValue(DocumentTabs.self) private var tabs: DocumentTabs?

    public init() {}

    private var log: LogModel? {
        tabs?.selected.log
    }

    public var body: some Commands {
        CommandMenu("Log") {
            Button("Next Error") { log?.goToNext(.error) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(log?.hasErrors != true)
            Button("Previous Error") { log?.goToPrevious(.error) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(log?.hasErrors != true)
            Button("Go to Line or Time") { log?.isAskingPlace = true }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(log == nil || tabs?.selected.mode != .tree)
            Button("Show Line in Full Log") {
                guard let log, let line = log.selection else { return }
                Task { await log.showInFullLog(line) }
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(log?.selection == nil || log?.isFiltering != true)
            Button("Color the Keyword Instead") { log?.highlightKeyword() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(log?.keyword.isEmpty != false)
            Divider()
            Button("Mark or Unmark Line") { log?.toggleMarkOfSelection() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(log?.selection == nil)
            Button("Next Mark") { log?.goToNext(.mark) }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(log?.marks.isEmpty != false)
            Button("Previous Mark") { log?.goToPrevious(.mark) }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(log?.marks.isEmpty != false)
            Button("Remove All Marks") { log?.removeAllMarks() }
                .disabled(log?.marks.isEmpty != false)
            Group {
                Divider()
                Button("Copy Summary of the Lines Shown") {
                    guard let log, let tabs else { return }
                    let name = tabs.selected.title
                    Task { Clipboard.copy(await log.summary(named: name)) }
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(log?.matchingEntries.isEmpty != false)
            }
        }
    }
}

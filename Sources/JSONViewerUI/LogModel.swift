import JSONViewerCore
import Observation

@MainActor
@Observable
public final class LogModel {
    public private(set) var entries: [LogEntry] = []
    public private(set) var levelCounts: [LogLevel: Int] = [:]
    private var filteredEntries: [LogEntry]?
    public private(set) var conditionError: JSONPathError?
    public private(set) var tree: TreeModel?

    public var levels: Set<LogLevel> = [] {
        didSet { scheduleFilter() }
    }

    public var keyword = "" {
        didSet { scheduleFilter() }
    }

    public var conditionText = "" {
        didSet { scheduleFilter() }
    }

    public var selection: LogEntry.ID? {
        didSet {
            guard selection != oldValue else { return }
            showSelection()
        }
    }

    @ObservationIgnored private var filterTask: Task<Void, Never>?
    @ObservationIgnored private var changedLineDuringFilter: Int?
    @ObservationIgnored private var appliedFilter = LogFilter()

    public var visibleEntries: [LogEntry] {
        filteredEntries ?? entries
    }

    public init(entries: [LogEntry]) {
        replaceEntries(from: 1, with: entries)
    }

    public func replaceEntries(from firstLine: Int, with newEntries: [LogEntry]) {
        let kept = LogModel.count(of: entries, before: firstLine)
        for level in entries[kept...].compactMap(\.level) {
            levelCounts[level] = levelCounts[level].flatMap { $0 > 1 ? $0 - 1 : nil }
        }
        entries.removeSubrange(kept...)
        entries += newEntries
        if let keptVisible = filteredEntries.map({ LogModel.count(of: $0, before: firstLine) }) {
            filteredEntries?.removeSubrange(keptVisible...)
            filteredEntries?.append(contentsOf: appliedFilter.apply(to: newEntries))
        }
        changedLineDuringFilter = min(changedLineDuringFilter ?? firstLine, firstLine)
        for level in newEntries.compactMap(\.level) {
            levelCounts[level, default: 0] += 1
        }
        if let selection, selection >= firstLine {
            if visibleEntries.contains(where: { $0.id == selection }) {
                showSelection()
            } else {
                self.selection = nil
            }
        }
    }

    private static func count(of entries: [LogEntry], before line: Int) -> Int {
        entries.lastIndex { $0.id < line }.map { $0 + 1 } ?? 0
    }

    public func toggle(_ level: LogLevel) {
        levels.formSymmetricDifference([level])
    }

    public func rawText(for ids: Set<LogEntry.ID>) -> String {
        visibleEntries
            .filter { ids.contains($0.id) }
            .map(\.record.rawText)
            .joined(separator: "\n")
    }

    public func waitForFilter() async {
        await filterTask?.value
    }

    private func scheduleFilter() {
        filterTask?.cancel()
        var filter = LogFilter(levels: levels, keyword: keyword)
        do {
            filter.condition = try LogFilter.Condition(conditionText)
            conditionError = nil
        } catch {
            conditionError = error as? JSONPathError
            return
        }
        filterTask = Task { [weak self, filter] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let entries = self?.entries else { return }
            self?.changedLineDuringFilter = nil
            let matching = await Task.detached { filter.apply(to: entries) }.value
            guard !Task.isCancelled else { return }
            self?.show(matching, using: filter)
        }
    }

    private func show(_ matching: [LogEntry], using filter: LogFilter) {
        appliedFilter = filter
        if filter.isEmpty {
            filteredEntries = nil
        } else if let line = changedLineDuringFilter {
            let unchanged = Array(matching.prefix(LogModel.count(of: matching, before: line)))
            let changed = Array(entries[LogModel.count(of: entries, before: line)...])
            filteredEntries = unchanged + filter.apply(to: changed)
        } else {
            filteredEntries = matching
        }
        if let selection, !visibleEntries.contains(where: { $0.id == selection }) {
            self.selection = nil
        }
    }

    private func showSelection() {
        let entry = selection.flatMap { id in visibleEntries.first { $0.id == id } }
        tree = entry.map { entry in
            TreeModel(outline: TreeOutline(root: entry.record.value ?? .string(entry.record.rawText), expandedDepth: 2))
        }
    }
}

import JSONViewerCore
import Observation

@MainActor
@Observable
public final class LogModel {
    public let entries: [LogEntry]
    public let levelCounts: [LogLevel: Int]
    public private(set) var visibleEntries: [LogEntry]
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

    public init(entries: [LogEntry]) {
        self.entries = entries
        visibleEntries = entries
        levelCounts = entries.reduce(into: [:]) { counts, entry in
            if let level = entry.level { counts[level, default: 0] += 1 }
        }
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
        let entries = entries
        filterTask = Task { [weak self, filter] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let matching = await Task.detached { filter.apply(to: entries) }.value
            guard !Task.isCancelled else { return }
            self?.show(matching)
        }
    }

    private func show(_ matching: [LogEntry]) {
        visibleEntries = matching
        if let selection, !matching.contains(where: { $0.id == selection }) {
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

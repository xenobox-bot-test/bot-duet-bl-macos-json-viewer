import JSONViewerCore
import Observation

@MainActor
@Observable
public final class LogModel {
    public private(set) var entries: [LogEntry] = []
    public private(set) var levelCounts: [LogLevel: Int] = [:]
    public private(set) var listRevision = 0
    public private(set) var fields: [LogField] = []
    public private(set) var columns: [LogField] = []
    private var filteredEntries: [LogEntry]?
    public private(set) var conditionError: JSONPathError?
    public private(set) var timeError: LogTimeRange.Failure?
    public private(set) var tree: TreeModel?
    public private(set) var timeline: LogTimeline?
    public internal(set) var sourceNames: [String] = []

    public var showsTimeline = false {
        didSet {
            guard showsTimeline != oldValue else { return }
            if showsTimeline {
                refreshTimeline()
            } else {
                timeline = nil
            }
        }
    }

    public var levels: Set<LogLevel> = [] {
        didSet { scheduleFilter() }
    }

    public var keyword = "" {
        didSet { scheduleFilter() }
    }

    public var conditionText = "" {
        didSet { scheduleFilter() }
    }

    public var startTime = "" {
        didSet { scheduleFilter() }
    }

    public var endTime = "" {
        didSet { scheduleFilter() }
    }

    public var selection: LogEntry.ID? {
        didSet {
            guard selection != oldValue else { return }
            showSelection()
        }
    }

    @ObservationIgnored private var filterTask: Task<Void, Never>?
    @ObservationIgnored private var timelineTask: Task<Void, Never>?
    @ObservationIgnored private var isTimelineStale = false
    @ObservationIgnored private var changedLineDuringFilter: Int?
    @ObservationIgnored private(set) var changedRow: Int?
    @ObservationIgnored private var appliedFilter = LogFilter()

    public var visibleEntries: [LogEntry] {
        filteredEntries ?? entries
    }

    public init(entries: [LogEntry]) {
        self.entries = entries
        levelCounts = LogModel.levelCounts(of: entries)
        fields = LogField.fields(in: entries)
    }

    init(entries: [LogEntry], levelCounts: [LogLevel: Int]) {
        self.entries = entries
        self.levelCounts = levelCounts
        fields = LogField.fields(in: entries)
    }

    nonisolated static func levelCounts(of entries: [LogEntry]) -> [LogLevel: Int] {
        entries.reduce(into: [:]) { counts, entry in
            if let level = entry.level, !entry.isContinuation { counts[level, default: 0] += 1 }
        }
    }

    func replaceRecords(from firstLine: Int, with records: [LogRecord]) {
        let kept = LogModel.count(of: entries, before: firstLine)
        let previous = kept > 0 ? entries[kept - 1] : nil
        replaceEntries(from: firstLine, with: LogEntry.entries(from: records, after: previous))
    }

    public func replaceEntries(from firstLine: Int, with newEntries: [LogEntry]) {
        let kept = LogModel.count(of: entries, before: firstLine)
        for level in LogModel.ownLevels(of: entries[kept...]) {
            levelCounts[level] = levelCounts[level].flatMap { $0 > 1 ? $0 - 1 : nil }
        }
        let keptVisible = filteredEntries.map { LogModel.count(of: $0, before: firstLine) }
        let addedVisible = filteredEntries == nil ? newEntries : appliedFilter.apply(to: newEntries)
        let updatesTimeline = showsTimeline && timelineTask == nil && kept > 0
        let removedVisible = updatesTimeline ? Array(visibleEntries[(keptVisible ?? kept)...]) : []
        entries.removeSubrange(kept...)
        entries += newEntries
        if kept < LogField.sampleSize { fields = LogField.fields(in: entries) }
        if let keptVisible {
            filteredEntries?.removeSubrange(keptVisible...)
            filteredEntries?.append(contentsOf: addedVisible)
        }
        if !updatesTimeline {
            refreshTimeline()
        } else if timeline == nil {
            timeline = LogTimeline(entries: addedVisible)
        } else {
            timeline?.replace(removedVisible, with: addedVisible)
        }
        changedLineDuringFilter = min(changedLineDuringFilter ?? firstLine, firstLine)
        changedRow = keptVisible ?? kept
        listRevision += 1
        for level in LogModel.ownLevels(of: newEntries[...]) {
            levelCounts[level, default: 0] += 1
        }
        if let selection, selection >= firstLine {
            if visibleRow(of: selection) != nil {
                showSelection()
            } else {
                self.selection = nil
            }
        }
    }

    func visibleRow(of id: LogEntry.ID) -> Int? {
        let entries = visibleEntries
        var lower = 0
        var upper = entries.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if entries[middle].id < id {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower < entries.count && entries[lower].id == id ? lower : nil
    }

    private static func ownLevels(of entries: ArraySlice<LogEntry>) -> [LogLevel] {
        entries.compactMap { $0.isContinuation ? nil : $0.level }
    }

    private static func count(of entries: [LogEntry], before line: Int) -> Int {
        entries.lastIndex { $0.id < line }.map { $0 + 1 } ?? 0
    }

    public var columnChoices: [LogField] {
        let selected = selection.flatMap(visibleRow(of:)).map { LogField.fields(of: visibleEntries[$0]) } ?? []
        return (columns + selected).reduce(into: fields) { choices, field in
            if !choices.contains(field) { choices.append(field) }
        }
    }

    public func setColumn(_ field: LogField, isShown: Bool) {
        columns.removeAll { $0 == field }
        if isShown { columns.append(field) }
    }

    public func hideAllColumns() {
        columns = []
    }

    func takeSettings(from other: LogModel) {
        levels = other.levels
        keyword = other.keyword
        conditionText = other.conditionText
        startTime = other.startTime
        endTime = other.endTime
        columns = other.columns
    }

    public func toggle(_ level: LogLevel) {
        levels.formSymmetricDifference([level])
    }

    public func limitTime(_ side: LogTimeRange.Side, to id: LogEntry.ID) {
        let precedingEntries = entries[..<LogModel.count(of: entries, before: id + 1)]
        let texts = precedingEntries.reversed().lazy.compactMap { $0.timestamp.flatMap(LogTime.text(in:)) }
        guard let text = texts.first else { return }
        switch side {
        case .start:
            startTime = text
        case .end:
            endTime = text
        }
    }

    public var hasTimeLimit: Bool {
        !startTime.isEmpty || !endTime.isEmpty
    }

    public func limitTime(to bars: ClosedRange<Int>, of timeline: LogTimeline) {
        let times = timeline.times(of: bars)
        startTime = times.start
        endTime = times.end
    }

    public func clearTimes() {
        startTime = ""
        endTime = ""
    }

    public func waitForTimeline() async {
        while let timelineTask {
            await timelineTask.value
        }
    }

    private func refreshTimeline() {
        guard showsTimeline else { return }
        isTimelineStale = true
        guard timelineTask == nil else { return }
        isTimelineStale = false
        let entries = visibleEntries
        timelineTask = Task { [weak self] in
            let timeline = await Task.detached { LogTimeline(entries: entries) }.value
            guard let self else { return }
            timelineTask = nil
            if showsTimeline { self.timeline = timeline }
            if isTimelineStale { refreshTimeline() }
        }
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
        }
        do {
            filter.timeRange = try LogTimeRange(from: startTime, to: endTime)
            timeError = nil
        } catch {
            timeError = error as? LogTimeRange.Failure
        }
        guard conditionError == nil, timeError == nil else { return }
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
        changedRow = nil
        listRevision += 1
        refreshTimeline()
        if let selection, visibleRow(of: selection) == nil {
            self.selection = nil
        }
    }

    private func showSelection() {
        let entry = selection.flatMap(visibleRow(of:)).map { visibleEntries[$0] }
        tree = entry.map { entry in
            TreeModel(outline: TreeOutline(root: entry.record.value ?? .string(entry.record.rawText), expandedDepth: 2))
        }
    }
}

import Foundation
import JSONViewerCore
import Observation

struct LogSettings {
    let levels: Set<LogLevel>
    let keyword: String
    let conditionText: String
    let startTime: String
    let endTime: String
    let pattern: LogPattern?
    let hiddenPatterns: [LogPattern]
    let columns: [LogField]
    let showsGaps: Bool
    let showsLocalTimes: Bool
}

@MainActor
@Observable
public final class LogModel {
    static let immediateGroupLimit = 2_000

    public private(set) var entries: [LogEntry] = []
    public private(set) var levelCounts: [LogLevel: Int] = [:]
    public private(set) var listRevision = 0
    public private(set) var fields: [LogField] = []
    public private(set) var columns: [LogField] = []
    private var filteredEntries: [LogEntry]?
    public private(set) var conditionError: JSONPathError?
    var selectionSpan: SelectionSpan?
    public private(set) var timeError: LogTimeRange.Failure?
    public private(set) var tree: TreeModel?
    public private(set) var timeline: LogTimeline?
    public private(set) var groups: [LogGroup] = []
    public private(set) var groupsRevision = 0
    public internal(set) var sourceNames: [String] = []
    public private(set) var marks: Set<LogEntry.ID> = []
    private(set) var revealRequest = 0
    var filterToReturnTo: LogSettings?
    public var showsGaps = false
    public var showsLocalTimes = false
    @ObservationIgnored var timeZone = TimeZone.autoupdatingCurrent

    public var showsTimeline = false {
        didSet {
            guard showsTimeline != oldValue else { return }
            if showsTimeline {
                refreshSummaries()
            } else {
                timeline = nil
            }
        }
    }

    public var showsGroups = false {
        didSet {
            guard showsGroups != oldValue else { return }
            if showsGroups {
                refreshSummaries()
            } else {
                show(LogGrouping())
            }
        }
    }

    public var pattern: LogPattern? {
        didSet {
            guard pattern != oldValue else { return }
            scheduleFilter()
        }
    }

    public internal(set) var hiddenPatterns: [LogPattern] = [] {
        didSet {
            guard hiddenPatterns != oldValue else { return }
            scheduleFilter()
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
            selectionSpan = nil
            showSelection()
        }
    }

    @ObservationIgnored private var filterTask: Task<Void, Never>?
    @ObservationIgnored private var summaryTask: Task<Void, Never>?
    @ObservationIgnored private var areSummariesStale = false
    @ObservationIgnored private var grouping = LogGrouping()
    @ObservationIgnored var scrollPlace: ScrollPlace?
    @ObservationIgnored private var changedLineDuringFilter: Int?
    @ObservationIgnored private(set) var changedRow: Int?
    @ObservationIgnored private var appliedFilter = LogFilter()
    @ObservationIgnored var onMarksChange: () -> Void = {}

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
        if !marks.isEmpty { marks = kept == 0 ? [] : marks.filter { $0 <= firstLine } }
        let addedVisible = filteredEntries == nil
            ? newEntries : appliedFilter.apply(to: newEntries, after: firstLineOfEntry(at: kept - 1))
        let updatesSummaries = (showsTimeline || showsGroups) && summaryTask == nil && kept > 0
            && grouping.count <= LogModel.immediateGroupLimit
        let removedVisible = updatesSummaries ? Array(visibleEntries[(keptVisible ?? kept)...]) : []
        entries.removeSubrange(kept...)
        entries += newEntries
        if kept < LogField.sampleSize { fields = LogField.fields(in: entries) }
        if let keptVisible {
            filteredEntries?.removeSubrange(keptVisible...)
            filteredEntries?.append(contentsOf: addedVisible)
        }
        if updatesSummaries {
            updateSummaries(removing: removedVisible, adding: addedVisible)
        } else {
            refreshSummaries()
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

    func insertMergedEntries(from firstLine: Int, with newEntries: [LogEntry]) {
        let tracked = marks.union([selection].compactMap { $0 }).filter { $0 >= firstLine }
        guard !tracked.isEmpty else { return replaceEntries(from: firstLine, with: newEntries) }
        let linesBySource = Dictionary(grouping: newEntries, by: \.source)
        var positions: [Int: Int] = [:]
        var moved: [LogEntry.ID: LogEntry.ID] = [:]
        for entry in entries[LogModel.count(of: entries, before: firstLine)...] {
            let position = positions[entry.source, default: 0]
            positions[entry.source] = position + 1
            guard tracked.contains(entry.id), let lines = linesBySource[entry.source], position < lines.count,
                  lines[position].record.rawText.hasPrefix(entry.record.rawText) else { continue }
            moved[entry.id] = lines[position].id
        }
        let movedMarks = marks.filter { $0 < firstLine }.union(marks.compactMap { moved[$0] })
        let movedSelection = selection.flatMap { $0 < firstLine ? $0 : moved[$0] }
        selection = nil
        replaceEntries(from: firstLine, with: newEntries)
        marks = movedMarks
        selection = movedSelection.flatMap { visibleRow(of: $0) == nil ? nil : $0 }
    }

    func visibleRow(of id: LogEntry.ID) -> Int? {
        LogModel.rowIndex(of: id, in: visibleEntries)
    }

    nonisolated static func rowIndex(of id: LogEntry.ID, in entries: [LogEntry]) -> Int? {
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

    var errorCount: Int {
        levelCounts[.error, default: 0] + levelCounts[.fatal, default: 0]
    }

    public var hasTimes: Bool {
        entries.prefix(LogField.sampleSize).contains { $0.time != nil }
    }

    public var hasTimeZones: Bool {
        entries.prefix(LogField.sampleSize).contains { $0.time?.hasTimeZone == true }
    }

    func timeText(of entry: LogEntry) -> String {
        guard let timestamp = entry.timestamp else { return "" }
        return showsLocalTimes ? LogTime(timestamp)?.text(in: timeZone) ?? timestamp : timestamp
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
        showsGaps = false
    }

    var settings: LogSettings {
        get {
            LogSettings(
                levels: levels, keyword: keyword, conditionText: conditionText, startTime: startTime,
                endTime: endTime, pattern: pattern, hiddenPatterns: hiddenPatterns, columns: columns,
                showsGaps: showsGaps, showsLocalTimes: showsLocalTimes
            )
        }
        set {
            levels = newValue.levels
            keyword = newValue.keyword
            conditionText = newValue.conditionText
            startTime = newValue.startTime
            endTime = newValue.endTime
            pattern = newValue.pattern
            hiddenPatterns = newValue.hiddenPatterns
            columns = newValue.columns
            showsGaps = newValue.showsGaps
            showsLocalTimes = newValue.showsLocalTimes
        }
    }

    public func toggleMark(of id: LogEntry.ID) {
        marks.formSymmetricDifference([id])
        onMarksChange()
    }

    public func toggleMarkOfSelection() {
        if let selection { toggleMark(of: selection) }
    }

    public func removeAllMarks() {
        marks = []
        onMarksChange()
    }

    func restoreMarks(_ marks: Set<LogEntry.ID>) {
        self.marks = marks
    }

    func reveal(_ id: LogEntry.ID) {
        showsGroups = false
        selection = id
        revealRequest += 1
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

    func firstLineOfEntry(at row: Int) -> LogEntry? {
        guard entries.indices.contains(row) else { return nil }
        return entries[...row].last { !$0.isContinuation }
    }

    public func showLines(of group: LogGroup) {
        pattern = group.pattern
        showsGroups = false
    }

    public func waitForSummaries() async {
        while let summaryTask {
            await summaryTask.value
        }
    }

    private func refreshSummaries() {
        guard showsTimeline || showsGroups else { return }
        areSummariesStale = true
        guard summaryTask == nil else { return }
        areSummariesStale = false
        let entries = visibleEntries
        let countsTime = showsTimeline
        let countsGroups = showsGroups
        summaryTask = Task { [weak self] in
            let (timeline, grouping, ranked) = await Task.detached {
                let timeline = countsTime ? LogTimeline(entries: entries) : nil
                let grouping = LogGrouping(entries: countsGroups ? entries : [])
                return (timeline, grouping, grouping.ranked)
            }.value
            guard let self else { return }
            summaryTask = nil
            if showsTimeline, countsTime { self.timeline = timeline }
            if showsGroups, countsGroups { show(grouping, ranked: ranked) }
            if areSummariesStale { refreshSummaries() }
        }
    }

    private func updateSummaries(removing removed: [LogEntry], adding added: [LogEntry]) {
        if showsTimeline {
            if timeline == nil {
                timeline = LogTimeline(entries: added)
            } else {
                timeline?.replace(removed, with: added)
            }
        }
        if showsGroups {
            grouping.remove(removed)
            grouping.add(added)
            show(grouping)
        }
    }

    private func show(_ grouping: LogGrouping, ranked: [LogGroup]? = nil) {
        self.grouping = grouping
        groups = ranked ?? grouping.ranked
        groupsRevision += 1
    }

    public func waitForFilter() async {
        await filterTask?.value
    }

    private func scheduleFilter() {
        if isFiltering { filterToReturnTo = nil }
        filterTask?.cancel()
        var filter = LogFilter(
            levels: levels, keyword: keyword, pattern: pattern, hiddenPatterns: Set(hiddenPatterns)
        )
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
            let row = LogModel.count(of: entries, before: line)
            filteredEntries = unchanged + filter.apply(to: Array(entries[row...]), after: firstLineOfEntry(at: row - 1))
        } else {
            filteredEntries = matching
        }
        changedRow = nil
        listRevision += 1
        refreshSummaries()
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

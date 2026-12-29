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
    let hiddenSources: Set<Int>
    let baseline: LogBaseline?
    let nearbyLines: Int
    let foldsTraces: Bool
    let highlights: [LogHighlight]
    let columns: [LogField]
    let showsGaps: Bool
    let showsLocalTimes: Bool

    var isFiltering: Bool {
        !levels.isEmpty || !keyword.isEmpty || !conditionText.isEmpty || !startTime.isEmpty || !endTime.isEmpty
            || pattern != nil || !hiddenPatterns.isEmpty || !hiddenSources.isEmpty || baseline != nil
    }
}

@MainActor
@Observable
public final class LogModel {
    static let immediateGroupLimit = 2_000
    static let longestNote = 1_000

    public private(set) var entries: [LogEntry] = []
    public private(set) var levelCounts: [LogLevel: Int] = [:]
    public private(set) var listRevision = 0
    public private(set) var fields: [LogField] = []
    public private(set) var columns: [LogField] = []
    private var filteredEntries: [LogEntry]?
    private var matches: [LogEntry]?
    public private(set) var conditionError: JSONPathError?
    var selectionSpan: SelectionSpan?
    public private(set) var timeError: LogTimeRange.Failure?
    public private(set) var tree: TreeModel?
    public private(set) var timeline: LogTimeline?
    public private(set) var groups: [LogGroup] = []
    public private(set) var groupsRevision = 0
    public internal(set) var sourceNames: [String] = []
    public private(set) var marks: Set<LogEntry.ID> = [] {
        didSet {
            if !markNotes.isEmpty { markNotes = markNotes.filter { marks.contains($0.key) } }
        }
    }
    public private(set) var markNotes: [LogEntry.ID: String] = [:]
    private(set) var revealRequest = 0
    var isAskingPlace = false
    var filterToReturnTo: LogSettings?
    var awaited: AwaitedLine?
    var followedIdentifier: String?
    public var showsGaps = false
    var highlights: [LogHighlight] = []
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

    public var nearbyLines = 0 {
        didSet {
            guard nearbyLines != oldValue else { return }
            scheduleFilter()
        }
    }

    public var foldsTraces = false {
        didSet {
            guard foldsTraces != oldValue else { return }
            if foldsTraces, let row = selection.flatMap({ LogModel.rowIndex(of: $0, in: entries) }) {
                selection = firstLineOfEntry(at: row)?.id
            }
            scheduleFilter()
        }
    }

    public internal(set) var hiddenPatterns: [LogPattern] = [] {
        didSet {
            guard hiddenPatterns != oldValue else { return }
            scheduleFilter()
        }
    }

    public internal(set) var hiddenSources: Set<Int> = [] {
        didSet {
            guard hiddenSources != oldValue else { return }
            scheduleFilter()
        }
    }

    var baseline: LogBaseline? {
        didSet {
            guard baseline != oldValue else { return }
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
    @ObservationIgnored private var appliedNearbyLines = 0
    @ObservationIgnored var onMarksChange: () -> Void = {}

    public var visibleEntries: [LogEntry] {
        filteredEntries ?? entries
    }

    public var matchingEntries: [LogEntry] {
        matches ?? visibleEntries
    }

    func isNearbyLine(_ id: LogEntry.ID) -> Bool {
        matches.map { LogModel.rowIndex(of: id, in: $0) == nil } ?? false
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
        let keptMatches = filteredEntries == nil ? nil : LogModel.count(of: matchingEntries, before: firstLine)
        if !marks.isEmpty { marks = kept == 0 ? [] : marks.filter { $0 <= firstLine } }
        let addedMatches = filteredEntries == nil
            ? newEntries : appliedFilter.apply(to: newEntries, after: firstLineOfEntry(at: kept - 1))
        let updatesSummaries = (showsTimeline || showsGroups) && summaryTask == nil && kept > 0
            && grouping.count <= LogModel.immediateGroupLimit
        let first = appliedFilter.foldsTraces && newEntries.first?.isContinuation == true
            ? firstLineOfEntry(at: kept - 1) : nil
        let removedMatches = updatesSummaries ? Array(matchingEntries[(keptMatches ?? kept)...]) : []
        entries.removeSubrange(kept...)
        entries += newEntries
        if kept < LogField.sampleSize { fields = LogField.fields(in: entries) }
        var keptRows = keptMatches ?? kept
        if matches != nil {
            matches?.removeSubrange(keptRows...)
            matches?.append(contentsOf: addedMatches)
            keptRows = refreshNearbyLines(from: kept)
        } else if keptMatches != nil {
            filteredEntries?.removeSubrange(keptRows...)
            filteredEntries?.append(contentsOf: addedMatches)
        }
        if updatesSummaries {
            updateSummaries(removing: removedMatches, adding: addedMatches)
        } else {
            refreshSummaries()
        }
        changedLineDuringFilter = min(changedLineDuringFilter ?? firstLine, firstLine)
        changedRow = first == nil ? keptRows : max(keptRows - 1, 0)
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
        if let first, visibleRow(of: first.id) == nil, appliedFilter.matchesFoldedLines(newEntries, of: first) {
            scheduleFilter()
        }
    }

    private func refreshNearbyLines(from row: Int) -> Int {
        guard let matches, filteredEntries != nil else { return row }
        let first = max(row - appliedNearbyLines, 0)
        let lead = max(first - appliedNearbyLines, 0)
        guard lead < entries.count else {
            filteredEntries = []
            return 0
        }
        let nearbyMatches = matches[LogModel.count(of: matches, before: entries[lead].id)...]
        let lines = appliedFilter.addingNearbyLines(
            to: Array(nearbyMatches),
            count: appliedNearbyLines,
            from: Array(entries[lead...])
        )
        let firstLine = first < entries.count ? entries[first].id : Int.max
        let keptRows = LogModel.count(of: visibleEntries, before: firstLine)
        filteredEntries?.removeSubrange(keptRows...)
        filteredEntries?.append(contentsOf: lines.drop { $0.id < firstLine })
        return keptRows
    }

    func insertMergedEntries(from firstLine: Int, with newEntries: [LogEntry]) {
        let tracked = marks.union([selection, awaited?.foundLine].compactMap { $0 }).filter { $0 >= firstLine }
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
        let movedNotes = markNotes.reduce(into: [LogEntry.ID: String]()) { notes, note in
            guard let id = note.key < firstLine ? note.key : moved[note.key] else { return }
            notes[id] = note.value
        }
        let movedSelection = selection.flatMap { $0 < firstLine ? $0 : moved[$0] }
        selection = nil
        replaceEntries(from: firstLine, with: newEntries)
        marks = movedMarks
        markNotes = movedNotes
        if let line = awaited?.foundLine, line >= firstLine { awaited?.foundLine = moved[line] ?? line }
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

    static func count(of entries: [LogEntry], before line: Int) -> Int {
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
                endTime: endTime, pattern: pattern, hiddenPatterns: hiddenPatterns, hiddenSources: hiddenSources,
                baseline: baseline, nearbyLines: nearbyLines,
                foldsTraces: foldsTraces, highlights: highlights, columns: columns, showsGaps: showsGaps, showsLocalTimes: showsLocalTimes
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
            hiddenSources = newValue.hiddenSources.filter(sourceNames.indices.contains)
            baseline = newValue.baseline
            nearbyLines = newValue.nearbyLines
            foldsTraces = newValue.foldsTraces
            highlights = newValue.highlights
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

    public func setNote(_ note: String, for id: LogEntry.ID) {
        guard marks.contains(id) else { return }
        markNotes[id] = note.isEmpty ? nil : String(note.prefix(LogModel.longestNote))
        onMarksChange()
    }

    func restoreMarks(_ marks: Set<LogEntry.ID>, notes: [LogEntry.ID: String]) {
        self.marks = marks
        markNotes = notes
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
        let entries = matchingEntries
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
        if isFiltering, keyword != followedIdentifier {
            filterToReturnTo = nil
            followedIdentifier = nil
        }
        filterTask?.cancel()
        var filter = LogFilter(
            levels: levels, keyword: keyword, pattern: pattern, hiddenPatterns: Set(hiddenPatterns).union(baseline?.patterns ?? []),
            foldsTraces: foldsTraces, hiddenSources: hiddenSources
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
        let nearbyLines = nearbyLines
        filterTask = Task { [weak self, filter] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let entries = self?.entries else { return }
            self?.changedLineDuringFilter = nil
            let (matching, shown) = await Task.detached {
                let matching = filter.apply(to: entries)
                return (matching, filter.addingNearbyLines(to: matching, count: nearbyLines, from: entries))
            }.value
            guard !Task.isCancelled else { return }
            self?.show(matching, shown, using: filter, nearbyLines: nearbyLines)
        }
    }

    private func show(_ matching: [LogEntry], _ shown: [LogEntry], using filter: LogFilter, nearbyLines: Int) {
        let changesFolding = filter.foldsTraces != appliedFilter.foldsTraces
        appliedFilter = filter
        appliedNearbyLines = nearbyLines
        matches = nil
        if filter.isEmpty {
            filteredEntries = nil
        } else if let line = changedLineDuringFilter {
            let unchanged = Array(matching.prefix(LogModel.count(of: matching, before: line)))
            let row = LogModel.count(of: entries, before: line)
            let changed = filter.apply(to: Array(entries[row...]), after: firstLineOfEntry(at: row - 1))
            showLines(unchanged + changed)
        } else {
            filteredEntries = shown
            if nearbyLines > 0 { matches = matching }
        }
        changedRow = nil
        listRevision += 1
        refreshSummaries()
        if let selection, visibleRow(of: selection) == nil {
            self.selection = nil
        } else if changesFolding {
            showSelection()
        }
    }

    private func showLines(_ matching: [LogEntry]) {
        filteredEntries = appliedFilter.addingNearbyLines(to: matching, count: appliedNearbyLines, from: entries)
        if appliedNearbyLines > 0 { matches = matching }
    }

    private func showSelection() {
        let entry = selection.flatMap(visibleRow(of:)).map { visibleEntries[$0] }
        tree = entry.map { entry in
            let value = entry.record.value ?? .string(entry.record.rawText)
            let trace = traceLines(foldedInto: entry).map { JSONValue.string($0.record.rawText) }
            return TreeModel(outline: TreeOutline(root: trace.isEmpty ? value : .array([value] + trace), expandedDepth: 2))
        }
    }
}

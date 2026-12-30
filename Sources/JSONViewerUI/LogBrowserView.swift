import AppKit
import JSONViewerCore
import SwiftUI

struct LogBrowserView: View {
    @Bindable var log: LogModel
    let savedFilters: SavedFilters
    let isFollowing: Bool
    var name = ""
    var otherLogs: [DocumentModel] = []
    var onFollow: (() -> Void)?
    let onExport: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            LogFilterBar(
                log: log,
                savedFilters: savedFilters,
                name: name,
                otherLogs: otherLogs,
                isFollowing: isFollowing,
                onFollow: onFollow,
                onExport: onExport
            )
            if log.showsTimeline {
                LogTimelineView(log: log)
            }
            if log.isAskingPlace {
                LogPlaceBar(log: log)
            }
            Divider()
            VSplitView {
                lines
                    .frame(maxWidth: .infinity, minHeight: 140)
                VStack(spacing: 0) {
                    if let text = log.selectedLinesText {
                        Text(text)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                        Divider()
                    }
                    detail
                }
                .frame(maxWidth: .infinity, minHeight: 90, idealHeight: 160)
            }
        }
    }

    @ViewBuilder private var lines: some View {
        if log.showsGroups {
            LogGroupTableView(log: log, revision: log.groupsRevision, showsLocalTimes: log.showsLocalTimes)
        } else {
            HStack(spacing: 0) {
                LogTableView(
                    log: log,
                    revision: log.listRevision,
                    selection: log.selection,
                    keyword: log.keyword,
                    columns: log.columns,
                    showsGaps: log.showsGaps,
                    showsLocalTimes: log.showsLocalTimes,
                    highlights: log.highlights,
                    marks: log.marks,
                    revealRequest: log.revealRequest,
                    isFollowing: isFollowing
                )
                LogOverviewBar(log: log, revision: log.listRevision, marks: log.marks)
                    .frame(width: LogOverviewBar.width)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let tree = log.tree {
            TreeView(model: tree, onFilter: log.addCondition)
        } else {
            Text("Select a line to see its fields")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct LogFilterBar: View {
    @Bindable var log: LogModel
    let savedFilters: SavedFilters
    var name = ""
    var otherLogs: [DocumentModel] = []
    var isFollowing = false
    var onFollow: (() -> Void)?
    let onExport: () -> Void
    @FocusState private var isKeywordFocused: Bool

    var body: some View {
        VStack(spacing: 6) {
            AdaptiveBar {
                WrappingRow {
                    ForEach(LogLevel.allCases.filter { log.levelCounts[$0] != nil || log.levels.contains($0) }) { level in
                        Toggle(isOn: Binding(
                            get: { log.levels.contains(level) },
                            set: { _ in log.toggle(level) }
                        )) {
                            Text("\(level.rawValue.capitalized) \(log.levelCounts[level] ?? 0)")
                        }
                        .toggleStyle(.button)
                        .tint(level.color)
                    }
                }
                HStack(spacing: 8) {
                    LogNavigationButtons(log: log)
                    MarkNotesButton(log: log, name: name)
                    TextField("Keyword", text: $log.keyword)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 100)
                        .focused($isKeywordFocused)
                        .remembersSearches(in: .keywords, text: $log.keyword)
                        .background {
                            Button("Find") { isKeywordFocused = true }
                                .keyboardShortcut("f", modifiers: .command)
                                .opacity(0)
                                .accessibilityHidden(true)
                        }
                        .help("Text to look for, or a regular expression between slashes like /time(d )?out/")
                    InvalidExpressionIcon(query: log.keyword)
                    SavedFilterMenu(log: log, savedFilters: savedFilters, otherLogs: otherLogs, onFollow: onFollow)
                }
            }
            AdaptiveBar {
                HStack(spacing: 8) {
                    timeField(localized("From 10:05"), text: $log.startTime, label: localized("Start time"))
                    Text("to")
                        .foregroundStyle(.secondary)
                    timeField(localized("Until 10:10"), text: $log.endTime, label: localized("End time"))
                    if let error = log.timeError {
                        FilterErrorIcon(message: error.message, help: error.message)
                    }
                }
                HStack(spacing: 8) {
                    TextField("@.status >= 500", text: $log.conditionText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .frame(minWidth: 140)
                        .accessibilityLabel("JSONPath condition")
                        .remembersSearches(in: .conditions, text: $log.conditionText, isValid: log.conditionError == nil)
                    if let error = log.conditionError {
                        FilterErrorIcon(message: error.message, help: localized("\(error.message) at character \(error.position + 1)"))
                    }
                    Toggle("Timeline", systemImage: "chart.bar.xaxis", isOn: $log.showsTimeline)
                        .toggleStyle(.button)
                        .labelStyle(.iconOnly)
                        .help("Show how many lines were written over time")
                    Toggle("Group Similar Lines", systemImage: "square.stack.3d.up", isOn: $log.showsGroups)
                        .toggleStyle(.button)
                        .labelStyle(.iconOnly)
                        .help("Group lines that differ only in numbers and identifiers")
                    LogFieldValuesButton(log: log)
                    columnMenu
                    OpenAsTableButton(log: log)
                    Button("Export…", systemImage: "square.and.arrow.up", action: onExport)
                        .labelStyle(.iconOnly)
                        .keyboardShortcut("s", modifiers: [.command, .shift])
                        .disabled(log.visibleEntries.isEmpty)
                        .help("Save the lines shown to a file")
                }
            }
            if let awaited = log.awaited { AwaitedLineBar(log: log, awaited: awaited, isFollowing: isFollowing) }
            if log.sourceNames.count > 1 { MergedFilesBar(log: log) }
            if log.filterToReturnTo != nil { ReturnToFilterBar(log: log) }
            if let pattern = log.pattern {
                HStack(spacing: 6) {
                    Text("Only lines like")
                        .foregroundStyle(.secondary)
                    Text(pattern.text)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Button("Show All Lines", systemImage: "xmark.circle.fill") { log.pattern = nil }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .help("Show all lines")
                    Spacer()
                }
            }
            if !log.hiddenPatterns.isEmpty { HiddenLinesBar(log: log) }
            if let baseline = log.baseline { LogBaselineBar(log: log, baseline: baseline) }
            if !log.highlights.isEmpty { HighlightsBar(log: log) }
        }
        .controlSize(.small)
        .padding(8)
    }

    @ViewBuilder private var columnMenu: some View {
        let choices = log.columnChoices
        let hasTimes = log.hasTimes
        if !choices.isEmpty || hasTimes {
            Menu("Columns", systemImage: "tablecells") {
                if log.hasTimeZones {
                    Toggle("Times in This Mac’s Time Zone", isOn: $log.showsLocalTimes)
                }
                if hasTimes {
                    Toggle("Time Since Previous Line", isOn: Binding(get: { log.showsGaps }, set: { log.showsGaps = $0 }))
                    Divider()
                }
                ForEach(choices) { field in
                    Toggle(field.name, isOn: Binding(
                        get: { log.columns.contains(field) },
                        set: { log.setColumn(field, isShown: $0) }
                    ))
                }
                Divider()
                Button("Hide All", action: log.hideAllColumns)
                    .disabled(log.columns.isEmpty && !log.showsGaps)
            }
            .fixedSize()
            .help("Show fields or the time since the previous line as columns")
        }
    }

    private func timeField(_ prompt: String, text: Binding<String>, label: String) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 90, idealWidth: 150, maxWidth: 190)
            .accessibilityLabel(label)
    }
}

struct InvalidExpressionIcon: View {
    let query: String

    var body: some View {
        if KeywordMatcher(query).hasInvalidExpression {
            FilterErrorIcon(
                message: localized("This is not a valid regular expression"),
                help: localized("This is not a valid regular expression, so it is searched for as text")
            )
        }
    }
}

struct FilterErrorIcon: View {
    let message: String
    let help: String

    var body: some View {
        Image(systemName: "exclamationmark.circle.fill")
            .foregroundStyle(.red)
            .help(help)
            .accessibilityLabel(message)
    }
}

extension LogLevel {
    var color: Color {
        Color(nsColor: nsColor)
    }

    var rowColor: NSColor? {
        switch self {
        case .trace, .debug, .info:
            return nil
        case .warning, .error, .fatal:
            return nsColor.withAlphaComponent(0.1)
        }
    }

    var nsColor: NSColor {
        switch self {
        case .trace, .debug:
            return .systemGray
        case .info:
            return .systemBlue
        case .warning:
            return .systemOrange
        case .error:
            return .systemRed
        case .fatal:
            return .systemPurple
        }
    }
}

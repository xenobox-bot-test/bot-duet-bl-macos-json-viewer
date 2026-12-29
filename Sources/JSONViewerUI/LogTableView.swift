import AppKit
import JSONViewerCore
import SwiftUI

private struct FollowRequest {
    let id: LogEntry.ID
    let identifier: String
}

struct LogTableView: NSViewRepresentable {
    let log: LogModel
    let revision: Int
    let selection: LogEntry.ID?
    let keyword: String
    let columns: [LogField]
    let showsGaps: Bool
    let showsLocalTimes: Bool
    let highlights: [LogHighlight]
    let marks: Set<LogEntry.ID>
    let revealRequest: Int
    let isFollowing: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(log: log)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = CopyingTableView()
        tableView.style = .fullWidth
        tableView.allowsMultipleSelection = true
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for column in Column.allCases where !column.isOptional {
            tableView.addTableColumn(column.makeTableColumn())
        }
        let menu = NSMenu()
        menu.delegate = context.coordinator
        tableView.menu = menu
        tableView.onCopy = { [weak coordinator = context.coordinator] in coordinator?.copySelectedLines() }
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        context.coordinator.tableView = tableView
        context.coordinator.prepare(tableView, textSize: context.environment.textSize)
        let scrollView = PlaceKeepingScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        if let place = log.scrollPlace, place.isValid(revision: log.listRevision, selection: log.selection) {
            scrollView.restore(place, textSize: context.environment.textSize)
        }
        return scrollView
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.keepPlace(of: scrollView)
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.resizeText(to: context.environment.textSize)
        context.coordinator.openText = context.environment.openText
        context.coordinator.display(log, keyword: keyword, columns: columns, isFollowing: isFollowing)
    }

    enum Column: String, CaseIterable {
        case line = "Line"
        case file = "File"
        case level = "Level"
        case time = "Time"
        case gap = "Gap"
        case message = "Message"

        var identifier: NSUserInterfaceItemIdentifier {
            NSUserInterfaceItemIdentifier(rawValue)
        }

        var width: CGFloat {
            switch self {
            case .line:
                return 60
            case .file:
                return 130
            case .level:
                return 76
            case .time:
                return 180
            case .gap:
                return 80
            case .message:
                return 480
            }
        }

        var isOptional: Bool {
            self == .file || self == .gap
        }

        @MainActor
        func makeTableColumn() -> NSTableColumn {
            let tableColumn = NSTableColumn(identifier: identifier)
            tableColumn.title = localized(String.LocalizationValue(rawValue))
            tableColumn.width = width
            tableColumn.minWidth = 40
            return tableColumn
        }
    }

    final class CopyingTableView: NSTableView {
        var onCopy: () -> Void = {}

        @objc func copy(_ sender: Any?) {
            onCopy()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, TextSizedTable {
        static let maximumMessageLength = 500
        static let immediateCopyLimit = 10_000
        static let fieldWidth: CGFloat = 120
        static let longGapSeconds = 1.0

        weak var tableView: NSTableView?
        var textSize = TextSize.standard
        private var log: LogModel
        private var keyword = KeywordMatcher("")
        private var fields: [NSUserInterfaceItemIdentifier: LogField] = [:]
        private var isFollowing = false
        var openText: OpenTextAction?
        private var displayedRevision = -1
        private var displayedRows = 0
        private var displayedLocalTimes = false
        private var highlights = HighlightMatchers()
        private var displayedMarks: Set<LogEntry.ID>
        private var displayedRevealRequest: Int
        private var isUpdating = false
        private(set) var copyTask: Task<Void, Never>?

        init(log: LogModel) {
            self.log = log
            displayedMarks = log.marks
            displayedRevealRequest = log.revealRequest
        }

        func display(_ log: LogModel, keyword: String, columns: [LogField], isFollowing: Bool) {
            guard let tableView else { return }
            let startsFollowing = isFollowing && !self.isFollowing
            let isNextRevision = log === self.log && log.listRevision == displayedRevision + 1
            let isCurrent = log === self.log && log.listRevision == displayedRevision
            let needsReload = keyword != self.keyword.query || !(isCurrent || (isNextRevision && log.changedRow != nil))
            self.log = log
            if keyword != self.keyword.query { self.keyword = KeywordMatcher(keyword) }
            self.isFollowing = isFollowing
            isUpdating = true
            defer { isUpdating = false }
            let rows = log.visibleEntries.count
            let changedColumns = showColumns(columns, in: tableView)
            let changedFileColumn = show(.file, !log.sourceNames.isEmpty, after: .line, in: tableView)
            let changedGapColumn = show(.gap, log.showsGaps, after: .time, in: tableView)
            let changedTimes = log.showsLocalTimes != displayedLocalTimes
            displayedLocalTimes = log.showsLocalTimes
            let changedHighlights = log.highlights != highlights.highlights
            if changedHighlights { highlights = HighlightMatchers(log.highlights) }
            let changedCells = changedTimes || changedHighlights
            if needsReload || changedColumns || changedFileColumn || changedGapColumn || changedCells {
                tableView.reloadData()
            } else if !isCurrent, let changedRow = log.changedRow {
                let replaced = changedRow..<max(changedRow, min(displayedRows, rows))
                tableView.noteNumberOfRowsChanged()
                tableView.reloadData(
                    forRowIndexes: IndexSet(integersIn: replaced),
                    columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns)
                )
                tableView.enumerateAvailableRowViews { rowView, row in
                    if replaced.contains(row) { self.tint(rowView, at: row) }
                }
            }
            displayedRevision = log.listRevision
            displayedRows = rows
            if needsReload { reduceSelection(in: tableView) }
            showSelection(in: tableView)
            showMarks(in: tableView)
            showRevealedLine(in: tableView)
            if isFollowing, log.selection == nil, rows > 0, startsFollowing || !isCurrent {
                tableView.scrollRowToVisible(rows - 1)
            }
        }

        private func showMarks(in tableView: NSTableView) {
            guard log.marks != displayedMarks else { return }
            let changed = log.marks.symmetricDifference(displayedMarks).compactMap(log.visibleRow(of:))
            displayedMarks = log.marks
            let column = tableView.column(withIdentifier: Column.line.identifier)
            guard column >= 0 else { return }
            tableView.reloadData(forRowIndexes: IndexSet(changed), columnIndexes: [column])
        }

        private func showRevealedLine(in tableView: NSTableView) {
            guard log.revealRequest != displayedRevealRequest else { return }
            displayedRevealRequest = log.revealRequest
            guard let row = log.selection.flatMap(log.visibleRow(of:)) else { return }
            let height = tableView.enclosingScrollView?.contentView.bounds.height ?? 0
            let area = tableView.rect(ofRow: row)
            tableView.scrollToVisible(area.insetBy(dx: 0, dy: -max(height - area.height, 0) / 2))
        }

        func keepPlace(of scrollView: NSScrollView) {
            log.scrollPlace = ScrollPlace(
                origin: scrollView.contentView.bounds.origin,
                textSize: textSize,
                revision: displayedRevision,
                selection: log.selection
            )
        }

        private func show(_ column: Column, _ isShown: Bool, after previous: Column, in tableView: NSTableView) -> Bool {
            let shownColumn = tableView.tableColumn(withIdentifier: column.identifier)
            guard isShown != (shownColumn != nil) else { return false }
            if let shownColumn {
                tableView.removeTableColumn(shownColumn)
            } else {
                let tableColumn = column.makeTableColumn()
                tableColumn.width *= textScale
                tableView.addTableColumn(tableColumn)
                let position = tableView.column(withIdentifier: previous.identifier)
                tableView.moveColumn(tableView.numberOfColumns - 1, toColumn: position + 1)
            }
            return true
        }

        private func showColumns(_ columns: [LogField], in tableView: NSTableView) -> Bool {
            let identified = columns.map { field in
                (NSUserInterfaceItemIdentifier("field:" + field.path.joined(separator: "\u{1F}")), field)
            }
            let wanted = Dictionary(identified) { first, _ in first }
            guard wanted != fields else { return false }
            for identifier in fields.keys where wanted[identifier] == nil {
                guard let tableColumn = tableView.tableColumn(withIdentifier: identifier) else { continue }
                tableView.removeTableColumn(tableColumn)
            }
            for (identifier, field) in identified where fields[identifier] == nil {
                let tableColumn = NSTableColumn(identifier: identifier)
                tableColumn.title = field.name
                tableColumn.width = Self.fieldWidth * textScale
                tableColumn.minWidth = 40
                tableView.addTableColumn(tableColumn)
                let message = tableView.column(withIdentifier: Column.message.identifier)
                tableView.moveColumn(tableView.numberOfColumns - 1, toColumn: message)
            }
            fields = wanted
            return true
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            log.visibleEntries.count
        }

        func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
            tint(rowView, at: row)
        }

        private func tint(_ rowView: NSTableRowView, at row: Int) {
            let entry = entry(at: row).flatMap { log.isNearbyLine($0.id) ? nil : $0 }
            let color = entry?.level?.rowColor ?? .controlBackgroundColor
            if rowView.backgroundColor != color { rowView.backgroundColor = color }
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let identifier = tableColumn?.identifier, let entry = entry(at: row) else { return nil }
            let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
                ?? NSTableCellView.label(identifier: identifier)
            if let column = Column(rawValue: identifier.rawValue) {
                cell.textField?.attributedStringValue = text(for: column, of: entry, at: row)
            } else {
                cell.textField?.attributedStringValue = highlighted(fields[identifier]?.text(in: entry) ?? "", in: entry)
            }
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let tableView else { return }
            log.selection = entry(at: tableView.selectedRow)?.id
            let rows = tableView.selectedRowIndexes
            log.selectionSpan = SelectionSpan(
                lines: rows.count,
                first: rows.first.flatMap(entry(at:)),
                last: rows.reversed().lazy.compactMap(entry(at:)).first { $0.timestamp != nil },
                revision: log.listRevision
            )
        }

        func copySelectedLines() {
            guard let tableView else { return }
            copyLines(tableView.selectedRowIndexes)
        }

        private func copyLines(_ rows: IndexSet) {
            let export = LogExport(entries: rows.compactMap(entry(at:)).flatMap { [$0] + log.traceLines(foldedInto: $0) })
            copyTask?.cancel()
            guard rows.count > Self.immediateCopyLimit else {
                if !rows.isEmpty { Clipboard.copy(export.text) }
                return
            }
            copyTask = Task {
                let text = await Task.detached { export.text }.value
                if !Task.isCancelled { Clipboard.copy(text) }
            }
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let tableView, let entry = entry(at: tableView.clickedRow) else { return }
            let selectedRows = tableView.selectedRowIndexes
            let rows = selectedRows.contains(tableView.clickedRow) ? selectedRows : [tableView.clickedRow]
            addItem(rows.count == 1 ? localized("Copy Line") : localized("Copy \(rows.count) Lines"), #selector(copyLines(from:)), rows, to: menu)
            if openText != nil, rows.count == 2, rows.allSatisfy({ self.entry(at: $0)?.record.value?.isObject == true }) {
                addItem(localized("Compare 2 Lines"), #selector(compareLines), rows, to: menu)
            }
            addItem(log.marks.contains(entry.id) ? localized("Unmark Line") : localized("Mark Line"), #selector(toggleMark), entry.id, to: menu)
            if log.linePattern(of: entry.id) != nil {
                addItem(localized("Hide Lines Like This"), #selector(hideLines), entry.id, to: menu)
            }
            if log.sourceNames.count > 1, let name = log.sourceName(of: entry) {
                addItem(localized("Show Only \(name)"), #selector(showOnlyFile), entry.source, to: menu)
                addItem(localized("Hide \(name)"), #selector(hideFile), entry.source, to: menu)
            }
            for identifier in log.identifiers(of: entry.id) {
                let title = localized("Show Lines With \(String(identifier.value.prefix(40)))")
                addItem(title, #selector(showLinesWithIdentifier), FollowRequest(id: entry.id, identifier: identifier.value), to: menu)
            }
            if log.isFiltering { addItem(localized("Show in Full Log"), #selector(showInFullLog), entry.id, to: menu) }
            guard entry.time != nil else { return }
            menu.addItem(.separator())
            addItem(localized("Show From This Time"), #selector(startTimeRange), entry.id, to: menu)
            addItem(localized("Show Until This Time"), #selector(endTimeRange), entry.id, to: menu)
        }

        private func addItem(_ title: String, _ action: Selector, _ content: Any, to menu: NSMenu) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = content
        }

        @objc private func copyLines(from item: NSMenuItem) {
            guard let rows = item.representedObject as? IndexSet else { return }
            copyLines(rows)
        }

        @objc private func compareLines(_ item: NSMenuItem) {
            guard let rows = item.representedObject as? IndexSet else { return }
            let lines = rows.compactMap(entry(at:))
            guard lines.count == 2, let first = lines[0].record.jsonText, let second = lines[1].record.jsonText else { return }
            openText?.compare(first, second, localized("line \(lines[1].id)"))
        }

        @objc private func showLinesWithIdentifier(_ item: NSMenuItem) {
            guard let request = item.representedObject as? FollowRequest else { return }
            Task { await log.showLines(with: request.identifier, from: request.id) }
        }

        @objc private func showInFullLog(_ item: NSMenuItem) {
            guard let id = item.representedObject as? LogEntry.ID else { return }
            Task { await log.showInFullLog(id) }
        }

        @objc private func toggleMark(_ item: NSMenuItem) {
            guard let id = item.representedObject as? LogEntry.ID else { return }
            log.toggleMark(of: id)
        }

        @objc private func hideLines(_ item: NSMenuItem) {
            guard let id = item.representedObject as? LogEntry.ID, let pattern = log.linePattern(of: id) else { return }
            log.hide(pattern)
        }

        @objc private func showOnlyFile(_ item: NSMenuItem) {
            guard let source = item.representedObject as? Int else { return }
            log.showOnly(source: source)
        }

        @objc private func hideFile(_ item: NSMenuItem) {
            guard let source = item.representedObject as? Int else { return }
            log.hiddenSources.insert(source)
        }

        @objc private func startTimeRange(_ item: NSMenuItem) {
            limitTime(.start, item)
        }

        @objc private func endTimeRange(_ item: NSMenuItem) {
            limitTime(.end, item)
        }

        private func limitTime(_ side: LogTimeRange.Side, _ item: NSMenuItem) {
            guard let id = item.representedObject as? LogEntry.ID else { return }
            log.limitTime(side, to: id)
        }

        private func entry(at row: Int) -> LogEntry? {
            log.visibleEntries.indices.contains(row) ? log.visibleEntries[row] : nil
        }

        private func reduceSelection(in tableView: NSTableView) {
            guard tableView.numberOfSelectedRows > 1 else { return }
            let row = log.selection.flatMap(log.visibleRow(of:))
            tableView.selectRowIndexes(row.map { IndexSet(integer: $0) } ?? [], byExtendingSelection: false)
        }

        private func showSelection(in tableView: NSTableView) {
            let row = log.selection.flatMap(log.visibleRow(of:))
            guard (row ?? -1) != tableView.selectedRow else { return }
            if let row {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            } else {
                tableView.deselectAll(nil)
            }
        }

        private func text(for column: Column, of entry: LogEntry, at row: Int) -> NSAttributedString {
            switch column {
            case .line:
                let isMarked = log.marks.contains(entry.id)
                return styled(
                    isMarked ? "★ \(entry.id)" : "\(entry.id)",
                    .monospacedDigitSystemFont(ofSize: textSize, weight: isMarked ? .semibold : .regular),
                    isMarked ? .systemOrange : .secondaryLabelColor
                )
            case .file:
                guard let name = log.sourceName(of: entry) else { return styled("", .systemFont(ofSize: textSize), .secondaryLabelColor) }
                let text = NSMutableAttributedString(
                    attributedString: styled("● ", .systemFont(ofSize: textSize), LogModel.color(ofSource: entry.source))
                )
                text.append(styled(name, .systemFont(ofSize: textSize), .secondaryLabelColor))
                return text
            case .level:
                return styled(
                    entry.isContinuation ? "" : entry.level?.rawValue.uppercased() ?? "",
                    .systemFont(ofSize: textSize - 2, weight: .semibold),
                    log.isNearbyLine(entry.id) ? .tertiaryLabelColor : entry.level?.nsColor ?? .secondaryLabelColor
                )
            case .time:
                return styled(log.timeText(of: entry), .systemFont(ofSize: textSize), .secondaryLabelColor)
            case .gap:
                let gap = self.entry(at: row - 1).flatMap { LogGap(from: $0, to: entry) }
                return styled(
                    gap?.description ?? "",
                    .monospacedDigitSystemFont(ofSize: textSize, weight: .regular),
                    (gap?.seconds ?? 0) >= Self.longGapSeconds ? .systemOrange : .secondaryLabelColor
                )
            case .message:
                let message = highlighted(entry.message, in: entry)
                let count = log.traceLines(foldedInto: entry).count
                guard count > 0 else { return message }
                let text = NSMutableAttributedString(attributedString: styled(
                    "+\(count)  ", .monospacedDigitSystemFont(ofSize: textSize - 2, weight: .semibold), .secondaryLabelColor
                ))
                text.append(message)
                return text
            }
        }

        private func highlighted(_ text: String, in entry: LogEntry) -> NSAttributedString {
            let color = log.isNearbyLine(entry.id) ? NSColor.secondaryLabelColor : .labelColor
            let font = NSFont.monospacedSystemFont(ofSize: textSize, weight: .regular)
            let shown = String(text.prefix(Self.maximumMessageLength))
            return highlights.apply(to: HighlightedText.attributed(keyword.segments(of: shown), font: font, color: color))
        }

        private func styled(_ text: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        }
    }
}

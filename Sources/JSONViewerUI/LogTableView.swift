import AppKit
import JSONViewerCore
import SwiftUI

struct LogTableView: NSViewRepresentable {
    let log: LogModel
    let revision: Int
    let selection: LogEntry.ID?
    let keyword: String
    let isFollowing: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(log: log)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = CopyingTableView()
        tableView.style = .fullWidth
        tableView.rowHeight = 20
        tableView.allowsMultipleSelection = false
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for column in Column.allCases {
            let tableColumn = NSTableColumn(identifier: column.identifier)
            tableColumn.title = column.rawValue
            tableColumn.width = column.width
            tableColumn.minWidth = 40
            tableView.addTableColumn(tableColumn)
        }
        let menu = NSMenu()
        menu.delegate = context.coordinator
        tableView.menu = menu
        tableView.onCopy = { [weak coordinator = context.coordinator] in coordinator?.copySelectedLine() }
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        context.coordinator.tableView = tableView
        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.display(log, keyword: keyword, isFollowing: isFollowing)
    }

    enum Column: String, CaseIterable {
        case line = "Line"
        case level = "Level"
        case time = "Time"
        case message = "Message"

        var identifier: NSUserInterfaceItemIdentifier {
            NSUserInterfaceItemIdentifier(rawValue)
        }

        var width: CGFloat {
            switch self {
            case .line:
                return 60
            case .level:
                return 76
            case .time:
                return 180
            case .message:
                return 480
            }
        }
    }

    final class CopyingTableView: NSTableView {
        var onCopy: () -> Void = {}

        @objc func copy(_ sender: Any?) {
            onCopy()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        static let maximumMessageLength = 500

        weak var tableView: NSTableView?
        private var log: LogModel
        private var keyword = ""
        private var isFollowing = false
        private var displayedRevision = -1
        private var displayedRows = 0
        private var isUpdating = false

        init(log: LogModel) {
            self.log = log
        }

        func display(_ log: LogModel, keyword: String, isFollowing: Bool) {
            guard let tableView else { return }
            let startsFollowing = isFollowing && !self.isFollowing
            let isNextRevision = log === self.log && log.listRevision == displayedRevision + 1
            let isCurrent = log === self.log && log.listRevision == displayedRevision
            let needsReload = keyword != self.keyword || !(isCurrent || (isNextRevision && log.changedRow != nil))
            self.log = log
            self.keyword = keyword
            self.isFollowing = isFollowing
            isUpdating = true
            defer { isUpdating = false }
            let rows = log.visibleEntries.count
            if needsReload {
                tableView.reloadData()
            } else if !isCurrent, let changedRow = log.changedRow {
                let replaced = changedRow..<max(changedRow, min(displayedRows, rows))
                tableView.noteNumberOfRowsChanged()
                tableView.reloadData(
                    forRowIndexes: IndexSet(integersIn: replaced),
                    columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns)
                )
            }
            displayedRevision = log.listRevision
            displayedRows = rows
            showSelection(in: tableView)
            if isFollowing, log.selection == nil, rows > 0, startsFollowing || !isCurrent {
                tableView.scrollRowToVisible(rows - 1)
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            log.visibleEntries.count
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn,
                  let column = Column(rawValue: tableColumn.identifier.rawValue),
                  let entry = entry(at: row) else { return nil }
            let cell = tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTableCellView
                ?? NSTableCellView.label(identifier: column.identifier)
            cell.textField?.attributedStringValue = text(for: column, of: entry)
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let tableView else { return }
            log.selection = entry(at: tableView.selectedRow)?.id
        }

        func copySelectedLine() {
            guard let tableView, let entry = entry(at: tableView.selectedRow) else { return }
            Clipboard.copy(entry.record.rawText)
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let tableView, let entry = entry(at: tableView.clickedRow) else { return }
            addItem("Copy Line", #selector(copyLine), entry.record.rawText, to: menu)
            guard entry.time != nil else { return }
            menu.addItem(.separator())
            addItem("Show From This Time", #selector(startTimeRange), entry.id, to: menu)
            addItem("Show Until This Time", #selector(endTimeRange), entry.id, to: menu)
        }

        private func addItem(_ title: String, _ action: Selector, _ content: Any, to menu: NSMenu) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = content
        }

        @objc private func copyLine(_ item: NSMenuItem) {
            guard let text = item.representedObject as? String else { return }
            Clipboard.copy(text)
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

        private func showSelection(in tableView: NSTableView) {
            let row = log.selection.flatMap(log.visibleRow(of:))
            guard (row ?? -1) != tableView.selectedRow else { return }
            if let row {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            } else {
                tableView.deselectAll(nil)
            }
        }

        private func text(for column: Column, of entry: LogEntry) -> NSAttributedString {
            switch column {
            case .line:
                return styled("\(entry.id)", .monospacedDigitSystemFont(ofSize: 12, weight: .regular), .secondaryLabelColor)
            case .level:
                return styled(
                    entry.isContinuation ? "" : entry.level?.rawValue.uppercased() ?? "",
                    .systemFont(ofSize: 10, weight: .semibold),
                    entry.level?.nsColor ?? .secondaryLabelColor
                )
            case .time:
                return styled(entry.timestamp ?? "", .systemFont(ofSize: 12), .secondaryLabelColor)
            case .message:
                return message(of: entry)
            }
        }

        private func message(of entry: LogEntry) -> NSAttributedString {
            let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            let shown = String(entry.message.prefix(Self.maximumMessageLength))
            return HighlightedText.attributed(shown, matching: keyword, font: font, color: .labelColor)
        }

        private func styled(_ text: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        }
    }
}

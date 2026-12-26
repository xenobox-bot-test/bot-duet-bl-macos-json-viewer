import AppKit
import JSONViewerCore
import SwiftUI

struct LogGroupTableView: NSViewRepresentable {
    let log: LogModel
    let revision: Int
    let showsLocalTimes: Bool

    enum Column: String, CaseIterable {
        case count = "Count"
        case level = "Level"
        case first = "First"
        case last = "Last"
        case message = "Message"

        var identifier: NSUserInterfaceItemIdentifier {
            NSUserInterfaceItemIdentifier(rawValue)
        }

        var width: CGFloat {
            switch self {
            case .count, .level:
                return 70
            case .first, .last:
                return 150
            case .message:
                return 440
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(log: log)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = NSTableView()
        tableView.style = .fullWidth
        tableView.allowsMultipleSelection = false
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for column in Column.allCases {
            let tableColumn = NSTableColumn(identifier: column.identifier)
            tableColumn.title = localized(String.LocalizationValue(column.rawValue))
            tableColumn.width = column.width
            tableColumn.minWidth = 40
            tableView.addTableColumn(tableColumn)
        }
        let menu = NSMenu()
        menu.delegate = context.coordinator
        tableView.menu = menu
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.openClickedGroup)
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        tableView.toolTip = localized("Double-click a group to see its lines")
        context.coordinator.tableView = tableView
        context.coordinator.prepare(tableView, textSize: context.environment.textSize)
        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.resizeText(to: context.environment.textSize)
        context.coordinator.display(log)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, TextSizedTable {
        weak var tableView: NSTableView?
        var textSize = TextSize.standard
        private var log: LogModel
        private var displayedRevision = -1
        private var displayedLocalTimes = false
        private var selectedID: LogGroup.ID?
        private var isUpdating = false

        init(log: LogModel) {
            self.log = log
        }

        func display(_ log: LogModel) {
            guard let tableView else { return }
            guard log !== self.log || log.groupsRevision != displayedRevision
                || log.showsLocalTimes != displayedLocalTimes else { return }
            displayedLocalTimes = log.showsLocalTimes
            if log !== self.log { selectedID = nil }
            self.log = log
            displayedRevision = log.groupsRevision
            isUpdating = true
            defer { isUpdating = false }
            tableView.reloadData()
            if let selectedID, let row = log.groups.firstIndex(where: { $0.id == selectedID }) {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            } else {
                tableView.deselectAll(nil)
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            log.groups.count
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn,
                  let column = Column(rawValue: tableColumn.identifier.rawValue),
                  let group = group(at: row) else { return nil }
            let cell = tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTableCellView
                ?? NSTableCellView.label(identifier: column.identifier)
            let field = cell.textField
            field?.font = font(for: column)
            field?.textColor = color(for: column, of: group)
            field?.stringValue = text(for: column, of: group)
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let tableView else { return }
            let group = group(at: tableView.selectedRow)
            selectedID = group?.id
            log.selection = group?.lines.last
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let tableView, let group = group(at: tableView.clickedRow) else { return }
            addItem(localized("Show These Lines"), #selector(openGroup), group, to: menu)
            addItem(localized("Hide These Lines"), #selector(hideGroup), group, to: menu)
            addItem(localized("Copy Message"), #selector(copyMessage), group, to: menu)
        }

        private func addItem(_ title: String, _ action: Selector, _ group: LogGroup, to menu: NSMenu) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = group
        }

        @objc func openClickedGroup() {
            guard let tableView, let group = group(at: tableView.clickedRow) else { return }
            log.showLines(of: group)
        }

        @objc private func openGroup(_ item: NSMenuItem) {
            guard let group = item.representedObject as? LogGroup else { return }
            log.showLines(of: group)
        }

        @objc private func hideGroup(_ item: NSMenuItem) {
            guard let group = item.representedObject as? LogGroup else { return }
            log.hide(group.pattern)
        }

        @objc private func copyMessage(_ item: NSMenuItem) {
            guard let group = item.representedObject as? LogGroup else { return }
            Clipboard.copy(group.pattern.text)
        }

        private func group(at row: Int) -> LogGroup? {
            log.groups.indices.contains(row) ? log.groups[row] : nil
        }

        private func text(for column: Column, of group: LogGroup) -> String {
            switch column {
            case .count:
                return "\(group.lines.count)"
            case .level:
                return group.pattern.level?.rawValue.uppercased() ?? ""
            case .first:
                return timestamp(of: group.lines.first)
            case .last:
                return timestamp(of: group.lines.last)
            case .message:
                return group.pattern.text
            }
        }

        private func timestamp(of line: LogEntry.ID?) -> String {
            line.flatMap(log.visibleRow(of:)).map { log.timeText(of: log.visibleEntries[$0]) } ?? ""
        }

        private func font(for column: Column) -> NSFont {
            switch column {
            case .count:
                return .monospacedDigitSystemFont(ofSize: textSize, weight: .semibold)
            case .level:
                return .systemFont(ofSize: textSize - 2, weight: .semibold)
            case .first, .last:
                return .systemFont(ofSize: textSize)
            case .message:
                return .monospacedSystemFont(ofSize: textSize, weight: .regular)
            }
        }

        private func color(for column: Column, of group: LogGroup) -> NSColor {
            switch column {
            case .count, .message:
                return .labelColor
            case .level:
                return group.pattern.level?.nsColor ?? .secondaryLabelColor
            case .first, .last:
                return .secondaryLabelColor
            }
        }
    }
}

import AppKit
import JSONViewerCore
import SwiftUI

struct DiffView: View {
    @Bindable var comparison: Comparison
    let matchByID: (Bool) -> Void
    let patchText: (() async -> String?)?
    let onShowInTree: ((JSONLocation) -> Void)?
    let onUse: (([JSONChange]) -> Void)?
    @FocusState private var isFilterFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Compared with \(comparison.title)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                TextField("Filter changes", text: $comparison.filterText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 90, maxWidth: 200)
                    .focused($isFilterFocused)
                    .background {
                        Button("Find") { isFilterFocused = true }
                            .keyboardShortcut("f", modifiers: .command)
                            .opacity(0)
                            .accessibilityHidden(true)
                    }
                InvalidExpressionIcon(query: comparison.filterText)
                Toggle("Match Items by ID", isOn: Binding(get: { comparison.matchesByID }, set: matchByID))
                    .toggleStyle(.checkbox)
                    .help("Compare list items that have the same id, key or name, whatever their order")
                counts(revision: comparison.listRevision)
                Menu("Copy or Use Changes", systemImage: "doc.on.doc") {
                    Button("Copy as Text") {
                        Task { Clipboard.copy(await comparison.changesText()) }
                    }
                    Button("Copy as Markdown") {
                        Task { Clipboard.copy(await comparison.changesMarkdown()) }
                    }
                    if let patchText {
                        Button("Copy as JSON Patch") {
                            Task { if let text = await patchText() { Clipboard.copy(text) } }
                        }
                    }
                    if let onUse {
                        Divider()
                        Button("Use All Shown Changes") {
                            Task {
                                await comparison.waitForFilter()
                                onUse(comparison.visibleChanges)
                            }
                        }
                        .disabled(comparison.visibleChanges.isEmpty)
                    }
                }
                .labelStyle(.iconOnly)
                .fixedSize()
                .help("Copy the changes shown as text, copy all of them as a JSON Patch, or bring the changes shown into this document")
                .disabled(comparison.diff.changes.isEmpty)
            }
            .controlSize(.small)
            .padding(8)
            if !comparison.ignoredKeys.isEmpty { IgnoredKeysBar(comparison: comparison) }
            Divider()
            if comparison.diff.changes.isEmpty {
                ContentUnavailableView("No differences", systemImage: "equal.circle")
            } else {
                DiffTableView(
                    comparison: comparison,
                    revision: comparison.listRevision,
                    onShowInTree: onShowInTree,
                    onUse: onUse
                )
            }
        }
    }

    private func counts(revision: Int) -> some View {
        ForEach(JSONChange.Kind.allCases, id: \.self) { kind in
            Toggle(isOn: Binding(
                get: { !comparison.hiddenKinds.contains(kind) },
                set: { comparison.setHidden(!$0, kind) }
            )) {
                Text("\(kind.title) \(comparison.diff.count(of: kind))")
            }
            .toggleStyle(.button)
            .tint(Color(nsColor: kind.color))
        }
    }
}

struct DiffTableView: NSViewRepresentable {
    let comparison: Comparison
    let revision: Int
    let onShowInTree: ((JSONLocation) -> Void)?
    let onUse: (([JSONChange]) -> Void)?

    enum Column: String, CaseIterable {
        case change = "Change"
        case path = "Path"
        case before = "Before"
        case after = "After"

        var identifier: NSUserInterfaceItemIdentifier {
            NSUserInterfaceItemIdentifier(rawValue)
        }

        var width: CGFloat {
            self == .change ? 96 : 220
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(comparison: comparison)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = NSTableView()
        tableView.style = .fullWidth
        tableView.allowsMultipleSelection = false
        tableView.usesAlternatingRowBackgroundColors = true
        for column in Column.allCases {
            let tableColumn = NSTableColumn(identifier: column.identifier)
            tableColumn.title = localized(String.LocalizationValue(column.rawValue))
            tableColumn.width = column.width
            tableColumn.minWidth = 60
            tableView.addTableColumn(tableColumn)
        }
        let menu = NSMenu()
        menu.delegate = context.coordinator
        tableView.menu = menu
        tableView.dataSource = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.showClickedChangeInTree)
        tableView.delegate = context.coordinator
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
        context.coordinator.onShowInTree = onShowInTree
        context.coordinator.onUse = onUse
        context.coordinator.resizeText(to: context.environment.textSize)
        context.coordinator.display(comparison)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, TextSizedTable {
        weak var tableView: NSTableView?
        var textSize = TextSize.standard
        var onShowInTree: ((JSONLocation) -> Void)?
        var onUse: (([JSONChange]) -> Void)?
        private var comparison: Comparison
        private var displayedRevision = -1
        private var selectedID: JSONChange.ID?
        private var isUpdating = false

        init(comparison: Comparison) {
            self.comparison = comparison
        }

        func display(_ comparison: Comparison) {
            guard let tableView else { return }
            guard comparison !== self.comparison || comparison.listRevision != displayedRevision else { return }
            let isNewComparison = comparison !== self.comparison
            self.comparison = comparison
            displayedRevision = comparison.listRevision
            if isNewComparison { selectedID = nil }
            isUpdating = true
            defer { isUpdating = false }
            tableView.reloadData()
            if let selectedID, let row = comparison.visibleChanges.firstIndex(where: { $0.id == selectedID }) {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            } else {
                tableView.deselectAll(nil)
            }
            if isNewComparison { tableView.scrollRowToVisible(0) }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let tableView else { return }
            selectedID = change(at: tableView.selectedRow)?.id
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            comparison.visibleChanges.count
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn,
                  let column = Column(rawValue: tableColumn.identifier.rawValue),
                  let change = change(at: row) else { return nil }
            let cell = tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTableCellView
                ?? NSTableCellView.label(identifier: column.identifier)
            let field = cell.textField
            field?.lineBreakMode = column == .path ? .byTruncatingMiddle : .byTruncatingTail
            field?.font = .monospacedSystemFont(ofSize: textSize, weight: .regular)
            field?.textColor = column == .change ? change.kind.color : .labelColor
            let plainText = text(for: column, of: change)
            if let side = changedSide(for: column, of: change) {
                field?.attributedStringValue = highlighted(side)
            } else {
                field?.stringValue = plainText
            }
            cell.toolTip = column == .change ? nil : plainText
            return cell
        }

        private func changedSide(for column: Column, of change: JSONChange) -> TextDifference.Side? {
            switch column {
            case .change, .path:
                return nil
            case .before:
                return change.textDifference?.before
            case .after:
                return change.textDifference?.after
            }
        }

        private func highlighted(_ side: TextDifference.Side) -> NSAttributedString {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let text = NSMutableAttributedString(string: side.text, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: textSize, weight: .regular),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: style
            ])
            let color = JSONChange.Kind.changed.color.withAlphaComponent(0.35)
            text.addAttribute(.backgroundColor, value: color, range: NSRange(side.changed))
            return text
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let tableView, let change = change(at: tableView.clickedRow) else { return }
            addCopyItem(localized("Copy Path"), change.location.description, to: menu)
            if let value = change.left { addCopyItem(localized("Copy Before"), value, to: menu) }
            if let value = change.right { addCopyItem(localized("Copy After"), value, to: menu) }
            if onUse != nil {
                menu.addItem(.separator())
                let item = menu.addItem(withTitle: localized("Use This Change"), action: #selector(useChange), keyEquivalent: "")
                item.target = self
                item.representedObject = change
            }
            if let key = change.key {
                menu.addItem(.separator())
                let title = localized("Ignore the Key \(String(key.prefix(40))) Everywhere")
                let item = menu.addItem(withTitle: title, action: #selector(ignoreKey), keyEquivalent: "")
                item.target = self
                item.representedObject = key
            }
            guard onShowInTree != nil, let location = change.leftLocation else { return }
            menu.addItem(.separator())
            let item = menu.addItem(withTitle: localized("Show in Tree"), action: #selector(showInTree), keyEquivalent: "")
            item.target = self
            item.representedObject = location
        }

        @objc func showClickedChangeInTree() {
            guard let tableView, let location = change(at: tableView.clickedRow)?.leftLocation else { return }
            onShowInTree?(location)
        }

        @objc private func ignoreKey(_ item: NSMenuItem) {
            guard let key = item.representedObject as? String, !comparison.ignoredKeys.contains(key) else { return }
            comparison.ignoredKeys.append(key)
        }

        @objc private func useChange(_ item: NSMenuItem) {
            guard let change = item.representedObject as? JSONChange else { return }
            onUse?([change])
        }

        @objc private func showInTree(_ item: NSMenuItem) {
            guard let location = item.representedObject as? JSONLocation else { return }
            onShowInTree?(location)
        }

        private func addCopyItem(_ title: String, _ content: Any, to menu: NSMenu) {
            let item = menu.addItem(withTitle: title, action: #selector(copyContent), keyEquivalent: "")
            item.target = self
            item.representedObject = content
        }

        @objc private func copyContent(_ item: NSMenuItem) {
            if let text = item.representedObject as? String {
                Clipboard.copy(text)
            } else if let value = item.representedObject as? JSONValue {
                Clipboard.copy(value.scalarText ?? JSONFormatter().string(from: value))
            }
        }

        private func change(at row: Int) -> JSONChange? {
            comparison.visibleChanges.indices.contains(row) ? comparison.visibleChanges[row] : nil
        }

        private func text(for column: Column, of change: JSONChange) -> String {
            switch column {
            case .change:
                return "\(change.kind.symbol) \(change.kind.title)"
            case .path:
                return change.location.description
            case .before:
                return change.left?.previewText ?? ""
            case .after:
                return change.right?.previewText ?? ""
            }
        }
    }
}

extension JSONChange.Kind {
    var title: String {
        localized(String.LocalizationValue(rawValue.capitalized))
    }

    var color: NSColor {
        switch self {
        case .added:
            return .systemGreen
        case .removed:
            return .systemRed
        case .changed:
            return .systemOrange
        }
    }

    var symbol: String {
        switch self {
        case .added:
            return "+"
        case .removed:
            return "−"
        case .changed:
            return "±"
        }
    }
}

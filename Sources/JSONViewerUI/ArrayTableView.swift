import AppKit
import JSONViewerCore
import SwiftUI

struct ArrayTablePane: View {
    @Bindable var model: TableModel
    let onShowInTree: (TreePath) -> Void
    var onEdit: ((TreePath) -> Void)?
    let onExport: () -> Void
    @FocusState private var isFilterFocused: Bool

    var body: some View {
        if model.table != nil {
            VStack(spacing: 0) {
                bar
                if !model.conditions.isEmpty { TableConditionsBar(model: model) }
                Divider()
                ArrayTableView(
                    model: model,
                    revision: model.revision,
                    hiddenColumns: model.hiddenColumns,
                    onShowInTree: onShowInTree,
                    onEdit: onEdit
                )
                if let column = model.sorting?.column, let summary = model.columnSummary {
                    Divider()
                    Text("\(column.name): \(summary.text)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                }
            }
        } else if model.isLoading {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView(
                "No table in this document",
                systemImage: "tablecells",
                description: Text("Lists of objects are shown here as rows and columns")
            )
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            if model.sources.count > 1 {
                Picker("List", selection: Binding(get: { model.source?.id ?? [] }, set: { model.select($0) })) {
                    ForEach(model.sources) { source in
                        Text("\(source.location.description) (\(source.count))").tag(source.id)
                    }
                }
                .fixedSize()
            }
            Text(model.summary)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            TextField("Filter rows", text: $model.filterText)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 100, maxWidth: 240)
                .focused($isFilterFocused)
                .background {
                    Button("Find") { isFilterFocused = true }
                        .keyboardShortcut("f", modifiers: .command)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            InvalidExpressionIcon(query: model.filterText)
            ColumnValuesButton(model: model)
            columnMenu
            Menu("Copy Rows", systemImage: "doc.on.doc") {
                ForEach(JSONTable.TextFormat.allCases) { format in
                    Button("Copy as \(format.rawValue)") {
                        Task { Clipboard.copy(await model.text(as: format)) }
                    }
                }
            }
            .fixedSize()
            .disabled(model.isEmpty)
            .help("Copy the rows shown")
            Button("Export as CSV…", systemImage: "square.and.arrow.up", action: onExport)
                .labelStyle(.iconOnly)
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model.isEmpty)
                .help("Save the rows shown to a CSV file")
        }
        .controlSize(.small)
        .padding(8)
    }

    private var columnMenu: some View {
        Menu("Columns", systemImage: "tablecells") {
            ForEach(model.table?.columns ?? []) { column in
                Toggle(column.name, isOn: Binding(
                    get: { !model.hiddenColumns.contains(column) },
                    set: { model.setColumn(column, isShown: $0) }
                ))
            }
            Divider()
            Button("Show All", action: model.showAllColumns)
                .disabled(model.hiddenColumns.isEmpty)
        }
        .fixedSize()
        .help("Choose the columns to show and copy")
    }
}

struct ArrayTableView: NSViewRepresentable {
    let model: TableModel
    let revision: Int
    let hiddenColumns: Set<JSONTable.Column>
    let onShowInTree: (TreePath) -> Void
    let onEdit: ((TreePath) -> Void)?

    static let indexIdentifier = NSUserInterfaceItemIdentifier("index")

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = LogTableView.CopyingTableView()
        tableView.style = .fullWidth
        tableView.allowsMultipleSelection = true
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        let menu = NSMenu()
        menu.delegate = context.coordinator
        tableView.menu = menu
        tableView.toolTip = localized("Double-click a row to see it in the tree")
        tableView.onCopy = { [weak coordinator = context.coordinator] in coordinator?.copySelectedRows() }
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.showClickedRowInTree)
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        context.coordinator.tableView = tableView
        context.coordinator.prepare(tableView, textSize: context.environment.textSize)
        let scrollView = PlaceKeepingScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        context.coordinator.keepPlace(of: scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.onShowInTree = onShowInTree
        context.coordinator.onEdit = onEdit
        context.coordinator.resizeText(to: context.environment.textSize)
        context.coordinator.display(model)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, TextSizedTable {
        private static let measuredRows = 50
        private static let widths: ClosedRange<CGFloat> = 60...320
        private static let characterWidth: CGFloat = 7.5
        private static let maximumLength = 300

        var onShowInTree: (TreePath) -> Void = { _ in }
        var onEdit: ((TreePath) -> Void)?
        weak var tableView: NSTableView?
        var textSize = TextSize.standard
        private var model: TableModel
        private var displayedRevision = -1
        private var columns: [NSUserInterfaceItemIdentifier: JSONTable.Column] = [:]
        private var displayedColumns: [JSONTable.Column]?
        private var isUpdating = false
        private(set) var copyTask: Task<Void, Never>?

        init(model: TableModel) {
            self.model = model
        }

        func display(_ model: TableModel) {
            guard let tableView, let table = model.table else { return }
            defer { hideColumns(model.hiddenColumns, in: tableView) }
            guard model !== self.model || model.revision != displayedRevision else { return }
            let staysInPlace = model !== self.model && model.scrollOrigin != nil
            self.model = model
            displayedRevision = model.revision
            isUpdating = true
            defer { isUpdating = false }
            if table.columns != displayedColumns { showColumns(of: table, in: tableView) }
            showSorting(in: tableView)
            tableView.deselectAll(nil)
            tableView.reloadData()
            if !staysInPlace { tableView.scrollRowToVisible(0) }
        }

        func keepPlace(of scrollView: PlaceKeepingScrollView) {
            if let origin = model.scrollOrigin {
                let place = ScrollPlace(origin: origin, textSize: textSize, revision: 0, selection: nil)
                scrollView.restore(place, textSize: textSize)
            }
            scrollView.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(scrolled),
                name: NSView.boundsDidChangeNotification,
                object: scrollView.contentView
            )
        }

        @objc private func scrolled(_ notification: Notification) {
            guard let clipView = notification.object as? NSClipView else { return }
            model.scrollOrigin = clipView.bounds.origin
        }

        private func hideColumns(_ hidden: Set<JSONTable.Column>, in tableView: NSTableView) {
            for tableColumn in tableView.tableColumns {
                let isHidden = columns[tableColumn.identifier].map { hidden.contains($0) } ?? false
                if tableColumn.isHidden != isHidden { tableColumn.isHidden = isHidden }
            }
        }

        private func showSorting(in tableView: NSTableView) {
            guard let sorting = model.sorting else {
                tableView.sortDescriptors = []
                return
            }
            guard let key = columns.first(where: { $0.value == sorting.column })?.key.rawValue,
                  tableView.sortDescriptors.first?.key != key else { return }
            tableView.sortDescriptors = [NSSortDescriptor(key: key, ascending: sorting.ascending)]
        }

        private func showColumns(of table: JSONTable, in tableView: NSTableView) {
            for column in tableView.tableColumns { tableView.removeTableColumn(column) }
            displayedColumns = table.columns
            columns = [:]
            let index = NSTableColumn(identifier: ArrayTableView.indexIdentifier)
            index.title = "#"
            index.width = Self.widths.lowerBound * textScale
            index.sortDescriptorPrototype = NSSortDescriptor(key: index.identifier.rawValue, ascending: true)
            tableView.addTableColumn(index)
            for (position, column) in table.columns.enumerated() {
                let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("column:\(position)"))
                tableColumn.title = column.name
                tableColumn.width = width(of: column, in: table)
                tableColumn.minWidth = 40
                tableColumn.sortDescriptorPrototype = NSSortDescriptor(
                    key: tableColumn.identifier.rawValue,
                    ascending: true
                )
                columns[tableColumn.identifier] = column
                tableView.addTableColumn(tableColumn)
            }
        }

        private func width(of column: JSONTable.Column, in table: JSONTable) -> CGFloat {
            let lengths = table.elements.indices.prefix(Self.measuredRows).map { row in
                table.text(row: row, column: column).prefix(Self.maximumLength).count
            }
            let length = max(column.name.count + 2, lengths.max() ?? 0)
            let width = CGFloat(length) * Self.characterWidth + 12
            return min(max(width, Self.widths.lowerBound), Self.widths.upperBound) * textScale
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            model.rowCount
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let identifier = tableColumn?.identifier, let table = model.table,
                  let element = model.element(at: row) else { return nil }
            let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
                ?? NSTableCellView.label(identifier: identifier)
            guard let field = cell.textField else { return cell }
            field.font = .monospacedSystemFont(ofSize: textSize, weight: .regular)
            field.alignment = .natural
            field.toolTip = nil
            guard let column = columns[identifier] else {
                field.stringValue = "\(element)"
                field.textColor = .secondaryLabelColor
                return cell
            }
            let value = table.value(row: element, column: column)
            field.stringValue = String(table.text(row: element, column: column).prefix(Self.maximumLength))
            field.textColor = color(for: value)
            if case .number(let number) = value {
                field.alignment = .right
                field.toolTip = UnixTime.text(of: number.literal, forKey: column.name)
            }
            return cell
        }

        private func color(for value: JSONValue?) -> NSColor {
            switch value {
            case .null?, .array?, .object?, nil:
                return .secondaryLabelColor
            case .bool?, .number?, .string?:
                return .labelColor
            }
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isUpdating else { return }
            guard let descriptor = tableView.sortDescriptors.first, let key = descriptor.key,
                  let column = columns[NSUserInterfaceItemIdentifier(key)] else {
                model.sort(nil)
                return
            }
            model.sort(TableModel.Sorting(column: column, ascending: descriptor.ascending))
        }

        func copySelectedRows() {
            guard let tableView, !tableView.selectedRowIndexes.isEmpty else { return }
            copyRows(tableView.selectedRowIndexes)
        }

        private func copyRows(_ rows: IndexSet) {
            copyTask?.cancel()
            copyTask = Task { [model] in
                let text = await model.csv(rows: Array(rows))
                if !Task.isCancelled { Clipboard.copy(text) }
            }
        }

        @objc func showClickedRowInTree() {
            guard let tableView, let path = model.path(ofRow: tableView.clickedRow) else { return }
            onShowInTree(path)
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let tableView, let element = model.element(at: tableView.clickedRow),
                  let path = model.path(ofRow: tableView.clickedRow) else { return }
            let clickedColumn = tableView.tableColumns.indices.contains(tableView.clickedColumn)
                ? columns[tableView.tableColumns[tableView.clickedColumn].identifier] : nil
            if let column = clickedColumn, let value = model.table?.value(row: element, column: column) {
                addItem(localized("Copy Value"), #selector(copyValue), value.scalarText ?? JSONFormatter().string(from: value), to: menu)
                if onEdit != nil, !value.isContainer, let place = model.path(ofRow: tableView.clickedRow, column: column) {
                    addItem(localized("Edit Value…"), #selector(editValue), place, to: menu)
                }
            }
            if let column = clickedColumn {
                let value = model.table?.value(row: element, column: column) ?? .null
                if !value.isContainer {
                    menu.addItem(.separator())
                    let conditions = [true, false].map { JSONTable.Condition(column: column, value: value, isEqual: $0) }
                    addItem(localized("Show Only These Rows"), #selector(addCondition), conditions[0], to: menu)
                    addItem(localized("Hide These Rows"), #selector(addCondition), conditions[1], to: menu)
                    menu.addItem(.separator())
                }
            }
            let selectedRows = tableView.selectedRowIndexes
            let rows = selectedRows.contains(tableView.clickedRow) ? selectedRows : [tableView.clickedRow]
            let copyTitle = rows.count == 1 ? localized("Copy Row as CSV") : localized("Copy \(rows.count) Rows as CSV")
            addItem(copyTitle, #selector(copyRows(from:)), rows, to: menu)
            menu.addItem(.separator())
            addItem(localized("Show in Tree"), #selector(showInTree), path, to: menu)
            if let column = clickedColumn, model.shownColumns.count > 1 {
                addItem(localized("Hide Column \(column.name)"), #selector(hideColumn), column, to: menu)
            }
        }

        private func addItem(_ title: String, _ action: Selector, _ content: Any, to menu: NSMenu) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = content
        }

        @objc private func copyValue(_ item: NSMenuItem) {
            guard let text = item.representedObject as? String else { return }
            Clipboard.copy(text)
        }

        @objc private func editValue(_ item: NSMenuItem) {
            guard let path = item.representedObject as? TreePath else { return }
            onEdit?(path)
        }

        @objc private func copyRows(from item: NSMenuItem) {
            guard let rows = item.representedObject as? IndexSet else { return }
            copyRows(rows)
        }

        @objc private func addCondition(_ item: NSMenuItem) {
            guard let condition = item.representedObject as? JSONTable.Condition else { return }
            model.add(condition)
        }

        @objc private func hideColumn(_ item: NSMenuItem) {
            guard let column = item.representedObject as? JSONTable.Column else { return }
            model.setColumn(column, isShown: false)
        }

        @objc private func showInTree(_ item: NSMenuItem) {
            guard let path = item.representedObject as? TreePath else { return }
            onShowInTree(path)
        }
    }
}

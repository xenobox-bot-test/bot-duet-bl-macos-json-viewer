import AppKit
import JSONViewerCore
import SwiftUI

struct TreeView: View {
    let model: TreeModel
    var actions: TreeActions?
    var pins: PinnedValues?
    var onFilter: ((String) -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            TreeTableView(
                model: model,
                revision: model.outlineRevision,
                selection: model.selection,
                matches: model.matches,
                currentMatch: model.currentMatch,
                actions: actions,
                pins: pins,
                onFilter: onFilter
            )
            if let value = model.selectedValue {
                ValuePreview(value: value)
            }
        }
    }
}

struct TreeTableView: NSViewRepresentable {
    let model: TreeModel
    let revision: Int
    let selection: TreePath?
    let matches: [TreePath]
    let currentMatch: Int?
    let actions: TreeActions?
    let pins: PinnedValues?
    let onFilter: ((String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = TreeKeyTableView()
        let column = NSTableColumn(identifier: TreeCellView.reuseIdentifier)
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .fullWidth
        tableView.intercellSpacing = .zero
        tableView.allowsMultipleSelection = false
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let coordinator = context.coordinator
        tableView.onCopy = { [weak coordinator] in coordinator?.copySelectedValue() }
        tableView.onMove = { [weak coordinator] in coordinator?.moveSelectedItem($0) }
        tableView.onDelete = { [weak coordinator] in coordinator?.removeSelectedItem() }
        tableView.onExpand = { [weak coordinator] in coordinator?.setSelectionExpanded($0, inside: $1) }
        let menu = NSMenu()
        menu.delegate = coordinator
        tableView.menu = menu
        tableView.dataSource = coordinator
        tableView.delegate = coordinator
        tableView.target = coordinator
        tableView.doubleAction = #selector(Coordinator.editClickedValue)
        coordinator.tableView = tableView
        coordinator.prepare(tableView, textSize: context.environment.textSize)
        let scrollView = PlaceKeepingScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        if model.showsSelectionInCenter, let row = model.selection.flatMap(model.outline.rowIndex(of:)) {
            model.showsSelectionInCenter = false
            scrollView.center(row: row)
        } else if let place = model.scrollPlace, place.isValid(revision: model.outlineRevision, selection: model.selection) {
            scrollView.restore(place, textSize: context.environment.textSize)
        }
        return scrollView
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.keepPlace(of: scrollView)
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.resizeText(to: context.environment.textSize)
        context.coordinator.actions = actions
        context.coordinator.pins = pins
        context.coordinator.onFilter = onFilter
        context.coordinator.openText = context.environment.openText
        context.coordinator.display(model)
    }

    final class TreeKeyTableView: NSTableView {
        private static let leftArrow: UInt16 = 123
        private static let rightArrow: UInt16 = 124
        private static let deleteKeys: Set<UInt16> = [51, 117]
        private static let moveKeys: [UInt16: MoveDirection] = [126: .up, 125: .down]

        var onCopy: () -> Void = {}
        var onExpand: (Bool, Bool) -> Void = { _, _ in }
        var onDelete: () -> Void = {}
        var onMove: (MoveDirection) -> Void = { _ in }

        override func keyDown(with event: NSEvent) {
            let holdsOption = event.modifierFlags.contains(.option)
            if holdsOption, let direction = Self.moveKeys[event.keyCode] {
                onMove(direction)
                return
            }
            switch event.keyCode {
            case Self.leftArrow:
                onExpand(false, holdsOption)
            case Self.rightArrow:
                onExpand(true, holdsOption)
            case _ where Self.deleteKeys.contains(event.keyCode):
                onDelete()
            default:
                super.keyDown(with: event)
            }
        }

        @objc func copy(_ sender: Any?) {
            onCopy()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, TextSizedTable {
        weak var tableView: NSTableView?
        var textSize = TextSize.standard
        var actions: TreeActions?
        weak var pins: PinnedValues?
        var onFilter: ((String) -> Void)?
        var openText: OpenTextAction?
        private var model: TreeModel
        private var matcher = KeywordMatcher("")
        private var displayedRevision = -1
        private var displayedMatches: [TreePath] = []
        private var displayedMatch: Int?
        private var isUpdating = false

        init(model: TreeModel) {
            self.model = model
        }

        func display(_ model: TreeModel) {
            guard let tableView else { return }
            let isNewModel = model !== self.model || displayedRevision < 0
            let hasNewMatches = model.matches != displayedMatches
            let isNewMatch = hasNewMatches || model.currentMatch != displayedMatch
            isUpdating = true
            defer { isUpdating = false }
            if isNewModel || hasNewMatches || model.outlineRevision != displayedRevision {
                self.model = model
                tableView.reloadData()
            }
            if isNewModel, !model.isRestored { tableView.scrollRowToVisible(0) }
            displayedRevision = model.outlineRevision
            displayedMatches = model.matches
            displayedMatch = model.currentMatch
            showSelection(in: tableView, isCentered: isNewMatch && model.currentMatch != nil)
        }

        func keepPlace(of scrollView: NSScrollView) {
            model.scrollPlace = ScrollPlace(
                origin: scrollView.contentView.bounds.origin,
                textSize: textSize,
                revision: displayedRevision,
                selection: model.selection
            )
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            model.outline.rows.count
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let treeRow = treeRow(at: row) else { return nil }
            let cell = tableView.makeView(withIdentifier: TreeCellView.reuseIdentifier, owner: self) as? TreeCellView
                ?? TreeCellView(target: self, action: #selector(toggleRow))
            if matcher.query != model.highlightedText { matcher = KeywordMatcher(model.highlightedText) }
            cell.show(treeRow, matcher: matcher, textSize: textSize)
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let tableView else { return }
            model.selection = treeRow(at: tableView.selectedRow)?.id
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let tableView, let row = treeRow(at: tableView.clickedRow) else { return }
            addItem(localized("Copy Value"), #selector(copyValue), for: row, to: menu)
            if case .key = row.label {
                addItem(localized("Copy Key"), #selector(copyKey), for: row, to: menu)
            }
            addItem(localized("Copy Path"), #selector(copyPath), for: row, to: menu)
            addItem(localized("Copy Path for jq"), #selector(copyPathForJQ), for: row, to: menu)
            if model.reference(at: row.id) != nil {
                addItem(localized("Go to Reference"), #selector(goToReference), for: row, to: menu)
            }
            if model.request(around: row.id) != nil {
                addItem(localized("Copy Request as curl"), #selector(copyRequest), for: row, to: menu)
            }
            if row.isExpandable {
                addTypeMenu(for: row, to: menu)
                addItem(localized("Copy as YAML"), #selector(copyYAML), for: row, to: menu)
            }
            if openText != nil, row.isContainer, !row.id.isEmpty || onFilter != nil {
                addItem(localized("Open in New Tab"), #selector(openInNewTab), for: row, to: menu)
            }
            if let pins, !row.id.isEmpty, let location = model.outline.location(of: row.id) {
                let title = pins.contains(location) ? localized("Unpin Value") : localized("Pin Value")
                addItem(title, #selector(togglePin), for: row, to: menu)
            }
            if onFilter != nil, model.condition(at: row.id, isEqual: true) != nil {
                menu.addItem(.separator())
                addItem(localized("Show Only Lines With This Value"), #selector(showLinesWithValue), for: row, to: menu)
                addItem(localized("Hide Lines With This Value"), #selector(hideLinesWithValue), for: row, to: menu)
            }
            guard actions != nil else { return }
            menu.addItem(.separator())
            if !row.isContainer { addItem(localized("Edit Value…"), #selector(editValue), for: row, to: menu) }
            if row.isContainer { addItem(localized("Add Item…"), #selector(addNewItem), for: row, to: menu) }
            switch row.label {
            case .root:
                break
            case .key:
                addItem(localized("Rename Key…"), #selector(renameKey), for: row, to: menu)
                addItem(localized("Delete"), #selector(removeItem), for: row, to: menu)
            case .index:
                addItem(localized("Duplicate"), #selector(duplicateItem), for: row, to: menu)
                addItem(localized("Delete"), #selector(removeItem), for: row, to: menu)
            }
            addItem(localized("Show in Raw"), #selector(showInRaw), for: row, to: menu)
        }

        @objc private func goToReference(_ item: NSMenuItem) {
            guard let path = path(of: item) else { return }
            model.goToReference(at: path)
        }

        @objc private func togglePin(_ item: NSMenuItem) {
            guard let location = path(of: item).flatMap({ model.outline.location(of: $0) }) else { return }
            pins?.toggle(location, in: model.outline.root)
        }

        @objc private func showLinesWithValue(_ item: NSMenuItem) {
            filterLines(item, isEqual: true)
        }

        @objc private func hideLinesWithValue(_ item: NSMenuItem) {
            filterLines(item, isEqual: false)
        }

        private func filterLines(_ item: NSMenuItem, isEqual: Bool) {
            guard let condition = path(of: item).flatMap({ model.condition(at: $0, isEqual: isEqual) }) else { return }
            onFilter?(condition)
        }

        @objc private func showInRaw(_ item: NSMenuItem) {
            guard let path = path(of: item) else { return }
            actions?.showInRaw(path)
        }

        @objc private func editValue(_ item: NSMenuItem) {
            guard let path = path(of: item) else { return }
            actions?.edit(path, .value)
        }

        @objc private func addNewItem(_ item: NSMenuItem) {
            guard let path = path(of: item) else { return }
            actions?.edit(path, .newItem)
        }

        @objc private func renameKey(_ item: NSMenuItem) {
            guard let path = path(of: item) else { return }
            actions?.edit(path, .key)
        }

        @objc private func duplicateItem(_ item: NSMenuItem) {
            guard let path = path(of: item) else { return }
            actions?.duplicate(path)
        }

        @objc private func removeItem(_ item: NSMenuItem) {
            guard let path = path(of: item) else { return }
            actions?.remove(path)
        }

        func moveSelectedItem(_ direction: MoveDirection) {
            guard let path = model.selection, !path.isEmpty else { return }
            actions?.move(path, direction)
        }

        func removeSelectedItem() {
            guard let path = model.selection, !path.isEmpty else { return }
            actions?.remove(path)
        }

        @objc func editClickedValue() {
            guard let tableView, let row = treeRow(at: tableView.clickedRow), !row.isContainer else { return }
            actions?.edit(row.id, .value)
        }

        private func addItem(_ title: String, _ action: Selector, for row: TreeRow, to menu: NSMenu) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = row.id
        }

        func copySelectedValue() {
            copy(model.selection.flatMap(model.valueText(at:)))
        }

        func setSelectionExpanded(_ expanded: Bool, inside: Bool) {
            if inside, let selection = model.selection {
                model.setExpanded(expanded, inside: selection)
            } else {
                model.setSelectionExpanded(expanded)
            }
        }

        @objc private func toggleRow(_ sender: NSView) {
            guard let tableView, let row = treeRow(at: tableView.row(for: sender)) else { return }
            if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
                model.setExpanded(!row.isExpanded, inside: row.id)
            } else {
                model.toggle(row.id)
            }
        }

        @objc private func copyValue(_ item: NSMenuItem) {
            copy(path(of: item).flatMap(model.valueText(at:)))
        }

        @objc private func copyKey(_ item: NSMenuItem) {
            copy(path(of: item).flatMap(model.keyText(at:)))
        }

        @objc private func copyPath(_ item: NSMenuItem) {
            copy(path(of: item).flatMap(model.pathText(at:)))
        }

        @objc private func copyPathForJQ(_ item: NSMenuItem) {
            copy(path(of: item).flatMap(model.outline.location(of:))?.jqFilter)
        }

        @objc private func openInNewTab(_ item: NSMenuItem) {
            guard let text = path(of: item).flatMap(model.valueText(at:)) else { return }
            openText?(text)
        }

        private func addTypeMenu(for row: TreeRow, to menu: NSMenu) {
            let languages = NSMenu()
            for language in TypeSketch.Language.allCases {
                addItem(language.rawValue, #selector(copyType), for: row, to: languages)
            }
            menu.addItem(withTitle: localized("Copy as Type"), action: nil, keyEquivalent: "").submenu = languages
        }

        @objc private func copyRequest(_ item: NSMenuItem) {
            guard let path = path(of: item), let request = model.request(around: path) else { return }
            copy(request.curl)
        }

        @objc private func copyYAML(_ item: NSMenuItem) {
            guard let path = path(of: item) else { return }
            Task { copy(await model.yamlText(at: path)) }
        }

        @objc private func copyType(_ item: NSMenuItem) {
            guard let path = path(of: item), let language = TypeSketch.Language(rawValue: item.title) else { return }
            Task { copy(await model.typeText(at: path, in: language)) }
        }

        private func path(of item: NSMenuItem) -> TreePath? {
            item.representedObject as? TreePath
        }

        private func copy(_ text: String?) {
            guard let text else { return }
            Clipboard.copy(text)
        }

        private func treeRow(at index: Int) -> TreeRow? {
            model.outline.rows.indices.contains(index) ? model.outline.rows[index] : nil
        }

        private func showSelection(in tableView: NSTableView, isCentered: Bool) {
            guard let row = model.selection.flatMap(model.outline.rowIndex(of:)) else {
                if tableView.selectedRow >= 0 { tableView.deselectAll(nil) }
                return
            }
            if row != tableView.selectedRow {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
            guard isCentered else { return }
            let height = tableView.enclosingScrollView?.contentView.bounds.height ?? 0
            let area = tableView.rect(ofRow: row)
            tableView.scrollToVisible(area.insetBy(dx: 0, dy: -max(height - area.height, 0) / 2))
        }
    }
}

final class TreeCellView: NSTableCellView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("Tree")
    private static let indentation: CGFloat = 14

    private let disclosure = NSButton()
    private var leading: NSLayoutConstraint?

    init(target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        identifier = Self.reuseIdentifier
        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.pushOnPushOff)
        disclosure.title = ""
        disclosure.target = target
        disclosure.action = action
        let field = NSTextField(labelWithString: "")
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField = field
        for view in [disclosure, field] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let leading = disclosure.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0)
        self.leading = leading
        NSLayoutConstraint.activate([
            leading,
            disclosure.widthAnchor.constraint(equalToConstant: 16),
            disclosure.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.leadingAnchor.constraint(equalTo: disclosure.trailingAnchor, constant: 2),
            field.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("TreeCellView is not created from a nib")
    }

    func show(_ row: TreeRow, matcher: KeywordMatcher, textSize: CGFloat) {
        let font = NSFont.monospacedSystemFont(ofSize: textSize, weight: .regular)
        func styled(_ text: String, _ color: NSColor, isSearched: Bool = false) -> NSAttributedString {
            let segments = isSearched ? matcher.segments(of: text) : [TextSegment(text: text, isMatch: false)]
            return HighlightedText.attributed(segments, font: font, color: color)
        }
        leading?.constant = 6 + CGFloat(row.depth) * Self.indentation
        disclosure.isHidden = !row.isExpandable
        disclosure.state = row.isExpanded ? .on : .off
        disclosure.setAccessibilityLabel(row.isExpanded ? localized("Collapse") : localized("Expand"))
        let text = NSMutableAttributedString()
        switch row.label {
        case .root:
            text.append(styled("$", .secondaryLabelColor))
        case .index(let index):
            text.append(styled("\(index):", .secondaryLabelColor))
        case .key(let key):
            text.append(styled("\(key):", SyntaxPalette.keyColor, isSearched: true))
        }
        text.append(styled(" ", .labelColor))
        text.append(styled(row.text, SyntaxPalette.color(for: row.kind), isSearched: true))
        if case .key(let key) = row.label, row.kind == .number, let time = UnixTime.text(of: row.text, forKey: key) {
            text.append(styled("  \(time)", .tertiaryLabelColor))
        }
        textField?.attributedStringValue = text
    }
}

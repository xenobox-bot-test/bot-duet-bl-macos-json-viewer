import AppKit
import JSONViewerCore
import SwiftUI
import UniformTypeIdentifiers

public struct ContentView: View {
    private static let fileCheckInterval = Duration.seconds(2)
    private static let readableTypes: [UTType] = [.json, .log, .text, .data]

    @Bindable private var model: DocumentModel
    private let savedFilters: SavedFilters
    private let tabs: DocumentTabs?
    @State private var isChoosingFile = false
    @State private var isChoosingComparison = false
    @State private var isChoosingMerge = false
    @State private var isDropTarget = false
    @State private var findRequest = FindRequest()
    @State private var lineRequest = LineRequest()
    @State private var draft: ValueDraft?
    @Environment(\.undoManager) private var undoManager
    @AppStorage("wrapsLines") private var wrapsLines = false

    public init(model: DocumentModel, savedFilters: SavedFilters? = nil, tabs: DocumentTabs? = nil) {
        self.tabs = tabs
        self.model = model
        self.savedFilters = savedFilters ?? .shared
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.isOutdated {
                OutdatedBanner(model: model)
                Divider()
            }
            if let run = model.commandRun {
                CommandBanner(model: model, run: run)
                Divider()
            }
            RecordingBannerRow(model: model)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            StatusBar(model: model)
        }
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if let loading = model.loading {
                LoadingView(loading: loading, onCancel: model.cancelLoading)
                    .id(ObjectIdentifier(loading))
            }
        }
        .environment(\.openText, openText)
        .navigationTitle(model.title)
        .navigationSubtitle(model.isEdited ? "Edited" : "")
        .modifier(SavingAlerts(model: model, tabs: tabs))
        .modifier(ValueEditAlert(model: model, draft: $draft))
        .task(id: model.fileURL) {
            while !Task.isCancelled {
                await model.checkFile()
                try? await Task.sleep(for: Self.fileCheckInterval)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            openDropped(files)
            return !files.isEmpty
        } isTargeted: { isDropTarget = $0 }
        .onOpenURL(perform: open)
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: Self.readableTypes, allowsMultipleSelection: tabs != nil) { result in
            if case .success(let urls) = result { open(urls) }
        }
        .alert(
            "Cannot read the content",
            isPresented: Binding(get: { model.fileError != nil }, set: { _ in model.dismissFileError() })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.fileError ?? "")
        }
        .alert(
            "Cannot export",
            isPresented: Binding(get: { model.exportError != nil }, set: { _ in model.dismissExportError() })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.exportError ?? "")
        }
    }

    private var treeActions: TreeActions? {
        guard model.canShowInRaw else { return nil }
        return TreeActions(
            showInRaw: { path in
                Task { await model.showInRaw(path) }
            },
            edit: { path, part in
                Task { draft = await model.draft(at: path, part: part) }
            },
            duplicate: { path in
                Task { await model.duplicateItem(at: path, undoManager: undoManager) }
            },
            remove: { path in
                Task { await model.removeItem(at: path, undoManager: undoManager) }
            },
            move: { path, direction in
                Task { await model.moveItem(at: path, direction, undoManager: undoManager) }
            }
        )
    }

    private var editTableValue: ((TreePath) -> Void)? {
        guard let actions = treeActions else { return nil }
        return { actions.edit($0, .value) }
    }

    private var showDifferenceInTree: ((JSONLocation) -> Void)? {
        guard model.tree != nil else { return nil }
        return { model.showInTree(at: $0) }
    }

    private var useChanges: (([JSONChange]) -> Void)? {
        guard model.canShowInRaw else { return nil }
        return { changes in
            Task { await model.use(changes, undoManager: undoManager) }
        }
    }

    private func chooseLogExportFile() {
        chooseExportFile(named: model.exportName) { await model.exportLog(to: $0) }
    }

    private func chooseTableExportFile() {
        chooseExportFile(named: model.tableExportName) { await model.exportTable(to: $0) }
    }

    private func chooseExportFile(named name: String, export: @escaping @MainActor (URL) async -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { await export(url) }
        }
    }

    private var patchText: (() async -> String?)? {
        guard model.jsonValue != nil else { return nil }
        return { await model.patchText() }
    }

    private var openText: OpenTextAction? {
        guard let tabs else { return nil }
        return OpenTextAction(
            open: { tabs.openText($0, as: $1) },
            compare: { text, other, name in Task { await tabs.openComparison(of: text, with: other, named: name) } }
        )
    }

    private func open(_ url: URL) {
        open([url])
    }

    private func open(_ urls: [URL]) {
        Task {
            if let tabs {
                await tabs.open(urls)
            } else if let url = urls.first {
                await model.open(url)
            }
        }
    }

    private func openDropped(_ urls: [URL]) {
        Task {
            if let tabs {
                await tabs.openDropped(urls)
            } else if let url = urls.first {
                await model.openDropped(url)
            }
        }
    }

    private var header: some View {
        AdaptiveBar {
            HStack {
                Button("Open", systemImage: "folder") { isChoosingFile = true }
                    .keyboardShortcut("o", modifiers: .command)
                if let recentFiles = model.recentFiles, !recentFiles.urls.isEmpty {
                    Menu("Open Recent", systemImage: "clock") {
                        RecentFileItems(recentFiles: recentFiles, onOpen: open)
                    }
                    .labelStyle(.iconOnly)
                    .fixedSize()
                    .help("Open Recent")
                }
                Picker("View", selection: $model.mode) {
                    ForEach(model.modes) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if model.canAutoReload {
                    Toggle("Reload Every 5 Seconds", systemImage: "arrow.triangle.2.circlepath", isOn: Binding(
                        get: { model.isAutoReloading },
                        set: { $0 ? model.startAutoReload() : model.stopAutoReload() }
                    ))
                    .toggleStyle(.button)
                    .labelStyle(.iconOnly)
                    .help("Ask the server again every 5 seconds and show what it answers")
                }
            }
            HStack {
                modeControls
            }
        }
        .padding(8)
    }

    private func wrapToggle(for text: String) -> some View {
        let canWrap = CodeTextView.canWrapLines(of: text)
        return Toggle("Wrap Lines", systemImage: "arrow.turn.down.left", isOn: $wrapsLines)
            .toggleStyle(.button)
            .labelStyle(.iconOnly)
            .disabled(!canWrap)
            .help(canWrap ? "Break long lines to fit the window" : "Texts over 8 MB are shown without breaking lines")
    }

    @ViewBuilder private var modeControls: some View {
        switch model.mode {
        case .tree:
            if let tree = model.tree {
                TreeSearchBar(tree: tree)
            }
            if model.canFollow {
                Toggle("Follow", systemImage: "arrow.down.to.line", isOn: Binding(
                    get: { model.isFollowing },
                    set: { $0 ? model.startFollowing() : model.stopFollowing() }
                ))
                .toggleStyle(.button)
                .keyboardShortcut("l", modifiers: .command)
                .help("Show new lines as they are written to the file")
            }
            if model.log != nil {
                Menu("Merge Logs", systemImage: "arrow.triangle.merge") {
                    Button("Merge With…") { isChoosingMerge = true }
                    Button("Add Rotated Files of This Log") { Task { await model.addRotatedFiles() } }
                        .disabled(!model.canAddRotatedFiles)
                }
                    .labelStyle(.iconOnly)
                    .help("Add the lines of another log in order of time, or older files like app.log.1")
                    .fileImporter(
                        isPresented: $isChoosingMerge,
                        allowedContentTypes: Self.readableTypes
                    ) { result in
                        guard case .success(let url) = result else { return }
                        Task { await model.merge(with: url) }
                    }
            }
            Button("Expand All", systemImage: "arrow.up.left.and.arrow.down.right", action: { model.activeTree?.expandAll() })
                .labelStyle(.iconOnly)
                .help("Expand All")
                .disabled(model.activeTree == nil)
            Button("Collapse All", systemImage: "arrow.down.right.and.arrow.up.left", action: { model.activeTree?.collapseAll() })
                .labelStyle(.iconOnly)
                .help("Collapse All")
                .disabled(model.activeTree == nil)
        case .table:
            EmptyView()
        case .formatted:
            Toggle("Sort Keys", isOn: $model.formatter.sortsKeys)
            Picker("Layout", selection: $model.formatter.style) {
                Text("2 Spaces").tag(JSONFormatter.Style.pretty(indent: "  "))
                Text("4 Spaces").tag(JSONFormatter.Style.pretty(indent: "    "))
                Text("Tabs").tag(JSONFormatter.Style.pretty(indent: "\t"))
                Text("Compact").tag(JSONFormatter.Style.compact)
                Text("YAML").tag(JSONFormatter.Style.yaml)
            }
            .fixedSize()
            Button("Copy", systemImage: "doc.on.doc") { Clipboard.copy(model.formattedText) }
                .disabled(model.formattedText.isEmpty)
            Button("Apply", systemImage: "text.badge.checkmark") {
                Task { await model.applyFormat(undoManager: undoManager) }
            }
            .help("Replace the original text with this layout")
            .disabled(!model.canShowInRaw || model.hasComments || model.formatter.style == .yaml)
            wrapToggle(for: model.formattedText)
            GoToLineButton(request: $lineRequest)
            FindTextButtons(request: $findRequest)
        case .raw:
            wrapToggle(for: model.text)
            GoToLineButton(request: $lineRequest)
            FindTextButtons(request: $findRequest, canReplace: true)
        case .diff:
            CompareMenu(model: model, tabs: tabs) { isChoosingComparison = true }
                .disabled(!model.hasDocument)
                .fileImporter(
                    isPresented: $isChoosingComparison,
                    allowedContentTypes: Self.readableTypes
                ) { result in
                    guard case .success(let url) = result else { return }
                    Task { await model.compare(with: url) }
                }
        }
    }

    @ViewBuilder private var content: some View {
        if model.mode == .raw {
            CodeTextView(
                buffer: model.rawText,
                revision: model.rawText.revision,
                onEdit: { model.text = $0 },
                onSelect: model.moveCursor,
                errorRange: model.error?.utf16Range(in: model.text),
                errorFocusRequest: model.errorFocusRequest,
                findRequest: findRequest,
                lineRequest: lineRequest,
                rangeRequest: model.rawText.rangeRequest,
                wrapsLines: wrapsLines,
                hasComments: model.hasComments,
                onFileDrop: { openDropped([$0]) },
                onFileDropTargeted: { isDropTarget = $0 }
            )
        } else if model.hasDocument, model.mode == .formatted {
            CodeTextView(
                buffer: model.formattedOutput,
                revision: model.formattedOutput.revision,
                findRequest: findRequest,
                lineRequest: lineRequest,
                wrapsLines: wrapsLines
            )
        } else if model.hasDocument, model.mode == .diff {
            if let comparison = model.comparison {
                DiffView(
                    comparison: comparison,
                    matchByID: model.matchComparedItemsByID,
                    patchText: patchText,
                    onShowInTree: showDifferenceInTree,
                    onUse: useChanges
                )
            } else {
                ContentUnavailableView(
                    "Nothing to compare yet",
                    systemImage: "arrow.left.arrow.right",
                    description: Text("Drop a second file here, or choose a file, another tab or the clipboard from Compare With")
                )
            }
        } else if let log = model.log {
            LogBrowserView(
                log: log,
                savedFilters: savedFilters,
                isFollowing: model.isFollowing,
                name: model.title,
                otherLogs: tabs?.comparable(with: model).filter { $0.log != nil } ?? [],
                onFollow: model.canFollow ? { model.startFollowing() } : nil,
                onExport: chooseLogExportFile
            )
        } else if model.mode == .table, let table = model.table {
            ArrayTablePane(
                model: table,
                onShowInTree: model.showInTree,
                onEdit: editTableValue,
                onExport: chooseTableExportFile
            )
        } else if let tree = model.tree {
            VStack(spacing: 0) {
                if !model.pinnedValues.items.isEmpty {
                    PinnedValuesBar(pins: model.pinnedValues, onShow: model.showInTree(at:))
                    Divider()
                }
                TreeView(model: tree, actions: treeActions, pins: model.pinnedValues)
            }
        } else if let error = model.error {
            ParseErrorView(error: error, text: model.text, onReveal: model.revealError)
        } else {
            ContentUnavailableView {
                Label("No document", systemImage: "curlybraces")
            } description: {
                Text("Drop a JSON or log file here, or switch to Raw and paste text")
            } actions: {
                if let tabs, let count = tabs.session?.previousFiles.count, count > 1 {
                    Button("Reopen \(count) Files From Last Time", systemImage: "arrow.counterclockwise") {
                        Task { await tabs.reopenPreviousFiles() }
                    }
                }
                if let recentFiles = model.recentFiles, !recentFiles.urls.isEmpty {
                    RecentFileList(recentFiles: recentFiles, onOpen: open)
                }
            }
        }
    }
}

struct ParseErrorView: View {
    let error: JSONParseError
    let text: String
    let onReveal: () -> Void
    @Environment(\.textSize) private var textSize

    var body: some View {
        let excerpt = SourceExcerpt(error: error, in: text)
        ContentUnavailableView {
            Label("Cannot read this JSON", systemImage: "exclamationmark.triangle")
        } description: {
            VStack(spacing: 10) {
                Text("Line \(error.line), column \(error.column): \(error.reason.message)")
                Text("\(excerpt.leading)\(markedText(excerpt.marked))\(excerpt.trailing)")
                    .font(.system(size: textSize, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            }
        } actions: {
            Button("Show in Raw", action: onReveal)
                .keyboardShortcut("e", modifiers: .command)
        }
    }
}

private func markedText(_ marked: String) -> Text {
    Text(marked.isEmpty ? "⌷" : marked).foregroundStyle(.red).bold().underline()
}

struct StatusBar: View {
    let model: DocumentModel
    @State private var isChoosingSchema = false

    var body: some View {
        HStack {
            summary
            if !model.duplicateKeys.isEmpty {
                Button(action: model.showNextDuplicateKey) {
                    Label(
                        model.duplicateKeys.count == 1 ? "1 repeated key" : "\(model.duplicateKeys.count) repeated keys",
                        systemImage: "exclamationmark.triangle"
                    )
                }
                .buttonStyle(.plain)
                .foregroundStyle(.orange)
                .help("An object has the same key more than once, and most programs keep only the last one. Click to see it.")
            }
            if let checking = model.schemaChecking {
                SchemaButton(model: model, checking: checking)
            } else if model.canCheckSchema {
                SchemaMenu(model: model) { isChoosingSchema = true }
                    .fileImporter(isPresented: $isChoosingSchema, allowedContentTypes: [.json]) { result in
                        guard case .success(let url) = result else { return }
                        Task { await model.checkSchema(at: url) }
                    }
            }
            Spacer()
            if model.mode == .tree, let tree = model.tree {
                SizesButton(tree: tree, onShow: model.showInTree)
            }
            if model.mode == .raw, let location = model.cursorPlace.location {
                CursorPlaceButton(location: location, onShow: model.showInTree(at:))
            } else if let location = model.activeTree?.selectedLocation {
                Text(location.description)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    @ViewBuilder private var summary: some View {
        if let error = model.error {
            Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
        } else if let log = model.log {
            Label(
                "\(log.matchingEntries.count) of \(log.entries.count) lines",
                systemImage: "list.bullet"
            )
        } else if let value = model.jsonValue {
            Label(
                model.hasComments
                    ? "JSON with comments, \(value.childCount) top-level items"
                    : "Valid JSON, \(value.childCount) top-level items",
                systemImage: "checkmark.circle"
            )
        } else {
            Text("Empty")
                .foregroundStyle(.secondary)
        }
    }
}

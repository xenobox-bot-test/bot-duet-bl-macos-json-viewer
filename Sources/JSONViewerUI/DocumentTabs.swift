import AppKit
import Observation

@MainActor
@Observable
public final class DocumentTabs {
    private struct ClosedTab {
        let url: URL
        let mode: ViewMode
        let settings: LogSettings?
    }

    private static let closedTabLimit = 20

    public private(set) var tabs: [DocumentModel]
    public private(set) var selected: DocumentModel {
        didSet {
            if isAppActive() { selected.markErrorsSeen() }
        }
    }
    private(set) var closing: DocumentModel?
    var isAskingForAddress = false
    var isAskingForCommand = false
    var isShowingShortcuts = false
    @ObservationIgnored private(set) var lastCommand = ""
    let search = TabSearch()
    let folder = FolderBrowser()
    let quickOpen = QuickOpen()
    private var closedTabs: [ClosedTab] = []
    @ObservationIgnored private let recentFiles: RecentFiles?
    @ObservationIgnored private let markedLines: MarkedLines?
    @ObservationIgnored private let preferences: Preferences?
    @ObservationIgnored let session: TabSession?
    @ObservationIgnored var isAppActive: @MainActor () -> Bool = { NSApplication.shared.isActive }

    public init(
        recentFiles: RecentFiles? = nil,
        session: TabSession? = nil,
        markedLines: MarkedLines? = nil,
        preferences: Preferences? = nil
    ) {
        self.recentFiles = recentFiles
        self.markedLines = markedLines
        self.preferences = preferences
        self.session = session
        let model = DocumentModel(recentFiles: recentFiles, markedLines: markedLines)
        if let preferences { model.formatter = preferences.formatter }
        tabs = [model]
        selected = model
        watchErrors(of: model)
    }

    var unseenErrors: Int {
        tabs.reduce(0) { $0 + $1.unseenErrors }
    }

    private func watchErrors(of model: DocumentModel) {
        model.isOnScreen = { [weak self, weak model] in
            guard let self else { return false }
            return self.selected === model && self.isAppActive()
        }
        model.onAwaitedLine = AwaitedLine.announce
    }

    @discardableResult
    public func add() -> DocumentModel {
        let model = DocumentModel(recentFiles: recentFiles, markedLines: markedLines)
        if let preferences { model.formatter = preferences.formatter }
        watchErrors(of: model)
        tabs.append(model)
        selected = model
        return model
    }

    var recentURLs: [URL] {
        recentFiles?.urls ?? []
    }

    public func select(_ model: DocumentModel) {
        guard tabs.contains(where: { $0 === model }) else { return }
        selected = model
    }

    public func selectNext() {
        moveSelection(by: 1)
    }

    public func selectPrevious() {
        moveSelection(by: -1)
    }

    private func moveSelection(by offset: Int) {
        guard let index = tabs.firstIndex(where: { $0 === selected }) else { return }
        selected = tabs[(index + offset + tabs.count) % tabs.count]
    }

    func move(_ model: DocumentModel, by offset: Int) {
        guard canMove(model, by: offset), let index = tabs.firstIndex(where: { $0 === model }) else { return }
        tabs.swapAt(index, index + offset)
        saveSession()
    }

    func close(_ models: [DocumentModel]) {
        for model in models { close(model) }
    }

    public func close(_ model: DocumentModel) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0 === model }) else { return }
        tabs.remove(at: index)
        if selected === model { selected = tabs[min(index, tabs.count - 1)] }
        if let url = model.fileURL {
            closedTabs.append(ClosedTab(url: url, mode: model.mode, settings: model.log?.settings))
            closedTabs.removeFirst(max(closedTabs.count - Self.closedTabLimit, 0))
        }
        model.close()
        saveSession()
    }

    func comparable(with model: DocumentModel) -> [DocumentModel] {
        tabs.filter { $0 !== model && $0.hasDocument }
    }

    var unsaved: [DocumentModel] {
        tabs.filter(\.hasUnsavedFile)
    }

    func requestClose(_ model: DocumentModel) {
        guard model.hasUnsavedFile else {
            close(model)
            return
        }
        select(model)
        closing = model
    }

    func cancelClosing() {
        closing = nil
    }

    func saveAndClose(_ model: DocumentModel) async {
        guard model.canSaveInPlace else {
            DocumentSaving.saveAs(model, in: self)
            return
        }
        await model.save()
        if !model.hasUnsavedFile { close(model) }
    }

    public var canReopen: Bool {
        !closedTabs.isEmpty
    }

    public func reopenLastClosed() async {
        guard let closed = closedTabs.popLast() else { return }
        let wasOpen = tabs.contains { $0.shows(closed.url) }
        await open(closed.url)
        guard !wasOpen, selected.shows(closed.url) else { return }
        selected.mode = closed.mode == .diff ? .tree : closed.mode
        if let settings = closed.settings { selected.log?.settings = settings }
    }

    public func reopenPreviousFiles() async {
        guard let session else { return }
        await open(session.takePreviousFiles())
    }

    public func reopenFilesAtLaunch() async {
        guard preferences?.reopensFiles == true, tabs.count == 1, selected.isBlank else { return }
        await reopenPreviousFiles()
    }

    func saveSession() {
        session?.save(tabs.compactMap(\.fileURL).filter { !UnpackedArchive.contains($0) }, of: ObjectIdentifier(self))
    }

    public func open(_ urls: [URL]) async {
        for url in urls { await open(url) }
    }

    public func open(_ url: URL) async {
        guard !FolderListing.isFolder(url) else {
            folder.open(url)
            recentFiles?.add(url)
            return
        }
        guard !UnpackedArchive.isArchive(url) else {
            await openArchive(url)
            return
        }
        await open(url, request: nil)
    }

    private func openArchive(_ url: URL) async {
        let previousFolder = folder.url
        folder.open(url)
        await folder.waitForListing()
        guard folder.url == url, let listing = folder.listing else { return }
        recentFiles?.add(url)
        guard listing.files.count == 1, let file = listing.files.first else { return }
        if let previousFolder { folder.open(previousFolder) } else { folder.close() }
        await open(file.url, request: nil)
    }

    func open(_ request: WebRequest) async {
        await open(request.url, request: request)
    }

    private func open(_ url: URL, request: WebRequest?) async {
        if let model = tabs.first(where: { $0.shows(url) }), model !== selected {
            selected = model
            if let request { await model.open(url, request: request) }
            return
        }
        let previous = selected
        let target = previous.isBlank || previous.shows(url) ? previous : add()
        await target.open(url, request: request)
        preferences?.prepareOpened(target)
        if target.fileURL != nil { saveSession() }
        guard target !== previous, target.isBlank else { return }
        let wasSelected = selected === target
        close(target, returningTo: previous)
        if wasSelected { selected.fileError = target.fileError }
    }

    private func close(_ model: DocumentModel, returningTo previous: DocumentModel) {
        if selected === model { select(previous) }
        close(model)
    }

    func run(_ command: String) {
        let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return }
        lastCommand = command
        (selected.isBlank ? selected : add()).run(command)
    }

    func openText(_ text: String?, as mode: ViewMode = .tree) {
        guard let text, text.contains(where: { !$0.isWhitespace }) else {
            selected.fileError = localized("There is no text on the clipboard")
            return
        }
        let target = selected.isBlank ? selected : add()
        target.text = text
        target.mode = mode
    }

    func openComparison(of text: String, with other: String, named name: String) async {
        openText(text)
        let model = selected
        await model.waitForParse()
        await model.compare(withPasted: other, named: name)
    }

    public func openDropped(_ urls: [URL]) async {
        if selected.mode == .diff, selected.hasDocument, let url = urls.first, !FolderListing.isFolder(url), !UnpackedArchive.isArchive(url) {
            await selected.compare(with: url)
        } else {
            await open(urls)
        }
    }

    public func title(of model: DocumentModel) -> String {
        if model.isUntitled {
            if let loading = model.loading, !model.hasDocument { return loading.name }
            if let name = model.sourceName { return name }
            return model.isBlank ? localized("New Tab") : localized("Untitled")
        }
        let title = model.title
        guard let url = model.fileURL, tabs.filter({ $0.title == title }).count > 1 else { return title }
        return "\(url.deletingLastPathComponent().lastPathComponent)/\(title)"
    }
}

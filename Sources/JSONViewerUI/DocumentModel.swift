import Foundation
import JSONViewerCore
import Observation

public enum ViewMode: String, CaseIterable, Identifiable, Sendable {
    case tree = "Tree"
    case table = "Table"
    case formatted = "Formatted"
    case raw = "Raw"
    case diff = "Diff"

    public var id: String {
        rawValue
    }
}

struct ParsedContent: Sendable {
    let value: JSONValue?
    let error: JSONParseError?
    let outline: TreeOutline?
    let hasComments: Bool
    let entries: [LogEntry]?
    let levelCounts: [LogLevel: Int]

    var comparisonSource: ComparisonSource? {
        entries.map(ComparisonSource.entries) ?? value.map(ComparisonSource.value)
    }

    private static let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]

    init(entries: [LogEntry]) {
        value = nil
        error = nil
        outline = nil
        hasComments = false
        self.entries = entries
        levelCounts = LogModel.levelCounts(of: entries)
    }

    init(text: String, format: ViewerDocument.Format = .automatic) {
        self.init(data: Data(text.utf8), format: format)
    }

    init(
        data: Data,
        format: ViewerDocument.Format,
        onProgress: @escaping ParseProgressHandler = { _ in }
    ) {
        guard format == .lines || data.contains(where: { !ParsedContent.whitespace.contains($0) }) else {
            value = nil
            error = nil
            outline = nil
            hasComments = false
            entries = nil
            levelCounts = [:]
            return
        }
        do {
            let parsed = try ViewerDocument(data: data, format: format, onProgress: onProgress)
            error = nil
            switch parsed {
            case .json(let value), .commentedJSON(let value):
                self.value = value
                outline = TreeOutline(root: value)
                if case .commentedJSON = parsed { hasComments = true } else { hasComments = false }
                entries = nil
                levelCounts = [:]
            case .lines(let records):
                value = nil
                outline = nil
                hasComments = false
                let entries = LogEntry.entries(from: records)
                self.entries = entries
                levelCounts = LogModel.levelCounts(of: entries)
            }
        } catch {
            value = nil
            self.error = error as? JSONParseError
            outline = nil
            hasComments = false
            entries = nil
            levelCounts = [:]
        }
    }
}

@MainActor
@Observable
public final class DocumentModel: Identifiable {
    public let rawText: TextBuffer
    public let formattedOutput = TextBuffer()
    public let recentFiles: RecentFiles?
    private let markedLines: MarkedLines?

    public var text: String {
        get { rawText.text }
        set {
            guard newValue != rawText.text else { return }
            rawText.replace(with: newValue)
            isEdited = true
            stopFollowing()
            stopAutoReload()
            scheduleParse()
        }
    }

    public var formattedText: String {
        formattedOutput.text
    }

    public var mode: ViewMode = .tree {
        didSet {
            refreshFormattedText()
            refreshTable()
            runComparison()
        }
    }

    public var formatter = JSONFormatter() {
        didSet {
            guard formatter != oldValue else { return }
            isFormattedTextStale = true
            refreshFormattedText()
        }
    }

    public internal(set) var loading: FileLoading?
    public private(set) var fileURL: URL?
    public private(set) var webURL: URL?
    private var webName: String?
    private var webRequest: WebRequest?
    private(set) var commandRun: CommandRun?
    @ObservationIgnored private var commandTask: Task<Void, Never>?
    public internal(set) var fileError: String?
    public private(set) var exportError: String?
    public private(set) var errorFocusRequest = 0
    private var parsedValue = Uncompared<JSONValue?>(value: nil)
    public private(set) var error: JSONParseError?
    private(set) var hasComments = false
    private(set) var isAutoReloading = false
    private(set) var previousVersion: ComparisonSource?
    private static let longestPreviousVersion = 32 * 1_048_576
    @ObservationIgnored private var autoReloadTask: Task<Void, Never>?
    private(set) var duplicateKeys: [TreePath] = []
    private(set) var schemaChecking: SchemaChecking?
    let pinnedValues = PinnedValues()
    let cursorPlace = CursorPlace()
    @ObservationIgnored private var duplicateTask: Task<Void, Never>?
    public private(set) var tree: TreeModel?
    public private(set) var log: LogModel?
    private(set) var table: TableModel?
    private(set) var comparison: Comparison?

    public private(set) var isFollowing = false
    public private(set) var isEdited = false
    public private(set) var isCompressed = false
    private var canFollowMerged = false
    private(set) var unseenErrors = 0
    @ObservationIgnored var isOnScreen: @MainActor () -> Bool = { true }
    @ObservationIgnored var onAwaitedLine: @MainActor () -> Void = {}
    public private(set) var isChangedOnDisk = false
    public private(set) var isOutdated = false
    public private(set) var saveError: String?

    private var mergedURLs: [URL?] = []
    private var isRotatedLog = false
    private var isExactText = true
    @ObservationIgnored private var stamp: FileStamp? {
        didSet { isOutdated = false }
    }
    @ObservationIgnored private var newerStamp: FileStamp?
    @ObservationIgnored private var dismissedStamp: FileStamp?

    @ObservationIgnored private var followTask: Task<Void, Never>?
    @ObservationIgnored private var hasReadFollowedFile = false
    @ObservationIgnored private var format = ViewerDocument.Format.automatic
    @ObservationIgnored private var isFormattedTextStale = true
    @ObservationIgnored private var treeState: TreeState?
    @ObservationIgnored private var tableState: TableState?
    @ObservationIgnored private var formattedLog: FormattedLog?
    @ObservationIgnored private var updatesDuringFormat: [LogUpdate] = []
    @ObservationIgnored private var isComparisonStale = false
    @ObservationIgnored private var comparisonTask: Task<Void, Never>?
    @ObservationIgnored private var formatTask: Task<Void, Never>?
    @ObservationIgnored private var parseTask: Task<Void, Never>?

    public init(text: String = "", recentFiles: RecentFiles? = nil, markedLines: MarkedLines? = nil) {
        self.recentFiles = recentFiles
        self.markedLines = markedLines
        rawText = TextBuffer(text)
        apply(ParsedContent(text: text))
    }

    public var jsonValue: JSONValue? {
        parsedValue.value
    }

    public var hasDocument: Bool {
        jsonValue != nil || log != nil
    }

    public var document: ViewerDocument? {
        if let log { return .lines(log.entries.map(\.record)) }
        return jsonValue.map(ViewerDocument.json)
    }

    public var activeTree: TreeModel? {
        log?.tree ?? tree
    }

    public var title: String {
        if isRotatedLog, let last = mergedURLs.last { return "\(last?.lastPathComponent ?? "") +\(mergedURLs.count - 1)" }
        return mergedURLs.isEmpty ? fileURL?.lastPathComponent ?? webName ?? commandRun?.command ?? "JSON Viewer" : mergedNames.joined(separator: " + ")
    }

    var sourceName: String? {
        mergedURLs.isEmpty ? webName ?? commandRun?.command : nil
    }

    var isUntitled: Bool {
        fileURL == nil && mergedURLs.isEmpty
    }

    var isBlank: Bool {
        isUntitled && loading == nil && !hasDocument && text.isEmpty && commandRun == nil
    }

    func shows(_ url: URL) -> Bool {
        guard mergedURLs.isEmpty, let shownURL = loading?.url ?? fileURL ?? webURL else { return false }
        guard url.isFileURL, shownURL.isFileURL else { return shownURL == url }
        if shownURL.standardizedFileURL == url.standardizedFileURL { return true }
        guard let identifier = Self.identifier(of: url) else { return false }
        return Self.identifier(of: shownURL)?.isEqual(identifier) == true
    }

    func close() {
        cancelLoading()
        stopFollowing()
        stopAutoReload()
        endCommand()
        keepPreviousVersion(nil)
        parseTask?.cancel()
        formatTask?.cancel()
        comparison?.releaseInBackground()
        comparison = nil
        fileURL = nil
        webURL = nil
        webName = nil
        webRequest = nil
        mergedURLs = []
        rawText.replace(with: "")
        apply(ParsedContent(text: ""))
    }

    public var exportName: String {
        mergedURLs.isEmpty ? LogExport.fileName(for: fileURL?.lastPathComponent) : "merged-filtered.log"
    }

    var tableExportName: String {
        let name = CompressedFormat.contentName(for: fileURL?.lastPathComponent ?? webName ?? "")
        return name.isEmpty ? "table.csv" : "\((name as NSString).deletingPathExtension)-table.csv"
    }

    private var mergedNames: [String] {
        let names = mergedURLs.map { $0?.lastPathComponent ?? localized("Untitled") }
        return zip(mergedURLs, names).map { url, name in
            guard let url, names.filter({ $0 == name }).count > 1 else { return name }
            return "\(url.deletingLastPathComponent().lastPathComponent)/\(name)"
        }
    }

    public func open(_ url: URL) async {
        await open(url, request: nil)
    }

    func open(_ url: URL, request: WebRequest?) async {
        do {
            guard let file = try await load(url, request: request) else { return }
            show(file, from: url)
            webRequest = request
            if url.isFileURL, !UnpackedArchive.contains(url) { recentFiles?.add(url) }
        } catch {
            if url.isFileURL, !FileManager.default.fileExists(atPath: url.path) { recentFiles?.remove(url) }
            fileError = "\(url.isFileURL ? url.lastPathComponent : url.absoluteString): \(error.localizedDescription)"
        }
    }

    private func show(_ file: LoadedFile, from url: URL) {
        let isAnotherDocument = url != fileURL && url != webURL
        endCommand()
        parseTask?.cancel()
        stopFollowing()
        if isAnotherDocument {
            stopAutoReload()
            stopSchemaCheck()
            keepPreviousVersion(nil)
        } else if file.text != text {
            keepPreviousVersion(text.utf8.count <= Self.longestPreviousVersion ? comparisonSource : nil)
        }
        rawText.replace(with: file.text)
        isEdited = false
        format = file.format
        isCompressed = file.isCompressed
        isExactText = file.isExactText
        stamp = file.stamp
        fileURL = url.isFileURL ? url : nil
        webURL = url.isFileURL ? nil : url
        webName = url.isFileURL ? nil : file.name
        mergedURLs = []
        fileError = nil
        apply(file.content, keepsTree: !isAnotherDocument)
        if format == .csv, isAnotherDocument, mode == .tree { mode = .table }
    }

    private func keepPreviousVersion(_ source: ComparisonSource?) {
        previousVersion?.releaseInBackground()
        previousVersion = source
    }

    func compareWithPreviousVersion() async {
        await compare(with: previousVersion, named: localized("Version Before Reload"), error: nil)
    }

    var canAutoReload: Bool {
        webURL != nil && mergedURLs.isEmpty && !isEdited && webRequest?.method != "POST"
    }

    func startAutoReload(every interval: Duration = .seconds(5)) {
        guard canAutoReload, !isAutoReloading else { return }
        isAutoReloading = true
        autoReloadTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                await self?.refresh()
            }
        }
    }

    func stopAutoReload() {
        guard isAutoReloading else { return }
        isAutoReloading = false
        autoReloadTask?.cancel()
        autoReloadTask = nil
    }

    private func refresh() async {
        guard canReload, let webURL else { return }
        do {
            let file = try await FileLoading(url: webURL, request: webRequest).file()
            guard isAutoReloading, canReload, webURL == self.webURL, file.text != text else {
                ReplacedContent(file.content).releaseInBackground()
                return
            }
            let settings = log?.settings
            show(file, from: webURL)
            if let settings { log?.settings = settings }
        } catch {
            guard isAutoReloading, webURL == self.webURL else { return }
            stopAutoReload()
            fileError = "\(webURL.absoluteString): \(error.localizedDescription)"
        }
    }

    func checkFile() async {
        guard let fileURL, loading == nil, !isFollowing, let stamp else { return }
        let current = await Task.detached { FileStamp(fileURL) }.value
        guard fileURL == self.fileURL, stamp == self.stamp, loading == nil, !isFollowing else { return }
        newerStamp = current
        isOutdated = current != nil && current != stamp && current != dismissedStamp
    }

    func dismissOutdated() {
        dismissedStamp = newerStamp
        isOutdated = false
    }

    public var canReload: Bool {
        (fileURL ?? webURL ?? commandRun?.outputURL) != nil && mergedURLs.isEmpty && loading == nil && !isEdited
    }

    public func reload() async {
        guard canReload else { return }
        if let commandRun {
            run(commandRun.command)
            return
        }
        guard let url = fileURL ?? webURL else { return }
        let settings = log?.settings
        await open(url, request: webRequest)
        if let settings { log?.settings = settings }
    }

    public var canSave: Bool {
        loading == nil && !text.isEmpty && (isEdited || isUntitled)
    }

    public var canSaveInPlace: Bool {
        fileURL.map { !UnpackedArchive.contains($0) } == true && !isCompressed && isExactText
    }

    var hasUnsavedFile: Bool {
        isEdited && !isUntitled
    }

    var suggestedFileName: String {
        guard let name = fileURL?.lastPathComponent else {
            if let webName, mergedURLs.isEmpty {
                return isCompressed ? CompressedFormat.contentName(for: webName) : webName
            }
            return mergedURLs.isEmpty ? "Untitled.\(log == nil ? "json" : "log")" : "merged.log"
        }
        return isCompressed ? CompressedFormat.contentName(for: name) : name
    }

    public func save() async {
        guard let fileURL, canSaveInPlace else { return }
        if let current = FileStamp(fileURL), current != stamp {
            isChangedOnDisk = true
            return
        }
        await save(to: fileURL)
    }

    public func save(to url: URL) async {
        let text = text
        let contentID = rawText.contentID
        do {
            let written = try await Task.detached { try FileStamp.write(text, to: url) }.value
            saveError = nil
            guard commandRun?.isRunning != true else { return }
            endCommand()
            stamp = written
            isEdited = rawText.contentID != contentID
            isCompressed = false
            isExactText = true
            isChangedOnDisk = false
            fileURL = url
            webURL = nil
            webName = nil
            webRequest = nil
            mergedURLs = []
            recentFiles?.add(url)
        } catch {
            saveError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    public func dismissChangeOnDisk() {
        isChangedOnDisk = false
    }

    public func dismissSaveError() {
        saveError = nil
    }

    public func cancelLoading() {
        loading?.cancel()
        loading = nil
    }

    private func load(_ url: URL, request: WebRequest? = nil) async throws -> LoadedFile? {
        cancelLoading()
        let loading = FileLoading(url: url, request: request)
        self.loading = loading
        defer { if self.loading === loading { self.loading = nil } }
        do {
            let file = try await loading.file()
            guard self.loading === loading else {
                ReplacedContent(file.content).releaseInBackground()
                return nil
            }
            return file
        } catch {
            guard self.loading === loading, !(error is CancellationError) else { return nil }
            throw error
        }
    }

    public var canFollow: Bool {
        log != nil && !isEdited && (mergedURLs.isEmpty ? followedURL != nil && !isCompressed : canFollowMerged)
    }

    private var followedURL: URL? {
        fileURL ?? commandRun?.outputURL
    }

    func run(_ command: String) {
        let settings = log?.settings
        close()
        fileError = nil
        isCompressed = false
        isExactText = true
        do {
            let run = try CommandRun(command)
            commandRun = run
            commandTask = Task { [weak self] in
                await run.waitForEnd(atMost: .seconds(1))
                if run.isRunning, !Task.isCancelled {
                    self?.followOutput(settings: settings)
                    await run.waitForEnd()
                }
                await self?.finishOutput(of: run, settings: settings)
            }
        } catch {
            fileError = "\(command): \(error.localizedDescription)"
        }
    }

    func waitForCommand() async {
        await commandTask?.value
    }

    private func followOutput(settings: LogSettings?) {
        guard !isEdited, text.isEmpty else { return }
        format = .lines
        apply(ParsedContent(entries: []))
        if let settings { log?.settings = settings }
        startFollowing()
    }

    private func finishOutput(of run: CommandRun, settings: LogSettings?) async {
        guard !Task.isCancelled, commandRun === run, !isEdited, log == nil || isFollowing else { return }
        let start = ContinuousClock.now
        while isFollowing, text.utf8.count < run.outputSize, start.duration(to: .now) < .seconds(5), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let isShownAsLog = isFollowing && !text.utf8.starts(with: "{".utf8) && !text.utf8.starts(with: "[".utf8)
        stopFollowing()
        guard !isShownAsLog, let file = try? await FileLoading(url: run.outputURL).file() else { return }
        guard !Task.isCancelled, commandRun === run, !isEdited else {
            ReplacedContent(file.content).releaseInBackground()
            return
        }
        guard file.content.error == nil || log == nil else {
            ReplacedContent(file.content).releaseInBackground()
            return
        }
        let shownSettings = log?.settings ?? settings
        let output = file.text
        var content = file.content
        format = file.format
        if content.error != nil, Self.startsLikeLog(output) {
            content = await Task.detached { ParsedContent(text: output, format: .lines) }.value
            guard !Task.isCancelled, commandRun === run, !isEdited else { return }
            format = .lines
        }
        rawText.replace(with: output)
        apply(content)
        if let shownSettings { log?.settings = shownSettings }
    }

    private static func startsLikeLog(_ text: String) -> Bool {
        let firstLine = text.prefix { !$0.isNewline }
        return firstLine.hasPrefix("[")
            || NDJSONParser().parse(Data(firstLine.utf8)).first?.value?.isContainer == true
    }

    private func endCommand() {
        commandTask?.cancel()
        commandTask = nil
        commandRun?.end()
        commandRun = nil
    }

    public func startFollowing(interval: Duration = .milliseconds(500)) {
        guard canFollow, !isFollowing, let log else { return }
        isFollowing = true
        isOutdated = false
        hasReadFollowedFile = false
        if mergedURLs.isEmpty, let followedURL {
            follow(LogFollower(url: followedURL), every: interval)
        } else {
            let urls = mergedURLs.compactMap { $0 }
            if isRotatedLog, let last = urls.last {
                follow(RotatedLogFollower(url: last, joined: log.entries, source: urls.count - 1), every: interval)
            } else {
                follow(MergedLogFollower(urls: urls, merged: log.entries), every: interval)
            }
        }
    }

    private func follow<Follower: LogFollowing>(_ first: Follower, every interval: Duration) {
        followTask = Task.detached { [weak self] in
            var follower = first
            while !Task.isCancelled, self != nil {
                let start = ContinuousClock.now
                do {
                    if let update = try follower.readChanges() { await self?.showFollowed(update) }
                } catch {
                    await self?.stopFollowing(after: error)
                }
                try? await Task.sleep(for: max(interval, start.duration(to: .now) * 4))
            }
        }
    }

    private func showFollowed(_ update: LogUpdate) {
        guard !Task.isCancelled else { return }
        let errorsBefore = log?.errorCount ?? 0
        let isFirstReading = !hasReadFollowedFile && mergedURLs.isEmpty
        hasReadFollowedFile = true
        let firstNewLine = isFirstReading ? max(update.firstLine, log?.entries.last?.id ?? 1) : update.firstLine
        let isRewritten = update.restartsFile && !isFirstReading
        let knownLines = isRewritten ? 0 : log?.awaitedLines(from: firstNewLine).count ?? 0
        show(update)
        if log?.findAwaitedLine(from: firstNewLine, knownCount: knownLines) == true { onAwaitedLine() }
        if update.restartsFile { restoreMarks() }
        if !isOnScreen() { unseenErrors += max((log?.errorCount ?? 0) - errorsBefore, 0) }
    }

    func markErrorsSeen() {
        if unseenErrors > 0 { unseenErrors = 0 }
    }

    private func stopFollowing(after error: Error) {
        guard !Task.isCancelled else { return }
        stopFollowing()
        fileError = "\(title): \(error.localizedDescription)"
    }

    public func stopFollowing() {
        guard isFollowing else { return }
        isFollowing = false
        followTask?.cancel()
        followTask = nil
        stamp = fileURL.flatMap(FileStamp.init)
    }

    func show(_ update: LogUpdate) {
        guard let log else { return }
        rawText.replaceTail(after: update.keptTextLength, with: update.text)
        if let entries = update.entries {
            log.insertMergedEntries(from: update.firstLine, with: entries)
        } else {
            log.replaceRecords(from: update.firstLine, with: update.records)
        }
        if mode != .formatted || isFormattedTextStale {
            isFormattedTextStale = true
        } else if formattedLog == nil {
            updatesDuringFormat.append(update)
        } else {
            showFormatted(update)
        }
        refreshComparison()
    }

    private func showFormatted(_ update: LogUpdate) {
        guard let edit = formattedLog?.replaceRecords(from: update.firstLine, with: update.records) else { return }
        formattedOutput.replaceTail(after: edit.keptLength, with: edit.text)
    }

    public func openDropped(_ url: URL) async {
        if mode == .diff, hasDocument {
            await compare(with: url)
        } else {
            await open(url)
        }
    }

    public func compare(with url: URL) async {
        guard hasDocument else { return }
        do {
            guard let content = try await load(url)?.content else { return }
            defer { ReplacedContent(content).releaseInBackground() }
            await compare(with: content.comparisonSource, named: url.lastPathComponent, error: content.error)
        } catch {
            fileError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func compare(with model: DocumentModel) async {
        await model.waitForParse()
        await compare(with: model.comparisonSource, named: model.title, error: model.error)
    }

    func compare(withPasted text: String?, named name: String = localized("Clipboard")) async {
        let content = await Task.detached { ParsedContent(text: text ?? "") }.value
        await compare(with: content.comparisonSource, named: name, error: content.error)
    }

    private func compare(with other: ComparisonSource?, named title: String, error: JSONParseError?) async {
        guard let source = comparisonSource else { return }
        guard let other else {
            fileError = "\(title): \(ComparisonError.unreadable(error).localizedDescription)"
            return
        }
        let matchesByID = comparison?.matchesByID ?? false
        let (root, diff) = await Task.detached {
            let root = other.root
            return (root, JSONDiff(left: source.root, right: root, matchesByID: matchesByID))
        }.value
        let ignoredKeys = comparison?.ignoredKeys ?? []
        comparison?.releaseInBackground()
        let newComparison = Comparison(title: title, other: root, diff: diff, matchesByID: matchesByID)
        newComparison.ignoredKeys = ignoredKeys
        comparison = newComparison
        isComparisonStale = false
        mode = .diff
        fileError = nil
    }

    public func merge(with url: URL) async {
        guard log != nil else { return }
        do {
            guard let file = try await load(url) else { return }
            defer { ReplacedContent(file.content).releaseInBackground() }
            guard let added = file.content.entries else { throw LogMergeError.notALog }
            stopFollowing()
            guard let log else { return }
            let entries = log.entries
            let urls = mergedURLs.isEmpty ? [fileURL] : mergedURLs
            let (content, text) = try await Task.detached {
                let merged = try LogMerge(entries, with: added, source: urls.count).entries
                return (ParsedContent(entries: merged), String(decoding: LogExport(entries: merged).data, as: UTF8.self))
            }.value
            guard self.log === log else { return }
            let hasRotatedFiles = isRotatedLog && !mergedURLs.isEmpty
            canFollowMerged = commandRun == nil && canFollow && !hasRotatedFiles && url.isFileURL && !file.isCompressed
            isRotatedLog = false
            showMerged(content, text: text, from: urls + [url], settings: log.settings)
        } catch {
            fileError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    private func showMerged(_ content: ParsedContent, text: String, from urls: [URL?], settings: LogSettings) {
        parseTask?.cancel()
        endCommand()
        rawText.replace(with: text)
        isEdited = false
        isCompressed = false
        format = .lines
        fileURL = nil
        mergedURLs = urls
        fileError = nil
        apply(content)
        log?.sourceNames = mergedNames
        log?.settings = settings
    }

    var canAddRotatedFiles: Bool {
        log != nil && fileURL != nil && !isEdited && loading == nil
    }

    func addRotatedFiles() async {
        guard canAddRotatedFiles, let fileURL else { return }
        var name = fileURL.lastPathComponent
        let folder = fileURL.deletingLastPathComponent()
        let ownName = name
        do {
            let names = try await Task.detached {
                let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
                return RotatedLogs.names(rotatedWith: ownName, in: names)
            }.value
            guard names.count > 1 else { throw RotatedLogError.noneFound }
            var files: [(url: URL, isCompressed: Bool, entries: [LogEntry])] = []
            for next in names where next != ownName {
                name = next
                let url = folder.appendingPathComponent(next)
                guard let file = try await load(url) else { return }
                let hasText = file.text.contains { !$0.isWhitespace }
                guard let entries = hasText ? file.content.entries : [] else {
                    ReplacedContent(file.content).releaseInBackground()
                    throw LogMergeError.notALog
                }
                files.append((url, file.isCompressed, entries))
            }
            guard self.fileURL == fileURL, canAddRotatedFiles, let log else { return }
            stopFollowing()
            files.insert((fileURL, isCompressed, log.entries), at: names.firstIndex(of: ownName) ?? files.count)
            let sources = files.map(\.entries)
            let (order, content, text) = await Task.detached {
                let joined = RotatedLogs.joined(sources)
                let text = String(decoding: LogExport(entries: joined.entries).data, as: UTF8.self)
                return (joined.order, ParsedContent(entries: joined.entries), text)
            }.value
            guard self.log === log else { return }
            canFollowMerged = order.last.map { !files[$0].isCompressed } ?? false
            isRotatedLog = true
            showMerged(content, text: text, from: order.map { files[$0].url }, settings: log.settings)
        } catch {
            fileError = "\(name): \(error.localizedDescription)"
        }
    }

    public func dismissFileError() {
        fileError = nil
    }

    public func dismissExportError() {
        exportError = nil
    }

    public func exportLog(to url: URL) async {
        guard let log else { return }
        let shown = log.visibleEntries
        let entries = log.foldsTraces ? log.entries : nil
        await write(to: url) {
            LogExport(entries: entries.map { LogFilter.unfolding(shown, from: $0) } ?? shown).data
        }
    }

    func exportTable(to url: URL) async {
        guard let table else { return }
        let text = await table.csv()
        await write(to: url) { Data("\u{FEFF}\(text)".utf8) }
    }

    private func write(to url: URL, _ data: @escaping @Sendable () -> Data) async {
        guard !isOpenFile(url) else {
            exportError = localized("\(url.lastPathComponent) is the file you are viewing. Choose another name.")
            return
        }
        do {
            try await Task.detached { try data().write(to: url, options: .atomic) }.value
            exportError = nil
        } catch {
            exportError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    private func isOpenFile(_ url: URL) -> Bool {
        guard let identifier = Self.identifier(of: url) else { return false }
        return (mergedURLs + [fileURL]).contains { openURL in
            openURL.flatMap(Self.identifier(of:))?.isEqual(identifier) == true
        }
    }

    private static func identifier(of url: URL) -> (NSCopying & NSSecureCoding & NSObjectProtocol)? {
        let values = try? URL(fileURLWithPath: url.resolvingSymlinksInPath().path)
            .resourceValues(forKeys: [.fileResourceIdentifierKey])
        return values?.fileResourceIdentifier
    }

    public func revealError() {
        guard error != nil else { return }
        mode = .raw
        errorFocusRequest += 1
    }

    public func waitForParse() async {
        await parseTask?.value
        await formatTask?.value
        while let comparisonTask {
            await comparisonTask.value
        }
    }

    func patchText() async -> String? {
        guard let left = jsonValue, let right = comparison?.other else { return nil }
        return await Task.detached { JSONFormatter().string(from: JSONPatch(from: left, to: right).value) }.value
    }

    private var comparisonSource: ComparisonSource? {
        log.map { ComparisonSource.entries($0.entries) } ?? jsonValue.map(ComparisonSource.value)
    }

    func matchComparedItemsByID(_ matchesByID: Bool) {
        guard let comparison, comparison.matchesByID != matchesByID else { return }
        comparison.matchesByID = matchesByID
        refreshComparison()
    }

    private func refreshComparison() {
        isComparisonStale = true
        runComparison()
    }

    private func runComparison() {
        guard mode == .diff, isComparisonStale, comparisonTask == nil else { return }
        guard let comparison, let source = comparisonSource else { return }
        isComparisonStale = false
        comparisonTask = Task { [weak self] in
            let (other, matchesByID) = (comparison.other, comparison.matchesByID)
            let diff = await Task.detached {
                JSONDiff(left: source.root, right: other, matchesByID: matchesByID)
            }.value
            guard let self else { return }
            comparisonTask = nil
            if self.comparison === comparison, !isComparisonStale {
                comparison.show(diff)
            }
            runComparison()
        }
    }

    private func refreshFormattedText() {
        guard mode == .formatted, isFormattedTextStale else { return }
        isFormattedTextStale = false
        formatTask?.cancel()
        formattedLog = nil
        updatesDuringFormat = []
        let formatter = formatter
        if let entries = log?.entries {
            formatTask = Task { [weak self] in
                let (formattedLog, text) = await Task.detached {
                    var formattedLog = FormattedLog(formatter: formatter)
                    let edit = formattedLog.replaceRecords(from: 1, with: entries.lazy.map(\.record))
                    return (formattedLog, edit.text)
                }.value
                guard !Task.isCancelled, let self else { return }
                self.formattedLog = formattedLog
                formattedOutput.replace(with: text)
                for update in updatesDuringFormat { showFormatted(update) }
                updatesDuringFormat = []
            }
        } else if let jsonValue {
            formatTask = Task { [weak self] in
                let text = await Task.detached { formatter.string(from: jsonValue) }.value
                guard !Task.isCancelled else { return }
                self?.formattedOutput.replace(with: text)
            }
        } else {
            formattedOutput.replace(with: "")
        }
    }

    private func refreshTable() {
        guard mode == .table, table == nil, let jsonValue else { return }
        table = TableModel(root: jsonValue, state: tableState)
        tableState = nil
    }

    func showInTree(_ path: TreePath) {
        tree?.show(path)
        mode = .tree
    }

    func showInTree(at location: JSONLocation) {
        guard let path = jsonValue.flatMap(location.path(in:)) else { return }
        showInTree(path)
    }

    func moveCursor(to offset: Int) {
        cursorPlace.move(to: offset, in: text, of: canShowInRaw ? tree : nil)
    }

    private func findCursorPlace() {
        cursorPlace.find(in: text, of: canShowInRaw ? tree : nil)
    }

    var canShowInRaw: Bool {
        jsonValue != nil && !format.isConverted
    }

    func showInRaw(_ path: TreePath) async {
        let (text, revision) = (text, rawText.revision)
        let range = await Task.detached { JSONSource.utf16Range(of: path, in: text) }.value
        guard let range, rawText.revision == revision else { return }
        rawText.request(range)
        mode = .raw
    }

    public var modes: [ViewMode] {
        ViewMode.allCases.filter { $0 != .table || log == nil }
    }

    var canCheckSchema: Bool {
        jsonValue != nil && format != .csv
    }

    var declaredSchemaURL: URL? {
        guard case .string(let text)? = jsonValue?["$schema"], !text.isEmpty,
              let url = URL(string: text, relativeTo: fileURL ?? webURL)?.absoluteURL,
              url.host() != "json-schema.org", url.path().count > 1 else { return nil }
        switch url.scheme?.lowercased() {
        case "http", "https":
            return url
        case "file":
            return fileURL == nil ? nil : url
        default:
            return nil
        }
    }

    func checkSchema(at url: URL) async {
        do {
            checkSchema(try await FileLoading(url: url).file().content, named: url.lastPathComponent)
        } catch {
            fileError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func checkSchema(withPasted text: String?) async {
        checkSchema(await Task.detached { ParsedContent(text: text ?? "") }.value, named: localized("Clipboard"))
    }

    private func checkSchema(_ content: ParsedContent, named name: String) {
        guard let schema = content.value.flatMap(JSONSchema.init(root:)) else {
            fileError = localized("\(name) is not a JSON Schema")
            return
        }
        schemaChecking?.cancel()
        fileError = nil
        let checking = SchemaChecking(schema: schema, name: name)
        checking.check(jsonValue)
        schemaChecking = checking
    }

    func stopSchemaCheck() {
        schemaChecking?.cancel()
        schemaChecking = nil
    }

    private func findDuplicateKeys() {
        duplicateTask?.cancel()
        duplicateKeys = []
        guard let value = jsonValue, format != .csv else { return }
        duplicateTask = Task { [weak self] in
            let search = Task.detached(priority: .utility) { value.duplicateKeys() }
            let found = await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
            guard !Task.isCancelled else { return }
            self?.duplicateKeys = found
        }
    }

    func waitForDuplicateKeys() async {
        await duplicateTask?.value
    }

    func showNextDuplicateKey() {
        guard let first = duplicateKeys.first else { return }
        let shown = mode == .tree ? tree?.selection.flatMap { duplicateKeys.firstIndex(of: $0) } : nil
        let next = shown.map { ($0 + 1) % duplicateKeys.count } ?? 0
        showInTree(duplicateKeys.indices.contains(next) ? duplicateKeys[next] : first)
    }

    private func scheduleParse() {
        parseTask?.cancel()
        let text = text
        let format = format
        parseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let content = await Task.detached { ParsedContent(text: text, format: format) }.value
            guard !Task.isCancelled else { return }
            self?.apply(content, keepsTree: true)
        }
    }

    private func restoreMarks() {
        guard let log, let fileURL, mergedURLs.isEmpty, let markedLines else { return }
        let marked = markedLines.marks(in: log.entries, of: fileURL)
        log.restoreMarks(marked.lines, notes: marked.notes)
        log.onMarksChange = { [weak log] in
            guard let log else { return }
            markedLines.save(log.marks, notes: log.markNotes, in: log.entries, of: fileURL)
        }
    }

    private func apply(_ content: ParsedContent, keepsTree: Bool = false) {
        let state = keepsTree ? tree?.state ?? treeState : nil
        tableState = keepsTree ? table?.state ?? tableState : nil
        ReplacedContent(value: jsonValue, outline: tree?.outline, entries: log?.entries).releaseInBackground()
        parsedValue = Uncompared(value: content.value)
        error = content.error
        hasComments = content.hasComments
        findDuplicateKeys()
        schemaChecking?.check(jsonValue)
        if !keepsTree {
            pinnedValues.removeAll()
        } else if let jsonValue {
            pinnedValues.read(jsonValue)
        }
        tree = content.outline.map(TreeModel.init(outline:))
        if let state { tree?.restore(state) }
        if keepsTree { findCursorPlace() } else { cursorPlace.forget() }
        treeState = tree == nil ? state : nil
        let showsTimeline = log?.showsTimeline ?? false
        let showsGroups = log?.showsGroups ?? false
        log = content.entries.map { LogModel(entries: $0, levelCounts: content.levelCounts) }
        log?.showsTimeline = showsTimeline
        log?.showsGroups = showsGroups
        restoreMarks()
        table = nil
        if log != nil, mode == .table { mode = .tree }
        isFormattedTextStale = true
        refreshFormattedText()
        refreshTable()
        refreshComparison()
    }
}

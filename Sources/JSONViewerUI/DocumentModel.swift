import Foundation
import JSONViewerCore
import Observation

public enum ViewMode: String, CaseIterable, Identifiable, Sendable {
    case tree = "Tree"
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
    let entries: [LogEntry]?
    let levelCounts: [LogLevel: Int]

    var document: ViewerDocument? {
        entries.map { .lines($0.map(\.record)) } ?? value.map(ViewerDocument.json)
    }

    private static let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]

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
            entries = nil
            levelCounts = [:]
            return
        }
        do {
            let parsed = try ViewerDocument(data: data, format: format, onProgress: onProgress)
            error = nil
            switch parsed {
            case .json(let value):
                self.value = value
                outline = TreeOutline(root: value)
                entries = nil
                levelCounts = [:]
            case .lines(let records):
                value = nil
                outline = nil
                let entries = LogEntry.entries(from: records)
                self.entries = entries
                levelCounts = LogModel.levelCounts(of: entries)
            }
        } catch {
            value = nil
            self.error = error as? JSONParseError
            outline = nil
            entries = nil
            levelCounts = [:]
        }
    }
}

private struct ReplacedContent: Sendable {
    private static let delay = Duration.seconds(1)

    let value: JSONValue?
    let outline: TreeOutline?
    let entries: [LogEntry]?

    func releaseInBackground() {
        guard value != nil || entries != nil else { return }
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: Self.delay)
            withExtendedLifetime(self) {}
        }
    }
}

@MainActor
@Observable
public final class DocumentModel {
    public let rawText: TextBuffer
    public let formattedOutput = TextBuffer()

    public var text: String {
        get { rawText.text }
        set {
            guard newValue != rawText.text else { return }
            rawText.replace(with: newValue)
            isEdited = true
            stopFollowing()
            scheduleParse()
        }
    }

    public var formattedText: String {
        formattedOutput.text
    }

    public var mode: ViewMode = .tree {
        didSet {
            refreshFormattedText()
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
    public private(set) var fileError: String?
    public private(set) var errorFocusRequest = 0
    private var parsedValue = Uncompared<JSONValue?>(value: nil)
    public private(set) var error: JSONParseError?
    public private(set) var tree: TreeModel?
    public private(set) var log: LogModel?
    private(set) var comparison: Comparison?

    public private(set) var isFollowing = false
    public private(set) var isEdited = false

    @ObservationIgnored private var followTask: Task<Void, Never>?
    @ObservationIgnored private var format = ViewerDocument.Format.automatic
    @ObservationIgnored private var isFormattedTextStale = true
    @ObservationIgnored private var formattedLog: FormattedLog?
    @ObservationIgnored private var updatesDuringFormat: [LogUpdate] = []
    @ObservationIgnored private var isComparisonStale = false
    @ObservationIgnored private var comparisonTask: Task<Void, Never>?
    @ObservationIgnored private var formatTask: Task<Void, Never>?
    @ObservationIgnored private var parseTask: Task<Void, Never>?

    public init(text: String = "") {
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
        fileURL?.lastPathComponent ?? "JSON Viewer"
    }

    public func open(_ url: URL) async {
        do {
            guard let file = try await load(url) else { return }
            parseTask?.cancel()
            stopFollowing()
            rawText.replace(with: file.text)
            isEdited = false
            format = ViewerDocument.Format(fileName: url.lastPathComponent)
            fileURL = url
            fileError = nil
            apply(file.content)
        } catch {
            fileError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    public func cancelLoading() {
        loading?.cancel()
        loading = nil
    }

    private func load(_ url: URL) async throws -> LoadedFile? {
        cancelLoading()
        let loading = FileLoading(url: url)
        self.loading = loading
        defer { if self.loading === loading { self.loading = nil } }
        do {
            let file = try await loading.file()
            return self.loading === loading ? file : nil
        } catch {
            guard self.loading === loading, !(error is CancellationError) else { return nil }
            throw error
        }
    }

    public var canFollow: Bool {
        fileURL != nil && log != nil && !isEdited
    }

    public func startFollowing(interval: Duration = .milliseconds(500)) {
        guard canFollow, !isFollowing, let fileURL else { return }
        isFollowing = true
        followTask = Task { [weak self] in
            var follower = LogFollower(url: fileURL)
            while !Task.isCancelled {
                let current = follower
                let result = await Task.detached { () -> Result<(LogFollower, LogUpdate?), Error> in
                    var next = current
                    return Result { try next.readChanges() }.map { (next, $0) }
                }.value
                guard !Task.isCancelled, self != nil else { return }
                switch result {
                case .success(let (next, update)):
                    follower = next
                    if let update { self?.show(update) }
                case .failure(let error):
                    self?.stopFollowing()
                    self?.fileError = "\(fileURL.lastPathComponent): \(error.localizedDescription)"
                }
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stopFollowing() {
        guard isFollowing else { return }
        isFollowing = false
        followTask?.cancel()
        followTask = nil
    }

    func show(_ update: LogUpdate) {
        guard let log else { return }
        rawText.replaceTail(after: update.keptTextLength, with: update.text)
        log.replaceRecords(from: update.firstLine, with: update.records)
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
        guard let root = document?.rootValue else { return }
        do {
            guard let content = try await load(url)?.content else { return }
            let comparison = try await Task.detached {
                guard let other = content.document?.rootValue else {
                    throw ComparisonError.unreadable(content.error)
                }
                return Comparison(
                    title: url.lastPathComponent,
                    other: other,
                    diff: JSONDiff(left: root, right: other)
                )
            }.value
            self.comparison = comparison
            isComparisonStale = false
            mode = .diff
            fileError = nil
        } catch {
            fileError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    public func dismissFileError() {
        fileError = nil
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

    private func refreshComparison() {
        isComparisonStale = true
        runComparison()
    }

    private func runComparison() {
        guard mode == .diff, isComparisonStale, comparisonTask == nil else { return }
        guard let comparison, let root = document?.rootValue else { return }
        isComparisonStale = false
        comparisonTask = Task { [weak self] in
            let diff = await Task.detached { JSONDiff(left: root, right: comparison.other) }.value
            guard let self else { return }
            comparisonTask = nil
            if self.comparison?.id == comparison.id, !isComparisonStale {
                self.comparison?.diff = diff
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

    private func scheduleParse() {
        parseTask?.cancel()
        let text = text
        let format = format
        parseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let content = await Task.detached { ParsedContent(text: text, format: format) }.value
            guard !Task.isCancelled else { return }
            self?.apply(content)
        }
    }

    private func apply(_ content: ParsedContent) {
        ReplacedContent(value: jsonValue, outline: tree?.outline, entries: log?.entries).releaseInBackground()
        parsedValue = Uncompared(value: content.value)
        error = content.error
        tree = content.outline.map(TreeModel.init(outline:))
        log = content.entries.map { LogModel(entries: $0, levelCounts: content.levelCounts) }
        isFormattedTextStale = true
        refreshFormattedText()
        refreshComparison()
    }
}

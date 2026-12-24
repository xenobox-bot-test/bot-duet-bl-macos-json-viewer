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

struct LoadedFile: Sendable {
    let text: String
    let content: ParsedContent

    init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        text = String(decoding: data, as: UTF8.self)
        content = ParsedContent(data: data, format: ViewerDocument.Format(fileExtension: url.pathExtension))
    }
}

struct ParsedContent: Sendable {
    let document: ViewerDocument?
    let error: JSONParseError?
    let outline: TreeOutline?
    let entries: [LogEntry]?

    private static let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]

    init(text: String, format: ViewerDocument.Format = .automatic) {
        self.init(data: Data(text.utf8), format: format)
    }

    init(data: Data, format: ViewerDocument.Format) {
        guard data.contains(where: { !ParsedContent.whitespace.contains($0) }) else {
            document = nil
            error = nil
            outline = nil
            entries = nil
            return
        }
        do {
            let parsed = try ViewerDocument(data: data, format: format)
            document = parsed
            error = nil
            switch parsed {
            case .json(let value):
                outline = TreeOutline(root: value)
                entries = nil
            case .lines(let records):
                outline = nil
                entries = records.map(LogEntry.init(record:))
            }
        } catch {
            document = nil
            self.error = error as? JSONParseError
            outline = nil
            entries = nil
        }
    }
}

@MainActor
@Observable
public final class DocumentModel {
    public var text: String {
        didSet {
            guard !isLoadingFile, text != oldValue else { return }
            scheduleParse()
        }
    }

    public var mode: ViewMode = .tree {
        didSet { refreshFormattedText() }
    }

    public var formatter = JSONFormatter() {
        didSet {
            guard formatter != oldValue else { return }
            isFormattedTextStale = true
            refreshFormattedText()
        }
    }

    public private(set) var fileURL: URL?
    public private(set) var fileError: String?
    public private(set) var errorFocusRequest = 0
    public private(set) var document: ViewerDocument?
    public private(set) var error: JSONParseError?
    public private(set) var tree: TreeModel?
    public private(set) var log: LogModel?
    public private(set) var formattedText = ""
    private(set) var comparison: Comparison?

    @ObservationIgnored private var isLoadingFile = false
    @ObservationIgnored private var format = ViewerDocument.Format.automatic
    @ObservationIgnored private var isFormattedTextStale = true
    @ObservationIgnored private var comparisonTask: Task<Void, Never>?
    @ObservationIgnored private var formatTask: Task<Void, Never>?
    @ObservationIgnored private var parseTask: Task<Void, Never>?

    public init(text: String = "") {
        self.text = text
        apply(ParsedContent(text: text))
    }

    public var activeTree: TreeModel? {
        log?.tree ?? tree
    }

    public var title: String {
        fileURL?.lastPathComponent ?? "JSON Viewer"
    }

    public func open(_ url: URL) async {
        parseTask?.cancel()
        do {
            let file = try await Task.detached { try LoadedFile(url: url) }.value
            isLoadingFile = true
            text = file.text
            isLoadingFile = false
            format = ViewerDocument.Format(fileExtension: url.pathExtension)
            fileURL = url
            fileError = nil
            apply(file.content)
        } catch {
            fileError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    public func openDropped(_ url: URL) async {
        if mode == .diff, document != nil {
            await compare(with: url)
        } else {
            await open(url)
        }
    }

    public func compare(with url: URL) async {
        guard let root = document?.rootValue else { return }
        do {
            let comparison = try await Task.detached {
                let content = try LoadedFile(url: url).content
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
        await comparisonTask?.value
    }

    private func refreshComparison() {
        comparisonTask?.cancel()
        guard let comparison, let root = document?.rootValue else { return }
        comparisonTask = Task { [weak self] in
            let diff = await Task.detached { JSONDiff(left: root, right: comparison.other) }.value
            guard !Task.isCancelled else { return }
            self?.comparison = Comparison(title: comparison.title, other: comparison.other, diff: diff)
        }
    }

    private func refreshFormattedText() {
        guard mode == .formatted, isFormattedTextStale else { return }
        isFormattedTextStale = false
        formatTask?.cancel()
        guard let document else {
            formattedText = ""
            return
        }
        let formatter = formatter
        formatTask = Task { [weak self] in
            let output = await Task.detached { document.formatted(with: formatter) }.value
            guard !Task.isCancelled else { return }
            self?.formattedText = output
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
        document = content.document
        error = content.error
        tree = content.outline.map(TreeModel.init(outline:))
        log = content.entries.map(LogModel.init(entries:))
        isFormattedTextStale = true
        refreshFormattedText()
        refreshComparison()
    }
}

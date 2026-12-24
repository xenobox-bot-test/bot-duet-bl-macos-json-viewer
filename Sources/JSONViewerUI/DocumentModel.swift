import Foundation
import JSONViewerCore
import Observation

public enum ViewMode: String, CaseIterable, Identifiable, Sendable {
    case tree = "Tree"
    case formatted = "Formatted"
    case raw = "Raw"

    public var id: String {
        rawValue
    }
}

struct ParsedContent: Sendable {
    let document: ViewerDocument?
    let error: JSONParseError?
    let outline: TreeOutline?

    init(text: String) {
        guard text.contains(where: { !$0.isWhitespace }) else {
            document = nil
            error = nil
            outline = nil
            return
        }
        do {
            let parsed = try ViewerDocument(data: Data(text.utf8))
            document = parsed
            error = nil
            outline = TreeOutline(root: parsed.treeRoot)
        } catch {
            document = nil
            self.error = error as? JSONParseError
            outline = nil
        }
    }
}

extension ViewerDocument {
    var treeRoot: JSONValue {
        switch self {
        case .json(let value):
            return value
        case .lines(let records):
            return .array(records.map { $0.value ?? .string($0.rawText) })
        }
    }
}

@MainActor
@Observable
public final class DocumentModel {
    public var text: String {
        didSet {
            guard text != oldValue else { return }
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

    public var selection: TreePath?
    public private(set) var document: ViewerDocument?
    public private(set) var error: JSONParseError?
    public private(set) var outline: TreeOutline?
    public private(set) var formattedText = ""

    @ObservationIgnored private var isFormattedTextStale = true
    @ObservationIgnored private var formatTask: Task<Void, Never>?
    @ObservationIgnored private var parseTask: Task<Void, Never>?

    public init(text: String = "") {
        self.text = text
        apply(ParsedContent(text: text))
    }

    public var selectedLocation: JSONLocation? {
        selection.flatMap { outline?.location(of: $0) }
    }

    public func toggle(_ path: TreePath) {
        outline?.toggle(path)
    }

    public func setSelectionExpanded(_ expanded: Bool) {
        guard let selection else { return }
        outline?.setExpanded(expanded, at: selection)
    }

    public func expandAll() {
        outline?.expandAll()
    }

    public func collapseAll() {
        outline?.collapseAll()
    }

    public func waitForParse() async {
        await parseTask?.value
        await formatTask?.value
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
        parseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let content = await Task.detached { ParsedContent(text: text) }.value
            guard !Task.isCancelled else { return }
            self?.apply(content)
        }
    }

    private func apply(_ content: ParsedContent) {
        document = content.document
        error = content.error
        outline = content.outline
        selection = nil
        isFormattedTextStale = true
        refreshFormattedText()
    }
}

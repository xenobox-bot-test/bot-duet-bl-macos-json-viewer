import JSONViewerCore
import Observation

@MainActor
@Observable
public final class TreeModel {
    public var selection: TreePath?
    public private(set) var outline: TreeOutline
    public private(set) var outlineRevision = 0
    public private(set) var matches: [TreePath] = []
    public private(set) var currentMatch: Int?

    public var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            scheduleSearch()
        }
    }

    @ObservationIgnored var scrollPlace: ScrollPlace?
    @ObservationIgnored var showsSelectionInCenter = false
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    public init(outline: TreeOutline) {
        self.outline = outline
    }

    public var selectedLocation: JSONLocation? {
        selection.flatMap { outline.location(of: $0) }
    }

    public var searchSummary: String {
        guard !matches.isEmpty else { return "No matches" }
        let total = matches.count == TreeSearch.defaultLimit ? "\(matches.count)+" : "\(matches.count)"
        guard let currentMatch else { return total }
        return "\(currentMatch + 1) of \(total)"
    }

    public func toggle(_ path: TreePath) {
        change { $0.toggle(path) }
    }

    public func setSelectionExpanded(_ expanded: Bool) {
        guard let selection else { return }
        change { $0.setExpanded(expanded, at: selection) }
    }

    public func expandAll() {
        change { $0.expandAll() }
    }

    public func collapseAll() {
        change { $0.collapseAll() }
    }

    func show(_ path: TreePath) {
        change { $0.reveal(path) }
        selection = path
        showsSelectionInCenter = true
    }

    public func selectNextMatch() {
        selectMatch(currentMatch.map { ($0 + 1) % max(matches.count, 1) } ?? 0)
    }

    public func selectPreviousMatch() {
        selectMatch(currentMatch.map { ($0 + matches.count - 1) % max(matches.count, 1) } ?? matches.count - 1)
    }

    public func waitForSearch() async {
        await searchTask?.value
    }

    public func valueText(at path: TreePath) -> String? {
        guard let value = outline.value(at: path) else { return nil }
        return value.scalarText ?? JSONFormatter().string(from: value)
    }

    public func pathText(at path: TreePath) -> String? {
        outline.location(of: path)?.description
    }

    public func keyText(at path: TreePath) -> String? {
        guard case .key(let key)? = outline.location(of: path)?.components.last else { return nil }
        return key
    }

    private func change(_ edit: (inout TreeOutline) -> Void) {
        edit(&outline)
        outlineRevision += 1
    }

    private func selectMatch(_ index: Int) {
        guard matches.indices.contains(index) else { return }
        currentMatch = index
        change { $0.reveal(matches[index]) }
        selection = matches[index]
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let search = TreeSearch(query: searchText)
        let root = outline.root
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let paths = await Task.detached { search.paths(in: root) }.value
            guard !Task.isCancelled else { return }
            self?.show(paths)
        }
    }

    private func show(_ paths: [TreePath]) {
        matches = paths
        currentMatch = nil
        selectMatch(0)
    }
}

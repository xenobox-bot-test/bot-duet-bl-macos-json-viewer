import Foundation
import JSONViewerCore
import Observation

struct TreeState {
    let expansion: TreeExpansion?
    let selection: JSONLocation?
    let searchText: String
    let showsOnlyMatches: Bool
    let scrollPlace: ScrollPlace?
    let history: TreeHistory
}

@MainActor
@Observable
public final class TreeModel {
    public var selection: TreePath?
    public private(set) var outline: TreeOutline
    public private(set) var outlineRevision = 0
    public private(set) var matches: [TreePath] = []
    public private(set) var currentMatch: Int?
    public private(set) var searchError: JSONPathError?
    var history = TreeHistory()

    public var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            keepsSelectionAfterSearch = false
            scheduleSearch()
        }
    }

    public var showsOnlyMatches = false {
        didSet {
            guard showsOnlyMatches != oldValue else { return }
            filterRows()
        }
    }

    @ObservationIgnored var scrollPlace: ScrollPlace?
    @ObservationIgnored var showsSelectionInCenter = false
    @ObservationIgnored private(set) var isRestored = false
    @ObservationIgnored private var keepsSelectionAfterSearch = false
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    public init(outline: TreeOutline) {
        self.outline = outline
    }

    public var selectedLocation: JSONLocation? {
        selection.flatMap { outline.location(of: $0) }
    }

    var selectedValue: JSONValue? {
        selection.flatMap { outline.value(at: $0) }
    }

    public var isPathSearch: Bool {
        searchText.hasPrefix("$")
    }

    var highlightedText: String {
        isPathSearch ? "" : searchText
    }

    public func matchesText() async -> String {
        let root = outline.root
        let paths = matches
        return await Task.detached {
            JSONFormatter().string(from: .array(paths.compactMap { root.value(at: $0) }))
        }.value
    }

    var hasObjectMatches: Bool {
        matches.contains { outline.value(at: $0)?.isObject == true }
    }

    public var searchSummary: String {
        guard !matches.isEmpty else { return localized("No matches") }
        let total = matches.count == TreeSearch.defaultLimit ? "\(matches.count)+" : "\(matches.count)"
        guard let currentMatch else { return total }
        return localized("\(currentMatch + 1) of \(total)")
    }

    public func toggle(_ path: TreePath) {
        change { $0.toggle(path) }
    }

    public func setSelectionExpanded(_ expanded: Bool) {
        guard let selection else { return }
        change { $0.setExpanded(expanded, at: selection) }
    }

    func setExpanded(_ expanded: Bool, inside path: TreePath) {
        change { outline in
            if expanded {
                outline.expandAll(in: path)
            } else {
                outline.collapseAll(in: path)
            }
        }
    }

    func expand(toLevel level: Int) {
        change { $0.expandAll(levels: level) }
    }

    func expand(_ path: TreePath) {
        change { $0.setExpanded(true, at: path) }
    }

    public func expandAll() {
        change { $0.expandAll() }
    }

    public func collapseAll() {
        change { $0.collapseAll() }
    }

    func show(_ path: TreePath) {
        if path != selection { history.leave(selectedLocation) }
        move(to: path)
    }

    func move(to path: TreePath) {
        showsOnlyMatches = false
        change { $0.reveal(path) }
        selection = path
        showsSelectionInCenter = true
    }

    var state: TreeState {
        TreeState(
            expansion: outline.expansion,
            selection: selectedLocation,
            searchText: searchText,
            showsOnlyMatches: showsOnlyMatches,
            scrollPlace: scrollPlace,
            history: history
        )
    }

    func restore(_ state: TreeState) {
        isRestored = true
        history = state.history
        if let expansion = state.expansion { change { $0.expand(like: expansion) } }
        if let path = state.selection?.path(in: outline.root) {
            change { $0.reveal(path) }
            selection = path
        }
        showsOnlyMatches = state.showsOnlyMatches
        searchText = state.searchText
        keepsSelectionAfterSearch = true
        scrollPlace = state.scrollPlace.map { place in
            ScrollPlace(
                origin: place.origin,
                textSize: place.textSize,
                revision: outlineRevision,
                selection: selection
            )
        }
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

    func condition(at path: TreePath, isEqual: Bool) -> String? {
        guard let value = outline.value(at: path) else { return nil }
        return outline.location(of: path)?.condition(value, isEqual: isEqual)
    }

    public func pathText(at path: TreePath) -> String? {
        outline.location(of: path)?.description
    }

    public func keyText(at path: TreePath) -> String? {
        guard case .key(let key)? = outline.location(of: path)?.components.last else { return nil }
        return key
    }

    func typeText(at path: TreePath, in language: TypeSketch.Language) async -> String? {
        guard let value = outline.value(at: path), value.isContainer else { return nil }
        let name = keyText(at: path) ?? "Root"
        return await Task.detached { TypeSketch(of: value, named: name).code(in: language) }.value
    }

    func yamlText(at path: TreePath) async -> String? {
        guard let value = outline.value(at: path) else { return nil }
        return await Task.detached { YAMLFormatter().string(from: value) }.value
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
        let find: @Sendable (JSONValue) -> [TreePath]
        do {
            if isPathSearch {
                find = try TreeModel.pathSearch(searchText)
            } else {
                let search = TreeSearch(query: searchText)
                find = { search.paths(in: $0) }
            }
            searchError = nil
        } catch {
            searchError = error as? JSONPathError
            matches = []
            currentMatch = nil
            filterRows()
            return
        }
        let root = outline.root
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let paths = await Task.detached { find(root) }.value
            guard !Task.isCancelled else { return }
            self?.show(paths)
        }
    }

    private static func pathSearch(_ text: String) throws -> @Sendable (JSONValue) -> [TreePath] {
        let query = try JSONPathQuery(text.trimmingCharacters(in: .whitespaces))
        return { root in
            query.evaluate(root, limit: TreeSearch.defaultLimit).compactMap { $0.location.path(in: root) }
        }
    }

    private func show(_ paths: [TreePath]) {
        matches = paths
        currentMatch = nil
        filterRows()
        if keepsSelectionAfterSearch {
            keepsSelectionAfterSearch = false
            currentMatch = selection.flatMap { paths.firstIndex(of: $0) }
        } else {
            selectMatch(0)
        }
    }

    private func filterRows() {
        let isFiltered = showsOnlyMatches && !searchText.isEmpty && searchError == nil
        guard isFiltered || outline.isFiltered else { return }
        change { outline in
            if isFiltered {
                outline.showOnly(matches)
            } else {
                outline.showEverything()
                if let selection { outline.reveal(selection) }
            }
        }
    }
}

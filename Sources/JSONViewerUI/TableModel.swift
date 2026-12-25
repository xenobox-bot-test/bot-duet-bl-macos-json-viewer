import JSONViewerCore
import Observation

@MainActor
@Observable
final class TableModel {
    struct Sorting: Equatable {
        let column: JSONTable.Column
        let ascending: Bool
    }

    private(set) var sources: [JSONTableSource] = []
    private(set) var source: JSONTableSource?
    private(set) var table: JSONTable?
    private(set) var sorting: Sorting?
    private(set) var columnSummary: JSONColumnSummary?
    private(set) var revision = 0
    private(set) var isLoading = true
    var filterText = "" {
        didSet {
            guard filterText != oldValue else { return }
            refreshOrder(after: .milliseconds(80))
        }
    }

    @ObservationIgnored private(set) var order: [Int]?
    @ObservationIgnored private let root: JSONValue
    @ObservationIgnored private var task: Task<Void, Never>?

    init(root: JSONValue) {
        self.root = root
        task = Task { [weak self] in
            let sources = await Task.detached { JSONTableSource.sources(in: root) }.value
            guard !Task.isCancelled, let self else { return }
            self.sources = sources
            await load(sources.first)
        }
    }

    var rowCount: Int {
        order?.count ?? table?.elements.count ?? 0
    }

    var isEmpty: Bool {
        revision < 1 || rowCount == 0
    }

    var summary: String {
        guard let table else { return "" }
        let shown = revision >= 0 && rowCount < table.elements.count ? "\(rowCount) of " : ""
        let columns = table.hiddenColumnCount > 0
            ? "first \(table.columns.count) of \(table.columns.count + table.hiddenColumnCount) columns"
            : "\(table.columns.count) columns"
        return "\(shown)\(table.elements.count) rows, \(columns)"
    }

    func element(at row: Int) -> Int? {
        guard row >= 0, row < rowCount else { return nil }
        return order.map { $0[row] } ?? row
    }

    func select(_ id: JSONTableSource.ID) {
        guard id != source?.id, let source = sources.first(where: { $0.id == id }) else { return }
        task?.cancel()
        task = Task { [weak self] in await self?.load(source) }
    }

    private func load(_ source: JSONTableSource?) async {
        isLoading = true
        self.source = source
        let root = root
        let table = await Task.detached { source?.value(in: root).flatMap { JSONTable($0) } }.value
        guard !Task.isCancelled else { return }
        self.table = table
        sorting = nil
        order = nil
        columnSummary = nil
        filterText = ""
        isLoading = false
        revision += 1
    }

    func sort(_ sorting: Sorting?) {
        guard table != nil, !isLoading, sorting != self.sorting else { return }
        self.sorting = sorting
        refreshOrder()
    }

    private func refreshOrder(after delay: Duration = .zero) {
        guard let table, !isLoading else { return }
        let sorting = sorting
        let query = filterText
        task?.cancel()
        task = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let order = await Task.detached {
                let sorted = sorting.map { table.order(by: $0.column, ascending: $0.ascending) }
                guard !query.isEmpty else { return sorted }
                return sorted.map { table.rows($0, containing: query) }
                    ?? table.rows(table.elements.indices, containing: query)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.order = order
            revision += 1
            guard let sorting, let order else {
                columnSummary = nil
                return
            }
            let summary = await Task.detached { JSONColumnSummary(of: sorting.column, in: table, rows: order) }.value
            guard !Task.isCancelled else { return }
            columnSummary = summary
        }
    }

    func csv(rows: [Int]? = nil) async -> String {
        await text(as: .csv, rows: rows)
    }

    func text(as format: JSONTable.TextFormat, rows: [Int]? = nil) async -> String {
        guard let table else { return "" }
        let elements = rows.map { $0.compactMap(element(at:)) } ?? order ?? Array(table.elements.indices)
        return await Task.detached { table.text(rows: elements, as: format) }.value
    }

    func path(ofRow row: Int) -> TreePath? {
        guard let source, let element = element(at: row) else { return nil }
        return source.path + [element]
    }

    func waitForTable() async {
        await task?.value
    }
}

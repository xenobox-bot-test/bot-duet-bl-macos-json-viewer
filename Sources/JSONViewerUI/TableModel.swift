import Foundation
import JSONViewerCore
import Observation

struct TableState: Sendable {
    let source: JSONLocation?
    let sorting: TableModel.Sorting?
    let earlierSortings: [TableModel.Sorting]
    let filterText: String
    let conditions: [JSONTable.Condition]
    let hiddenColumns: Set<JSONTable.Column>
    let scrollOrigin: CGPoint?
}

@MainActor
@Observable
final class TableModel {
    struct Sorting: Equatable, Sendable {
        let column: JSONTable.Column
        let ascending: Bool
    }

    private static let mostEarlierSortings = 2

    private(set) var sources: [JSONTableSource] = []
    private(set) var source: JSONTableSource?
    private(set) var table: JSONTable?
    private(set) var sorting: Sorting?
    private(set) var earlierSortings: [Sorting] = []
    private(set) var columnSummary: JSONColumnSummary?
    private(set) var hiddenColumns: Set<JSONTable.Column> = []
    private(set) var conditions: [JSONTable.Condition] = []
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
    @ObservationIgnored private var pendingState: TableState?
    @ObservationIgnored var scrollOrigin: CGPoint?

    init(root: JSONValue, state: TableState? = nil) {
        self.root = root
        pendingState = state
        task = Task { [weak self] in
            let sources = await Task.detached { JSONTableSource.sources(in: root) }.value
            guard !Task.isCancelled, let self else { return }
            self.sources = sources
            let kept = sources.first { $0.location == state?.source }
            await load(kept ?? sources.first, state: kept == nil ? nil : state)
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
        let rows = revision >= 0 && rowCount < table.elements.count
            ? localized("\(rowCount) of \(table.elements.count) rows")
            : localized("\(table.elements.count) rows")
        let columns = table.hiddenColumnCount > 0
            ? localized("first \(table.columns.count) of \(table.columns.count + table.hiddenColumnCount) columns")
            : hiddenColumns.isEmpty ? localized("\(table.columns.count) columns")
            : localized("\(shownColumns.count) of \(table.columns.count) columns")
        guard let sorting, !earlierSortings.isEmpty else { return "\(rows), \(columns)" }
        let names = ([sorting] + earlierSortings).map(\.column.name).joined(separator: " › ")
        let order = localized("sorted by \(names)")
        return "\(rows), \(columns), \(order)"
    }

    var shownColumns: [JSONTable.Column] {
        table?.columns.filter { !hiddenColumns.contains($0) } ?? []
    }

    func setColumn(_ column: JSONTable.Column, isShown: Bool) {
        if isShown {
            hiddenColumns.remove(column)
        } else if shownColumns.count > 1 {
            hiddenColumns.insert(column)
        }
    }

    func add(_ condition: JSONTable.Condition) {
        guard !conditions.contains(condition) else { return }
        conditions.append(condition)
        refreshOrder()
    }

    func remove(_ condition: JSONTable.Condition) {
        guard conditions.contains(condition) else { return }
        conditions.removeAll { $0 == condition }
        refreshOrder()
    }

    func values(of column: JSONTable.Column) async -> LogFieldValues? {
        guard let table else { return nil }
        let rows = order ?? Array(table.elements.indices)
        return await Task.detached { LogFieldValues(of: column, in: table, rows: rows) }.value
    }

    func distribution(of column: JSONTable.Column) async -> NumberDistribution? {
        guard let table else { return nil }
        let rows = order ?? Array(table.elements.indices)
        return await Task.detached { table.distribution(of: column, rows: rows) }.value
    }

    func groupsText(by column: JSONTable.Column) async -> String {
        guard let table else { return "" }
        let rows = order ?? Array(table.elements.indices)
        return await Task.detached { JSONFormatter().string(from: table.grouped(by: column, rows: rows)) + "\n" }.value
    }

    func showAllColumns() {
        hiddenColumns = []
    }

    func element(at row: Int) -> Int? {
        guard row >= 0, row < rowCount else { return nil }
        return order.map { $0[row] } ?? row
    }

    func select(_ id: JSONTableSource.ID) {
        guard id != source?.id, let source = sources.first(where: { $0.id == id }) else { return }
        task?.cancel()
        pendingState = nil
        task = Task { [weak self] in await self?.load(source) }
    }

    var state: TableState {
        pendingState ?? TableState(
            source: source?.location,
            sorting: sorting,
            earlierSortings: earlierSortings,
            filterText: filterText,
            conditions: conditions,
            hiddenColumns: hiddenColumns,
            scrollOrigin: scrollOrigin
        )
    }

    private nonisolated static func order(
        of table: JSONTable,
        by sorting: Sorting?,
        then earlierSortings: [Sorting],
        meeting conditions: [JSONTable.Condition],
        containing query: String
    ) -> [Int]? {
        let sorted = sorting.map { sorting in
            let earlierOrder = earlierSortings.reversed().reduce(nil as [Int]?) { order, earlier in
                table.order(by: earlier.column, ascending: earlier.ascending, after: order)
            }
            return table.order(by: sorting.column, ascending: sorting.ascending, after: earlierOrder)
        }
        guard !query.isEmpty || !conditions.isEmpty else { return sorted }
        let rows = table.rows(sorted ?? Array(table.elements.indices), meeting: conditions)
        return query.isEmpty ? rows : table.rows(rows, containing: query)
    }

    private func load(_ source: JSONTableSource?, state: TableState? = nil) async {
        isLoading = true
        self.source = source
        let root = root
        let query = state?.filterText ?? ""
        let (table, sorting, earlierSortings, conditions, order) = await Task.detached {
            () -> (JSONTable?, Sorting?, [Sorting], [JSONTable.Condition], [Int]?) in
            guard let table = source?.value(in: root).flatMap({ JSONTable($0) }) else { return (nil, nil, [], [], nil) }
            let sorting = state?.sorting.flatMap { table.columns.contains($0.column) ? $0 : nil }
            let conditions = state?.conditions.filter { table.columns.contains($0.column) } ?? []
            let earlier = sorting == nil ? [] : state?.earlierSortings.filter { table.columns.contains($0.column) } ?? []
            let order = TableModel.order(of: table, by: sorting, then: earlier, meeting: conditions, containing: query)
            return (table, sorting, earlier, conditions, order)
        }.value
        guard !Task.isCancelled else { return }
        pendingState = nil
        scrollOrigin = state?.scrollOrigin
        self.table = table
        self.sorting = sorting
        self.earlierSortings = earlierSortings
        self.conditions = conditions
        self.order = order
        let hidden = state?.hiddenColumns.intersection(table?.columns ?? []) ?? []
        hiddenColumns = hidden.count < table?.columns.count ?? 0 ? hidden : []
        columnSummary = nil
        filterText = query
        isLoading = false
        revision += 1
        await summarizeColumn()
    }

    func sort(_ sorting: Sorting?) {
        guard table != nil, !isLoading, sorting != self.sorting else { return }
        if let sorting, let current = self.sorting {
            if current.column != sorting.column {
                let others = ([current] + earlierSortings).filter { $0.column != sorting.column }
                earlierSortings = Array(others.prefix(TableModel.mostEarlierSortings))
            }
        } else {
            earlierSortings = []
        }
        self.sorting = sorting
        refreshOrder()
    }

    private func refreshOrder(after delay: Duration = .zero) {
        guard let table, !isLoading else { return }
        let sorting = sorting
        let earlierSortings = earlierSortings
        let conditions = conditions
        let query = filterText
        task?.cancel()
        task = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let order = await Task.detached {
                TableModel.order(of: table, by: sorting, then: earlierSortings, meeting: conditions, containing: query)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.order = order
            revision += 1
            await summarizeColumn()
        }
    }

    private func summarizeColumn() async {
        guard let table, let sorting, let order else {
            columnSummary = nil
            return
        }
        let summary = await Task.detached { JSONColumnSummary(of: sorting.column, in: table, rows: order) }.value
        guard !Task.isCancelled else { return }
        columnSummary = summary
    }

    func csv(rows: [Int]? = nil) async -> String {
        await text(as: .csv, rows: rows)
    }

    func text(as format: JSONTable.TextFormat, rows: [Int]? = nil) async -> String {
        guard let table else { return "" }
        let elements = rows.map { $0.compactMap(element(at:)) } ?? order ?? Array(table.elements.indices)
        let columns = shownColumns
        return await Task.detached { table.text(rows: elements, columns: columns, as: format) }.value
    }

    func path(ofRow row: Int) -> TreePath? {
        guard let source, let element = element(at: row) else { return nil }
        return source.path + [element]
    }

    func path(ofRow row: Int, column: JSONTable.Column) -> TreePath? {
        guard let path = path(ofRow: row), let element = element(at: row).flatMap({ table?.elements[$0] }),
              let inner = JSONLocation(components: column.path.map { .key($0) }).path(in: element) else { return nil }
        return path + inner
    }

    func waitForTable() async {
        await task?.value
    }
}

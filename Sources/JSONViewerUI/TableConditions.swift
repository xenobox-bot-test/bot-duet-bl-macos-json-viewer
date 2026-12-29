import JSONViewerCore
import SwiftUI

extension JSONTable.Condition {
    var title: String {
        if let range { return "\(column.name): \(NumberHistogram.title(of: range))" }
        let text = value == .string("") ? localized("(empty)") : value.scalarText ?? ""
        return "\(column.name) \(isEqual ? "=" : "≠") \(text)"
    }
}

struct TableConditionsBar: View {
    let model: TableModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.conditions, id: \.self) { condition in
                    Button { model.remove(condition) } label: {
                        Label(condition.title, systemImage: "xmark.circle.fill")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 260)
                    }
                    .help("Remove this condition")
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }
}

struct ColumnValuesButton: View {
    let model: TableModel
    @State private var isShown = false

    var body: some View {
        Button("Column Values", systemImage: "list.number") { isShown.toggle() }
            .labelStyle(.iconOnly)
            .help("Count the values of a column")
            .popover(isPresented: $isShown, arrowEdge: .bottom) { ColumnValuesView(model: model) }
    }
}

struct ColumnValuesView: View {
    private struct Request: Equatable {
        let column: JSONTable.Column?
        let revision: Int
    }

    let model: TableModel
    @State private var column: JSONTable.Column?
    @State private var values: LogFieldValues?
    @State private var distribution: NumberDistribution?
    @Environment(\.openText) private var openText

    init(model: TableModel) {
        self.model = model
        _column = State(initialValue: model.sorting?.column ?? model.shownColumns.first)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Column", selection: $column) {
                ForEach(model.shownColumns) { choice in
                    Text(choice.name).tag(JSONTable.Column?.some(choice))
                }
            }
            if let values, let column {
                Text(ColumnValuesView.summary(of: values))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let distribution {
                    NumberHistogram(distribution: distribution) { model.add(JSONTable.Condition(column: column, range: $0)) }
                }
                list(values, of: column)
                if let openText {
                    Button("Compare These Groups in New Tab", systemImage: "tablecells.badge.ellipsis") {
                        Task { openText(await model.groupsText(by: column), as: .table) }
                    }
                    .disabled(model.rowCount == 0)
                    .help("One row for each value, with the average, median, largest and total of every number column")
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(12)
        .frame(width: 340, height: 440)
        .onChange(of: column) { distribution = nil }
        .task(id: Request(column: column, revision: model.revision)) {
            guard let column else { return }
            let values = await model.values(of: column)
            let distribution = await model.distribution(of: column)
            guard !Task.isCancelled else { return }
            self.values = values
            self.distribution = distribution
        }
    }

    static func summary(of values: LogFieldValues) -> String {
        values.items.count < values.distinctCount
            ? localized("top \(values.items.count) of \(values.distinctCount) values in \(values.lineCount) rows")
            : localized("\(values.distinctCount) values in \(values.lineCount) rows")
    }

    private func list(_ values: LogFieldValues, of column: JSONTable.Column) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(values.items) { item in
                    Button { add(item, of: column, isEqual: true) } label: {
                        ValueCountRow(item: item, share: values.share(of: item))
                    }
                    .buttonStyle(.plain)
                    .help("Show only these rows")
                    .contextMenu {
                        Button("Show Only These Rows") { add(item, of: column, isEqual: true) }
                        Button("Hide These Rows") { add(item, of: column, isEqual: false) }
                        Button("Copy Value") { Clipboard.copy(item.value.scalarText ?? "") }
                    }
                }
            }
        }
    }

    private func add(_ item: LogFieldValues.Item, of column: JSONTable.Column, isEqual: Bool) {
        model.add(JSONTable.Condition(column: column, value: item.value, isEqual: isEqual))
    }
}

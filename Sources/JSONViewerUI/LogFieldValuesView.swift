import JSONViewerCore
import SwiftUI

extension LogModel {
    private static let predicateStarts: Set<Character> = ["@", "!", "("]

    func addCondition(_ condition: String) {
        let current = conditionText.trimmingCharacters(in: .whitespaces)
        guard let first = current.first, LogModel.predicateStarts.contains(first) else {
            conditionText = condition
            return
        }
        guard current != condition else { return }
        conditionText = "\(current.contains("||") ? "(\(current))" : current) && \(condition)"
    }

    func values(of field: LogField) async -> LogFieldValues {
        let entries = matchingEntries
        return await Task.detached { LogFieldValues(of: field, in: entries) }.value
    }

    func trend(of field: LogField) async -> LogFieldTrend? {
        let entries = matchingEntries
        return await Task.detached { LogFieldTrend(of: field, in: entries) }.value
    }
}

struct LogFieldValuesButton: View {
    let log: LogModel
    @State private var isShown = false

    var body: some View {
        if !log.fields.isEmpty {
            Button("Field Values", systemImage: "list.number") { isShown.toggle() }
                .labelStyle(.iconOnly)
                .help("Count the values of a field")
                .popover(isPresented: $isShown, arrowEdge: .bottom) { LogFieldValuesView(log: log) }
        }
    }
}

struct LogFieldValuesView: View {
    private struct Request: Equatable {
        let field: LogField?
        let revision: Int
    }

    let log: LogModel
    @State private var field: LogField?
    @State private var values: LogFieldValues?
    @State private var trend: LogFieldTrend?

    init(log: LogModel) {
        self.log = log
        _field = State(initialValue: log.fields.first)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Field", selection: $field) {
                ForEach(log.columnChoices) { choice in
                    Text(choice.name).tag(LogField?.some(choice))
                }
            }
            if let values, let field {
                Text(summary(of: values))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if values.numbers.count > 0 { numbers(values.numbers, of: field) }
                if let trend {
                    LogFieldTrendView(trend: trend) { log.limitTime(to: $0...$0, of: trend.timeline) }
                }
                list(values, of: field)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(12)
        .frame(width: 340, height: 440)
        .task(id: Request(field: field, revision: log.listRevision)) {
            guard let field else { return }
            let values = await log.values(of: field)
            guard !Task.isCancelled else { return }
            self.values = values
            guard values.numbers.count > 0 else {
                self.trend = nil
                return
            }
            let trend = await log.trend(of: field)
            if !Task.isCancelled { self.trend = trend }
        }
    }

    private func summary(of values: LogFieldValues) -> String {
        values.items.count < values.distinctCount
            ? localized("top \(values.items.count) of \(values.distinctCount) values in \(values.lineCount) lines")
            : localized("\(values.distinctCount) values in \(values.lineCount) lines")
    }

    private func numbers(_ numbers: JSONColumnSummary.Numbers, of field: LogField) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(numbers.text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if numbers.showsPercentile, numbers.percentile95 > numbers.minimum {
                Button("Show Lines From p95 Up") { log.addCondition(field.condition(atLeast: numbers.percentile95)) }
                    .buttonStyle(.link)
                    .help("Keep only the lines with the largest values")
            }
        }
    }

    private func list(_ values: LogFieldValues, of field: LogField) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(values.items) { item in
                    Button { add(item, of: field, isEqual: true) } label: {
                        ValueCountRow(item: item, share: values.share(of: item))
                    }
                    .buttonStyle(.plain)
                    .help("Show only these lines")
                    .contextMenu {
                        Button("Show Only These Lines") { add(item, of: field, isEqual: true) }
                        Button("Hide These Lines") { add(item, of: field, isEqual: false) }
                        Button("Copy Value") { Clipboard.copy(item.value.scalarText ?? "") }
                    }
                }
            }
        }
    }

    private func add(_ item: LogFieldValues.Item, of field: LogField, isEqual: Bool) {
        guard let condition = field.condition(item.value, isEqual: isEqual) else { return }
        log.addCondition(condition)
    }
}

extension LogFieldValues {
    func share(of item: Item) -> Double {
        Double(item.count) / Double(max(items.first?.count ?? 1, 1))
    }
}

struct ValueCountRow: View {
    let item: LogFieldValues.Item
    let share: Double
    @Environment(\.textSize) private var textSize

    private var name: String {
        item.value == .string("") ? localized("(empty)") : item.value.scalarText ?? ""
    }

    var body: some View {
        HStack {
            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text("\(item.count)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.system(size: textSize, design: .monospaced))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(alignment: .leading) {
            GeometryReader { area in
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.accentColor.opacity(0.18))
                    .frame(width: area.size.width * share)
            }
        }
        .contentShape(Rectangle())
    }
}

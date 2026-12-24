import JSONViewerCore
import SwiftUI

struct LogBrowserView: View {
    @Bindable var log: LogModel
    let isFollowing: Bool

    var body: some View {
        VStack(spacing: 0) {
            LogFilterBar(log: log)
            Divider()
            VSplitView {
                ScrollViewReader { proxy in
                    table
                        .onChange(of: log.visibleEntries.last?.id) { scrollToEnd(proxy) }
                        .onChange(of: isFollowing) { scrollToEnd(proxy) }
                }
                .frame(minHeight: 140)
                detail
                    .frame(maxWidth: .infinity, minHeight: 90, idealHeight: 160)
            }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        guard isFollowing, log.selection == nil, let last = log.visibleEntries.last else { return }
        proxy.scrollTo(last.id, anchor: .bottom)
    }

    private var table: some View {
        Table(log.visibleEntries, selection: $log.selection) {
            TableColumn("Line") { entry in
                Text("\(entry.id)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 40, ideal: 50, max: 80)
            TableColumn("Level") { entry in
                LevelBadge(level: entry.level)
            }
            .width(min: 60, ideal: 70, max: 90)
            TableColumn("Time") { entry in
                Text(entry.timestamp ?? "")
                    .foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 160)
            TableColumn("Message") { entry in
                HighlightedText(text: String(entry.message.prefix(500)), query: log.keyword)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
            }
        }
        .contextMenu(forSelectionType: LogEntry.ID.self) { ids in
            Button("Copy Line") { Clipboard.copy(log.rawText(for: ids)) }
        }
    }

    @ViewBuilder private var detail: some View {
        if let tree = log.tree {
            TreeView(model: tree)
        } else {
            Text("Select a line to see its fields")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct LogFilterBar: View {
    @Bindable var log: LogModel

    var body: some View {
        HStack(spacing: 8) {
            ForEach(LogLevel.allCases.filter { log.levelCounts[$0] != nil }) { level in
                Toggle(isOn: Binding(
                    get: { log.levels.contains(level) },
                    set: { _ in log.toggle(level) }
                )) {
                    Text("\(level.rawValue.capitalized) \(log.levelCounts[level] ?? 0)")
                }
                .toggleStyle(.button)
                .tint(level.color)
            }
            TextField("Keyword", text: $log.keyword)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 100)
            TextField("@.status >= 500", text: $log.conditionText)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .frame(minWidth: 140)
                .accessibilityLabel("JSONPath condition")
            if let error = log.conditionError {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                    .help("\(error.message) at character \(error.position + 1)")
                    .accessibilityLabel(error.message)
            }
        }
        .controlSize(.small)
        .padding(8)
    }
}

struct LevelBadge: View {
    let level: LogLevel?

    var body: some View {
        if let level {
            Text(level.rawValue.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(level.color)
        }
    }
}

extension LogLevel {
    var color: Color {
        switch self {
        case .trace, .debug:
            return .gray
        case .info:
            return .blue
        case .warning:
            return .orange
        case .error:
            return .red
        case .fatal:
            return .purple
        }
    }
}

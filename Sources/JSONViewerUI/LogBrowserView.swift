import AppKit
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
                LogTableView(
                    log: log,
                    revision: log.listRevision,
                    selection: log.selection,
                    keyword: log.keyword,
                    isFollowing: isFollowing
                )
                .frame(minHeight: 140)
                detail
                    .frame(maxWidth: .infinity, minHeight: 90, idealHeight: 160)
            }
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

extension LogLevel {
    var color: Color {
        Color(nsColor: nsColor)
    }

    var nsColor: NSColor {
        switch self {
        case .trace, .debug:
            return .systemGray
        case .info:
            return .systemBlue
        case .warning:
            return .systemOrange
        case .error:
            return .systemRed
        case .fatal:
            return .systemPurple
        }
    }
}

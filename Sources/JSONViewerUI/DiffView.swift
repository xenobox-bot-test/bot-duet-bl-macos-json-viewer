import JSONViewerCore
import SwiftUI

struct DiffView: View {
    let comparison: Comparison
    @State private var hiddenKinds: Set<JSONChange.Kind> = []
    @State private var selection: JSONChange.ID?

    private var visibleChanges: [JSONChange] {
        hiddenKinds.isEmpty
            ? comparison.diff.changes
            : comparison.diff.changes.filter { !hiddenKinds.contains($0.kind) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Compared with \(comparison.title)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                ForEach(JSONChange.Kind.allCases, id: \.self) { kind in
                    Toggle(isOn: visibility(of: kind)) {
                        Text("\(kind.rawValue.capitalized) \(comparison.diff.count(of: kind))")
                    }
                    .toggleStyle(.button)
                    .tint(kind.color)
                }
            }
            .controlSize(.small)
            .padding(8)
            Divider()
            if comparison.diff.changes.isEmpty {
                ContentUnavailableView("No differences", systemImage: "equal.circle")
            } else {
                table
            }
        }
    }

    private var table: some View {
        Table(visibleChanges, selection: $selection) {
            TableColumn("Change") { change in
                Label(change.kind.rawValue.capitalized, systemImage: change.kind.symbol)
                    .foregroundStyle(change.kind.color)
            }
            .width(min: 80, ideal: 90, max: 110)
            TableColumn("Path") { change in
                Text(change.location.description)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(change.location.description)
            }
            TableColumn("Before") { change in
                DiffValueText(value: change.left)
            }
            TableColumn("After") { change in
                DiffValueText(value: change.right)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .contextMenu(forSelectionType: JSONChange.ID.self) { ids in
            if let change = comparison.diff.changes.first(where: { ids.contains($0.id) }) {
                Button("Copy Path") { Clipboard.copy(change.location.description) }
                copyButton("Copy Before", change.left)
                copyButton("Copy After", change.right)
            }
        }
    }

    @ViewBuilder private func copyButton(_ title: String, _ value: JSONValue?) -> some View {
        if let value {
            Button(title) { Clipboard.copy(value.scalarText ?? JSONFormatter().string(from: value)) }
        }
    }

    private func visibility(of kind: JSONChange.Kind) -> Binding<Bool> {
        Binding(
            get: { !hiddenKinds.contains(kind) },
            set: { isVisible in
                if isVisible {
                    hiddenKinds.remove(kind)
                } else {
                    hiddenKinds.insert(kind)
                }
            }
        )
    }
}

struct DiffValueText: View {
    let value: JSONValue?

    var body: some View {
        if let value {
            Text(value.previewText)
                .lineLimit(1)
                .help(value.previewText)
        }
    }
}

extension JSONChange.Kind {
    var color: Color {
        switch self {
        case .added:
            return .green
        case .removed:
            return .red
        case .changed:
            return .orange
        }
    }

    var symbol: String {
        switch self {
        case .added:
            return "plus.circle"
        case .removed:
            return "minus.circle"
        case .changed:
            return "pencil.circle"
        }
    }
}

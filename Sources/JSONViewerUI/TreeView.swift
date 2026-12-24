import JSONViewerCore
import SwiftUI

struct TreeView: View {
    @Bindable var model: DocumentModel
    let outline: TreeOutline

    var body: some View {
        List(selection: $model.selection) {
            ForEach(outline.rows) { row in
                TreeRowView(row: row) { model.toggle(row.id) }
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 20)
        .onKeyPress(.rightArrow) {
            model.setSelectionExpanded(true)
            return .handled
        }
        .onKeyPress(.leftArrow) {
            model.setSelectionExpanded(false)
            return .handled
        }
    }
}

struct TreeRowView: View {
    let row: TreeRow
    let onToggle: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Button(action: onToggle) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(row.isExpandable ? 1 : 0)
            .disabled(!row.isExpandable)
            .accessibilityLabel(row.isExpanded ? "Collapse" : "Expand")
            label
            Text(row.text)
                .foregroundStyle(SyntaxPalette.color(for: row.kind))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.leading, CGFloat(row.depth) * 14)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var label: some View {
        switch row.label {
        case .root:
            Text("$").foregroundStyle(.secondary)
        case .index(let index):
            Text("\(index):").foregroundStyle(.secondary)
        case .key(let key):
            Text("\(key):").foregroundStyle(SyntaxPalette.key).lineLimit(1)
        }
    }
}

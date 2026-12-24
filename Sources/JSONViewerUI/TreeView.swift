import JSONViewerCore
import SwiftUI

struct TreeView: View {
    @Bindable var model: TreeModel

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $model.selection) {
                ForEach(model.outline.rows) { row in
                    TreeRowView(row: row, query: model.searchText) { model.toggle(row.id) }
                        .listRowSeparator(.hidden)
                        .contextMenu { copyMenu(for: row) }
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 20)
            .onChange(of: model.currentMatch) { scrollToSelection(proxy) }
            .onChange(of: model.matches) { scrollToSelection(proxy) }
            .onKeyPress(.rightArrow) {
                model.setSelectionExpanded(true)
                return .handled
            }
            .onKeyPress(.leftArrow) {
                model.setSelectionExpanded(false)
                return .handled
            }
            .onCopyCommand {
                guard let selection = model.selection, let text = model.valueText(at: selection) else { return [] }
                return [NSItemProvider(object: text as NSString)]
            }
        }
    }

    @ViewBuilder private func copyMenu(for row: TreeRow) -> some View {
        Button("Copy Value") { copy(model.valueText(at: row.id)) }
        if case .key = row.label {
            Button("Copy Key") { copy(model.keyText(at: row.id)) }
        }
        Button("Copy Path") { copy(model.pathText(at: row.id)) }
    }

    private func copy(_ text: String?) {
        guard let text else { return }
        Clipboard.copy(text)
    }

    private func scrollToSelection(_ proxy: ScrollViewProxy) {
        guard model.currentMatch != nil, let selection = model.selection else { return }
        proxy.scrollTo(selection, anchor: .center)
    }
}

struct TreeRowView: View {
    let row: TreeRow
    let query: String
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
            HighlightedText(text: row.text, query: query)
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
            HighlightedText(text: "\(key):", query: query).foregroundStyle(SyntaxPalette.key).lineLimit(1)
        }
    }
}

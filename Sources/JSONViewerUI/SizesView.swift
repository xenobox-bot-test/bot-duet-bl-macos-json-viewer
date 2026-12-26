import JSONViewerCore
import SwiftUI

extension TreeModel {
    func sizes(at path: TreePath) async -> JSONSizes? {
        guard let value = outline.value(at: path) else { return nil }
        return await Task.detached { JSONSizes(of: value) }.value
    }

    var sizedPath: TreePath {
        guard let selection, let value = selectedValue else { return [] }
        return value.isContainer ? selection : Array(selection.dropLast())
    }
}

struct SizesButton: View {
    let tree: TreeModel
    let onShow: (TreePath) -> Void
    @State private var isShown = false

    var body: some View {
        Button("What Takes Space", systemImage: "chart.bar.doc.horizontal") { isShown.toggle() }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("List the largest items in the selected part of the document")
            .popover(isPresented: $isShown) { SizesView(tree: tree, path: tree.sizedPath, onShow: onShow) }
    }
}

struct SizesView: View {
    let tree: TreeModel
    let onShow: (TreePath) -> Void
    @Environment(\.textSize) private var textSize
    @State private var path: TreePath
    @State private var sizes: JSONSizes?

    init(tree: TreeModel, path: TreePath, onShow: @escaping (TreePath) -> Void) {
        self.tree = tree
        self.onShow = onShow
        _path = State(initialValue: path)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Back", systemImage: "chevron.left") { show(Array(path.dropLast())) }
                    .labelStyle(.iconOnly)
                    .disabled(path.isEmpty)
                    .help("Go to the part that holds this one")
                Text(tree.outline.location(of: path)?.description ?? "$")
                    .font(.system(size: textSize, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            if let sizes {
                Text(SizesView.summary(of: sizes))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(sizes.items) { item in
                            Button { show(path + [item.position]) } label: { row(item, of: sizes) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(12)
        .frame(width: 360, height: 380, alignment: .top)
        .task(id: path) {
            let sizes = await tree.sizes(at: path)
            if !Task.isCancelled { self.sizes = sizes }
        }
    }

    static func summary(of sizes: JSONSizes) -> String {
        let size = text(of: sizes.byteCount)
        if sizes.childCount == 1 { return localized("\(size) without spaces, 1 item") }
        return sizes.items.count < sizes.childCount
            ? localized("\(size) without spaces, \(sizes.childCount) items, largest \(sizes.items.count) shown")
            : localized("\(size) without spaces, \(sizes.childCount) items")
    }

    static func text(of byteCount: Int) -> String {
        byteCount.formatted(.byteCount(style: .file).locale(Locale(identifier: "en_US")))
    }

    private func show(_ path: TreePath) {
        onShow(path)
        guard tree.outline.value(at: path)?.isContainer == true else { return }
        sizes = nil
        self.path = path
    }

    private func row(_ item: JSONSizes.Item, of sizes: JSONSizes) -> some View {
        let share = Double(item.byteCount) / Double(max(sizes.byteCount, 1))
        return HStack {
            Text(SizesView.name(of: item))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text("\(SizesView.text(of: item.byteCount)), \(share.formatted(.percent.precision(.fractionLength(0))))")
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

    static func name(of item: JSONSizes.Item) -> String {
        let name = switch item.component {
        case .key(let key): key
        case .index(let index): "[\(index)]"
        }
        return item.childCount.map { "\(name) (\($0))" } ?? name
    }
}

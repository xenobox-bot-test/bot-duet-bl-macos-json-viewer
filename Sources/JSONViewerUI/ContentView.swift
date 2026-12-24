import JSONViewerCore
import SwiftUI

public struct ContentView: View {
    @Bindable private var model: DocumentModel

    public init(model: DocumentModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            StatusBar(model: model)
        }
    }

    private var header: some View {
        HStack {
            Picker("View", selection: $model.mode) {
                ForEach(ViewMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            modeControls
        }
        .padding(8)
    }

    @ViewBuilder private var modeControls: some View {
        switch model.mode {
        case .tree:
            if let tree = model.tree {
                TreeSearchBar(tree: tree)
            }
            Button("Expand All", systemImage: "arrow.up.left.and.arrow.down.right", action: { model.activeTree?.expandAll() })
                .disabled(model.activeTree == nil)
            Button("Collapse All", systemImage: "arrow.down.right.and.arrow.up.left", action: { model.activeTree?.collapseAll() })
                .disabled(model.activeTree == nil)
        case .formatted:
            Toggle("Sort Keys", isOn: $model.formatter.sortsKeys)
            Picker("Layout", selection: $model.formatter.style) {
                Text("2 Spaces").tag(JSONFormatter.Style.pretty(indent: "  "))
                Text("4 Spaces").tag(JSONFormatter.Style.pretty(indent: "    "))
                Text("Tabs").tag(JSONFormatter.Style.pretty(indent: "\t"))
                Text("Compact").tag(JSONFormatter.Style.compact)
            }
            .fixedSize()
            Button("Copy", systemImage: "doc.on.doc") { Clipboard.copy(model.formattedText) }
                .disabled(model.formattedText.isEmpty)
        case .raw:
            EmptyView()
        }
    }

    @ViewBuilder private var content: some View {
        if model.mode == .raw {
            CodeTextView(text: $model.text, isEditable: true)
        } else if model.document != nil, model.mode == .formatted {
            CodeTextView(text: .constant(model.formattedText), isEditable: false)
        } else if let log = model.log {
            LogBrowserView(log: log)
        } else if let tree = model.tree {
            TreeView(model: tree)
        } else if let error = model.error {
            ContentUnavailableView(
                "Cannot read this JSON",
                systemImage: "exclamationmark.triangle",
                description: Text(error.localizedDescription)
            )
        } else {
            ContentUnavailableView(
                "No document",
                systemImage: "curlybraces",
                description: Text("Switch to Raw and paste JSON or NDJSON")
            )
        }
    }
}

struct StatusBar: View {
    let model: DocumentModel

    var body: some View {
        HStack {
            summary
            Spacer()
            if let location = model.activeTree?.selectedLocation {
                Text(location.description)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    @ViewBuilder private var summary: some View {
        if let error = model.error {
            Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
        } else {
            switch model.document {
            case .json(let value)?:
                Label("Valid JSON, \(value.childCount) top-level items", systemImage: "checkmark.circle")
            case .lines(let records)?:
                Label(
                    "\(model.log?.visibleEntries.count ?? records.count) of \(records.count) lines",
                    systemImage: "list.bullet"
                )
            case nil:
                Text("Empty")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

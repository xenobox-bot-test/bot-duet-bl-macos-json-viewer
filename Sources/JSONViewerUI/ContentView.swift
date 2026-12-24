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
            Button("Expand All", systemImage: "arrow.up.left.and.arrow.down.right", action: model.expandAll)
                .disabled(model.mode != .tree || model.outline == nil)
            Button("Collapse All", systemImage: "arrow.down.right.and.arrow.up.left", action: model.collapseAll)
                .disabled(model.mode != .tree || model.outline == nil)
        }
        .padding(8)
    }

    @ViewBuilder private var content: some View {
        switch model.mode {
        case .raw:
            TextEditor(text: $model.text)
                .font(.system(size: 12, design: .monospaced))
        case .tree:
            if let outline = model.outline {
                TreeView(model: model, outline: outline)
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
}

struct StatusBar: View {
    let model: DocumentModel

    var body: some View {
        HStack {
            summary
            Spacer()
            if let location = model.selectedLocation {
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
                Label("\(records.count) records", systemImage: "list.bullet")
            case nil:
                Text("Empty")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

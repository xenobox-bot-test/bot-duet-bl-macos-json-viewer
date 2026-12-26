import JSONViewerCore
import Observation
import SwiftUI

@MainActor
@Observable
final class SchemaChecking {
    let name: String
    private(set) var report: SchemaReport?
    @ObservationIgnored private let schema: JSONSchema
    @ObservationIgnored private var task: Task<Void, Never>?

    init(schema: JSONSchema, name: String) {
        self.schema = schema
        self.name = name
    }

    func check(_ value: JSONValue?) {
        task?.cancel()
        report = nil
        guard let value else { return }
        let schema = schema
        task = Task { [weak self] in
            let search = Task.detached(priority: .userInitiated) { schema.report(on: value) }
            let report = await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
            guard !Task.isCancelled else { return }
            self?.report = report
        }
    }

    func waitForReport() async {
        await task?.value
    }

    func cancel() {
        task?.cancel()
    }

    var title: String {
        guard let report else { return localized("Checking with \(name)…") }
        guard !report.problems.isEmpty else { return localized("Fits \(name)") }
        let count = report.isLimited ? "\(report.problems.count)+" : "\(report.problems.count)"
        return report.problems.count == 1 ? localized("1 schema problem") : localized("\(count) schema problems")
    }
}

struct SchemaMenu: View {
    let model: DocumentModel
    let onChooseFile: () -> Void

    var body: some View {
        Menu("Check Schema") {
            if let url = model.declaredSchemaURL {
                Button("Use \(url.lastPathComponent) Named in the Document") {
                    Task { await model.checkSchema(at: url) }
                }
            }
            Button("Choose File…", action: onChooseFile)
            Button("From Clipboard") {
                let text = Clipboard.text()
                Task { await model.checkSchema(withPasted: text) }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("List what does not fit a JSON Schema")
    }
}

struct SchemaButton: View {
    let model: DocumentModel
    let checking: SchemaChecking
    @State private var isShowingProblems = false

    var body: some View {
        Button { isShowingProblems = true } label: {
            Label(checking.title, systemImage: hasProblems ? "exclamationmark.triangle" : "checkmark.seal")
        }
        .buttonStyle(.plain)
        .foregroundStyle(hasProblems ? Color.orange : Color.secondary)
        .help("See what does not fit \(checking.name)")
        .popover(isPresented: $isShowingProblems) {
            SchemaProblemList(model: model, checking: checking)
        }
    }

    private var hasProblems: Bool {
        checking.report?.problems.isEmpty == false
    }
}

struct SchemaProblemList: View {
    let model: DocumentModel
    let checking: SchemaChecking

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(checking.title)
                .font(.headline)
            if let report = checking.report {
                if !report.problems.isEmpty {
                    problems(report.problems)
                }
                if !report.uncheckedKeywords.isEmpty {
                    Text("Not checked: \(report.uncheckedKeywords.joined(separator: ", "))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button("Stop Checking", action: model.stopSchemaCheck)
        }
        .padding(12)
        .frame(width: 420, alignment: .leading)
    }

    private func problems(_ problems: [SchemaProblem]) -> some View {
        List(Array(problems.enumerated()), id: \.offset) { item in
            Button { model.showInTree(item.element.path) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.element.location.description)
                        .font(.system(.callout, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(item.element.message)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 260)
    }
}

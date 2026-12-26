import JSONViewerCore
import SwiftUI

struct OpenTextAction {
    let open: (String, ViewMode) -> Void
    let compare: (_ text: String, _ other: String, _ name: String) -> Void

    func callAsFunction(_ text: String, as mode: ViewMode = .tree) {
        open(text, mode)
    }
}

private struct OpenTextKey: EnvironmentKey {
    static let defaultValue: OpenTextAction? = nil
}

extension EnvironmentValues {
    var openText: OpenTextAction? {
        get { self[OpenTextKey.self] }
        set { self[OpenTextKey.self] = newValue }
    }
}

extension LogModel {
    func objectListText() async -> String {
        let entries = matchingEntries
        return await Task.detached {
            let lines = entries.filter { $0.record.value?.isObject == true }.compactMap(\.record.jsonText)
            return "[\n\(lines.joined(separator: ",\n"))\n]\n"
        }.value
    }
}

struct OpenAsTableButton: View {
    let log: LogModel
    @Environment(\.openText) private var openText

    var body: some View {
        if let openText, !log.fields.isEmpty {
            Button("Open as Table", systemImage: "tablecells.badge.ellipsis") {
                Task { openText(await log.objectListText(), as: .table) }
            }
            .labelStyle(.iconOnly)
            .disabled(log.visibleEntries.isEmpty)
            .help("Open the lines shown as a table in a new tab, to sort and sum up their fields")
        }
    }
}

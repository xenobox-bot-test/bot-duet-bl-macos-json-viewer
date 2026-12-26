import JSONViewerCore
import SwiftUI

extension LogModel {
    func linePattern(of id: LogEntry.ID) -> LogPattern? {
        guard let row = LogModel.rowIndex(of: id, in: entries), let entry = firstLineOfEntry(at: row) else { return nil }
        let pattern = LogPattern(of: entry)
        return pattern.text.isEmpty ? nil : pattern
    }

    func hide(_ pattern: LogPattern) {
        if self.pattern == pattern { self.pattern = nil }
        guard !hiddenPatterns.contains(pattern) else { return }
        hiddenPatterns.append(pattern)
    }

    func showAgain(_ pattern: LogPattern) {
        hiddenPatterns.removeAll { $0 == pattern }
    }
}

struct HiddenLinesBar: View {
    let log: LogModel

    var body: some View {
        HStack(spacing: 6) {
            Text("Hiding lines like")
                .foregroundStyle(.secondary)
            Text(log.hiddenPatterns.map(\.text).joined(separator: ", "))
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
            Menu("Show Again") {
                ForEach(log.hiddenPatterns, id: \.self) { pattern in
                    Button(String(pattern.text.prefix(80))) { log.showAgain(pattern) }
                }
                Divider()
                Button("Show All Lines") { log.hiddenPatterns = [] }
            }
            .fixedSize()
            .help("Choose which hidden lines to show again")
            Spacer(minLength: 0)
        }
    }
}

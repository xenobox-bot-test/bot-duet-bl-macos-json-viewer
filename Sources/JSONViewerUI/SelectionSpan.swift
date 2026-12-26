import Foundation
import JSONViewerCore

struct SelectionSpan: Equatable {
    let text: String
    let revision: Int

    init?(lines: Int, first: LogEntry?, last: LogEntry?, revision: Int) {
        guard lines > 1 else { return nil }
        self.revision = revision
        let gap = first.flatMap { first in last.flatMap { LogGap(from: first, to: $0) } }
        let length = gap.map { $0.description.trimmingCharacters(in: ["+", "−"]) }
        switch length {
        case nil:
            text = localized("\(lines) lines selected")
        case "0"?:
            text = localized("\(lines) lines selected, all at the same time")
        case let length?:
            text = localized("\(lines) lines selected, \(length) from first to last")
        }
    }
}

extension LogModel {
    var selectedLinesText: String? {
        selectionSpan.flatMap { $0.revision == listRevision ? $0.text : nil }
    }
}

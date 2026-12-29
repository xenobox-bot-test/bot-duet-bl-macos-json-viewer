import JSONViewerCore
import SwiftUI

extension LogModel {
    var markedEntries: [LogEntry] {
        marks.sorted().compactMap { id in
            LogModel.rowIndex(of: id, in: entries).map { entries[$0] }
        }
    }

    func notes(named name: String) -> LogNotes {
        LogNotes(of: markedEntries, notes: markNotes, named: name)
    }

    func showMark(_ id: LogEntry.ID) async {
        if visibleRow(of: id) == nil {
            await showInFullLog(id)
        } else {
            reveal(id)
        }
    }
}

struct MarkNotesButton: View {
    let log: LogModel
    let name: String
    @State private var isShown = false

    var body: some View {
        if !log.marks.isEmpty {
            Button { isShown.toggle() } label: {
                Label {
                    Text(verbatim: "\(log.marks.count)")
                } icon: {
                    Image(systemName: "star.fill")
                }
                .labelStyle(.titleAndIcon)
            }
            .fixedSize()
            .help("List the marked lines and write notes on them")
            .accessibilityLabel("Marked Lines")
            .popover(isPresented: $isShown, arrowEdge: .bottom) { MarkNotesView(log: log, name: name) }
        }
    }
}

struct MarkNotesView: View {
    private static let rowHeight = 54.0
    private static let tallestList = 380.0

    let log: LogModel
    let name: String

    var body: some View {
        let entries = log.markedEntries
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(entries) { entry in
                        MarkNoteRow(log: log, entry: entry)
                    }
                }
            }
            .frame(height: min(Double(entries.count) * Self.rowHeight, Self.tallestList))
            Divider()
            HStack {
                Button("Copy with Notes") { Clipboard.copy(log.notes(named: name).markdown) }
                    .help("Copy the marked lines and their notes as Markdown")
                Spacer()
                Button("Remove All Marks", action: log.removeAllMarks)
            }
        }
        .controlSize(.small)
        .padding(12)
        .frame(width: 460)
    }
}

private struct MarkNoteRow: View {
    let log: LogModel
    let entry: LogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { Task { await log.showMark(entry.id) } } label: {
                HStack(spacing: 8) {
                    Text(verbatim: "\(entry.id)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text(verbatim: entry.message)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(entry.level?.rowColor == nil ? Color.primary : entry.level?.color ?? .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Go to this line")
            TextField("Note", text: Binding(
                get: { log.markNotes[entry.id] ?? "" },
                set: { log.setNote($0, for: entry.id) }
            ))
            .textFieldStyle(.roundedBorder)
        }
    }
}

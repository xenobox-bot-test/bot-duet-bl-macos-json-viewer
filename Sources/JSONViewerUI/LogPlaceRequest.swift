import JSONViewerCore
import SwiftUI

extension LogModel {
    func go(to text: String) async -> String? {
        guard let place = LogPlace(text) else {
            return localized("Enter a line number, or a time such as 10:05 or 2026-12-24 10:05")
        }
        let entries = visibleEntries
        let id = await Task.detached(priority: .userInitiated) { place.row(in: entries).map { entries[$0].id } }.value
        guard let id else { return localized("No line shown is at that time or later") }
        reveal(id)
        return nil
    }
}

struct LogPlaceBar: View {
    let log: LogModel
    @State private var text = ""
    @State private var problem: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text("Go to Line or Time")
                .foregroundStyle(.secondary)
            TextField("1520 or 10:05:30", text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 180)
                .focused($isFocused)
                .onSubmit(go)
            Button("Go", action: go)
                .disabled(text.allSatisfy(\.isWhitespace))
            if let problem {
                Text(problem)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Button("Close", systemImage: "xmark") { log.isAskingPlace = false }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .onAppear { isFocused = true }
        .onChange(of: text) { problem = nil }
    }

    private func go() {
        let place = text
        Task { problem = await log.go(to: place) }
    }
}

import SwiftUI

struct LineRequest: Equatable {
    var number = 0
    var line = 1

    mutating func ask(for line: Int) {
        number += 1
        self.line = line
    }
}

struct GoToLineButton: View {
    @Binding var request: LineRequest
    @State private var isAsking = false
    @State private var text = ""

    static func line(in text: String) -> Int? {
        let digits = text.filter { !$0.isWhitespace && $0 != "," }
        guard let line = Int(digits), line > 0 else { return nil }
        return line
    }

    var body: some View {
        Button("Go to Line", systemImage: "arrow.right.to.line") {
            text = ""
            isAsking = true
        }
        .keyboardShortcut("l", modifiers: .command)
        .labelStyle(.iconOnly)
        .help("Go to a line by its number")
        .alert("Go to Line", isPresented: $isAsking) {
            TextField("Line number", text: $text)
            Button("Go", action: go)
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        }
    }

    private func go() {
        guard let line = Self.line(in: text) else { return }
        request.ask(for: line)
    }
}

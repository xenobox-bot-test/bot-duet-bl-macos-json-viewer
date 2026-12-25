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
    @FocusState private var isFocused: Bool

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
        .popover(isPresented: $isAsking, arrowEdge: .bottom) {
            HStack {
                TextField("Line number", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                    .focused($isFocused)
                    .onSubmit(go)
                Button("Go", action: go)
                    .disabled(Self.line(in: text) == nil)
            }
            .padding(12)
            .onAppear { isFocused = true }
        }
    }

    private func go() {
        guard let line = Self.line(in: text) else { return }
        isAsking = false
        request.ask(for: line)
    }
}

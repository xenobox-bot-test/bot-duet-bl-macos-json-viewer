import JSONViewerCore
import SwiftUI

struct ContentView: View {
    @State private var text = "{\n  \"level\": \"info\",\n  \"message\": \"ready\"\n}"

    var body: some View {
        VStack(spacing: 0) {
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
            Divider()
            ParseStatusView(text: text)
                .padding(8)
        }
    }
}

struct ParseStatusView: View {
    let text: String

    var body: some View {
        HStack {
            switch Result(catching: { try JSONParser().parse(text) }) {
            case .success(let value):
                Label("Valid JSON, \(value.childCount) top-level items", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            case .failure(let error):
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
            Spacer()
        }
        .font(.callout)
    }
}

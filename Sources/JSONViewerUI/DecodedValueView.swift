import JSONViewerCore
import SwiftUI

struct DecodedValueView: View {
    private static let maximumHeight: CGFloat = 130
    private static let lineHeight: CGFloat = 16

    let decoded: DecodedValue
    @Environment(\.textSize) private var textSize
    @Environment(\.openText) private var openText

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(LocalizedStringKey(decoded.kind.rawValue))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let openText, decoded.isJSON {
                    Button("Open in New Tab", systemImage: "plus.square.on.square") { openText(decoded.text) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Open the decoded JSON in a new tab")
                }
                Button("Copy Decoded Value", systemImage: "doc.on.doc") { Clipboard.copy(decoded.text) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Copy the decoded value")
            }
            ScrollView {
                Text(decoded.text)
                    .font(.system(size: textSize, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: height)
        }
        .padding(8)
    }

    private var height: CGFloat {
        let lines = decoded.text.utf8.reduce(1) { $0 + ($1 == 0x0A ? 1 : 0) }
        return min(CGFloat(lines) * Self.lineHeight * textSize / TextSize.standard, Self.maximumHeight)
    }
}

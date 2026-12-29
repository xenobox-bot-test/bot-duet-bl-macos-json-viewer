import JSONViewerCore
import SwiftUI

extension JSONChange {
    var key: String? {
        location.components.reversed().lazy.compactMap { component -> String? in
            guard case .key(let key) = component else { return nil }
            return key
        }.first
    }
}

struct IgnoredKeysBar: View {
    let comparison: Comparison

    var body: some View {
        HStack(spacing: 6) {
            Text("Ignoring changes of")
                .foregroundStyle(.secondary)
            Text(verbatim: comparison.ignoredKeys.joined(separator: ", "))
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
            Menu("Show Again") {
                ForEach(comparison.ignoredKeys, id: \.self) { key in
                    Button(String(key.prefix(80))) { comparison.ignoredKeys.removeAll { $0 == key } }
                }
                Divider()
                Button("Show All Changes") { comparison.ignoredKeys = [] }
            }
            .fixedSize()
            .help("Choose which keys to compare again")
            Spacer(minLength: 0)
        }
        .controlSize(.small)
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }
}

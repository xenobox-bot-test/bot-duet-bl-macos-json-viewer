import AppKit
import JSONViewerCore
import SwiftUI

extension LogModel {
    private static let sourceColors: [NSColor] = [
        .systemBlue, .systemOrange, .systemGreen, .systemPurple, .systemTeal, .systemPink, .systemBrown, .systemIndigo
    ]

    static func color(ofSource source: Int) -> NSColor {
        sourceColors[source % sourceColors.count]
    }

    func sourceName(of entry: LogEntry) -> String? {
        sourceNames.indices.contains(entry.source) ? sourceNames[entry.source] : nil
    }

    func showOnly(source: Int) {
        hiddenSources = Set(sourceNames.indices).subtracting([source])
    }

    func toggle(source: Int) {
        hiddenSources.formSymmetricDifference([source])
    }
}

struct MergedFilesBar: View {
    let log: LogModel

    var body: some View {
        HStack(spacing: 6) {
            Text("Files")
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(log.sourceNames.enumerated()), id: \.offset) { source, name in
                        MergedFileButton(log: log, source: source, name: name)
                    }
                }
            }
            if !log.hiddenSources.isEmpty {
                Button("Show All Files") { log.hiddenSources = [] }
                    .fixedSize()
            }
        }
    }
}

struct MergedFileButton: View {
    let log: LogModel
    let source: Int
    let name: String

    var body: some View {
        let isShown = !log.hiddenSources.contains(source)
        let color = Color(nsColor: LogModel.color(ofSource: source))
        Button { log.toggle(source: source) } label: {
            HStack(spacing: 4) {
                Image(systemName: isShown ? "circle.fill" : "circle")
                    .foregroundStyle(color)
                    .imageScale(.small)
                Text(name)
                    .foregroundStyle(isShown ? .primary : .secondary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(isShown ? 0.18 : 0), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .contextMenu {
            Button("Show Only This File") { log.showOnly(source: source) }
        }
        .help(isShown ? localized("Hide the lines of this file") : localized("Show the lines of this file"))
    }
}

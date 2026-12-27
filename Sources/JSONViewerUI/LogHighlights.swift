import AppKit
import JSONViewerCore
import SwiftUI

struct LogHighlight: Hashable, Identifiable, Sendable {
    static let colors: [NSColor] = [.systemTeal, .systemPink, .systemGreen, .systemPurple, .systemOrange, .systemBlue]
    static let limit = 12

    let text: String
    let colorIndex: Int

    var id: String {
        text
    }

    var color: NSColor {
        LogHighlight.colors[colorIndex % LogHighlight.colors.count]
    }
}

extension LogModel {
    func highlight(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, highlights.count < LogHighlight.limit, !highlights.contains(where: { $0.text == text }) else {
            return
        }
        let uses = Dictionary(grouping: highlights, by: \.colorIndex).mapValues(\.count)
        let color = LogHighlight.colors.indices.min { (uses[$0] ?? 0, $0) < (uses[$1] ?? 0, $1) } ?? 0
        highlights.append(LogHighlight(text: text, colorIndex: color))
    }

    func highlightKeyword() {
        let word = keyword
        highlight(word)
        if highlights.contains(where: { $0.text == word.trimmingCharacters(in: .whitespacesAndNewlines) }) { keyword = "" }
    }

    func removeHighlight(_ highlight: LogHighlight) {
        highlights.removeAll { $0 == highlight }
    }
}

struct HighlightMatchers {
    let highlights: [LogHighlight]
    private let matchers: [KeywordMatcher]

    init(_ highlights: [LogHighlight] = []) {
        self.highlights = highlights
        matchers = highlights.map { KeywordMatcher($0.text) }
    }

    func apply(to string: NSAttributedString) -> NSAttributedString {
        guard !highlights.isEmpty else { return string }
        let result = NSMutableAttributedString(attributedString: string)
        for (highlight, matcher) in zip(highlights, matchers) where matcher.matches(string.string) {
            var location = 0
            for segment in matcher.segments(of: string.string) {
                let length = segment.text.utf16.count
                if segment.isMatch {
                    result.addAttribute(
                        .backgroundColor,
                        value: highlight.color.withAlphaComponent(0.4),
                        range: NSRange(location: location, length: length)
                    )
                }
                location += length
            }
        }
        return result
    }
}

struct HighlightsBar: View {
    let log: LogModel
    @State private var word = ""

    var body: some View {
        HStack(spacing: 6) {
            Text("Colored words")
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(log.highlights) { highlight in
                        Button { log.removeHighlight(highlight) } label: {
                            Label(String(highlight.text.prefix(40)), systemImage: "xmark")
                                .labelStyle(.titleAndIcon)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(nsColor: highlight.color).opacity(0.4), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Remove this color")
                    }
                }
            }
            TextField("Add a word", text: $word)
                .textFieldStyle(.roundedBorder)
                .frame(width: 120)
                .onSubmit {
                    log.highlight(word)
                    word = ""
                }
        }
    }
}

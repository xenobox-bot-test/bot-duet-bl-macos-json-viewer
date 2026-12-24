import JSONViewerCore
import SwiftUI

struct HighlightedText: View {
    let text: String
    let query: String

    var body: some View {
        Text(HighlightedText.attributed(text, matching: query))
    }

    static func attributed(_ text: String, matching query: String) -> AttributedString {
        TextSearch.segments(of: text, matching: query).reduce(into: AttributedString()) { result, segment in
            var piece = AttributedString(segment.text)
            if segment.isMatch {
                piece.swiftUI.backgroundColor = Color.yellow.opacity(0.55)
            }
            result += piece
        }
    }
}

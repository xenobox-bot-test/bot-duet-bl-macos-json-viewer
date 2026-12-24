import AppKit
import JSONViewerCore

enum HighlightedText {
    static func attributed(
        _ text: String,
        matching query: String,
        font: NSFont,
        color: NSColor
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for segment in TextSearch.segments(of: text, matching: query) {
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            if segment.isMatch {
                attributes[.backgroundColor] = NSColor.systemYellow.withAlphaComponent(0.55)
            }
            result.append(NSAttributedString(string: segment.text, attributes: attributes))
        }
        return result
    }
}

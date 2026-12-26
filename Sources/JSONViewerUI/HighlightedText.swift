import AppKit
import JSONViewerCore

enum HighlightedText {
    static func attributed(
        _ text: String,
        matching query: String,
        font: NSFont,
        color: NSColor
    ) -> NSAttributedString {
        attributed(TextSearch.segments(of: text, matching: query), font: font, color: color)
    }

    static func attributed(_ segments: [TextSegment], font: NSFont, color: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for segment in segments {
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            if segment.isMatch {
                attributes[.backgroundColor] = NSColor.systemYellow.withAlphaComponent(0.55)
            }
            result.append(NSAttributedString(string: segment.text, attributes: attributes))
        }
        return result
    }
}

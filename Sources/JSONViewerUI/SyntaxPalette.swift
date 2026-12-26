import AppKit
import JSONViewerCore

enum SyntaxPalette {
    static let keyColor = NSColor.systemIndigo
    static let stringColor = NSColor.systemRed
    static let numberColor = NSColor.systemBlue
    static let literalColor = NSColor.systemPurple
    static let punctuationColor = NSColor.secondaryLabelColor
    static let commentColor = NSColor.systemGreen

    static func color(for kind: SyntaxToken.Kind) -> NSColor {
        switch kind {
        case .key:
            return keyColor
        case .string:
            return stringColor
        case .number:
            return numberColor
        case .literal:
            return literalColor
        case .punctuation:
            return punctuationColor
        case .comment:
            return commentColor
        }
    }

    static func color(for kind: TreeRow.Kind) -> NSColor {
        switch kind {
        case .string:
            return stringColor
        case .number:
            return numberColor
        case .bool, .null:
            return literalColor
        case .array, .object:
            return punctuationColor
        }
    }
}

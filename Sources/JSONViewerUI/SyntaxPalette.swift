import AppKit
import JSONViewerCore
import SwiftUI

enum SyntaxPalette {
    static let keyColor = NSColor.systemIndigo
    static let stringColor = NSColor.systemRed
    static let numberColor = NSColor.systemBlue
    static let literalColor = NSColor.systemPurple
    static let punctuationColor = NSColor.secondaryLabelColor

    static let key = Color(nsColor: keyColor)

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
        }
    }

    static func color(for kind: TreeRow.Kind) -> Color {
        switch kind {
        case .string:
            return Color(nsColor: stringColor)
        case .number:
            return Color(nsColor: numberColor)
        case .bool, .null:
            return Color(nsColor: literalColor)
        case .array, .object:
            return Color(nsColor: punctuationColor)
        }
    }
}

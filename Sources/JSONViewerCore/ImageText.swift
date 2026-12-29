import Foundation

public struct ImageText: Hashable, Sendable {
    public enum Format: String, CaseIterable, Hashable, Sendable {
        case png = "PNG"
        case jpeg = "JPEG"
        case gif = "GIF"
        case webp = "WebP"

        public var fileExtension: String {
            self == .jpeg ? "jpg" : rawValue.lowercased()
        }

        fileprivate var start: String {
            switch self {
            case .png:
                return "iVBORw0KGgo"
            case .jpeg:
                return "/9j/"
            case .gif:
                return "R0lGOD"
            case .webp:
                return "UklGR"
            }
        }
    }

    private static let maximumLength = 32_000_000
    private static let shortestLength = 32
    private static let longestHeader = 100

    public let format: Format
    private let base64: Substring

    public init?(_ value: JSONValue) {
        guard case .string(let text) = value,
              (ImageText.shortestLength...ImageText.maximumLength).contains(text.utf8.count) else { return nil }
        var base64 = text[...]
        if text.hasPrefix("data:image/") {
            guard let comma = text.prefix(ImageText.longestHeader).firstIndex(of: ","),
                  text[..<comma].hasSuffix(";base64") else { return nil }
            base64 = text[text.index(after: comma)...]
        }
        guard let format = Format.allCases.first(where: { base64.hasPrefix($0.start) }) else { return nil }
        self.format = format
        self.base64 = base64
    }

    public func data() -> Data? {
        Data(base64Encoded: String(base64), options: .ignoreUnknownCharacters)
    }
}

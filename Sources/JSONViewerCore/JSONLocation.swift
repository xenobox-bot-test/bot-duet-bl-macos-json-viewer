public enum PathComponent: Hashable, Sendable {
    case key(String)
    case index(Int)
}

public struct JSONLocation: Hashable, Sendable, CustomStringConvertible {
    public let components: [PathComponent]

    public static let root = JSONLocation(components: [])

    public init(components: [PathComponent]) {
        self.components = components
    }

    public func appending(_ component: PathComponent) -> JSONLocation {
        JSONLocation(components: components + [component])
    }

    public var description: String {
        components.reduce(into: "$") { result, component in
            switch component {
            case .index(let index):
                result += "[\(index)]"
            case .key(let key) where JSONLocation.isPlainName(key):
                result += ".\(key)"
            case .key(let key):
                let escaped = key
                    .replacing("\\", with: "\\\\")
                    .replacing("'", with: "\\'")
                result += "['\(escaped)']"
            }
        }
    }

    private static func isPlainName(_ key: String) -> Bool {
        guard let first = key.first, !first.isNumber else { return false }
        return key.allSatisfy(JSONPathSyntax.isNameCharacter)
    }
}

enum JSONPathSyntax {
    static func isNameCharacter(_ character: Character) -> Bool {
        character == "_" || character == "-" || character.isLetter || character.isNumber
    }
}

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

    func hasKey(in keys: Set<String>) -> Bool {
        components.contains { component in
            guard case .key(let key) = component else { return false }
            return keys.contains(key)
        }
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

    public func path(in root: JSONValue) -> TreePath? {
        var current = root
        var path: TreePath = []
        for component in components {
            let position: Int?
            switch (component, current) {
            case (.key(let key), .object(let members)):
                position = members.lastIndex { $0.key == key }
            case (.index(let index), .array(let elements)):
                position = elements.indices.contains(index) ? index : nil
            default:
                position = nil
            }
            guard let position else { return nil }
            path.append(position)
            current = current.child(at: position)
        }
        return path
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

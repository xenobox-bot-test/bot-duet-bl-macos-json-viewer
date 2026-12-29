import Foundation

public enum JSONReference {
    public static func path(from value: JSONValue?, in root: JSONValue) -> TreePath? {
        guard case .string(let text)? = value?["$ref"] ?? value, text.hasPrefix("#/") else { return nil }
        var components: [PathComponent] = []
        var current = root
        for part in text.dropFirst(2).split(separator: "/", omittingEmptySubsequences: false) {
            let name = (part.removingPercentEncoding ?? String(part))
                .replacing("~1", with: "/")
                .replacing("~0", with: "~")
            switch current {
            case .object:
                guard let next = current[name] else { return nil }
                components.append(.key(name))
                current = next
            case .array:
                guard let index = Int(name), (0..<current.childCount).contains(index) else { return nil }
                components.append(.index(index))
                current = current.child(at: index)
            case .null, .bool, .number, .string:
                return nil
            }
        }
        return JSONLocation(components: components).path(in: root)
    }
}

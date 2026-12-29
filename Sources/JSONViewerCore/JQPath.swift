extension JSONLocation {
    public var jqFilter: String {
        guard !components.isEmpty else { return "." }
        return components.reduce(into: "") { result, component in
            switch component {
            case .key(let key) where JSONLocation.isPlainJQName(key):
                result += ".\(key)"
            case .key(let key):
                result += (result.isEmpty ? "." : "") + "[\(JSONFormatter(style: .compact).string(from: .string(key)))]"
            case .index(let index):
                result += (result.isEmpty ? "." : "") + "[\(index)]"
            }
        }
    }

    private static func isPlainJQName(_ key: String) -> Bool {
        guard let first = key.utf8.first, !(Byte.zero...Byte.nine).contains(first) else { return false }
        return key.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (scalar == "_" || scalar.properties.isAlphabetic || scalar.properties.numericType != nil)
        }
    }
}

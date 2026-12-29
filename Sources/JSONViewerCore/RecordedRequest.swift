import Foundation

public struct RecordedRequest: Equatable, Sendable {
    public struct Header: Equatable, Sendable {
        public let name: String
        public let value: String
    }

    private static let connectionHeaders: Set<String> = ["accept-encoding", "connection", "content-length", "host"]

    public let address: String
    public let method: String
    public let headers: [Header]
    public let body: String?

    public init?(around path: TreePath, in root: JSONValue) {
        let places = (0...path.count).reversed().map { Array(path.prefix($0)) }
        for place in places {
            guard let value = root.value(at: place) else { continue }
            if let request = RecordedRequest(value["request"] ?? value) {
                self = request
                return
            }
        }
        return nil
    }

    init?(_ value: JSONValue) {
        guard case .string(let address)? = value["url"], address.lowercased().hasPrefix("http"),
              case .string(let method)? = value["method"],
              case .array(let headers)? = value["headers"] else { return nil }
        self.address = address
        self.method = method.uppercased()
        self.headers = RecordedRequest.pairs(headers).filter { header in
            !header.name.hasPrefix(":") && !RecordedRequest.connectionHeaders.contains(header.name.lowercased())
        }
        if case .string(let text)? = value["postData"]?["text"], !text.isEmpty {
            body = text
        } else {
            body = nil
        }
    }

    public var curl: String {
        var parts = ["curl \(RecordedRequest.quoted(address))"]
        if method == "HEAD" {
            parts.append("--head")
        } else if method != (body == nil ? "GET" : "POST") {
            parts.append("-X \(RecordedRequest.quoted(method))")
        }
        parts += headers.map { "-H " + RecordedRequest.quoted($0.value.isEmpty ? "\($0.name);" : "\($0.name): \($0.value)") }
        if let body { parts.append("--data-raw " + RecordedRequest.quoted(body)) }
        parts.append("--compressed")
        return parts.joined(separator: " \\\n  ")
    }

    private static func pairs(_ values: [JSONValue]) -> [Header] {
        values.compactMap { value in
            guard case .string(let name)? = value["name"], case .string(let content)? = value["value"] else { return nil }
            return Header(name: name, value: content)
        }
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacing("'", with: "'\\''") + "'"
    }
}

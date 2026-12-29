import Foundation

public struct BrowserRecording: Sendable {
    private let entries: [JSONValue]

    public init?(_ value: JSONValue) {
        guard case .array(let entries)? = value["log"]?["entries"], let first = entries.first,
              case .string? = first["request"]?["url"], first["response"]?.isObject == true else { return nil }
        self.entries = entries
    }

    public var requestCount: Int {
        entries.count
    }

    public var failedCount: Int {
        entries.reduce(0) { $0 + (BrowserRecording.hasFailed($1) ? 1 : 0) }
    }

    public var requestList: JSONValue {
        .array(entries.map(BrowserRecording.summary))
    }

    private static func hasFailed(_ entry: JSONValue) -> Bool {
        guard let status = number(entry["response"]?["status"]) else { return true }
        return status == 0 || status >= 400
    }

    private static func summary(of entry: JSONValue) -> JSONValue {
        let (request, response) = (entry["request"], entry["response"])
        let address = request?["url"]?.scalarText ?? ""
        let parts = URLComponents(string: address)
        let type = response?["content"]?["mimeType"]?.scalarText?.prefix { $0 != ";" }
        let sizes = [response?["_transferSize"], response?["content"]?["size"], response?["bodySize"]]
        return .object([
            JSONMember(key: "started", value: entry["startedDateTime"] ?? .null),
            JSONMember(key: "method", value: request?["method"] ?? .null),
            JSONMember(key: "status", value: response?["status"] ?? .null),
            JSONMember(key: "host", value: .string(parts?.host ?? "")),
            JSONMember(key: "path", value: .string(parts?.host == nil ? address : path(of: parts))),
            JSONMember(key: "type", value: type.map { JSONValue.string(String($0)) } ?? .null),
            JSONMember(key: "ms", value: milliseconds(entry["time"])),
            JSONMember(key: "waitMs", value: milliseconds(entry["timings"]?["wait"])),
            JSONMember(key: "size", value: sizes.compactMap { $0 }.first { (number($0) ?? -1) >= 0 } ?? .null),
            JSONMember(key: "error", value: response?["_error"] ?? .null)
        ])
    }

    private static func path(of parts: URLComponents?) -> String {
        guard let parts else { return "" }
        let path = parts.path.isEmpty ? "/" : parts.path
        return parts.query.map { "\(path)?\($0)" } ?? path
    }

    private static func number(_ value: JSONValue?) -> Double? {
        guard case .number(let number)? = value else { return nil }
        return number.doubleValue
    }

    private static func milliseconds(_ value: JSONValue?) -> JSONValue {
        guard let time = number(value), time >= 0, time < 1e12 else { return .null }
        let tenths = Int((time * 10).rounded())
        let text = tenths.isMultiple(of: 10) ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
        return .number(JSONNumber(literal: text))
    }
}

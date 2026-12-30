import Foundation

extension JSONDiff {
    private static let longestValue = 200

    public static func markdown(of changes: [JSONChange]) -> String {
        let formatter = JSONFormatter(style: .compact)
        func cell(_ value: JSONValue?) -> String {
            value.map { code(shortened(formatter.string(from: $0))) } ?? ""
        }
        let rows = changes.map { change in
            "| \(change.kind.rawValue) | \(code(change.location.description)) | \(cell(change.left)) | \(cell(change.right)) |\n"
        }
        return "| Change | Path | Before | After |\n| --- | --- | --- | --- |\n" + rows.joined()
    }

    private static func shortened(_ text: String) -> String {
        text.count > longestValue ? "\(text.prefix(longestValue))…" : text
    }

    private static func code(_ text: String) -> String {
        let text = text.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
        let longestRun = text.split { $0 != "`" }.map(\.count).max() ?? 0
        guard longestRun > 0 else { return "`\(text)`" }
        let fence = String(repeating: "`", count: longestRun + 1)
        return "\(fence) \(text) \(fence)"
    }
}

import Foundation
import JSONViewerCore

struct Comparison: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let other: JSONValue
    var diff: JSONDiff
}

enum ComparisonError: LocalizedError {
    case unreadable(JSONParseError?)

    var errorDescription: String? {
        switch self {
        case .unreadable(let error?):
            return error.localizedDescription
        case .unreadable(nil):
            return "The file is empty"
        }
    }
}

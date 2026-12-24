import Foundation
import JSONViewerCore

struct Comparison: Sendable {
    let title: String
    let other: JSONValue
    let diff: JSONDiff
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

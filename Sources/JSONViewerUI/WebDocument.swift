import Foundation

struct WebDocument: Sendable {
    let data: Data
    let name: String

    static func load(_ request: WebRequest) async throws -> WebDocument {
        let (data, response) = try await URLSession.shared.data(for: request.urlRequest)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw WebDocumentError.status(status)
        }
        return WebDocument(data: data, name: response.suggestedFilename ?? request.url.host() ?? "download")
    }

    static func url(from text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let isLocal = ["localhost", "127.0.0.1", "[::1]"].contains { text.hasPrefix($0) }
        let full = text.contains("://") ? text : (isLocal ? "http://" : "https://") + text
        guard let url = URL(string: full), ["http", "https"].contains(url.scheme?.lowercased()),
              url.host()?.isEmpty == false else { return nil }
        return url
    }

    static func suggestedAddress(in clipboard: String?) -> String {
        guard let clipboard, clipboard.utf8.count < 100_000 else { return "" }
        if CurlCommand.looksLikeCommand(clipboard) { return clipboard.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard clipboard.utf8.count < 2_000, clipboard.contains("://") else { return "" }
        return url(from: clipboard)?.absoluteString ?? ""
    }
}

enum WebDocumentError: LocalizedError {
    case status(Int)

    var errorDescription: String? {
        switch self {
        case .status(let code):
            return localized("The server answered \(code) \(HTTPURLResponse.localizedString(forStatusCode: code))")
        }
    }
}

import Foundation

struct WebDocument: Sendable {
    let data: Data
    let name: String

    static func load(_ url: URL) async throws -> WebDocument {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/json, text/plain;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw WebDocumentError.status(status)
        }
        return WebDocument(data: data, name: response.suggestedFilename ?? url.host() ?? "download")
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
        guard let clipboard, clipboard.count < 2_000, clipboard.contains("://") else { return "" }
        return url(from: clipboard)?.absoluteString ?? ""
    }
}

enum WebDocumentError: LocalizedError {
    case status(Int)

    var errorDescription: String? {
        switch self {
        case .status(let code):
            return "The server answered \(code) \(HTTPURLResponse.localizedString(forStatusCode: code))"
        }
    }
}

import Foundation

struct WebRequest: Hashable, Sendable {
    struct Header: Hashable, Sendable {
        let name: String
        let value: String
    }

    var url: URL
    var method = "GET"
    var headers: [Header] = []
    var body: Data?

    var urlRequest: URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.setValue("application/json, text/plain;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        for name in Set(headers.map { $0.name.lowercased() }) { request.setValue(nil, forHTTPHeaderField: name) }
        for header in headers { request.addValue(header.value, forHTTPHeaderField: header.name) }
        request.httpBody = body
        return request
    }

    static func read(_ text: String) throws -> WebRequest {
        if CurlCommand.looksLikeCommand(text) { return try CurlCommand(text).request }
        guard let url = WebDocument.url(from: text) else { throw WebRequestError.address(text) }
        return WebRequest(url: url)
    }
}

enum WebRequestError: LocalizedError, Equatable {
    case address(String)
    case unknownOption(String)
    case missingValue(String)
    case bodyFromFile
    case method(String)
    case openQuote

    var errorDescription: String? {
        switch self {
        case .address(let text):
            return text.isEmpty ? localized("There is no web address") : localized("\(String(text.prefix(200))): This is not a web address")
        case .unknownOption(let option):
            return localized("The curl option \(option) cannot be used here")
        case .missingValue(let option):
            return localized("The curl option \(option) has no value")
        case .bodyFromFile:
            return localized("A curl command that sends a file cannot be used here")
        case .method(let name):
            return localized("Only GET and POST can be opened, because \(name) may change something on the server")
        case .openQuote:
            return localized("The curl command ends inside a quote")
        }
    }
}

struct CurlCommand {
    private static let ignoredFlags: Set<String> = [
        "--compressed", "--silent", "--show-error", "--location", "--include", "--insecure", "--verbose", "--fail",
        "--globoff", "--http1.1", "--http2", "--no-buffer",
    ]
    private static let ignoredValues: Set<String> = [
        "--output", "--max-time", "--connect-timeout", "--write-out", "--retry",
    ]
    private static let shortNames: [Character: String] = [
        "X": "--request", "H": "--header", "d": "--data", "b": "--cookie", "A": "--user-agent", "e": "--referer",
        "u": "--user", "G": "--get", "s": "--silent", "S": "--show-error", "L": "--location", "i": "--include",
        "k": "--insecure", "v": "--verbose", "f": "--fail", "g": "--globoff", "N": "--no-buffer", "o": "--output",
        "m": "--max-time", "w": "--write-out",
    ]
    private static let ownHeaders: Set<String> = ["accept-encoding", "content-length", "host", "connection"]

    let request: WebRequest

    static func looksLikeCommand(_ text: String) -> Bool {
        let text = text.drop { $0.isWhitespace || $0 == "$" }
        return text.hasPrefix("curl") && text.dropFirst(4).first.map { $0.isWhitespace || $0 == "\\" } == true
    }

    init(_ text: String) throws {
        var words = try ShellWords(text).words[...]
        if words.first == "$" { words = words.dropFirst() }
        words = words.dropFirst()
        var address: String?
        var method: String?
        var headers: [WebRequest.Header] = []
        var data: [String] = []
        var sendsDataInAddress = false
        while let word = words.popFirst() {
            guard word.hasPrefix("-"), word.count > 1 else {
                address = word
                continue
            }
            for (option, attached) in try CurlCommand.options(in: word) {
                if CurlCommand.ignoredFlags.contains(option) { continue }
                if option == "--get" {
                    sendsDataInAddress = true
                    continue
                }
                guard let value = attached ?? words.popFirst() else { throw WebRequestError.missingValue(option) }
                switch option {
                case "--url":
                    address = value
                case "--request":
                    method = value.uppercased()
                case "--header":
                    guard let colon = value.firstIndex(of: ":") else { continue }
                    let name = String(value[..<colon])
                    guard !CurlCommand.ownHeaders.contains(name.lowercased()) else { continue }
                    let content = value[value.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    headers.append(.init(name: name, value: content))
                case "--data", "--data-ascii", "--data-binary":
                    guard !value.hasPrefix("@") else { throw WebRequestError.bodyFromFile }
                    data.append(value)
                case "--data-raw", "--json":
                    data.append(value)
                    if option == "--json" { headers.append(.init(name: "Content-Type", value: "application/json")) }
                case "--cookie":
                    headers.append(.init(name: "Cookie", value: value))
                case "--user-agent":
                    headers.append(.init(name: "User-Agent", value: value))
                case "--referer":
                    headers.append(.init(name: "Referer", value: value))
                case "--user":
                    headers.append(.init(name: "Authorization", value: "Basic \(Data(value.utf8).base64EncodedString())"))
                default:
                    guard CurlCommand.ignoredValues.contains(option) else { throw WebRequestError.unknownOption(option) }
                }
            }
        }
        if sendsDataInAddress, !data.isEmpty, let plain = address {
            address = "\(plain)\(plain.contains("?") ? "&" : "?")\(data.joined(separator: "&"))"
            data = []
        }
        guard let address, let url = WebDocument.url(from: address) else { throw WebRequestError.address(address ?? "") }
        let name = method ?? (data.isEmpty ? "GET" : "POST")
        guard ["GET", "POST"].contains(name) else { throw WebRequestError.method(name) }
        if !data.isEmpty, !headers.contains(where: { $0.name.lowercased() == "content-type" }) {
            headers.append(.init(name: "Content-Type", value: "application/x-www-form-urlencoded"))
        }
        request = WebRequest(
            url: url,
            method: name,
            headers: headers,
            body: data.isEmpty ? nil : Data(data.joined(separator: "&").utf8)
        )
    }

    private static func options(in word: String) throws -> [(String, String?)] {
        if word.hasPrefix("--") {
            guard let equals = word.firstIndex(of: "=") else { return [(word, nil)] }
            return [(String(word[..<equals]), String(word[word.index(after: equals)...]))]
        }
        var options: [(String, String?)] = []
        var rest = word.dropFirst()
        while let letter = rest.popFirst() {
            guard let name = shortNames[letter] else { throw WebRequestError.unknownOption("-\(letter)") }
            guard !ignoredFlags.contains(name), name != "--get" else {
                options.append((name, nil))
                continue
            }
            options.append((name, rest.isEmpty ? nil : String(rest)))
            break
        }
        return options
    }
}

struct ShellWords {
    let words: [String]

    init(_ text: String) throws {
        var words: [String] = []
        var word: String?
        var characters = Array(text)[...]
        while let character = characters.popFirst() {
            switch character {
            case "'":
                word = (word ?? "") + (try ShellWords.plainQuote(&characters))
            case "\"":
                word = (word ?? "") + (try ShellWords.doubleQuote(&characters))
            case "$" where characters.first == "'":
                characters.removeFirst()
                word = (word ?? "") + (try ShellWords.escapedQuote(&characters))
            case "\\":
                guard let next = characters.popFirst() else { break }
                if next.isNewline || (next.isWhitespace && word == nil) { continue }
                word = (word ?? "") + String(next)
            case _ where character.isWhitespace:
                if let finished = word { words.append(finished) }
                word = nil
            default:
                word = (word ?? "") + String(character)
            }
        }
        if let word { words.append(word) }
        self.words = words
    }

    private static func plainQuote(_ characters: inout ArraySlice<Character>) throws -> String {
        guard let end = characters.firstIndex(of: "'") else { throw WebRequestError.openQuote }
        defer { characters = characters[(end + 1)...] }
        return String(characters[..<end])
    }

    private static func doubleQuote(_ characters: inout ArraySlice<Character>) throws -> String {
        var text = ""
        while let character = characters.popFirst() {
            if character == "\"" { return text }
            guard character == "\\", let next = characters.first else {
                text.append(character)
                continue
            }
            characters.removeFirst()
            if next.isNewline { continue }
            if !"\\\"$`".contains(next) { text.append("\\") }
            text.append(next)
        }
        throw WebRequestError.openQuote
    }

    private static func escapedQuote(_ characters: inout ArraySlice<Character>) throws -> String {
        var units: [UInt16] = []
        while let character = characters.popFirst() {
            if character == "'" { return String(decoding: units, as: UTF16.self) }
            guard character == "\\", let next = characters.popFirst() else {
                units.append(contentsOf: String(character).utf16)
                continue
            }
            switch next {
            case "n":
                units.append(0x0A)
            case "r":
                units.append(0x0D)
            case "t":
                units.append(0x09)
            case "u":
                let digits = String(characters.prefix(4))
                guard digits.count == 4, let unit = UInt16(digits, radix: 16) else {
                    units.append(contentsOf: "\\u".utf16)
                    continue
                }
                characters = characters.dropFirst(4)
                units.append(unit)
            default:
                units.append(contentsOf: String(next).utf16)
            }
        }
        throw WebRequestError.openQuote
    }
}

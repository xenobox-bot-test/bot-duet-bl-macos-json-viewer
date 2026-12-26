import XCTest
@testable import JSONViewerCore
@testable import JSONViewerUI

final class LocalizationTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let packaging = root.appendingPathComponent("Packaging")

    private func korean() throws -> [String: String] {
        let data = try Data(contentsOf: Self.packaging.appendingPathComponent("ko.lproj/Localizable.strings"))
        let strings = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(strings as? [String: String])
    }

    private func withoutFormats(_ key: String) -> String {
        key.replacing(#/%(\d\$)?(lld|@)/#, with: "%")
    }

    private func formats(_ text: String) -> [String] {
        var next = 1
        return text.matches(of: #/%(?:(\d)\$)?(lld|@)/#).map { match in
            let position = match.1.flatMap { Int($0) } ?? next
            next += 1
            return "\(position)\(match.2)"
        }.sorted()
    }

    func testTranslatesEveryTextOfTheScreens() throws {
        let known = Set(try korean().keys.map(withoutFormats))
        let files = try ["JSONViewerCore", "JSONViewerUI"].flatMap { name in
            let folder = Self.root.appendingPathComponent("Sources/\(name)")
            return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        }
        var found: Set<String> = []
        for file in files where file.pathExtension == "swift" {
            let texts = ScreenTexts(in: try String(contentsOf: file, encoding: .utf8)).keys
            XCTAssertEqual(texts.filter { !known.contains($0) }, [], file.lastPathComponent)
            found.formUnion(texts)
        }
        XCTAssertGreaterThan(found.count, 320)
        var names = DiffTableView.Column.allCases.map(\.rawValue) + LogTableView.Column.allCases.map(\.rawValue)
        names += LogGroupTableView.Column.allCases.map(\.rawValue) + ViewMode.allCases.map(\.rawValue)
        names += JSONChange.Kind.allCases.map(\.rawValue.capitalized)
        let decoded: [DecodedValue.Kind] = [.time, .token, .json, .base64, .percentEncoding]
        names += decoded.map(\.rawValue) + ["a quoted key", "',' or '}'", "',' or ']'"]
        XCTAssertEqual(names.filter { !known.contains($0) }, [])
        XCTAssertEqual(known.subtracting(found).subtracting(names).sorted(), [])
    }

    func testKeepsThePartsThatAreFilledIn() throws {
        for (key, text) in try korean() {
            XCTAssertFalse(text.isEmpty, key)
            XCTAssertEqual(formats(text), formats(key), key)
        }
    }

    func testFindsTextsInCode() {
        let code = #"""
        Text("One \(name(of: "x")) \(count)").help(isOn ? "On" : "Off")
        Button("Go \"on\"", systemImage: "arrow") { run("ignored") }
        let text = localized("Line\nbreak"); Text(verbatim); Picker(
            "Choice", selection: $choice)
        """#
        XCTAssertEqual(ScreenTexts(in: code).keys, ["One % %", "On", "Off", "Go \"on\"", "Line\nbreak", "Choice"])
    }
}

private struct ScreenTexts {
    private static let callers: Set<String> = [
        "Text", "Button", "Label", "Toggle", "Menu", "Picker", "Section", "CommandMenu", "TextField",
        "ContentUnavailableView", "localized", "help", "alert", "accessibilityLabel", "navigationSubtitle", "report", "failure"
    ]

    private let code: [Character]
    private(set) var keys: [String] = []

    init(in text: String) {
        code = Array(text)
        var openCalls: [(name: String, isFirstArgument: Bool)] = []
        var word = ""
        var index = 0
        while index < code.count {
            let character = code[index]
            if character == "\"" {
                let isRaw = index > 0 && code[index - 1] == "#"
                let (key, end) = isRaw ? ("", endOfRawText(from: index)) : readText(from: index)
                if let call = openCalls.last, call.isFirstArgument, ScreenTexts.callers.contains(call.name),
                   key.contains(where: { $0.isASCII && $0.isLetter }), !key.hasPrefix("https://"), !key.hasPrefix("@.") {
                    keys.append(key)
                }
                index = end
                word = ""
                continue
            }
            switch character {
            case "(", "[", "{":
                openCalls.append((character == "(" ? word : "", true))
                word = ""
            case ")", "]", "}":
                _ = openCalls.popLast()
                word = ""
            case ",":
                if !openCalls.isEmpty { openCalls[openCalls.count - 1].isFirstArgument = false }
                word = ""
            default:
                if character.isLetter || character.isNumber || character == "_" { word.append(character) } else { word = "" }
            }
            index += 1
        }
    }

    private func endOfRawText(from start: Int) -> Int {
        var index = start + 1
        while index + 1 < code.count, !(code[index] == "\"" && code[index + 1] == "#") { index += 1 }
        return index + 2
    }

    private func readText(from start: Int) -> (key: String, end: Int) {
        var key = ""
        var index = start + 1
        while index < code.count, code[index] != "\"" {
            guard code[index] == "\\", index + 1 < code.count else {
                key.append(code[index])
                index += 1
                continue
            }
            index += 2
            guard code[index - 1] == "(" else {
                key.append(code[index - 1] == "n" ? "\n" : code[index - 1])
                continue
            }
            key.append("%")
            var depth = 1
            while depth > 0, index < code.count {
                if code[index] == "\"" {
                    index = readText(from: index).end
                    continue
                }
                if code[index] == "(" { depth += 1 }
                if code[index] == ")" { depth -= 1 }
                index += 1
            }
        }
        return (key, index + 1)
    }
}

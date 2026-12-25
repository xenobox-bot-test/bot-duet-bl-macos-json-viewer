import Foundation
import Observation

@MainActor
@Observable
public final class TabSession {
    public static let shared = TabSession()
    private static let key = "lastOpenFiles"

    public private(set) var previousFiles: [URL]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var openFiles: [(window: ObjectIdentifier, files: [URL])] = []

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        previousFiles = (defaults.stringArray(forKey: Self.key) ?? []).map { URL(fileURLWithPath: $0) }
    }

    func save(_ files: [URL], of window: ObjectIdentifier) {
        if let index = openFiles.firstIndex(where: { $0.window == window }) {
            openFiles[index].files = files
        } else {
            openFiles.append((window, files))
        }
        let paths = openFiles.flatMap(\.files).map(\.standardizedFileURL.path)
        let unique = paths.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        defaults.set(unique, forKey: Self.key)
    }

    func takePreviousFiles() -> [URL] {
        defer { previousFiles = [] }
        return previousFiles.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

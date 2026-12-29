import Foundation
import Observation

@MainActor
@Observable
public final class RecentFiles {
    public static let shared = RecentFiles()
    static let limit = 10
    private static let key = "recentFiles"

    public private(set) var urls: [URL]
    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let paths = defaults.stringArray(forKey: Self.key) ?? []
        urls = paths.prefix(Self.limit).map { URL(fileURLWithPath: $0) }
    }

    public func add(_ url: URL) {
        let url = url.standardizedFileURL
        save([url] + urls.filter { $0.path != url.path })
    }

    public func remove(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard urls.contains(where: { $0.path == path }) else { return }
        save(urls.filter { $0.path != path })
    }

    public func clear() {
        save([])
    }

    func title(for url: URL) -> String {
        let name = url.hasDirectoryPath ? "\(url.lastPathComponent)/" : url.lastPathComponent
        guard urls.filter({ $0.lastPathComponent == url.lastPathComponent }).count > 1 else { return name }
        let folder = url.deletingLastPathComponent().path
        return "\(name) — \((folder as NSString).abbreviatingWithTildeInPath)"
    }

    private func save(_ newURLs: [URL]) {
        urls = Array(newURLs.prefix(Self.limit))
        defaults.set(urls.map(\.path), forKey: Self.key)
    }
}

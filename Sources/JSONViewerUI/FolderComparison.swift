import Foundation
import JSONViewerCore

struct FolderComparison: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case same
        case changed(count: Int?)
        case onlyHere
        case onlyThere
    }

    private static let largestParsedFile = 5 * 1_048_576

    let other: FolderListing
    let states: [String: State]

    init(of listing: FolderListing, with other: FolderListing) {
        self.other = other
        let files = Dictionary(listing.files.map { ($0.path, $0) }) { first, _ in first }
        let otherFiles = Dictionary(other.files.map { ($0.path, $0) }) { first, _ in first }
        var states: [String: State] = [:]
        for (path, file) in files where !Task.isCancelled {
            states[path] = otherFiles[path].map { FolderComparison.state(of: file, comparedWith: $0) } ?? .onlyHere
        }
        for path in otherFiles.keys where files[path] == nil { states[path] = .onlyThere }
        self.states = states
    }

    var filesOnlyThere: [FolderFile] {
        other.files.filter { states[$0.path] == .onlyThere }
    }

    func counterpart(of file: FolderFile) -> FolderFile? {
        other.files.first { $0.path == file.path }
    }

    private static func state(of file: FolderFile, comparedWith other: FolderFile) -> State {
        if file.size == other.size, FileManager.default.contentsEqual(atPath: file.url.path, andPath: other.url.path) {
            return .same
        }
        guard max(file.size, other.size) <= largestParsedFile, holdsValue(file.name),
              let value = autoreleasepool(invoking: { try? LoadedFile(url: file.url).content.value }),
              let otherValue = autoreleasepool(invoking: { try? LoadedFile(url: other.url).content.value }) else {
            return .changed(count: nil)
        }
        let count = JSONDiff(left: value, right: otherValue).changes.count
        return count == 0 ? .same : .changed(count: count)
    }

    private static func holdsValue(_ name: String) -> Bool {
        switch ViewerDocument.Format(fileName: CompressedFormat.contentName(for: name)) {
        case .lines, .text:
            return false
        case .automatic, .json, .csv, .yaml, .toml, .propertyList, .settings, .xml:
            return true
        }
    }
}

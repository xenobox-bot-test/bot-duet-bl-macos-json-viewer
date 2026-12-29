import Foundation
import JSONViewerCore

struct FolderFile: Identifiable, Equatable, Sendable {
    let url: URL
    let path: String
    let size: Int
    let modified: Date

    var id: URL {
        url
    }

    var name: String {
        url.lastPathComponent
    }

    var folder: String? {
        path == name ? nil : String(path.dropLast(name.count + 1))
    }
}

struct FolderListing: Equatable, Sendable {
    static let fileLimit = 2_000
    static let visitLimit = 50_000
    static let skippedFolders: Set<String> = ["node_modules", "DerivedData", "Pods"]

    let files: [FolderFile]
    let isCut: Bool

    init(_ folder: URL, fileLimit: Int = FolderListing.fileLimit) throws {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let found = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in true }
        )
        var files: [FolderFile] = []
        var visited = 0
        var isCut = false
        while let found, let url = found.nextObject() as? URL {
            visited += 1
            guard visited <= FolderListing.visitLimit, !Task.isCancelled else {
                isCut = true
                break
            }
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            if values.isDirectory == true, FolderListing.skippedFolders.contains(url.lastPathComponent) {
                found.skipDescendants()
            }
            guard values.isRegularFile == true, FolderListing.canList(url.lastPathComponent) else { continue }
            guard files.count < fileLimit else {
                isCut = true
                break
            }
            files.append(FolderFile(
                url: url,
                path: url.pathComponents.suffix(max(found.level, 1)).joined(separator: "/"),
                size: values.fileSize ?? 0,
                modified: values.contentModificationDate ?? .distantPast
            ))
        }
        self.files = files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        self.isCut = isCut
    }

    static func isFolder(_ url: URL) -> Bool {
        guard url.isFileURL, let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
        return values.isDirectory == true && values.isPackage != true
    }

    static func canList(_ name: String) -> Bool {
        var name = name.lowercased()
        if name.hasSuffix(".gz") { name.removeLast(3) }
        let fileExtension = (name as NSString).pathExtension
        switch ViewerDocument.Format(fileName: name) {
        case .lines, .csv, .yaml, .toml, .propertyList, .settings, .json:
            return true
        case .text:
            return !fileExtension.isEmpty
        case .automatic:
            return jsonExtensions.contains(fileExtension) || fileExtension.hasPrefix("log-")
        }
    }

    private static let jsonExtensions: Set<String> = [
        "json", "jsonc", "geojson", "topojson", "har", "sarif", "ipynb", "webmanifest", "avsc", "resolved"
    ]
}

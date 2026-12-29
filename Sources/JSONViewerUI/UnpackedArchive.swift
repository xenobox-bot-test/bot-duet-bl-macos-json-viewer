import Foundation
import JSONViewerCore

public enum UnpackedArchive {
    private static let largestTotal = 1_073_741_824
    static let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("JSONViewer-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)

    static func isArchive(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == "zip" && !FolderListing.isFolder(url)
    }

    static func contains(_ url: URL) -> Bool {
        url.isFileURL && url.pathComponents.contains(root.lastPathComponent)
    }

    static func unpack(_ url: URL) throws -> URL {
        let archive = try ZipArchive(Data(contentsOf: url, options: .mappedIfSafe))
        let folder = root
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            var left = largestTotal
            let entries = archive.entries.filter { canList($0.path) }
            for entry in entries.prefix(FolderListing.fileLimit + 1) {
                try Task.checkCancellation()
                let contents = try autoreleasepool { try archive.contents(of: entry, limit: left) }
                left -= contents.count
                try write(contents, of: entry, to: folder)
            }
        } catch {
            try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
            throw error
        }
        return folder
    }

    public static func removeAll() {
        try? FileManager.default.removeItem(at: root)
    }

    private static func canList(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        guard let name = parts.last, FolderListing.canList(name) else { return false }
        return !parts.contains { $0.hasPrefix(".") || $0 == "__MACOSX" || FolderListing.skippedFolders.contains($0) }
    }

    private static func write(_ contents: Data, of entry: ZipArchive.Entry, to folder: URL) throws {
        let url = folder.appendingPathComponent(entry.path)
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url)
        var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o444]
        attributes[.modificationDate] = entry.modified
        try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path)
    }
}

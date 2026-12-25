import Foundation

struct FileStamp: Equatable, Sendable {
    let date: Date
    let size: Int

    init?(_ url: URL) {
        let file = URL(fileURLWithPath: url.resolvingSymlinksInPath().path)
        guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let date = values.contentModificationDate, let size = values.fileSize else { return nil }
        self.date = date
        self.size = size
    }

    static func write(_ text: String, to url: URL) throws -> FileStamp? {
        let file = url.resolvingSymlinksInPath()
        let permissions = try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]
        try Data(text.utf8).write(to: file, options: .atomic)
        if let permissions {
            try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path)
        }
        return FileStamp(file)
    }
}

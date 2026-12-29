import XCTest
@testable import JSONViewerUI

@MainActor
final class ZipFileTests: XCTestCase {
    private func zipFile(_ files: [String: String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let contents = folder.appendingPathComponent("contents")
        for (path, text) in files {
            let url = contents.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "-r", "../bundle.zip", "."]
        zip.currentDirectoryURL = contents
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        return folder.appendingPathComponent("bundle.zip")
    }

    private func makeRecentFiles() throws -> RecentFiles {
        let name = UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return RecentFiles(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
    }

    func testListsTheFilesOfAZipFile() async throws {
        let log = (0..<2_000).map { "20:00:01 INFO line \($0)" }.joined(separator: "\n") + "\n"
        let url = try zipFile(["app.log": log, "conf/a.json": #"{"a":1}"#, "photo.png": "no", ".hidden.json": "{}"])
        let recentFiles = try makeRecentFiles()
        let tabs = DocumentTabs(recentFiles: recentFiles)
        await tabs.open(url)
        XCTAssertNil(tabs.folder.problem)
        XCTAssertTrue(tabs.folder.isArchive)
        XCTAssertEqual(tabs.folder.files.map(\.path), ["app.log", "conf/a.json"])
        for file in tabs.folder.files { await tabs.open(file.url) }
        await tabs.selected.waitForParse()
        XCTAssertEqual(tabs.tabs.first?.text, log)
        XCTAssertEqual(tabs.selected.jsonValue?["a"]?.scalarText, "1")
        XCTAssertFalse(tabs.selected.canSaveInPlace)
        XCTAssertEqual(recentFiles.urls.map(\.lastPathComponent), ["bundle.zip"])
        let unpacked = try XCTUnwrap(tabs.selected.fileURL)
        XCTAssertTrue(UnpackedArchive.contains(unpacked))
        XCTAssertFalse(UnpackedArchive.contains(url))
    }

    func testOpensTheOnlyFileOfAZipFile() async throws {
        let tabs = DocumentTabs()
        await tabs.open(try zipFile(["server.log": "20:00:01 INFO one\n", "read.me": "x"]))
        await tabs.selected.waitForParse()
        XCTAssertNil(tabs.folder.url)
        XCTAssertEqual(tabs.selected.title, "server.log")
        XCTAssertEqual(tabs.selected.log?.entries.count, 1)
    }

    func testTellsWhenAZipFileIsDamaged() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
        try Data("not a zip file at all, only words".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let tabs = DocumentTabs()
        await tabs.open(url)
        XCTAssertEqual(tabs.folder.problem, "The zip file is damaged or is still downloading.")
    }
}

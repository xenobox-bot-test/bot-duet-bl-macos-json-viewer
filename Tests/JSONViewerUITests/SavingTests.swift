import XCTest
@testable import JSONViewerUI

@MainActor
final class SavingTests: XCTestCase {
    private func file(_ name: String, _ data: Data) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func text(of url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    func testSavesEditedTextInPlace() async throws {
        let url = try file("a.json", Data("[1]".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let model = DocumentModel()
        await model.open(url)
        XCTAssertFalse(model.canSave)
        model.text = "[1, \"가\"]"
        XCTAssertTrue(model.isEdited)
        XCTAssertTrue(model.canSaveInPlace)
        await model.save()
        XCTAssertNil(model.saveError)
        XCTAssertFalse(model.isEdited)
        XCTAssertEqual(try text(of: url), "[1, \"가\"]")
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
        model.text = "[2]"
        await model.save()
        XCTAssertEqual(try text(of: url), "[2]")
    }

    func testAsksBeforeReplacingChangesOfAnotherProgram() async throws {
        let url = try file("a.json", Data("[1]".utf8))
        let model = DocumentModel()
        await model.open(url)
        model.text = "[2]"
        try Data("[1, 1, 1]".utf8).write(to: url)
        await model.save()
        XCTAssertTrue(model.isChangedOnDisk)
        XCTAssertTrue(model.isEdited)
        XCTAssertEqual(try text(of: url), "[1, 1, 1]")
        await model.save(to: url)
        XCTAssertFalse(model.isChangedOnDisk)
        XCTAssertFalse(model.isEdited)
        XCTAssertEqual(try text(of: url), "[2]")
    }

    func testKeepsSymbolicLinks() async throws {
        let url = try file("a.json", Data("[1]".utf8))
        let link = url.deletingLastPathComponent().appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        let model = DocumentModel()
        await model.open(link)
        model.text = "[2]"
        await model.save()
        XCTAssertEqual(try text(of: url), "[2]")
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))
    }

    func testNeedsNewFileForPastedAndUnreadableText() async throws {
        let model = DocumentModel()
        XCTAssertFalse(model.canSave)
        model.text = "[1]"
        XCTAssertTrue(model.canSave)
        XCTAssertFalse(model.canSaveInPlace)
        XCTAssertEqual(model.suggestedFileName, "Untitled.json")
        let url = try file("other.json", Data())
        await model.save(to: url)
        XCTAssertEqual(model.fileURL, url)
        XCTAssertEqual(model.title, "other.json")
        XCTAssertFalse(model.canSave)
        let broken = try file("latin.log", Data([0x49, 0x4E, 0x46, 0x4F, 0x20, 0xE9, 0x0A]))
        await model.open(broken)
        model.text += "INFO b\n"
        XCTAssertFalse(model.canSaveInPlace)
    }

    func testAsksBeforeClosingTabsWithUnsavedFiles() async throws {
        let files = [try file("a.json", Data("[1]".utf8)), try file("b.json", Data("[2]".utf8))]
        let tabs = DocumentTabs()
        await tabs.open(files)
        let (first, second) = (tabs.tabs[0], tabs.tabs[1])
        let pasted = tabs.add()
        pasted.text = "[3]"
        XCTAssertTrue(tabs.unsaved.isEmpty)
        tabs.requestClose(pasted)
        XCTAssertEqual(tabs.tabs.count, 2)
        first.text = "[10]"
        XCTAssertEqual(tabs.unsaved.map(\.title), ["a.json"])
        tabs.requestClose(first)
        XCTAssertTrue(tabs.closing === first)
        XCTAssertTrue(tabs.selected === first)
        XCTAssertEqual(tabs.tabs.count, 2)
        tabs.cancelClosing()
        await tabs.saveAndClose(first)
        XCTAssertEqual(try text(of: files[0]), "[10]")
        XCTAssertEqual(tabs.tabs.count, 1)
        second.text = "[20]"
        UnsavedChanges.watch(tabs)
        XCTAssertEqual(UnsavedChanges.models.count, 1)
        try Data("[2, 2, 2]".utf8).write(to: files[1])
        let isSaved = await UnsavedChanges.save(UnsavedChanges.models)
        XCTAssertFalse(isSaved)
        XCTAssertTrue(second.isChangedOnDisk)
        UnsavedChanges.forget(tabs)
        XCTAssertTrue(UnsavedChanges.models.isEmpty)
    }

    func testNoticesFileChangedByAnotherProgram() async throws {
        let url = try file("a.json", Data("[1]".utf8))
        let model = DocumentModel()
        await model.open(url)
        await model.checkFile()
        XCTAssertFalse(model.isOutdated)
        try Data("[1, 2]".utf8).write(to: url)
        await model.checkFile()
        XCTAssertTrue(model.isOutdated)
        await model.reload()
        XCTAssertFalse(model.isOutdated)
        XCTAssertEqual(model.text, "[1, 2]")
        try Data("[1, 2, 3]".utf8).write(to: url)
        await model.checkFile()
        model.dismissOutdated()
        await model.checkFile()
        XCTAssertFalse(model.isOutdated)
        try Data("[1, 2, 3, 4]".utf8).write(to: url)
        await model.checkFile()
        XCTAssertTrue(model.isOutdated)
        model.text = "[5]"
        XCTAssertFalse(model.canReload)
        await model.save(to: url)
        await model.checkFile()
        XCTAssertFalse(model.isOutdated)
        try FileManager.default.removeItem(at: url)
        await model.checkFile()
        XCTAssertFalse(model.isOutdated)
    }

    func testSavesTextEditedAfterFollowing() async throws {
        let url = try file("a.log", Data("20:00:01 INFO a\n".utf8))
        let model = DocumentModel()
        await model.open(url)
        model.startFollowing(interval: .milliseconds(20))
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("20:00:02 INFO b\n".utf8))
        try handle.close()
        for _ in 0..<200 where model.log?.entries.count != 2 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.log?.entries.count, 2)
        await model.checkFile()
        XCTAssertFalse(model.isOutdated)
        model.text += "20:00:03 INFO c\n"
        await model.save()
        XCTAssertFalse(model.isChangedOnDisk)
        XCTAssertEqual(try text(of: url), model.text)
    }

    func testReportsFailure() async throws {
        let model = DocumentModel(text: "[1]")
        await model.save(to: URL(fileURLWithPath: "/missing-folder/a.json"))
        XCTAssertEqual(model.saveError?.hasPrefix("a.json:"), true)
        XCTAssertNil(model.fileURL)
    }
}

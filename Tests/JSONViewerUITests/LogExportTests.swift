import XCTest
@testable import JSONViewerUI

@MainActor
final class LogExportTests: XCTestCase {
    private let text = "10:00:01 INFO one\n10:00:02 ERROR two\n\tat Api.run\n10:00:03 INFO three\n"

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func openLog(in folder: URL) async throws -> (DocumentModel, URL) {
        let url = folder.appendingPathComponent("server.log")
        try Data(text.utf8).write(to: url)
        let model = DocumentModel()
        await model.open(url)
        return (model, url)
    }

    func testSavesOnlyTheLinesShown() async throws {
        let folder = try makeFolder()
        let (model, _) = try await openLog(in: folder)
        let log = try XCTUnwrap(model.log)
        log.toggle(.error)
        await log.waitForFilter()
        let target = folder.appendingPathComponent("errors.log")
        await model.exportLog(to: target)
        XCTAssertNil(model.exportError)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "10:00:02 ERROR two\n\tat Api.run\n")
        await model.open(target)
        XCTAssertEqual(model.log?.entries.count, 2)
    }

    func testRefusesToReplaceTheOpenLog() async throws {
        let folder = try makeFolder()
        let (model, source) = try await openLog(in: folder)
        let link = folder.appendingPathComponent("link.log")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        for target in [source, link] {
            await model.exportLog(to: target)
            XCTAssertNotNil(model.exportError)
            XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), text)
            model.dismissExportError()
            XCTAssertNil(model.exportError)
        }
    }

    func testSavesTheRowsShownInTheTable() async throws {
        let folder = try makeFolder()
        let source = folder.appendingPathComponent("users.csv")
        try Data("name,age\n민수,31\n지우,27\n서연,40\n".utf8).write(to: source)
        let model = DocumentModel()
        await model.open(source)
        let table = try XCTUnwrap(model.table)
        await table.waitForTable()
        XCTAssertEqual(model.tableExportName, "users-table.csv")
        table.sort(TableModel.Sorting(column: try XCTUnwrap(table.table?.columns.last), ascending: true))
        table.filterText = "3"
        await table.waitForTable()
        let target = folder.appendingPathComponent(model.tableExportName)
        await model.exportTable(to: target)
        XCTAssertNil(model.exportError)
        XCTAssertEqual(try Data(contentsOf: target), Data("\u{FEFF}name,age\r\n민수,31\r\n".utf8))
        await model.exportTable(to: source)
        XCTAssertNotNil(model.exportError)
    }

    func testReportsWhenTheFileCannotBeWritten() async throws {
        let folder = try makeFolder()
        let (model, _) = try await openLog(in: folder)
        await model.exportLog(to: folder.appendingPathComponent("missing/errors.log"))
        XCTAssertEqual(model.exportError?.hasPrefix("errors.log: "), true)
    }
}

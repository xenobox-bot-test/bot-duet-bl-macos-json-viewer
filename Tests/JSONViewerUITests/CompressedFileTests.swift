import XCTest
@testable import JSONViewerUI

@MainActor
final class CompressedFileTests: XCTestCase {
    private func compressedFile(_ name: String, _ text: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        let gzip = try Process.run(URL(fileURLWithPath: "/usr/bin/gzip"), arguments: [url.path])
        gzip.waitUntilExit()
        XCTAssertEqual(gzip.terminationStatus, 0)
        return url.appendingPathExtension("gz")
    }

    func testOpensCompressedLog() async throws {
        let model = DocumentModel()
        let text = "20:00:01 INFO one\n20:00:02 ERROR two\n"
        await model.open(try compressedFile("server.log.2", text))
        XCTAssertNil(model.fileError)
        XCTAssertEqual(model.title, "server.log.2.gz")
        XCTAssertEqual(model.text, text)
        XCTAssertEqual(model.log?.levelCounts, [.info: 1, .error: 1])
        XCTAssertFalse(model.canFollow)
        model.startFollowing()
        XCTAssertFalse(model.isFollowing)
    }

    func testOpensLogsInOtherFormats() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let contents = [
            "app.log.2.bz2": "QlpoOTFBWSZTWfsYFg0AAAFWIQAQQAACAJAAIEAACCAAMQwIIaMnqdMUUA8XckU4UJD7GBYN",
            "app.log.3.xz": "/Td6WFoAAATm1rRGAgAhARYAAAB0L+WjAQAJRVJST1Ig65GYCgAAACFt7NmYKiZjAAEiChUa4WcftvN9AQAAAAAEWVo=",
            "app.log.4.zst": "KLUv/SQKUQAARVJST1Ig65GYCs4Zuvw="
        ]
        for (name, content) in contents {
            let url = folder.appendingPathComponent(name)
            try XCTUnwrap(Data(base64Encoded: content)).write(to: url)
            let model = DocumentModel()
            await model.open(url)
            XCTAssertNil(model.fileError)
            XCTAssertEqual(model.text, "ERROR 둘\n")
            XCTAssertEqual(model.log?.levelCounts, [.error: 1])
            XCTAssertFalse(model.canFollow)
            XCTAssertEqual(model.suggestedFileName, String(name.prefix(9)))
            XCTAssertTrue(FolderListing.canList(name))
        }
    }

    func testKeepsLogFormatWhenCompressedLogIsEdited() async throws {
        let model = DocumentModel()
        await model.open(try compressedFile("app.log", "[1]\n"))
        XCTAssertEqual(model.log?.entries.count, 1)
        model.text = "[1]\n[2]\n"
        await model.waitForParse()
        XCTAssertEqual(model.log?.entries.count, 2)
    }

    func testFollowsPlainLogAfterCompressedOne() async throws {
        let url = try compressedFile("server.log", "INFO old\n")
        let plain = url.deletingPathExtension()
        try Data("INFO new\n".utf8).write(to: plain)
        let model = DocumentModel()
        await model.open(url)
        XCTAssertFalse(model.canFollow)
        await model.open(plain)
        XCTAssertTrue(model.canFollow)
    }

    func testOpensAndComparesCompressedDocuments() async throws {
        let model = DocumentModel()
        await model.open(try compressedFile("old.json", "{\"a\": 1}"))
        XCTAssertEqual(model.jsonValue?.childCount, 1)
        await model.compare(with: try compressedFile("new.json", "{\"a\": 2}"))
        XCTAssertNil(model.fileError)
        XCTAssertEqual(model.comparison?.title, "new.json.gz")
        XCTAssertEqual(model.mode, .diff)
    }

    func testExplainsFileThatIsCutOff() async throws {
        let url = try compressedFile("server.log", "INFO one\n")
        try Data(contentsOf: url).dropLast(6).write(to: url)
        let model = DocumentModel(text: "[1]")
        await model.open(url)
        let message = try XCTUnwrap(model.fileError)
        XCTAssertTrue(message.hasPrefix("server.log.gz: The compressed file ends too early"), message)
        XCTAssertEqual(model.text, "[1]")
    }

    func testProgressGrowsWhileUnpacking() throws {
        let text = "[" + (0..<200_000).map { "\"값 \($0)\"" }.joined(separator: ",\n") + "]"
        let reported = Reported()
        let file = try LoadedFile(url: try compressedFile("large.json", text)) { reported.append($0) }
        XCTAssertTrue(file.isCompressed)
        XCTAssertEqual(file.text, text)
        XCTAssertEqual(reported.values, reported.values.sorted())
        XCTAssertTrue(reported.values.contains { $0 > 0.2 && $0 < 0.4 })
        XCTAssertEqual(reported.values.last, 1)
    }
}

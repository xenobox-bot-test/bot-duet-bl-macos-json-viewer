import Foundation
import XCTest
@testable import JSONViewerCore

final class ZipArchiveTests: XCTestCase {
    private struct Item {
        let name: Data
        let contents: Data
        let checksum: Int
        var flags = 0
        var method = 0
    }

    private func number(_ value: Int, _ length: Int) -> Data {
        Data((0..<length).map { UInt8(value >> (8 * $0) & 0xFF) })
    }

    private func joined(_ parts: [Data]) -> Data {
        parts.reduce(into: Data()) { $0.append($1) }
    }

    private func archive(_ items: [Item], comment: String = "") -> Data {
        var data = Data()
        var directory = Data()
        for item in items {
            let fields = joined([
                number(item.flags, 2), number(item.method, 2), number(10 << 11 | 5 << 5 | 15, 2),
                number(46 << 9 | 12 << 5 | 29, 2), number(item.checksum, 4), number(item.contents.count, 4),
                number(item.contents.count, 4), number(item.name.count, 2), number(0, 2)
            ])
            directory += joined([
                number(0x0201_4B50, 4), number(20, 2), number(20, 2), fields, number(0, 2), number(0, 2), number(0, 2),
                number(0, 4), number(data.count, 4), item.name
            ])
            data += joined([number(0x0403_4B50, 4), number(20, 2), fields, item.name, item.contents])
        }
        let start = data.count
        data += joined([
            directory, number(0x0605_4B50, 4), number(0, 4), number(items.count, 2), number(items.count, 2),
            number(directory.count, 4), number(start, 4), number(comment.utf8.count, 2), Data(comment.utf8)
        ])
        return data
    }

    private func item(_ name: String, flags: Int = 0, method: Int = 0, checksum: Int = 0x3524_41C2) -> Item {
        Item(name: Data(name.utf8), contents: Data("abc".utf8), checksum: checksum, flags: flags, method: method)
    }

    func testReadsStoredFiles() throws {
        let zip = try ZipArchive(archive([item("logs/a.log"), item("logs/"), item("한글.json")], comment: "PK note"))
        XCTAssertEqual(zip.entries.map(\.path), ["logs/a.log", "한글.json"])
        XCTAssertEqual(zip.entries.map(\.size), [3, 3])
        XCTAssertEqual(try zip.entries.map { String(decoding: try zip.contents(of: $0), as: UTF8.self) }, ["abc", "abc"])
        let date = try XCTUnwrap(zip.entries[0].modified)
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second], [2026, 12, 29, 10, 5, 30])
        XCTAssertThrowsError(try zip.contents(of: zip.entries[0], limit: 2)) { error in
            XCTAssertEqual(error as? GzipError, .tooLarge(limit: 2))
        }
        XCTAssertTrue(try ZipArchive(archive([])).entries.isEmpty)
    }

    func testReadsKoreanNamesFromWindows() throws {
        let name = Item(name: joined([Data([0xC7, 0xD1, 0xB1, 0xDB]), Data(".log".utf8)]), contents: Data(), checksum: 0)
        let zip = try ZipArchive(archive([name]))
        XCTAssertEqual(zip.entries.map(\.path), ["한글.log"])
        XCTAssertEqual(try zip.contents(of: zip.entries[0]), Data())
    }

    func testKeepsFilesInsideTheFolder() throws {
        let names = ["../up.json", "a/../../up.json", "/etc/a.json", "./b.json", "c\\d.json", ".."]
        let zip = try ZipArchive(archive(names.map { item($0) }))
        XCTAssertEqual(zip.entries.map(\.path), ["etc/a.json", "b.json", "c/d.json"])
    }

    func testTellsWhyAFileCannotBeRead() throws {
        let zip = try ZipArchive(archive([
            item("a", flags: 1), item("b", method: 14), item("c", checksum: 1), item("d", method: 8)
        ]))
        let errors = zip.entries.map { entry -> ZipError? in
            do {
                _ = try zip.contents(of: entry)
                return nil
            } catch {
                return error as? ZipError
            }
        }
        XCTAssertEqual(errors.prefix(3), [.encrypted, .unsupported, .damaged])
        XCTAssertThrowsError(try zip.contents(of: zip.entries[3]))
        for data in [Data(), Data("not a zip file, only some words".utf8), archive([item("a")]).dropFirst(20)] {
            XCTAssertThrowsError(try ZipArchive(Data(data)).entries.map { try ZipArchive(Data(data)).contents(of: $0) })
        }
    }
}

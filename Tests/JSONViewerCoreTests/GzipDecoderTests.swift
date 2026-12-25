import XCTest
@testable import JSONViewerCore

final class GzipDecoderTests: XCTestCase {
    private let named = Data(base64Encoded: "H4sICAAAAAAC/3NlcnZlci5sb2cA8/Rz81fIz0vlAgBQ0WhpCQAAAA==")!
    private let unnamed = Data(base64Encoded: "H4sIAAAAAAAC/3MNCvIPUng9cQYXAENHmEYKAAAA")!

    private func error(for data: Data, limit: Int = GzipDecoder.defaultLimit) -> GzipError? {
        do {
            _ = try GzipDecoder(limit: limit).decode(data)
            return nil
        } catch {
            return error as? GzipError
        }
    }

    func testDecodesFile() throws {
        XCTAssertTrue(GzipDecoder.canDecode(named))
        XCTAssertEqual(try GzipDecoder().decode(named), Data("INFO one\n".utf8))
        XCTAssertEqual(try GzipDecoder().decode(unnamed), Data("ERROR 둘\n".utf8))
    }

    func testDecodesSliceThatDoesNotStartAtZero() throws {
        let data = (Data([1, 2, 3]) + named).dropFirst(3)
        XCTAssertTrue(GzipDecoder.canDecode(data))
        XCTAssertEqual(try GzipDecoder().decode(data), Data("INFO one\n".utf8))
    }

    func testJoinsPartsAndIgnoresPadding() throws {
        var positions: [Int] = []
        let data = named + unnamed + Data(count: 16)
        XCTAssertEqual(try GzipDecoder().decode(data) { positions.append($0) }, Data("INFO one\nERROR 둘\n".utf8))
        XCTAssertEqual(positions.last, named.count + unnamed.count)
        XCTAssertEqual(positions, positions.sorted())
    }

    func testReportsBrokenFiles() {
        XCTAssertEqual(error(for: Data()), .cutOff)
        for length in [3, 12, 25, named.count - 1] {
            XCTAssertEqual(error(for: named.prefix(length)), .cutOff, "\(length)")
        }
        var damaged = named
        damaged[damaged.count - 8] ^= 0xFF
        XCTAssertEqual(error(for: damaged), .damaged)
        XCTAssertEqual(error(for: Data("INFO one\n".utf8)), .damaged)
    }

    func testStopsAtLimit() {
        XCTAssertNil(error(for: named, limit: 9))
        XCTAssertEqual(error(for: named, limit: 8), .tooLarge(limit: 8))
        XCTAssertEqual(error(for: named + unnamed, limit: 10), .tooLarge(limit: 10))
    }

    func testStopsWhenProgressThrows() {
        XCTAssertThrowsError(try GzipDecoder().decode(named) { _ in throw CancellationError() }) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testRecognizesOnlyGzip() {
        XCTAssertFalse(GzipDecoder.canDecode(Data()))
        XCTAssertFalse(GzipDecoder.canDecode(Data([0x1F, 0x8B])))
        XCTAssertFalse(GzipDecoder.canDecode(Data("{\"a\":1}".utf8)))
    }

    func testFindsNameOfContent() {
        let names = ["server.log.2.gz": "server.log.2", "data.JSON.GZ": "data.JSON", "data.json": "data.json", ".gz": ".gz"]
        for (name, expected) in names { XCTAssertEqual(GzipDecoder.contentName(for: name), expected) }
    }
}

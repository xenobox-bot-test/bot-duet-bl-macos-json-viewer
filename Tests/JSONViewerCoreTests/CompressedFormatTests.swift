import XCTest
@testable import JSONViewerCore

final class CompressedFormatTests: XCTestCase {
    private let samples: [(CompressedFormat, Data, Data)] = [
        (
            .bzip2,
            Data(base64Encoded: "QlpoOTFBWSZTWec91bwAAAHVAAAQQAABIYIBoAAxBkxBANqaAYHN+LuSKcKEhznureA=")!,
            Data(base64Encoded: "QlpoOTFBWSZTWfsYFg0AAAFWIQAQQAACAJAAIEAACCAAMQwIIaMnqdMUUA8XckU4UJD7GBYN")!
        ),
        (
            .xz,
            Data(base64Encoded: "/Td6WFoAAATm1rRGAgAhARYAAAB0L+WjAQAISU5GTyBvbmUKAAAAACBYe1Vq3UT+AAEhCWwYxdUftvN9AQAAAAAEWVo=")!,
            Data(base64Encoded: "/Td6WFoAAAFpIt42AgAhARYAAAB0L+WjAQAJRVJST1Ig65GYCgAAAENHmEYAAR4K6mMSFJBCmQ0BAAAAAAFZWg==")!
        ),
        (
            .zstd,
            Data(base64Encoded: "KLUv/SQJSQAASU5GTyBvbmUKAZsmRg==")!,
            Data(base64Encoded: "KLUv/SQKUQAARVJST1Ig65GYCs4Zuvw=")!
        )
    ]

    private func error(for data: Data, in format: CompressedFormat, limit: Int = GzipDecoder.defaultLimit) -> GzipError? {
        do {
            _ = try format.decode(data, limit: limit)
            return nil
        } catch {
            return error as? GzipError
        }
    }

    func testDecodesFiles() throws {
        for (format, first, second) in samples {
            XCTAssertEqual(CompressedFormat(first), format)
            XCTAssertEqual(try format.decode(first), Data("INFO one\n".utf8))
            XCTAssertEqual(try format.decode(second), Data("ERROR 둘\n".utf8))
            let shifted = (Data([1, 2, 3]) + first).dropFirst(3)
            XCTAssertEqual(try format.decode(shifted), Data("INFO one\n".utf8))
        }
    }

    func testJoinsParts() throws {
        for (format, first, second) in samples {
            var positions: [Int] = []
            let joined = first + second
            XCTAssertEqual(try format.decode(joined) { positions.append($0) }, Data("INFO one\nERROR 둘\n".utf8))
            XCTAssertEqual(positions.last, joined.count)
            XCTAssertEqual(positions, positions.sorted())
        }
    }

    func testReportsWhatIsWrong() {
        for (format, first, _) in samples {
            XCTAssertEqual(error(for: first.dropLast(12), in: format), .cutOff)
            XCTAssertEqual(error(for: first, in: format, limit: 4), .tooLarge(limit: 4))
            var damaged = first
            damaged[first.count / 2] ^= 0xFF
            XCTAssertNotNil(error(for: damaged, in: format))
        }
    }
}

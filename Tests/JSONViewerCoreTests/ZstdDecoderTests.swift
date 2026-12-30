import XCTest
@testable import JSONViewerCore

final class ZstdDecoderTests: XCTestCase {
    private let log = """
    KLUv/WShC+0NAHYYPR+gG4YD//8j4B5//1c3+T9Dfg7UmCSZpJQyIfh29QoeSgAsACwAQ3ddnkI8QEAgDJU3VyznvB0gDigIYCEE
    R4QEZGhsXGBsKBxERCA0HALHQ4LDwkFwMCBMIDAcAocBgUgBdaAcsEoPggOhYUHiqAg9H+tjJ0RVonfMdJV6xXyhjxfKeQtJl77v
    rRm7tmaoyieJZbKy6/UpO5mNAWVmufF5d9ah+i7Lp0ROJhr25lQsVWh7zWhD9lxJ2yuSkz9VurlLjeyi2GrzFn07d58bXln5723v
    WersL9pFulBvdHXscDwVmur55qjIO1lZ5sQi+81jNS96qBFgIYdaYT8O4EwCEZscEmAgCCA6AofgGYIVhHSEkR/cJoXN4IOgHVNI
    NpFUTxmdSz2sIofyhQz6bmK4ql/VDwJwrdh/1ZrTIoq56uiUNbjna1JiQmPHvPr/KikHnSuCHUm90wK0VOXeUxImvXGA0qDPHgqs
    socNIZFAQVIpNQPOkdnO50h/8kmzmgCjjNdQclJlJajjGi4txTb8wdJ7U2hjOhQtXoOJBCe68ppQ8inKjqsEEZ3nih7MQSqFdfqb
    bFrV5NUqUZUz
    """
    private let words = """
    KLUv/WSEA6UGAPJCCQ7Q52VfiYhmIrkfA1CB41e3fvWWMdbd8j7izYA4BgPxJlJMHONaqGFXwx5zIESgkDrzAREwBBlS6IgUPIUK
    kixj4JMP9KTFKSSlhDcrp0SpBlUEp7QwzXjhrrVHc0kshIgd3zcHMfjLS75Z5hkk5LCDDFy9xo1i4ePdm3q9SvvxzgDP43lENYxx
    7P51SZ34SZEwLM5IuxKyYSSHInM/CnCCsrvuGiYfnX4s9CKMPuigYyFC8oNmOfL8k1R8P9g/o/Nwh9HkPdQ5Fo3t7kiqy04NZRg3
    6A==
    """
    private let longRepeat = "KLUv/aRAfgUAjAAASGFiY2FiY2FiZAEA9P/MyxFUAAAAAQD9//7/uQYCRQAAAAEAPX45AALGV3rx"

    private func data(_ text: String) throws -> Data {
        try XCTUnwrap(Data(base64Encoded: text, options: .ignoreUnknownCharacters))
    }

    private func decode(_ text: String) throws -> Data {
        try CompressedFormat.zstd.decode(data(text))
    }

    func testReadsLogLines() throws {
        let levels = ["info", "warn", "error", "info"]
        let lines = (0..<40).map { index -> String in
            let time = String(format: "2026-12-24T00:00:%02dZ", index)
            let milliseconds = index * index * 31 % 997
            return #"{"time":"\#(time)","level":"\#(levels[index * index % 7 % 4])","message":"요청 \#(index * 7_919 % 100_003)","ms":\#(milliseconds)}"#
        }
        XCTAssertEqual(String(decoding: try decode(log), as: UTF8.self), lines.joined(separator: "\n"))
    }

    func testReadsWordsAndLongRepeats() throws {
        let names = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta"]
        var seed = 7
        let words = (0..<200).map { _ -> String in
            seed = (seed * 1_103_515_245 + 12_345) & 0x7FFF_FFFF
            return names[seed >> 16 & 7]
        }
        XCTAssertEqual(String(decoding: try decode(self.words), as: UTF8.self), words.joined(separator: " "))
        let repeated = try decode(longRepeat)
        XCTAssertEqual(repeated.count, 360_000)
        XCTAssertEqual(repeated, Data(String(repeating: "abcabcabd", count: 40_000).utf8))
    }

    func testReadsRunsAndSkipsOtherFrames() throws {
        let run = Data([0x28, 0xB5, 0x2F, 0xFD, 0x00, 0x58, 0x03 | 5 << 3, 0, 0, 0x61])
        XCTAssertEqual(try CompressedFormat.zstd.decode(run), Data("aaaaa".utf8))
        let note = Data([0x50, 0x2A, 0x4D, 0x18, 3, 0, 0, 0, 1, 2, 3])
        XCTAssertEqual(try CompressedFormat.zstd.decode(run + note + run), Data("aaaaaaaaaa".utf8))
        XCTAssertEqual(try CompressedFormat.zstd.decode(run + Data([0, 0, 0, 0])), Data("aaaaa".utf8))
    }

    func testNeverCrashesOnDamagedFiles() throws {
        for text in [log, words, longRepeat] {
            let data = try self.data(text)
            for index in 4..<data.count {
                for change: UInt8 in [0x01, 0x40, 0xFF] {
                    var damaged = data
                    damaged[index] ^= change
                    if let decoded = try? CompressedFormat.zstd.decode(damaged, limit: 1_000_000) {
                        XCTAssertEqual(decoded, try CompressedFormat.zstd.decode(data), "\(index)")
                    }
                }
                XCTAssertThrowsError(try CompressedFormat.zstd.decode(data.prefix(index)))
            }
        }
    }
}

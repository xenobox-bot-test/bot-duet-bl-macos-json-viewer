import XCTest
@testable import JSONViewerCore

final class DecodedValueTests: XCTestCase {
    private let seoul = TimeZone(secondsFromGMT: 9 * 3_600)

    private func decode(_ text: String) throws -> DecodedValue? {
        DecodedValue(.string(text), timeZone: try XCTUnwrap(seoul))
    }

    private func decode(number: String) throws -> DecodedValue? {
        DecodedValue(.number(JSONNumber(literal: number)), timeZone: try XCTUnwrap(seoul))
    }

    func testReadsUnixTimes() throws {
        XCTAssertEqual(try decode(number: "1766692800")?.text, "2025-12-26 05:00:00 UTC+09:00\n2025-12-25 20:00:00 UTC")
        XCTAssertEqual(try decode(number: "1766692800250")?.text, "2025-12-26 05:00:00.250 UTC+09:00\n2025-12-25 20:00:00.250 UTC")
        XCTAssertEqual(try decode(number: "1766692800.5")?.text, "2025-12-26 05:00:00.500 UTC+09:00\n2025-12-25 20:00:00.500 UTC")
        XCTAssertEqual(try decode("1766692800")?.kind, .time)
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        XCTAssertEqual(DecodedValue(.number(JSONNumber(literal: "1766692800")), timeZone: utc)?.text, "2025-12-25 20:00:00 UTC")
        for literal in ["0", "12345", "9999999999", "-1766692800", "1e9", "176669280"] {
            XCTAssertNil(try decode(number: literal), literal)
        }
    }

    func testReadsTimesOfKeysThatNameATime() throws {
        let seoul = try XCTUnwrap(self.seoul)
        for key in ["createdAt", "created_at", "exp", "TS", "startTime", "expiresAtMs", "updated_at_ms", "timestamp"] {
            XCTAssertEqual(UnixTime.text(of: "1766692800", forKey: key, timeZone: seoul), "2025-12-26 05:00:00 UTC+09:00", key)
        }
        for key in ["id", "userId", "phone", "format", "At", "ms", "latencyMs", "", "status"] {
            XCTAssertNil(UnixTime.text(of: "1766692800", forKey: key, timeZone: seoul), key)
        }
        XCTAssertNil(UnixTime.text(of: "812", forKey: "createdAt", timeZone: seoul))
    }

    func testReadsTokens() throws {
        let decoded = try decode("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1c2VyLTEifQ.c2lnbmF0dXJl")
        XCTAssertEqual(decoded?.kind, .token)
        XCTAssertEqual(decoded?.text, """
        {
          "header": {
            "alg": "HS256"
          },
          "payload": {
            "sub": "user-1"
          }
        }
        """)
        XCTAssertNil(try decode("com.example.app"))
    }

    func testReadsNestedText() throws {
        XCTAssertEqual(try decode(#"{"a":[1]}"#)?.text, "{\n  \"a\": [\n    1\n  ]\n}")
        XCTAssertEqual(try decode("https://a.b/?q=%EA%B0%80%20b")?.text, "https://a.b/?q=가 b")
        XCTAssertEqual(try decode("7KO866y4IOyZhOujjCBPSw==")?.text, "주문 완료 OK")
        XCTAssertEqual(try decode("7KO866y4IOyZhOujjCBPSw==")?.kind, .base64)
    }

    func testLeavesOrdinaryTextAlone() throws {
        for text in ["", "hello", "{}", "[broken", "100%", "PaymentServiceTimeout", "request-7f3a", "AAAAAAAAAAAAAAAA", "user@example.com"] {
            XCTAssertNil(try decode(text), text)
        }
        XCTAssertNil(DecodedValue(.bool(true)))
        XCTAssertNil(DecodedValue(.array([])))
    }
}

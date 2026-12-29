import XCTest
@testable import JSONViewerCore

final class ValueTextTests: XCTestCase {
    func testFindsImagesInText() {
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + [UInt8](repeating: 0, count: 40))
        let base64 = bytes.base64EncodedString()
        let image = ImageText(.string("data:image/png;base64,\(base64)"))
        XCTAssertEqual(image?.format, .png)
        XCTAssertEqual(image?.data(), bytes)
        XCTAssertEqual(ImageText(.string(base64))?.data(), bytes)
        XCTAssertEqual(ImageText(.string("/9j/" + String(repeating: "A", count: 40)))?.format.fileExtension, "jpg")
        for text in ["", "iVBORw0KGgo", "data:image/png,\(base64)", "data:text/plain;base64,\(base64)", String(repeating: "A", count: 60)] {
            XCTAssertNil(ImageText(.string(text)), text)
        }
        XCTAssertNil(ImageText(.null))
    }

    func testFindsColorsInText() {
        let color = ColorText(.string("#ff8000"))
        XCTAssertEqual(color?.red, 1)
        XCTAssertEqual(color?.green, 128.0 / 255)
        XCTAssertEqual(color?.blue, 0)
        XCTAssertEqual(color?.opacity, 1)
        XCTAssertEqual(ColorText(.string("#0F08"))?.opacity, 8.0 / 15)
        XCTAssertEqual(ColorText(.string("#00000080"))?.opacity, 128.0 / 255)
        for text in ["", "#", "#123", "#ggg", "#12345", "ff8000", "#ff80 0", "#1234567890"] {
            XCTAssertNil(ColorText(.string(text)), text)
        }
    }
}

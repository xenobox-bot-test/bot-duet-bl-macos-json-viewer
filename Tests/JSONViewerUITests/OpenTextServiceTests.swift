import AppKit
import XCTest
@testable import JSONViewerUI

@MainActor
final class OpenTextServiceTests: XCTestCase {
    private func send(_ text: String, to service: OpenTextService) -> String {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        var message: NSString = ""
        service.openText(pasteboard, userData: "", error: &message)
        return message as String
    }

    func testOpensTextFromOtherApps() async {
        let service = OpenTextService()
        XCTAssertEqual(send(#"{"a":1}"#, to: service), "")
        let tabs = DocumentTabs()
        service.open(in: tabs)
        await tabs.selected.waitForParse()
        XCTAssertEqual(tabs.tabs.count, 1)
        XCTAssertEqual(tabs.selected.jsonValue?["a"]?.scalarText, "1")
        XCTAssertEqual(send("20:00:01 INFO one\n20:00:02 INFO two", to: service), "")
        await tabs.selected.waitForParse()
        XCTAssertEqual(tabs.tabs.count, 2)
        XCTAssertEqual(tabs.selected.log?.entries.count, 2)
        XCTAssertEqual(send(" \n", to: service), "There is no text in the selection")
        XCTAssertEqual(tabs.tabs.count, 2)
    }

    func testDescribesTheServiceInTheApp() throws {
        let data = try Data(contentsOf: LocalizationTests.packaging.appendingPathComponent("Info.plist"))
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let service = try XCTUnwrap((info["NSServices"] as? [[String: Any]])?.first)
        XCTAssertEqual(service["NSPortName"] as? String, OpenTextService.portName)
        let message = try XCTUnwrap(service["NSMessage"] as? String)
        XCTAssertTrue(OpenTextService.shared.responds(to: Selector("\(message):userData:error:")))
        let title = try XCTUnwrap((service["NSMenuItem"] as? [String: String])?["default"])
        let strings = try Data(contentsOf: LocalizationTests.packaging.appendingPathComponent("ko.lproj/ServicesMenu.strings"))
        let korean = try XCTUnwrap(PropertyListSerialization.propertyList(from: strings, format: nil) as? [String: String])
        XCTAssertEqual(korean[title], "JSON Viewer에서 열기")
    }
}

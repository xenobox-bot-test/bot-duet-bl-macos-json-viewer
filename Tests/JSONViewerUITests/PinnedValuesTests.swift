import JSONViewerCore
import XCTest
@testable import JSONViewerUI

@MainActor
final class PinnedValuesTests: XCTestCase {
    private func location(_ path: TreePath, in model: DocumentModel) throws -> JSONLocation {
        try XCTUnwrap(model.tree?.outline.location(of: path))
    }

    private func temporaryFile(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try Data(text.utf8).write(to: url)
        return url
    }

    func testShowsWhatChangedWhenTheFileIsReadAgain() async throws {
        let url = try temporaryFile(#"{"jobs":{"left":2,"names":["a","b"]},"state":"on"}"#)
        let model = DocumentModel()
        await model.open(url)
        let pins = model.pinnedValues
        let root = try XCTUnwrap(model.tree?.outline.root)
        for path in [[0, 0], [0, 1], [1]] as [TreePath] {
            pins.toggle(try location(path, in: model), in: root)
        }
        XCTAssertEqual(pins.items.map(\.name), ["$.jobs.left", "$.jobs.names", "$.state"])
        XCTAssertEqual(pins.items.map(\.text), ["2", "[2]", "\"on\""])
        XCTAssertEqual(pins.items.map(\.previousText), [nil, nil, nil])

        try Data(#"{"total":9,"jobs":{"names":["a","b"],"left":1}}"#.utf8).write(to: url)
        await model.reload()
        XCTAssertEqual(pins.items.map(\.text), ["1", "[2]", nil])
        XCTAssertEqual(pins.items.map(\.previousText), ["2", nil, "\"on\""])
        XCTAssertEqual(pins.items.map(\.hasJustChanged), [true, false, true])

        await model.reload()
        XCTAssertEqual(pins.items.map(\.previousText), ["2", nil, "\"on\""])
        XCTAssertEqual(pins.items.map(\.hasJustChanged), [false, false, false])

        model.showInTree(at: pins.items[0].location)
        XCTAssertEqual(model.tree?.selectedLocation?.description, "$.jobs.left")
        pins.remove(pins.items[0].location)
        XCTAssertEqual(pins.items.map(\.location.description), ["$.jobs.names", "$.state"])

        await model.open(try temporaryFile(#"{"state":"off"}"#))
        XCTAssertTrue(pins.items.isEmpty)
    }

    func testShortensLongPathsAndStopsAtTheLimit() throws {
        let members = (0..<30).map { "\"n\($0)\":\($0)" }.joined(separator: ",")
        let model = DocumentModel(text: "{\"a\":{\"b\":{\"c\":true}},\(members)}")
        let pins = model.pinnedValues
        let root = try XCTUnwrap(model.tree?.outline.root)
        pins.toggle(try location([0, 0, 0], in: model), in: root)
        XCTAssertEqual(pins.items.map(\.name), ["….b.c"])
        for index in 1...30 { pins.toggle(try location([index], in: model), in: root) }
        XCTAssertEqual(pins.items.count, PinnedValues.limit)
        pins.toggle(try location([0, 0, 0], in: model), in: root)
        XCTAssertEqual(pins.items.first?.name, "$.n0")
    }
}

import AppKit
@testable import JSONViewerCore
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class ArrayTableTests: XCTestCase {
    private var window: NSWindow?

    private let text = """
    {"users":[{"name":"나","age":30},{"name":"가","age":7},{"name":"다","age":100}],"jobs":[{"id":"a"}]}
    """

    override func tearDown() async throws {
        window?.close()
    }

    private func table(in view: NSView?) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view?.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    private func show(_ model: DocumentModel) async throws -> NSTableView {
        _ = NSApplication.shared
        model.mode = .table
        await model.table?.waitForTable()
        let size = NSSize(width: 820, height: 420)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 120), size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: ContentView(model: model).frame(width: size.width, height: size.height)
        )
        self.window = window
        window.orderFrontRegardless()
        EventPump.run(for: 0.4)
        return try XCTUnwrap(table(in: window.contentView))
    }

    private func column(_ index: Int, of table: NSTableView) -> [String] {
        (0..<table.numberOfRows).map { row in
            (table.view(atColumn: index, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue ?? ""
        }
    }

    func testShowsTheTimeOfUnixTimesInATip() async throws {
        let table = try await show(DocumentModel(text: #"[{"id":1766692800,"createdAt":1766692800}]"#))
        let tips = (1...2).map { (table.view(atColumn: $0, row: 0, makeIfNecessary: true) as? NSTableCellView)?.textField?.toolTip }
        XCTAssertEqual(tips, [nil, UnixTime.text(of: "1766692800", forKey: "createdAt")])
        XCTAssertNotNil(tips[1])
    }

    func testSortsCopiesAndChangesLists() async throws {
        let model = DocumentModel(text: text)
        let table = try await show(model)
        let tableModel = try XCTUnwrap(model.table)
        XCTAssertEqual(table.tableColumns.map(\.title), ["#", "name", "age"])
        XCTAssertEqual(column(1, of: table), ["나", "가", "다"])
        table.sortDescriptors = [try XCTUnwrap(table.tableColumns[2].sortDescriptorPrototype)]
        await tableModel.waitForTable()
        EventPump.run(for: 0.3)
        XCTAssertEqual(column(2, of: table), ["7", "30", "100"])
        XCTAssertEqual(tableModel.columnSummary?.numbers.sum, 137)
        XCTAssertEqual(column(0, of: table), ["1", "0", "2"])
        table.selectRowIndexes([0, 2], byExtendingSelection: false)
        let coordinator = try XCTUnwrap(table.delegate as? ArrayTableView.Coordinator)
        coordinator.copySelectedRows()
        await coordinator.copyTask?.value
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "name,age\r\n가,7\r\n다,100\r\n")
        let copied = await tableModel.csv()
        XCTAssertEqual(copied, "name,age\r\n가,7\r\n나,30\r\n다,100\r\n")
        tableModel.select([1])
        await tableModel.waitForTable()
        EventPump.run(for: 0.3)
        XCTAssertEqual(table.tableColumns.map(\.title), ["#", "id"])
        XCTAssertEqual(column(1, of: table), ["a"])
        XCTAssertTrue(table.sortDescriptors.isEmpty)
        XCTAssertNil(tableModel.columnSummary)
    }

    func testShowsOnlyRowsOfAHistogramBar() async throws {
        let model = DocumentModel(text: #"[{"ms":1},{"ms":2},{"ms":2},{"ms":900}]"#)
        let table = try await show(model)
        let tableModel = try XCTUnwrap(model.table)
        let ms = try XCTUnwrap(tableModel.shownColumns.first)
        let found = await tableModel.distribution(of: ms)
        let bin = try XCTUnwrap(found?.bins.first)
        XCTAssertEqual(NumberHistogram.title(of: bin), "0 to below 50, 3 rows")
        tableModel.add(JSONTable.Condition(column: ms, range: bin.range))
        await tableModel.waitForTable()
        EventPump.run(for: 0.3)
        XCTAssertEqual(column(1, of: table), ["1", "2", "2"])
        XCTAssertEqual(tableModel.conditions.map(\.title), ["ms: 0 to below 50"])
        XCTAssertEqual(NumberHistogram.title(of: 1_500..<Double.infinity), "1,500 or more")
    }

    func testEditsAValueAndStaysAtTheSamePlace() async throws {
        let items = (0..<300).map { "{\"n\":\($0),\"in\":{\"v\":\"x\($0)\"}}" }.joined(separator: ",")
        let model = DocumentModel(text: "{\"items\":[\(items)]}")
        let table = try await show(model)
        let tableModel = try XCTUnwrap(model.table)
        table.scrollRowToVisible(250)
        EventPump.run(for: 0.3)
        let place = table.visibleRect.minY
        XCTAssertGreaterThan(place, 1_000)
        let inner = try XCTUnwrap(tableModel.shownColumns.last)
        XCTAssertEqual(inner.name, "in.v")
        let path = try XCTUnwrap(tableModel.path(ofRow: 250, column: inner))
        XCTAssertEqual(path, [0, 250, 1, 0])
        let found = await model.draft(at: path)
        var draft = try XCTUnwrap(found)
        XCTAssertEqual(draft.source, "\"x250\"")
        draft.source = "new"
        await model.apply(draft, undoManager: nil)
        await model.waitForParse()
        await model.table?.waitForTable()
        EventPump.run(for: 0.5)
        XCTAssertFalse(model.table === tableModel)
        let shown = try XCTUnwrap(self.table(in: window?.contentView))
        XCTAssertEqual(column(2, of: shown)[249...251], ["x249", "new", "x251"])
        XCTAssertEqual(shown.visibleRect.minY, place, accuracy: 1)
    }

    func testFiltersRowsAndKeepsTheirOrder() async throws {
        let model = DocumentModel(text: #"[{"n":"b1"},{"n":"a"},{"n":"b3"},{"n":"b2"}]"#)
        let table = try await show(model)
        let tableModel = try XCTUnwrap(model.table)
        table.sortDescriptors = [try XCTUnwrap(table.tableColumns[1].sortDescriptorPrototype)]
        await tableModel.waitForTable()
        tableModel.filterText = "B"
        await tableModel.waitForTable()
        EventPump.run(for: 0.3)
        XCTAssertEqual(column(1, of: table), ["b1", "b2", "b3"])
        XCTAssertEqual(tableModel.columnSummary?.text, "3 values, 3 different")
        XCTAssertEqual(tableModel.summary, "3 of 4 rows, 1 columns")
        XCTAssertEqual(tableModel.path(ofRow: 1), [3])
        let copied = await tableModel.csv()
        XCTAssertEqual(copied, "n\r\nb1\r\nb2\r\nb3\r\n")
        tableModel.filterText = "zzz"
        await tableModel.waitForTable()
        EventPump.run(for: 0.3)
        XCTAssertEqual(table.numberOfRows, 0)
        tableModel.filterText = ""
        await tableModel.waitForTable()
        EventPump.run(for: 0.3)
        XCTAssertEqual(column(1, of: table), ["a", "b1", "b2", "b3"])
    }

    func testSortsEqualRowsByTheEarlierColumns() async throws {
        let model = DocumentModel(text: #"[{"s":2,"m":"b","t":3},{"s":1,"m":"a","t":2},{"s":2,"m":"b","t":1},{"s":1,"m":"b","t":4}]"#)
        model.mode = .table
        let table = try XCTUnwrap(model.table)
        await table.waitForTable()
        let columns = table.shownColumns
        for (index, ascending) in [(2, true), (0, true), (1, false)] {
            table.sort(TableModel.Sorting(column: columns[index], ascending: ascending))
            await table.waitForTable()
        }
        XCTAssertEqual((0..<4).map { table.element(at: $0) }, [3, 2, 0, 1])
        XCTAssertEqual(table.earlierSortings.map(\.column.name), ["s", "t"])
        XCTAssertTrue(table.summary.hasSuffix("sorted by m › s › t"))
        table.sort(TableModel.Sorting(column: columns[1], ascending: true))
        await table.waitForTable()
        XCTAssertEqual((0..<4).map { table.element(at: $0) }, [1, 3, 2, 0])
        let restored = TableModel(root: try XCTUnwrap(model.jsonValue), state: table.state)
        await restored.waitForTable()
        XCTAssertEqual((0..<4).map { restored.element(at: $0) }, [1, 3, 2, 0])
        table.sort(nil)
        await table.waitForTable()
        XCTAssertTrue(table.earlierSortings.isEmpty)
        XCTAssertEqual((0..<4).map { table.element(at: $0) }, [0, 1, 2, 3])
    }

    func testKeepsRowsWithAChosenValue() async throws {
        let model = DocumentModel(text: #"[{"s":200,"m":"a"},{"s":500,"m":"b"},{"s":500,"m":"c"},{"s":404,"m":"b"}]"#)
        let table = try await show(model)
        let tableModel = try XCTUnwrap(model.table)
        let columns = tableModel.shownColumns
        let counts = await tableModel.values(of: columns[0])
        XCTAssertEqual(counts?.items.map(\.value.scalarText), ["500", "200", "404"])
        let isError = JSONTable.Condition(column: columns[0], value: .number(JSONNumber(literal: "500")), isEqual: true)
        let isNotC = JSONTable.Condition(column: columns[1], value: .string("c"), isEqual: false)
        XCTAssertEqual([isError.title, isNotC.title], ["s = 500", "m ≠ c"])
        tableModel.add(isError)
        tableModel.add(isError)
        await tableModel.waitForTable()
        EventPump.run(for: 0.3)
        XCTAssertEqual(column(2, of: table), ["b", "c"])
        XCTAssertEqual(tableModel.summary, "2 of 4 rows, 2 columns")
        tableModel.add(isNotC)
        await tableModel.waitForTable()
        EventPump.run(for: 0.3)
        XCTAssertEqual(column(2, of: table), ["b"])
        XCTAssertEqual(tableModel.conditions, [isError, isNotC])
        model.text = #"[{"s":500,"m":"x"},{"s":500,"m":"c"},{"s":1,"m":"y"}]"#
        await model.waitForParse()
        await model.table?.waitForTable()
        let reloaded = try XCTUnwrap(model.table)
        XCTAssertEqual(reloaded.conditions, [isError, isNotC])
        XCTAssertEqual(reloaded.rowCount, 1)
        reloaded.remove(isError)
        reloaded.remove(isNotC)
        await reloaded.waitForTable()
        XCTAssertEqual(reloaded.rowCount, 3)
        XCTAssertEqual(reloaded.conditions, [])
    }

    func testComparesGroupsOfTheRowsShown() async throws {
        let model = DocumentModel(text: #"[{"host":"a","ms":10},{"host":"b","ms":4},{"host":"a","ms":20},{"host":"c","ms":1}]"#)
        model.mode = .table
        let table = try XCTUnwrap(model.table)
        await table.waitForTable()
        let host = try XCTUnwrap(table.shownColumns.first)
        table.add(JSONTable.Condition(column: host, value: .string("b"), isEqual: false))
        await table.waitForTable()
        let groups = DocumentModel(text: await table.groupsText(by: host))
        XCTAssertEqual(groups.jsonValue?.childCount, 2)
        XCTAssertEqual(groups.jsonValue?[0]?["host"], .string("a"))
        XCTAssertEqual(groups.jsonValue?[0]?["ms"]?["average"]?.scalarText, "15")
        XCTAssertEqual(groups.jsonValue?[1]?["host"], .string("c"))
    }

    func testHidesColumns() async throws {
        let model = DocumentModel(text: text)
        let table = try await show(model)
        let tableModel = try XCTUnwrap(model.table)
        let columns = try XCTUnwrap(tableModel.table?.columns)
        tableModel.setColumn(columns[0], isShown: false)
        EventPump.run(for: 0.3)
        XCTAssertEqual(table.tableColumns.map(\.isHidden), [false, true, false])
        XCTAssertEqual(tableModel.summary, "3 rows, 1 of 2 columns")
        let copied = await tableModel.csv()
        XCTAssertEqual(copied, "age\r\n30\r\n7\r\n100\r\n")
        tableModel.setColumn(columns[1], isShown: false)
        XCTAssertEqual(tableModel.shownColumns, [columns[1]])
        model.text = text.replacingOccurrences(of: "\"age\":7", with: "\"age\":20")
        await model.waitForParse()
        await model.table?.waitForTable()
        EventPump.run(for: 0.3)
        let reloaded = try XCTUnwrap(self.table(in: window?.contentView))
        XCTAssertEqual(reloaded.tableColumns.map(\.isHidden), [false, true, false])
        model.table?.showAllColumns()
        EventPump.run(for: 0.3)
        XCTAssertEqual(reloaded.tableColumns.map(\.isHidden), [false, false, false])
        XCTAssertEqual(column(1, of: reloaded), ["나", "가", "다"])
    }

    func testShowsRowInTree() async throws {
        let items = (0..<400).map { "{\"id\":\($0)}" }.joined(separator: ",")
        let model = DocumentModel(text: "{\"items\":[\(items)]}")
        _ = try await show(model)
        let path = try XCTUnwrap(model.table?.path(ofRow: 300))
        XCTAssertEqual(path, [0, 300])
        model.showInTree(path)
        EventPump.run(for: 0.4)
        XCTAssertEqual(model.tree?.selectedLocation?.description, "$.items[300]")
        let tree = try XCTUnwrap(table(in: window?.contentView))
        XCTAssertTrue(tree.delegate is TreeTableView.Coordinator)
        let rows = tree.rows(in: tree.visibleRect)
        XCTAssertGreaterThan(tree.selectedRow - rows.location, 3)
        XCTAssertGreaterThan(NSMaxRange(rows) - tree.selectedRow, 3)
    }

    func testKeepsSortingAndFilterWhenTheTextChanges() async throws {
        let model = DocumentModel(text: text)
        let table = try await show(model)
        table.sortDescriptors = [try XCTUnwrap(table.tableColumns[2].sortDescriptorPrototype)]
        await model.table?.waitForTable()
        model.table?.filterText = "0"
        await model.table?.waitForTable()
        EventPump.run(for: 0.3)
        XCTAssertEqual(column(2, of: table), ["30", "100"])
        model.text = text.replacingOccurrences(of: "\"age\":7", with: "\"age\":20")
        await model.waitForParse()
        await model.table?.waitForTable()
        EventPump.run(for: 0.4)
        let reloaded = try XCTUnwrap(self.table(in: window?.contentView))
        XCTAssertEqual(column(2, of: reloaded), ["20", "30", "100"])
        XCTAssertEqual(reloaded.sortDescriptors.first?.key, reloaded.tableColumns[2].identifier.rawValue)
        XCTAssertEqual(model.table?.filterText, "0")
        XCTAssertEqual(model.table?.columnSummary?.numbers.sum, 150)
        model.text = "{"
        await model.waitForParse()
        XCTAssertNil(model.table)
        model.text = "{\"users\":[{\"name\":\"a0\"},{\"name\":\"b\"}]}"
        await model.waitForParse()
        await model.table?.waitForTable()
        XCTAssertEqual(model.table?.filterText, "0")
        XCTAssertNil(model.table?.sorting)
        XCTAssertEqual(model.table?.rowCount, 1)
    }

    func testFollowsTheDocument() async throws {
        let model = DocumentModel(text: "{\"a\":1}")
        XCTAssertNil(model.table)
        model.mode = .table
        await model.table?.waitForTable()
        XCTAssertNil(model.table?.table)
        XCTAssertEqual(model.table?.isLoading, false)
        model.text = "[{\"a\":1},{\"a\":2}]"
        await model.waitForParse()
        await model.table?.waitForTable()
        XCTAssertEqual(model.table?.rowCount, 2)
        model.text = "20:00:01 INFO one\n20:00:02 ERROR two\n"
        await model.waitForParse()
        XCTAssertNotNil(model.log)
        XCTAssertEqual(model.mode, .tree)
        XCTAssertFalse(model.modes.contains(.table))
    }
}

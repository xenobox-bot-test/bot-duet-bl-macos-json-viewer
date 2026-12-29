import XCTest
import JSONViewerCore

final class EnginePerformanceTests: XCTestCase {
    override func setUpWithError() throws {
        try Measurement.requireOptimizedBuild()
        XCTAssertGreaterThan(LargeInput.document.count, 10 * 1_048_576)
        XCTAssertGreaterThan(LargeInput.lines.count, 10 * 1_048_576)
    }

    func testParsesLargeDocument() throws {
        let size = Measurement.megabytes(LargeInput.document.count)
        let (value, seconds) = try Measurement.seconds("parse document of \(Int(size)) MB") {
            try JSONParser().parse(LargeInput.document)
        }
        XCTAssertEqual(value.childCount, LargeInput.recordCount)
        XCTAssertLessThan(seconds, 2)
        let nodes = countNodes(in: value)
        Measurement.report("bytes and nodes parsed", "\(LargeInput.document.count) bytes, \(nodes) nodes")
        XCTAssertEqual(nodes, 1 + LargeInput.recordCount * 14)
        let rewritten = JSONFormatter(style: .compact).string(from: value)
        XCTAssertTrue(rewritten.utf8.elementsEqual(LargeInput.document.lazy.filter { $0 != 0x0A }))
        let (reference, _) = try Measurement.seconds("parse the same document with Foundation") {
            try JSONSerialization.jsonObject(with: LargeInput.document)
        }
        XCTAssertEqual((reference as? [Any])?.count, LargeInput.recordCount)
    }

    private func countNodes(in value: JSONValue) -> Int {
        switch value {
        case .array(let elements):
            return elements.reduce(1) { $0 + countNodes(in: $1) }
        case .object(let members):
            return members.reduce(1) { $0 + countNodes(in: $1.value) }
        case .null, .bool, .number, .string:
            return 1
        }
    }

    func testFormatsLargeDocument() throws {
        let value = try JSONParser().parse(LargeInput.document)
        let (text, seconds) = Measurement.seconds("format document") {
            JSONFormatter(sortsKeys: true).string(from: value)
        }
        XCTAssertGreaterThan(text.utf8.count, LargeInput.document.count)
        XCTAssertLessThan(seconds, 2)
    }

    func testReadsAndFiltersLargeLog() throws {
        let (entries, readSeconds) = Measurement.seconds("read log of \(LargeInput.recordCount) lines") {
            NDJSONParser().parse(LargeInput.lines).map(LogEntry.init(record:))
        }
        XCTAssertEqual(entries.count, LargeInput.recordCount)
        XCTAssertLessThan(readSeconds, 3)
        let filter = LogFilter(
            levels: [.error, .warning],
            keyword: "ITEMS/7",
            condition: try LogFilter.Condition("@.http.status >= 500")
        )
        let (matching, filterSeconds) = Measurement.seconds("filter log") { filter.apply(to: entries) }
        XCTAssertFalse(matching.isEmpty)
        XCTAssertLessThan(filterSeconds, 0.6)
        let keyword = LogFilter(keyword: "no such text")
        let (none, keywordSeconds) = Measurement.seconds("filter log by keyword") { keyword.apply(to: entries) }
        XCTAssertTrue(none.isEmpty)
        XCTAssertLessThan(keywordSeconds, 0.6)
        let expression = LogFilter(keyword: "/items/7[0-9]+|refused/")
        let (found, expressionSeconds) = Measurement.seconds("filter log by regular expression") { expression.apply(to: entries) }
        XCTAssertFalse(found.isEmpty)
        XCTAssertLessThan(expressionSeconds, 5)
    }

    func testFindsInTheTextOfALargeTab() {
        let lines = String(decoding: LargeInput.lines, as: UTF8.self)
        let (none, seconds) = Measurement.seconds("find a word in the text of a tab") {
            KeywordMatcher("no such text").lineMatches(in: lines, limit: 200)
        }
        XCTAssertTrue(none.isEmpty)
        XCTAssertLessThan(seconds, 2)
        let oneLine = lines.replacing("\n", with: ",")
        let last = LargeInput.recordCount - 1
        let (found, longLineSeconds) = Measurement.seconds("find a word in one long line") {
            KeywordMatcher("/v1/items/\(last)").lineMatches(in: oneLine, limit: 200)
        }
        XCTAssertEqual(found.map(\.line), [1])
        XCTAssertLessThan(longLineSeconds, 4)
    }

    func testUsesManyChangesAtOnce() throws {
        let records = String(decoding: LargeInput.makeLines(0..<4_000), as: UTF8.self).split(separator: "\n").map(String.init)
        let others = records.enumerated().map { $0.isMultiple(of: 5) ? $1.replacing("\"GET\"", with: "\"PUT\"") : $1 }
        let text = "[\n\(records.joined(separator: ",\n"))\n]"
        let left = try JSONParser().parse(text)
        let right = try JSONParser().parse("[\(others.joined(separator: ","))]")
        let changes = JSONDiff(left: left, right: right).changes
        XCTAssertEqual(changes.count, 800)
        XCTAssertTrue(JSONSource.canUse(changes, in: text))
        let (edit, seconds) = Measurement.seconds("use 800 changes in \(text.utf8.count / 1_000) KB") {
            JSONSource.edit(using: changes, from: left, in: text)
        }
        XCTAssertEqual(try JSONParser().parse(try XCTUnwrap(edit).source), right)
        XCTAssertLessThan(seconds, 15)
    }

    func testReadsLargePlainTextLog() throws {
        let (entries, seconds) = Measurement.seconds("read plain text log of \(LargeInput.recordCount) lines") {
            LogEntry.entries(from: NDJSONParser().parse(LargeInput.plainLines))
        }
        XCTAssertEqual(entries.count, LargeInput.recordCount)
        XCTAssertEqual(entries.filter(\.isContinuation).count, LargeInput.recordCount / 10)
        XCTAssertTrue(entries.allSatisfy { $0.level != nil && ($0.isContinuation || $0.timestamp != nil) })
        XCTAssertLessThan(seconds, 0.6)
        let (matching, filterSeconds) = Measurement.seconds("filter plain text log") {
            LogFilter(levels: [.warning], keyword: "HANDLER").apply(to: entries)
        }
        let (exported, exportSeconds) = Measurement.seconds("export plain text log") {
            LogExport(entries: entries).data
        }
        XCTAssertEqual(exported, LargeInput.plainLines)
        XCTAssertLessThan(exportSeconds, 0.1)
        XCTAssertFalse(matching.isEmpty)
        XCTAssertTrue(matching.allSatisfy(\.isContinuation))
        XCTAssertLessThan(filterSeconds, 0.3)
        let (timeline, timelineSeconds) = Measurement.seconds("count plain text log over time") {
            LogTimeline(entries: entries)
        }
        XCTAssertEqual(timeline?.bars.map(\.lines), [LargeInput.recordCount / 10 * 9])
        XCTAssertLessThan(timelineSeconds, 0.1)
        let (grouping, groupSeconds) = Measurement.seconds("group plain text log") {
            LogGrouping(entries: entries)
        }
        XCTAssertEqual(grouping.ranked.map(\.lines.count).reduce(0, +), LargeInput.recordCount / 10 * 9)
        XCTAssertLessThan(grouping.count, 10)
        XCTAssertLessThan(groupSeconds, 0.4)
        let requests = LogEntry.entries(from: NDJSONParser().parse(LargeInput.lines))
        let (paths, valuesSeconds) = Measurement.seconds("count field values") {
            LogFieldValues(of: LogField(path: ["http", "path"]), in: requests)
        }
        XCTAssertEqual(paths.distinctCount, LargeInput.recordCount)
        XCTAssertLessThan(valuesSeconds, 0.5)
        let (merged, mergeSeconds) = try Measurement.seconds("merge two plain text logs") {
            try LogMerge(entries, with: entries, source: 1).entries
        }
        XCTAssertEqual(merged.count, 2 * LargeInput.recordCount)
        XCTAssertEqual(merged.reduce(0) { $0 + $1.source }, LargeInput.recordCount)
        XCTAssertLessThan(mergeSeconds, 0.3)
        let expected = (0..<LargeInput.recordCount).filter { String($0 % 1_000).hasPrefix("1") }.count
        for (from, to) in [("20:00:00.1", "20:00:00.1"), ("2026-12-24 20:00:00.1", "20:00:00.1")] {
            let range = try LogTimeRange(from: from, to: to)
            let (inRange, rangeSeconds) = Measurement.seconds("filter plain text log by time") {
                LogFilter(timeRange: range).apply(to: entries)
            }
            XCTAssertEqual(inRange.count, expected)
            XCTAssertLessThan(rangeSeconds, 0.1)
        }
    }

    func testBrowsesLargeTree() throws {
        let value = try JSONParser().parse(LargeInput.document)
        var (outline, openSeconds) = Measurement.seconds("open tree") { TreeOutline(root: value) }
        XCTAssertEqual(outline.rows.count, LargeInput.recordCount + 1)
        XCTAssertLessThan(openSeconds, 1)
        let (_, toggleSeconds) = Measurement.seconds("toggle last row") {
            outline.toggle([LargeInput.recordCount - 1])
        }
        XCTAssertLessThan(toggleSeconds, 0.1)
        let (_, expandSeconds) = Measurement.seconds("expand all") { outline.expandAll() }
        XCTAssertLessThanOrEqual(outline.rows.count, TreeOutline.defaultRowLimit)
        XCTAssertLessThan(expandSeconds, 2)
        let (paths, searchSeconds) = Measurement.seconds("search tree") {
            TreeSearch(query: "items/79999").paths(in: value)
        }
        let query = try JSONPathQuery("$[?(@.http.status == 599)].message")
        let (places, querySeconds) = Measurement.seconds("find places by path") {
            query.evaluate(value, limit: TreeSearch.defaultLimit).compactMap { $0.location.path(in: value) }
        }
        XCTAssertEqual(places.count, LargeInput.recordCount / 400)
        XCTAssertLessThan(querySeconds, 1)
        XCTAssertEqual(paths.count, 1)
        XCTAssertLessThan(searchSeconds, 2)
    }

    func testReadsLargeLogOfFields() throws {
        let lines = (0..<LargeInput.recordCount).map { index in
            "time=2026-12-24T20:00:00.\(index)Z level=info msg=\"request \(index) done\" status=\(200 + index % 400) took=\(index % 977).25"
        }
        let plain = Data(lines.joined(separator: "\n").utf8)
        let prefixed = Data(lines.map { "api-1  | \($0)" }.joined(separator: "\n").utf8)
        for (name, data) in [("key=value", plain), ("docker compose", prefixed)] {
            let (entries, seconds) = Measurement.seconds("read \(name) log of \(LargeInput.recordCount) lines") {
                LogEntry.entries(from: NDJSONParser().parse(data))
            }
            XCTAssertEqual(entries.count, LargeInput.recordCount)
            XCTAssertTrue(entries.allSatisfy { $0.level == .info && $0.record.value?["status"] != nil })
            XCTAssertLessThan(seconds, 1.5)
        }
    }

    func testReadsLargeAccessLog() throws {
        let lines = (0..<LargeInput.recordCount).map { index in
            "10.0.0.\(index % 250) - - [24/Dec/2026:20:00:01 +0900] \"GET /v1/items/\(index)?a=1 HTTP/1.1\" 200 \(index) \"-\" \"curl/8.7.1\" rt=0.\(index % 977)"
        }
        let data = Data(lines.joined(separator: "\n").utf8)
        let (entries, seconds) = Measurement.seconds("read access log of \(LargeInput.recordCount) lines") {
            LogEntry.entries(from: NDJSONParser().parse(data))
        }
        XCTAssertEqual(entries.count, LargeInput.recordCount)
        XCTAssertTrue(entries.allSatisfy { $0.level == .info && $0.record.value?["rt"] != nil })
        XCTAssertLessThan(seconds, 2)
    }

    func testChecksLargeDocumentWithSchema() throws {
        let value = try JSONParser().parse(LargeInput.document)
        let schema = try XCTUnwrap(JSONSchema(root: JSONParser().parse("""
        {"items": {"$ref": "#/$defs/record"}, "$defs": {"record": {"type": "object", "required": ["message"],
         "properties": {"level": {"enum": ["info", "debug", "warn", "error"]}, "tags": {"items": {"type": ["string", "null", "boolean"]}},
          "http": {"properties": {"status": {"type": "integer", "maximum": 598}, "path": {"pattern": "^/v1/"}}}}}}}
        """)))
        let (report, seconds) = Measurement.seconds("check document with a schema") { schema.report(on: value) }
        XCTAssertEqual(report.problems.count, LargeInput.recordCount / 400)
        XCTAssertEqual(report.problems.first?.location.description, "$[399].http.status")
        XCTAssertEqual(report.uncheckedKeywords, [])
        XCTAssertLessThan(seconds, 5)
    }

    func testComparesLargeDocuments() throws {
        let left = try JSONParser().parse(LargeInput.document)
        guard case .array(var elements) = left else { return XCTFail("expected an array") }
        elements.remove(at: 40_000)
        elements[60_000] = .null
        let right = JSONValue.array(elements)
        let (diff, seconds) = Measurement.seconds("diff documents") { JSONDiff(left: left, right: right) }
        XCTAssertEqual(diff.changes.map(\.kind), [.removed, .changed])
        XCTAssertLessThan(seconds, 5)
    }

    func testKeepsMemoryStable() throws {
        func cycle() throws {
            try autoreleasepool {
                let value = try JSONParser().parse(LargeInput.document)
                XCTAssertEqual(TreeOutline(root: value).rows.count, LargeInput.recordCount + 1)
                XCTAssertEqual(NDJSONParser().parse(LargeInput.lines).count, LargeInput.recordCount)
            }
        }
        for _ in 0..<3 { try cycle() }
        let baseline = Measurement.allocatedBytes()
        for _ in 0..<12 { try cycle() }
        let growth = Measurement.megabytes(Measurement.allocatedBytes() - baseline)
        Measurement.report("memory growth after 12 more cycles", String(format: "%.1f MB", growth))
        XCTAssertGreaterThan(baseline, LargeInput.document.count)
        XCTAssertLessThan(growth, 8)
    }

    func testHoldsLargeDocumentWithinMemoryBudget() throws {
        let input = LargeInput.document
        let before = Measurement.allocatedBytes()
        let value = try JSONParser().parse(input)
        let used = Measurement.megabytes(Measurement.allocatedBytes() - before)
        Measurement.report("memory held by document", String(format: "%.1f MB", used))
        XCTAssertEqual(value.childCount, LargeInput.recordCount)
        XCTAssertGreaterThan(used, Measurement.megabytes(input.count))
        XCTAssertLessThan(used, Measurement.megabytes(input.count) * 12)
    }
}

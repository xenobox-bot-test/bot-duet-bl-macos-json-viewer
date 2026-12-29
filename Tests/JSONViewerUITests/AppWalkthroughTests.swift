import AppKit
import ApplicationServices
import XCTest

@MainActor
final class AppWalkthroughTests: XCTestCase {
    private static let logText = "20:00:01 INFO ready\n20:00:02 ERROR payment timeout\n20:00:03 INFO done\n"

    private static var builtExecutable: URL {
        Bundle(for: AppWalkthroughTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("JSONViewer")
    }

    private var app = AppInspector(processIdentifier: 0)
    private var folder = URL(fileURLWithPath: "/")
    private var process = Process()

    override class func setUp() {
        super.setUp()
        HangWatch.start()
    }

    override func setUp() async throws {
        try XCTSkipUnless(CGPreflightPostEventAccess(), "This Mac does not allow tests to post key events")
        try XCTSkipUnless(AXIsProcessTrusted(), "This Mac does not allow tests to look inside app windows")
        try launch()
    }

    private func launch(
        _ appExecutable: URL? = nil,
        defaultsDomain: String = "JSONViewer",
        arguments: [String] = []
    ) throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("JSONViewer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let folder = folder
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appendingPathComponent("server.log")
        try Data(Self.logText.utf8).write(to: log)
        let otherLog = folder.appendingPathComponent("access.log")
        try Data("20:00:01 INFO GET /\n".utf8).write(to: otherLog)

        let executable = appExecutable ?? Self.builtExecutable
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path), executable.path)
        let settings = UserDefaults.standard.persistentDomain(forName: defaultsDomain)
        process = Process()
        let process = process
        process.executableURL = executable
        process.arguments = [
            "-recentFiles", "(\"\(log.path)\", \"\(otherLog.path)\")",
            "-lastOpenFiles", "(\"\(log.path)\", \"\(otherLog.path)\")",
            "-ApplePersistenceIgnoreState", "YES"
        ] + arguments
        try process.run()
        addTeardownBlock {
            process.terminate()
            process.waitUntilExit()
            if let settings {
                UserDefaults.standard.setPersistentDomain(settings, forName: defaultsDomain)
            } else {
                UserDefaults.standard.removePersistentDomain(forName: defaultsDomain)
            }
        }
        app = AppInspector(processIdentifier: process.processIdentifier)
        try wait("window") { !app.windowTitles.isEmpty }
        app.bringToFront()
        EventPump.run(for: 0.5)
    }

    private func wait(_ name: String, for seconds: Double = 10, until isDone: () -> Bool) throws {
        var hasSeen = false
        EventPump.run(for: seconds) {
            hasSeen = hasSeen || isDone()
            return hasSeen
        }
        guard !hasSeen else { return }
        let end = process.isRunning ? "running" : "ended with \(process.terminationReason.rawValue) \(process.terminationStatus)"
        print("[walkthrough] app is \(end)")
        print("[walkthrough] no \(name) in:\n\(app.outline(of: app.application))")
        if app.windowTitles.isEmpty { MacState.report() }
        throw Missing(name: name)
    }

    private func find(_ roles: [String], _ name: String) throws -> AXUIElement {
        var found: AXUIElement?
        try wait("\(roles) \(name)") {
            found = app.element(roles, named: name)
            return found != nil
        }
        return try XCTUnwrap(found)
    }

    private func press(_ roles: [String], _ name: String) throws {
        let element = try find(roles, name)
        let start = Date()
        let result = app.press(element)
        print(String(format: "[walkthrough] pressed %@: %d in %.2f s", name, result.rawValue, Date().timeIntervalSince(start)))
        EventPump.run(for: 0.4)
    }

    private func choose(_ title: String, in menuName: String) throws {
        let menu = try find([kAXMenuButtonRole, kAXPopUpButtonRole], menuName)
        _ = app.press(menu)
        var item: AXUIElement?
        try wait("\(title) in the menu \(menuName)") {
            item = app.element([kAXMenuItemRole], named: title, in: menu)
            return item != nil
        }
        _ = app.press(try XCTUnwrap(item))
        EventPump.run(for: 0.4)
    }

    private func openLogFromEmptyWindow() throws {
        try press([kAXButtonRole, "AXLink"], "server.log")
        try wait("window of server.log") { app.windowTitles.contains("server.log") }
    }

    private func goTo(_ url: URL) {
        Keyboard.press(5, with: [.maskCommand, .maskShift])
        EventPump.run(for: 1)
        Keyboard.type(url.path)
        EventPump.run(for: 0.5)
        Keyboard.press(Keyboard.returnKey)
        EventPump.run(for: 1)
    }

    func testMergesLogChosenInOpenPanel() throws {
        let worker = folder.appendingPathComponent("worker.log")
        try Data("20:00:02 WARN slow job\n".utf8).write(to: worker)
        try openLogFromEmptyWindow()
        try choose("Merge With…", in: "Merge Logs")
        _ = try find([kAXButtonRole], "Cancel")
        goTo(worker)
        Keyboard.press(Keyboard.returnKey)
        try wait("merged window") { app.windowTitles.contains("server.log + worker.log") }
        _ = try find([kAXStaticTextRole], "WARN slow job")
        _ = try find([kAXStaticTextRole], "worker.log")
    }

    func testOpensRecentFileFromMenuBar() throws {
        XCTAssertFalse(app.windowTitles.contains("server.log"))
        try press([kAXMenuBarItemRole], "File")
        let recent = try find([kAXMenuItemRole], "Open Recent")
        XCTAssertEqual(app.attribute(kAXEnabledAttribute, of: recent) as? Bool, true)
        try press([kAXMenuItemRole], "Open Recent")
        try press([kAXMenuItemRole], "server.log")
        try wait("window of server.log") { app.windowTitles.contains("server.log") }
    }

    private func waitForOnlyWindow(titled title: String) throws {
        try wait("only window \(title)") { app.windowTitles == [title] }
    }

    func testMovesBetweenTabsWithKeys() throws {
        try openLogFromEmptyWindow()
        try press([kAXMenuBarItemRole], "File")
        try press([kAXMenuItemRole], "Open Recent")
        try press([kAXMenuItemRole], "access.log")
        try waitForOnlyWindow(titled: "access.log")
        _ = try find([kAXButtonRole], "Close server.log")
        let menu = try find([kAXMenuBarItemRole], "File")
        let closingItems = app.outline(of: menu).split(separator: "\n").filter { $0.contains("AXMenuItem Close") }
        XCTAssertEqual(closingItems.count, 2, closingItems.joined(separator: "\n"))
        Keyboard.press(Keyboard.tabKey, with: .maskControl)
        try waitForOnlyWindow(titled: "server.log")
        Keyboard.press(Keyboard.wKey, with: .maskCommand)
        try waitForOnlyWindow(titled: "access.log")
        XCTAssertNil(app.element([kAXButtonRole], named: "Close access.log"))
        Keyboard.press(Keyboard.tKey, with: .maskCommand)
        try waitForOnlyWindow(titled: "JSON Viewer")
        try press([kAXButtonRole], "access.log")
        try waitForOnlyWindow(titled: "access.log")
        Keyboard.press(Keyboard.wKey, with: .maskCommand)
        try wait("last tab") { app.element([kAXButtonRole], named: "Close New Tab") == nil }
        try waitForOnlyWindow(titled: "JSON Viewer")
        Keyboard.press(Keyboard.wKey, with: .maskCommand)
        try wait("end of the app") { !process.isRunning }
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testGoesToLineFromKeyboard() throws {
        try openLogFromEmptyWindow()
        try press([kAXRadioButtonRole], "Raw")
        Keyboard.press(Keyboard.lKey, with: .maskCommand)
        _ = try find([kAXButtonRole], "Go")
        EventPump.run(for: 0.3)
        Keyboard.type("2")
        _ = try find([kAXTextFieldRole], "2")
        Keyboard.press(Keyboard.returnKey)
        try wait("selected line") {
            app.element([kAXTextAreaRole]) {
                app.text(kAXSelectedTextAttribute, of: $0) == "20:00:02 ERROR payment timeout"
            } != nil
        }
    }

    func testComparesWithAnotherTab() throws {
        try openLogFromEmptyWindow()
        try press([kAXMenuBarItemRole], "File")
        try press([kAXMenuItemRole], "Open Recent")
        try press([kAXMenuItemRole], "access.log")
        try wait("window of access.log") { app.windowTitles.contains("access.log") }
        try press([kAXRadioButtonRole], "Diff")
        try choose("server.log", in: "Compare With")
        _ = try find([kAXStaticTextRole], "Compared with server.log")
    }

    func testShowsKorean() throws {
        process.terminate()
        process.waitUntilExit()
        let files = FileManager.default
        let home = files.temporaryDirectory.appendingPathComponent("JSONViewer-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let contents = home.appendingPathComponent("JSON Viewer.app/Contents")
        let executable = contents.appendingPathComponent("MacOS/JSONViewer")
        for folder in ["MacOS", "Resources"] {
            try files.createDirectory(at: contents.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try files.copyItem(at: Self.builtExecutable, to: executable)
        let packaging = LocalizationTests.packaging
        try files.copyItem(at: packaging.appendingPathComponent("Info.plist"), to: contents.appendingPathComponent("Info.plist"))
        for language in ["en.lproj", "ko.lproj"] {
            try files.copyItem(
                at: packaging.appendingPathComponent(language),
                to: contents.appendingPathComponent("Resources/\(language)")
            )
        }
        try launch(executable, defaultsDomain: "com.xenobox.bot.json-viewer", arguments: ["-AppleLanguages", "(ko)"])
        _ = try find([kAXStaticTextRole], "문서 없음")
        try press([kAXButtonRole, "AXLink"], "server.log")
        _ = try find([kAXStaticTextRole], "3줄 가운데 3줄")
        _ = try find([kAXButtonRole, kAXCheckBoxRole], "이어 보기")
    }

    func testOpensAndReloadsAddress() throws {
        let python = URL(fileURLWithPath: "/usr/bin/python3")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: python.path), "This Mac has no web server to test with")
        let answer = folder.appendingPathComponent("users.json")
        try Data(#"{"name":"first"}"#.utf8).write(to: answer)
        let port = Int.random(in: 20_000..<40_000)
        let server = Process()
        server.executableURL = python
        server.arguments = ["-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", folder.path]
        server.standardError = FileHandle.nullDevice
        try server.run()
        addTeardownBlock {
            server.terminate()
            server.waitUntilExit()
        }
        EventPump.run(for: 2)
        Keyboard.press(Keyboard.oKey, with: [.maskCommand, .maskShift])
        _ = try find([kAXStaticTextRole], "Reads the JSON or log at a web address. A curl command copied from a browser works too.")
        EventPump.run(for: 0.3)
        Keyboard.press(0, with: .maskCommand)
        Keyboard.type("localhost:\(port)/users.json")
        Keyboard.press(Keyboard.returnKey)
        try waitForOnlyWindow(titled: "users.json")
        _ = try find([kAXStaticTextRole], "name: \"first\"")
        try Data(#"{"name":"second"}"#.utf8).write(to: answer)
        Keyboard.press(Keyboard.rKey, with: .maskCommand)
        _ = try find([kAXStaticTextRole], "name: \"second\"")
    }

    func testOpensCopiedTextAndChangesViewsFromKeyboard() throws {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("{\"copied\": true}", forType: .string)
        Keyboard.press(Keyboard.nKey, with: [.maskCommand, .maskShift])
        _ = try find([kAXStaticTextRole], "copied: true")
        Keyboard.press(Keyboard.fourKey, with: [.maskCommand, .maskAlternate])
        try wait("raw text") {
            app.element([kAXTextAreaRole]) { app.text(kAXValueAttribute, of: $0) == "{\"copied\": true}" } != nil
        }
        Keyboard.press(Keyboard.oneKey, with: [.maskCommand, .maskAlternate])
        _ = try find([kAXStaticTextRole], "copied: true")
    }

    func testEditsValueInTree() throws {
        let file = folder.appendingPathComponent("user.json")
        try Data("{\n  \"name\": \"first\", \"age\": 31\n}\n".utf8).write(to: file)
        Keyboard.press(Keyboard.oKey, with: .maskCommand)
        _ = try find([kAXButtonRole], "Cancel")
        goTo(file)
        Keyboard.press(Keyboard.returnKey)
        try waitForOnlyWindow(titled: "user.json")
        _ = try find([kAXStaticTextRole], "name: \"first\"")
        let row = try XCTUnwrap(app.frame(ofItemNamed: "name: \"first\"", in: app.application))
        DoubleClick(at: CGPoint(x: row.minX + 20, y: row.midY)).start()
        _ = try find([kAXTextFieldRole], "\"first\"")
        EventPump.run(for: 0.3)
        Keyboard.press(0, with: .maskCommand)
        Keyboard.type("second name")
        Keyboard.press(Keyboard.returnKey)
        _ = try find([kAXStaticTextRole], "name: \"second name\"")
        Keyboard.press(Keyboard.sKey, with: .maskCommand)
        try wait("saved file") { (try? String(contentsOf: file, encoding: .utf8))?.contains("second name") == true }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{\n  \"name\": \"second name\", \"age\": 31\n}\n")
        Keyboard.press(Keyboard.zKey, with: .maskCommand)
        _ = try find([kAXStaticTextRole], "name: \"first\"")
    }

    func testOffersToReloadChangedFile() throws {
        try openLogFromEmptyWindow()
        let file = folder.appendingPathComponent("server.log")
        try Data((Self.logText + "20:00:04 WARN late\n").utf8).write(to: file)
        try press([kAXButtonRole], "Reload")
        _ = try find([kAXStaticTextRole], "WARN late")
        XCTAssertNil(app.element([kAXButtonRole], named: "Reload"))
    }

    func testSavesEditedTextFromKeyboard() throws {
        try openLogFromEmptyWindow()
        try press([kAXRadioButtonRole], "Raw")
        app.focus(try XCTUnwrap(app.element([kAXTextAreaRole]) { _ in true }))
        EventPump.run(for: 0.3)
        Keyboard.type("x")
        try wait("edited text") {
            app.element([kAXTextAreaRole]) { app.text(kAXValueAttribute, of: $0)?.contains("x") == true } != nil
        }
        Keyboard.press(Keyboard.sKey, with: .maskCommand)
        let file = folder.appendingPathComponent("server.log")
        try wait("saved file") { (try? String(contentsOf: file, encoding: .utf8))?.contains("x") == true }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8).count, Self.logText.count + 1)
    }

    func testAsksBeforeQuittingAndClosingWithUnsavedText() throws {
        try openLogFromEmptyWindow()
        try press([kAXRadioButtonRole], "Raw")
        app.focus(try XCTUnwrap(app.element([kAXTextAreaRole]) { _ in true }))
        EventPump.run(for: 0.3)
        Keyboard.type("x")
        EventPump.run(for: 0.5)
        Keyboard.press(Keyboard.qKey, with: .maskCommand)
        _ = try find([kAXButtonRole], "Quit Without Saving")
        try press([kAXButtonRole], "Cancel")
        XCTAssertTrue(process.isRunning)
        Keyboard.press(Keyboard.wKey, with: .maskCommand)
        try press([kAXButtonRole], "Don’t Save")
        try wait("end of the app") { !process.isRunning }
        let file = folder.appendingPathComponent("server.log")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), Self.logText)
    }

    func testReopensFilesAndClosedTab() throws {
        try press([kAXButtonRole], "Reopen 2 Files From Last Time")
        try waitForOnlyWindow(titled: "access.log")
        _ = try find([kAXButtonRole], "Close server.log")
        Keyboard.press(Keyboard.wKey, with: .maskCommand)
        try waitForOnlyWindow(titled: "server.log")
        XCTAssertNil(app.element([kAXButtonRole], named: "Close server.log"))
        Keyboard.press(Keyboard.tKey, with: [.maskCommand, .maskShift])
        try waitForOnlyWindow(titled: "access.log")
    }

    func testMovesToErrorsAndMarksFromMenuBar() throws {
        try press([kAXMenuBarItemRole], "Log")
        let nextError = try find([kAXMenuItemRole], "Next Error")
        XCTAssertEqual(app.attribute(kAXEnabledAttribute, of: nextError) as? Bool, false)
        Keyboard.press(Keyboard.escapeKey)
        try openLogFromEmptyWindow()
        Keyboard.press(Keyboard.downArrowKey, with: [.maskCommand, .maskAlternate])
        try wait("fields of the error") {
            app.element([kAXStaticTextRole], named: "Select a line to see its fields") == nil
        }
        Keyboard.press(Keyboard.dKey, with: .maskCommand)
        _ = try find([kAXStaticTextRole], "★ 2")
        Keyboard.press(Keyboard.dKey, with: .maskCommand)
        try wait("removed mark") { app.element([kAXStaticTextRole], named: "★ 2") == nil }
    }

    private var selectedText: String? {
        app.element([kAXTextAreaRole]) { _ in true }.flatMap { app.text(kAXSelectedTextAttribute, of: $0) }
    }

    private func printSelection(_ moment: String) {
        print("[walkthrough] selected \(moment): \(selectedText ?? "nothing")")
    }

    func testFindsInLogAndText() throws {
        try openLogFromEmptyWindow()
        Keyboard.press(Keyboard.fKey, with: .maskCommand)
        EventPump.run(for: 0.3)
        Keyboard.type("payment")
        _ = try find([kAXStaticTextRole], "1 of 3 lines")
        try press([kAXRadioButtonRole], "Raw")
        Keyboard.press(Keyboard.fKey, with: .maskCommand)
        _ = try find([kAXButtonRole, kAXCheckBoxRole], "Done")
        EventPump.run(for: 0.3)
        Keyboard.type("done")
        _ = try find([kAXStaticTextRole], "1")
        printSelection("after typing")
        Keyboard.press(Keyboard.returnKey)
        EventPump.run(for: 0.5)
        printSelection("after Return")
        Keyboard.press(Keyboard.gKey, with: .maskCommand)
        EventPump.run(for: 0.5)
        printSelection("after ⌘G")
        try press([kAXButtonRole], "Done")
        printSelection("after Done")
        try wait("found text") { selectedText == "done" }
    }

    func testOpensFilesSentByFinderInTabs() throws {
        try openLogFromEmptyWindow()
        let files = NSAppleEventDescriptor.list()
        files.insert(NSAppleEventDescriptor(fileURL: folder.appendingPathComponent("access.log")), at: 1)
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenDocuments),
            targetDescriptor: NSAppleEventDescriptor(processIdentifier: process.processIdentifier),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(files, forKeyword: AEKeyword(keyDirectObject))
        do {
            _ = try event.sendEvent(options: [.waitForReply], timeout: 10)
        } catch {
            print("[walkthrough] open event failed: \(error)")
            throw XCTSkip("This Mac does not allow tests to send files to the app")
        }
        try waitForOnlyWindow(titled: "access.log")
        _ = try find([kAXButtonRole], "Close server.log")
    }

    func testNamesAndReusesFilter() throws {
        try openLogFromEmptyWindow()
        try press([kAXCheckBoxRole, kAXButtonRole], "Error 1")
        try press([kAXMenuButtonRole, kAXPopUpButtonRole], "Filters")
        try press([kAXMenuItemRole], "Save Current Filter…")
        _ = try find([kAXTextFieldRole], "Error")
        Keyboard.press(0, with: .maskCommand)
        Keyboard.type("서버 오류")
        _ = try find([kAXTextFieldRole], "서버 오류")
        try press([kAXButtonRole], "Save")
        try press([kAXMenuButtonRole, kAXPopUpButtonRole], "Filters")
        let item = try find([kAXMenuItemRole], "서버 오류")
        XCTAssertEqual(app.text(kAXMenuItemMarkCharAttribute, of: item), "✓")
        try press([kAXMenuItemRole], "서버 오류")
        try wait("cleared level") {
            guard let level = app.element([kAXCheckBoxRole, kAXButtonRole], named: "Error 1") else { return false }
            return app.attribute(kAXValueAttribute, of: level) as? Int != 1
        }
    }

    func testExportsThroughSavePanel() throws {
        try openLogFromEmptyWindow()
        try press([kAXCheckBoxRole, kAXButtonRole], "Error 1")
        try press([kAXButtonRole], "Export…")
        try wait("suggested file name") {
            ["server-filtered.log", "server-filtered"].contains { app.element([kAXTextFieldRole], named: $0) != nil }
        }
        let showsExtension = app.element([kAXTextFieldRole], named: "server-filtered.log") != nil
        print("[walkthrough] save panel shows the file extension: \(showsExtension)")
        goTo(folder)
        try wait("save panel in the test folder") {
            app.element([kAXPopUpButtonRole], named: folder.lastPathComponent) != nil
        }
        try press([kAXButtonRole], "Save")
        let file = folder.appendingPathComponent("server-filtered.log")
        try wait("exported file") { FileManager.default.fileExists(atPath: file.path) }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "20:00:02 ERROR payment timeout\n")
    }
}

private struct Missing: LocalizedError {
    let name: String

    var errorDescription: String? {
        "\(name) did not appear"
    }
}

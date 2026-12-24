import AppKit
import JSONViewerUI
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct JSONViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = DocumentModel(text: "{\n  \"level\": \"info\",\n  \"message\": \"ready\"\n}")

    var body: some Scene {
        WindowGroup("JSON Viewer") {
            ContentView(model: model)
                .frame(minWidth: 640, minHeight: 420)
        }
    }
}

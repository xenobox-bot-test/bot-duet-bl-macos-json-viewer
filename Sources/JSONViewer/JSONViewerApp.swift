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

    var body: some Scene {
        WindowGroup("JSON Viewer") {
            DocumentWindow()
                .frame(minWidth: 640, minHeight: 420)
        }
        .commands {
            RecentFileCommands(recentFiles: .shared)
        }
    }
}

struct DocumentWindow: View {
    @State private var model = DocumentModel(recentFiles: .shared)

    var body: some View {
        ContentView(model: model)
    }
}

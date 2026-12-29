import AppKit
import JSONViewerUI
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        OpenTextService.shared.register()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        UnsavedChanges.shouldTerminate(sender)
    }

    func applicationWillTerminate(_ notification: Notification) {
        UnpackedArchive.removeAll()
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
        }
        .commands {
            TabCommands()
            RecentFileCommands(recentFiles: .shared)
            ViewCommands()
            LogCommands()
            TextSizeCommands(textSize: .shared)
        }
        Settings {
            PreferencesView(preferences: .shared, textSize: .shared)
        }
    }
}

struct DocumentWindow: View {
    @State private var tabs = DocumentTabs(
        recentFiles: .shared,
        session: .shared,
        markedLines: .shared,
        preferences: .shared
    )

    var body: some View {
        DocumentTabsView(tabs: tabs)
            .modifier(SmallestWindowSize(tabs: tabs))
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .task { await tabs.reopenFilesAtLaunch() }
    }
}

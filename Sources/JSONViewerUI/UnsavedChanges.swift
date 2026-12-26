import AppKit
import SwiftUI

@MainActor
public enum UnsavedChanges {
    private struct Entry {
        weak var tabs: DocumentTabs?
    }

    private static var entries: [Entry] = []

    static func watch(_ tabs: DocumentTabs) {
        entries.removeAll { $0.tabs == nil || $0.tabs === tabs }
        entries.append(Entry(tabs: tabs))
    }

    static func forget(_ tabs: DocumentTabs) {
        entries.removeAll { $0.tabs == nil || $0.tabs === tabs }
    }

    static var models: [DocumentModel] {
        entries.compactMap(\.tabs).flatMap(\.unsaved)
    }

    public static func shouldTerminate(_ application: NSApplication) -> NSApplication.TerminateReply {
        let models = models
        guard !models.isEmpty else { return .terminateNow }
        switch alert(for: models, discardTitle: localized("Quit Without Saving")).runModal() {
        case .alertFirstButtonReturn:
            Task { application.reply(toApplicationShouldTerminate: await save(models)) }
            return .terminateLater
        case .alertThirdButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    static func close(_ window: NSWindow, showing tabs: DocumentTabs) {
        let models = tabs.unsaved
        guard !models.isEmpty else {
            finishClosing(window, showing: tabs)
            return
        }
        alert(for: models, discardTitle: localized("Don’t Save")).beginSheetModal(for: window) { response in
            switch response {
            case .alertFirstButtonReturn:
                Task { if await save(models) { finishClosing(window, showing: tabs) } }
            case .alertThirdButtonReturn:
                finishClosing(window, showing: tabs)
            default:
                break
            }
        }
    }

    private static func finishClosing(_ window: NSWindow, showing tabs: DocumentTabs) {
        forget(tabs)
        window.close()
    }

    static func save(_ models: [DocumentModel]) async -> Bool {
        for model in models { await model.save() }
        return models.allSatisfy { !$0.hasUnsavedFile }
    }

    static func message(for models: [DocumentModel]) -> String {
        models.count == 1
            ? localized("Do you want to save the changes to \(models[0].title)?")
            : localized("Do you want to save the changes to \(models.count) files?")
    }

    private static func alert(for models: [DocumentModel], discardTitle: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = message(for: models)
        alert.informativeText = localized("Your changes will be lost if you don’t save them.")
        alert.addButton(withTitle: models.count == 1 ? localized("Save") : localized("Save All"))
        alert.addButton(withTitle: localized("Cancel"))
        alert.addButton(withTitle: discardTitle).hasDestructiveAction = true
        return alert
    }
}

struct WindowCloseGuard: NSViewRepresentable {
    let tabs: DocumentTabs

    func makeNSView(context: Context) -> GuardView {
        GuardView(tabs: tabs)
    }

    func updateNSView(_ view: GuardView, context: Context) {}

    final class GuardView: NSView {
        private let tabs: DocumentTabs

        init(tabs: DocumentTabs) {
            self.tabs = tabs
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let button = window?.standardWindowButton(.closeButton) else { return }
            UnsavedChanges.watch(tabs)
            button.target = self
            button.action = #selector(closeWindow)
        }

        @objc private func closeWindow() {
            guard let window else { return }
            UnsavedChanges.close(window, showing: tabs)
        }
    }
}

struct UnsavedTabAlert: ViewModifier {
    let tabs: DocumentTabs

    func body(content: Content) -> some View {
        content.alert(
            tabs.closing.map { UnsavedChanges.message(for: [$0]) } ?? "",
            isPresented: Binding(get: { tabs.closing != nil }, set: { if !$0 { tabs.cancelClosing() } }),
            presenting: tabs.closing
        ) { model in
            Button("Save") { Task { await tabs.saveAndClose(model) } }
            Button("Don’t Save", role: .destructive) { tabs.close(model) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Your changes will be lost if you don’t save them.")
        }
    }
}

import AppKit
import SwiftUI

@MainActor
enum DocumentSaving {
    static func save(_ model: DocumentModel, in tabs: DocumentTabs?) {
        guard model.canSaveInPlace else {
            saveAs(model, in: tabs)
            return
        }
        Task { await model.save() }
    }

    static func saveAs(_ model: DocumentModel, in tabs: DocumentTabs?) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = model.suggestedFileName
        if let url = model.fileURL, !UnpackedArchive.contains(url) {
            panel.directoryURL = url.deletingLastPathComponent()
        }
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                await model.save(to: url)
                tabs?.saveSession()
            }
        }
    }
}

struct SavingAlerts: ViewModifier {
    let model: DocumentModel
    let tabs: DocumentTabs?

    func body(content: Content) -> some View {
        content
            .alert(
                "The file was changed by another program",
                isPresented: Binding(get: { model.isChangedOnDisk }, set: { _ in model.dismissChangeOnDisk() })
            ) {
                Button("Overwrite", role: .destructive) {
                    guard let url = model.fileURL else { return }
                    Task { await model.save(to: url) }
                }
                Button("Save As…") { DocumentSaving.saveAs(model, in: tabs) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Saving now would replace those changes with the text shown here.")
            }
            .alert(
                "Cannot save the file",
                isPresented: Binding(get: { model.saveError != nil }, set: { _ in model.dismissSaveError() })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.saveError ?? "")
            }
    }
}

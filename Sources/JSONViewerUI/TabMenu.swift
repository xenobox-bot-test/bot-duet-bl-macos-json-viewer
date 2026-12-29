import AppKit
import SwiftUI

extension DocumentTabs {
    func canMove(_ model: DocumentModel, by offset: Int) -> Bool {
        tabs.firstIndex { $0 === model }.map { tabs.indices.contains($0 + offset) } ?? false
    }

    func tabsWithoutChanges(besides model: DocumentModel, onlyAfter: Bool = false) -> [DocumentModel] {
        guard let index = tabs.firstIndex(where: { $0 === model }) else { return [] }
        let others = onlyAfter ? tabs[(index + 1)...] : tabs[...]
        return others.filter { $0 !== model && !$0.hasUnsavedFile }
    }
}

struct TabMenuItems: View {
    let tabs: DocumentTabs
    let model: DocumentModel

    var body: some View {
        if tabs.selected !== model {
            Button("Compare With This Tab") {
                let selected = tabs.selected
                Task { await selected.compare(with: model) }
            }
            .disabled(!tabs.comparable(with: tabs.selected).contains { $0 === model } || !tabs.selected.hasDocument)
            Divider()
        }
        if let url = model.fileURL {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Copy File Path") { Clipboard.copy(url.path) }
            Divider()
        }
        Button("Move Left") { tabs.move(model, by: -1) }
            .disabled(!tabs.canMove(model, by: -1))
        Button("Move Right") { tabs.move(model, by: 1) }
            .disabled(!tabs.canMove(model, by: 1))
        Divider()
        Button("Close Tab") { tabs.requestClose(model) }
        Button("Close Other Tabs") { tabs.close(tabs.tabsWithoutChanges(besides: model)) }
            .disabled(tabs.tabsWithoutChanges(besides: model).isEmpty)
        Button("Close Tabs to the Right") { tabs.close(tabs.tabsWithoutChanges(besides: model, onlyAfter: true)) }
            .disabled(tabs.tabsWithoutChanges(besides: model, onlyAfter: true).isEmpty)
    }
}

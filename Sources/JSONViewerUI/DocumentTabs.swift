import Foundation
import Observation

@MainActor
@Observable
public final class DocumentTabs {
    public private(set) var tabs: [DocumentModel]
    public private(set) var selected: DocumentModel
    @ObservationIgnored private let recentFiles: RecentFiles?

    public init(recentFiles: RecentFiles? = nil) {
        self.recentFiles = recentFiles
        let model = DocumentModel(recentFiles: recentFiles)
        tabs = [model]
        selected = model
    }

    @discardableResult
    public func add() -> DocumentModel {
        let model = DocumentModel(recentFiles: recentFiles)
        tabs.append(model)
        selected = model
        return model
    }

    public func select(_ model: DocumentModel) {
        guard tabs.contains(where: { $0 === model }) else { return }
        selected = model
    }

    public func selectNext() {
        moveSelection(by: 1)
    }

    public func selectPrevious() {
        moveSelection(by: -1)
    }

    private func moveSelection(by offset: Int) {
        guard let index = tabs.firstIndex(where: { $0 === selected }) else { return }
        selected = tabs[(index + offset + tabs.count) % tabs.count]
    }

    public func close(_ model: DocumentModel) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0 === model }) else { return }
        tabs.remove(at: index)
        if selected === model { selected = tabs[min(index, tabs.count - 1)] }
        model.close()
    }

    public func open(_ urls: [URL]) async {
        for url in urls { await open(url) }
    }

    public func open(_ url: URL) async {
        if let model = tabs.first(where: { $0.shows(url) }), model !== selected {
            selected = model
            return
        }
        let previous = selected
        let target = previous.isBlank || previous.shows(url) ? previous : add()
        await target.open(url)
        guard target !== previous, target.isBlank else { return }
        let wasSelected = selected === target
        close(target, returningTo: previous)
        if wasSelected { selected.fileError = target.fileError }
    }

    private func close(_ model: DocumentModel, returningTo previous: DocumentModel) {
        if selected === model { select(previous) }
        close(model)
    }

    public func openDropped(_ urls: [URL]) async {
        if selected.mode == .diff, selected.hasDocument, let url = urls.first {
            await selected.compare(with: url)
        } else {
            await open(urls)
        }
    }

    public func title(of model: DocumentModel) -> String {
        if model.isUntitled {
            if let loading = model.loading, !model.hasDocument { return loading.name }
            return model.isBlank ? "New Tab" : "Untitled"
        }
        let title = model.title
        guard let url = model.fileURL, tabs.filter({ $0.title == title }).count > 1 else { return title }
        return "\(url.deletingLastPathComponent().lastPathComponent)/\(title)"
    }
}

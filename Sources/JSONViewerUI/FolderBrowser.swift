import AppKit
import Observation

@MainActor
@Observable
final class FolderBrowser {
    private(set) var url: URL?
    private(set) var listing: FolderListing?
    private(set) var problem: String?
    private(set) var isReading = false
    var filter = ""
    var showsNewestFirst = false
    @ObservationIgnored private var task: Task<Void, Never>?

    var isArchive: Bool {
        url.map(UnpackedArchive.isArchive) ?? false
    }

    var files: [FolderFile] {
        guard let listing else { return [] }
        let word = filter.trimmingCharacters(in: .whitespaces)
        let files = word.isEmpty ? listing.files : listing.files.filter { $0.path.localizedCaseInsensitiveContains(word) }
        return showsNewestFirst ? files.sorted { $0.modified > $1.modified } : files
    }

    func open(_ url: URL) {
        if self.url != url || isArchive {
            listing = nil
            filter = ""
        }
        self.url = url
        read()
    }

    func close() {
        task?.cancel()
        url = nil
        listing = nil
        problem = nil
        isReading = false
        filter = ""
    }

    func read() {
        guard let url, !isArchive || listing == nil else { return }
        task?.cancel()
        isReading = true
        task = Task { [weak self] in
            let reading = Task.detached(priority: .userInitiated) {
                Result { try FolderListing(UnpackedArchive.isArchive(url) ? UnpackedArchive.unpack(url) : url) }
            }
            let result = await withTaskCancellationHandler {
                await reading.value
            } onCancel: {
                reading.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            self.isReading = false
            switch result {
            case .success(let listing):
                self.problem = nil
                if self.listing != listing { self.listing = listing }
            case .failure(let error):
                self.listing = nil
                self.problem = error.localizedDescription
            }
        }
    }

    func waitForListing() async {
        await task?.value
    }

    static func choose(for tabs: DocumentTabs) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = tabs.folder.isArchive ? nil : tabs.folder.url ?? tabs.selected.fileURL?.deletingLastPathComponent()
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { await tabs.open(url) }
        }
    }
}

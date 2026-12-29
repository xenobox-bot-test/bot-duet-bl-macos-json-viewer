import AppKit
import Observation

@MainActor
@Observable
final class FolderBrowser {
    private(set) var url: URL?
    private(set) var listing: FolderListing?
    private(set) var problem: String?
    private(set) var isReading = false
    private(set) var comparedURL: URL?
    private(set) var comparison: FolderComparison?
    var showsOnlyDifferences = true
    var filter = ""
    var showsNewestFirst = false
    @ObservationIgnored private var task: Task<Void, Never>?

    var isArchive: Bool {
        url.map(UnpackedArchive.isArchive) ?? false
    }

    var files: [FolderFile] {
        guard let listing else { return [] }
        let word = filter.trimmingCharacters(in: .whitespaces)
        let all = comparison.map { filesToCompare(in: listing, $0) } ?? listing.files
        let files = word.isEmpty ? all : all.filter { $0.path.localizedCaseInsensitiveContains(word) }
        return showsNewestFirst ? files.sorted { $0.modified > $1.modified } : files
    }

    private func filesToCompare(in listing: FolderListing, _ comparison: FolderComparison) -> [FolderFile] {
        let files = showsOnlyDifferences ? listing.files.filter { comparison.states[$0.path] != .same } : listing.files
        return (files + comparison.filesOnlyThere).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func compare(with url: URL) {
        guard self.url != nil, !isArchive else { return }
        comparedURL = url
        comparison = nil
        read()
    }

    func stopComparing() {
        forgetComparison()
        read()
    }

    private func forgetComparison() {
        comparedURL = nil
        comparison = nil
    }

    func open(_ url: URL) {
        if self.url != url || isArchive {
            listing = nil
            filter = ""
            forgetComparison()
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
        forgetComparison()
    }

    func read() {
        guard let url, !isArchive || listing == nil else { return }
        task?.cancel()
        isReading = true
        let (comparedURL, knownListing, knownComparison) = (comparedURL, listing, comparison)
        task = Task { [weak self] in
            let reading = Task.detached(priority: .userInitiated) {
                Result { () -> (FolderListing, FolderComparison?) in
                    let listing = try FolderListing(UnpackedArchive.isArchive(url) ? UnpackedArchive.unpack(url) : url)
                    guard let other = try comparedURL.map({ try FolderListing($0) }) else { return (listing, nil) }
                    if let knownComparison, knownListing == listing, knownComparison.other == other {
                        return (listing, knownComparison)
                    }
                    return (listing, FolderComparison(of: listing, with: other))
                }
            }
            let result = await withTaskCancellationHandler {
                await reading.value
            } onCancel: {
                reading.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            self.isReading = false
            switch result {
            case .success(let (listing, comparison)):
                self.problem = nil
                if self.listing != listing { self.listing = listing }
                if self.comparison != comparison { self.comparison = comparison }
            case .failure(let error):
                self.listing = nil
                self.problem = error.localizedDescription
            }
        }
    }

    func waitForListing() async {
        await task?.value
    }

    func openFile(_ file: FolderFile, in tabs: DocumentTabs) async {
        let counterpart = comparison?.counterpart(of: file)
        let state = comparison?.states[file.path]
        await tabs.open(file.url)
        guard case .changed? = state, let counterpart, tabs.selected.shows(file.url) else { return }
        await tabs.selected.compare(with: counterpart.url)
    }

    static func chooseComparison(for folder: FolderBrowser) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = folder.url?.deletingLastPathComponent()
        panel.prompt = localized("Compare")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            folder.compare(with: url)
        }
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

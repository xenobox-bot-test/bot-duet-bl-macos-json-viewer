import AppKit
import JSONViewerCore
import Observation
import SwiftUI

@MainActor
@Observable
final class TabSearch {
    struct Found: Identifiable {
        enum Source: Hashable {
            case tab(ObjectIdentifier, contentID: Int)
            case file(URL, length: Int)
        }

        let source: Source
        let title: String
        let matches: [LineMatch]

        var id: Source {
            source
        }

        var isCut: Bool {
            matches.count >= TabSearch.limit
        }
    }

    nonisolated static let limit = 200
    nonisolated static let longestFile = 64 * 1_048_576
    static let fileLimit = 100

    var isShown = false
    var query = ""
    private(set) var found: [Found] = []
    private(set) var isSearching = false
    private(set) var isCut = false
    @ObservationIgnored private var task: Task<Void, Never>?

    var hasInvalidPattern: Bool {
        KeywordMatcher(query).hasInvalidExpression
    }

    func search(in tabs: DocumentTabs, after delay: Duration = .zero) {
        task?.cancel()
        let matcher = KeywordMatcher(query)
        isCut = false
        guard !query.isEmpty else {
            found = []
            isSearching = false
            return
        }
        isSearching = true
        task = Task { [weak self, weak tabs] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let models = tabs?.tabs else { return }
            await tabs?.folder.waitForListing()
            let openFiles = Set(models.compactMap { $0.fileURL?.standardizedFileURL })
            let files = (tabs?.folder.listing?.files ?? []).filter { !openFiles.contains($0.url.standardizedFileURL) }
            var found: [Found] = []
            for model in models {
                let (text, contentID) = (model.text, model.rawText.contentID)
                let matches = await TabSearch.matches(of: matcher, in: text)
                guard !Task.isCancelled, let self, let tabs else { return }
                guard !matches.isEmpty else { continue }
                let title = tabs.title(of: model)
                found.append(Found(source: .tab(ObjectIdentifier(model), contentID: contentID), title: title, matches: matches))
                self.found = found
            }
            let foundTabs = found.count
            for file in files {
                guard !Task.isCancelled else { return }
                guard let (length, matches) = await TabSearch.matches(of: matcher, in: file.url) else { continue }
                guard !Task.isCancelled, let self else { return }
                found.append(Found(source: .file(file.url, length: length), title: file.path, matches: matches))
                self.found = found
                if found.count - foundTabs >= TabSearch.fileLimit {
                    self.isCut = true
                    break
                }
            }
            guard !Task.isCancelled else { return }
            self?.found = found
            self?.isSearching = false
        }
    }

    func waitForSearch() async {
        await task?.value
    }

    func show(_ match: LineMatch, of found: Found, in tabs: DocumentTabs) async {
        switch found.source {
        case .tab(let id, let contentID):
            await show(match, ofTab: id, contentID: contentID, in: tabs)
        case .file(let url, let length):
            await show(match, ofFile: url, length: length, in: tabs)
        }
    }

    private func show(_ match: LineMatch, ofFile url: URL, length: Int, in tabs: DocumentTabs) async {
        isShown = false
        await tabs.open(url)
        let model = tabs.selected
        guard model.shows(url), model.hasDocument || !model.text.isEmpty else { return }
        model.mode = .raw
        guard model.text.utf8.count == length, let range = await TabSearch.utf16Range(of: match, in: model.text) else { return }
        model.rawText.request(range)
    }

    private func show(_ match: LineMatch, ofTab id: ObjectIdentifier, contentID: Int, in tabs: DocumentTabs) async {
        guard let model = tabs.tabs.first(where: { ObjectIdentifier($0) == id }),
              model.rawText.contentID == contentID,
              let range = await TabSearch.utf16Range(of: match, in: model.text),
              model.rawText.contentID == contentID else {
            search(in: tabs)
            return
        }
        isShown = false
        model.rawText.request(range)
        model.mode = .raw
        tabs.select(model)
    }

    private nonisolated static func matches(of matcher: KeywordMatcher, in text: String) async -> [LineMatch] {
        matcher.lineMatches(in: text, limit: limit)
    }

    private nonisolated static func matches(of matcher: KeywordMatcher, in url: URL) async -> (Int, [LineMatch])? {
        guard let stored = try? Data(contentsOf: url, options: .mappedIfSafe), stored.count <= longestFile else { return nil }
        guard let data = unpacked(stored), !PropertyListReader.isBinary(data) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let matches = matcher.lineMatches(in: text, limit: limit)
        return matches.isEmpty ? nil : (text.utf8.count, matches)
    }

    private nonisolated static func unpacked(_ data: Data) -> Data? {
        guard let format = CompressedFormat(data) else { return data }
        return try? format.decode(data, limit: longestFile)
    }

    private nonisolated static func utf16Range(of match: LineMatch, in text: String) async -> Range<Int>? {
        TextSearch.utf16Range(ofUTF8: match.range, in: text)
    }
}

struct TabSearchSheet: ViewModifier {
    let tabs: DocumentTabs

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { tabs.search.isShown },
            set: { tabs.search.isShown = $0 }
        )) {
            TabSearchView(search: tabs.search, tabs: tabs)
        }
    }
}

struct TabSearchView: View {
    @Bindable var search: TabSearch
    let tabs: DocumentTabs
    @FocusState private var isQueryFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(tabs.folder.url == nil ? localized("Find in the text of every tab") : localized("Find in every tab and every file of the folder"), text: $search.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($isQueryFocused)
                if search.isSearching {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("Done") { search.isShown = false }
                    .keyboardShortcut(.cancelAction)
            }
            if search.hasInvalidPattern {
                Text("This is not a valid regular expression, so it is searched for as text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            results
        }
        .padding(12)
        .frame(width: 600, height: 420, alignment: .top)
        .onAppear {
            isQueryFocused = true
            search.search(in: tabs)
        }
        .onChange(of: search.query) { search.search(in: tabs, after: .milliseconds(150)) }
    }

    @ViewBuilder
    private var results: some View {
        if search.query.isEmpty {
            message(localized("Type a word, or a regular expression between two slashes"))
        } else if search.found.isEmpty {
            message(search.isSearching ? localized("Searching…") : nothingFound)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(search.found) { found in
                        Section {
                            ForEach(found.matches, id: \.range.lowerBound) { match in
                                TabSearchRow(match: match) {
                                    Task { await search.show(match, of: found, in: tabs) }
                                }
                            }
                        } header: {
                            Text(TabSearchView.heading(of: found))
                                .font(.headline)
                                .padding(.top, 8)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if search.isCut {
                Text("More files have it. Only the first \(TabSearch.fileLimit) are listed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var nothingFound: String {
        tabs.folder.url == nil ? localized("Nothing found in the open tabs") : localized("Nothing found in the open tabs or in the folder")
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static func heading(of found: TabSearch.Found) -> String {
        guard found.isCut else { return "\(found.title) (\(found.matches.count))" }
        return localized("\(found.title) (first \(found.matches.count))")
    }
}

private struct TabSearchRow: View {
    let match: LineMatch
    let onShow: () -> Void
    @Environment(\.textSize) private var textSize

    var body: some View {
        Button(action: onShow) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "\(match.line)")
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, alignment: .trailing)
                Text(excerpt)
                    .lineLimit(2)
            }
            .font(.system(size: textSize, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show this place in Raw")
    }

    private var excerpt: AttributedString {
        match.excerpt.reduce(into: AttributedString()) { result, segment in
            var part = AttributedString(segment.text)
            if segment.isMatch { part.swiftUI.backgroundColor = Color.yellow.opacity(0.55) }
            result.append(part)
        }
    }
}

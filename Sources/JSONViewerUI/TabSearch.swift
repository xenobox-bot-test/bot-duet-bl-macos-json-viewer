import AppKit
import JSONViewerCore
import Observation
import SwiftUI

@MainActor
@Observable
final class TabSearch {
    struct Found: Identifiable {
        let id: ObjectIdentifier
        let title: String
        let contentID: Int
        let matches: [LineMatch]

        var isCut: Bool {
            matches.count >= TabSearch.limit
        }
    }

    nonisolated static let limit = 200

    var isShown = false
    var query = ""
    private(set) var found: [Found] = []
    private(set) var isSearching = false
    @ObservationIgnored private var task: Task<Void, Never>?

    var hasInvalidPattern: Bool {
        KeywordMatcher(query).hasInvalidExpression
    }

    func search(in tabs: DocumentTabs, after delay: Duration = .zero) {
        task?.cancel()
        let matcher = KeywordMatcher(query)
        guard !query.isEmpty else {
            found = []
            isSearching = false
            return
        }
        isSearching = true
        task = Task { [weak self, weak tabs] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let models = tabs?.tabs else { return }
            var found: [Found] = []
            for model in models {
                let (text, contentID) = (model.text, model.rawText.contentID)
                let matches = await TabSearch.matches(of: matcher, in: text)
                guard !Task.isCancelled, let self, let tabs else { return }
                guard !matches.isEmpty else { continue }
                let title = tabs.title(of: model)
                found.append(Found(id: ObjectIdentifier(model), title: title, contentID: contentID, matches: matches))
                self.found = found
            }
            self?.found = found
            self?.isSearching = false
        }
    }

    func waitForSearch() async {
        await task?.value
    }

    func show(_ match: LineMatch, of found: Found, in tabs: DocumentTabs) async {
        guard let model = tabs.tabs.first(where: { ObjectIdentifier($0) == found.id }),
              model.rawText.contentID == found.contentID,
              let range = await TabSearch.utf16Range(of: match, in: model.text),
              model.rawText.contentID == found.contentID else {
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
                TextField("Find in the text of every tab", text: $search.query)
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
            message(search.isSearching ? localized("Searching…") : localized("Nothing found in the open tabs"))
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
        }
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

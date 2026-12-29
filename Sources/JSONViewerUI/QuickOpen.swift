import JSONViewerCore
import Observation
import SwiftUI

@MainActor
@Observable
final class QuickOpen {
    enum Source: Hashable {
        case tab(ObjectIdentifier)
        case file(URL)
    }

    struct Item: Identifiable {
        let source: Source
        let path: String
        let place: String
        var match: FuzzyMatch?

        var id: Source {
            source
        }
    }

    nonisolated static let limit = 50

    var isShown = false
    var query = "" {
        didSet { if query != oldValue { selection = 0 } }
    }
    private(set) var selection = 0

    func items(in tabs: DocumentTabs) -> [Item] {
        let all = QuickOpen.allItems(in: tabs)
        guard !query.allSatisfy(\.isWhitespace) else { return Array(all.prefix(QuickOpen.limit)) }
        let found = all.compactMap { item -> Item? in
            guard let match = FuzzyMatch(query, in: item.path) else { return nil }
            var item = item
            item.match = match
            return item
        }
        let ranked = found.enumerated().sorted { left, right in
            let (first, second) = (left.element, right.element)
            let (firstScore, secondScore) = (first.match?.score ?? 0, second.match?.score ?? 0)
            guard firstScore == secondScore else { return firstScore > secondScore }
            return first.path.count == second.path.count ? left.offset < right.offset : first.path.count < second.path.count
        }
        return ranked.prefix(QuickOpen.limit).map(\.element)
    }

    func moveSelection(by offset: Int, in tabs: DocumentTabs) {
        let count = items(in: tabs).count
        guard count > 0 else { return }
        selection = (min(selection, count - 1) + offset + count) % count
    }

    func openSelection(in tabs: DocumentTabs) async {
        let items = items(in: tabs)
        guard !items.isEmpty else { return }
        await open(items[min(selection, items.count - 1)], in: tabs)
    }

    func open(_ item: Item, in tabs: DocumentTabs) async {
        isShown = false
        switch item.source {
        case .tab(let id):
            guard let model = tabs.tabs.first(where: { ObjectIdentifier($0) == id }) else { return }
            tabs.select(model)
        case .file(let url):
            await tabs.open(url)
        }
    }

    private static func allItems(in tabs: DocumentTabs) -> [Item] {
        var items = tabs.tabs.filter { $0 !== tabs.selected }.map { model in
            Item(source: .tab(ObjectIdentifier(model)), path: tabs.title(of: model), place: localized("Open tab"))
        }
        var known = Set(tabs.tabs.compactMap { $0.fileURL?.standardizedFileURL })
        for file in tabs.folder.listing?.files ?? [] where known.insert(file.url.standardizedFileURL).inserted {
            items.append(Item(source: .file(file.url), path: file.path, place: tabs.folder.url?.lastPathComponent ?? ""))
        }
        for url in tabs.recentURLs where known.insert(url.standardizedFileURL).inserted {
            let folder = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            items.append(Item(source: .file(url), path: url.lastPathComponent, place: folder))
        }
        return items
    }
}

struct QuickOpenSheet: ViewModifier {
    let tabs: DocumentTabs

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { tabs.quickOpen.isShown },
            set: { tabs.quickOpen.isShown = $0 }
        )) {
            QuickOpenView(quickOpen: tabs.quickOpen, tabs: tabs)
        }
    }
}

struct QuickOpenView: View {
    @Bindable var quickOpen: QuickOpen
    let tabs: DocumentTabs
    @FocusState private var isQueryFocused: Bool

    var body: some View {
        let items = quickOpen.items(in: tabs)
        let selection = min(quickOpen.selection, max(items.count - 1, 0))
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Name of a tab or a file", text: $quickOpen.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($isQueryFocused)
                    .onSubmit { Task { await quickOpen.openSelection(in: tabs) } }
                    .onKeyPress(.downArrow) {
                        quickOpen.moveSelection(by: 1, in: tabs)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        quickOpen.moveSelection(by: -1, in: tabs)
                        return .handled
                    }
                Button("Cancel", role: .cancel) { quickOpen.isShown = false }
                    .keyboardShortcut(.cancelAction)
            }
            if items.isEmpty {
                Text("No tab or file has this name")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                QuickOpenRow(item: item, isSelected: index == selection) {
                                    Task { await quickOpen.open(item, in: tabs) }
                                }
                            }
                        }
                    }
                    .onChange(of: selection) { reader.scrollTo(items[selection].id) }
                }
            }
        }
        .padding(12)
        .frame(width: 520, height: 340, alignment: .top)
        .onAppear {
            quickOpen.query = ""
            isQueryFocused = true
        }
    }
}

private struct QuickOpenRow: View {
    let item: QuickOpen.Item
    let isSelected: Bool
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Text(verbatim: item.place)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isSelected ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var name: AttributedString {
        let offsets = item.match?.offsets ?? []
        return item.path.enumerated().reduce(into: AttributedString()) { result, character in
            var part = AttributedString(String(character.element))
            if offsets.contains(character.offset) { part.swiftUI.font = .body.bold() }
            result.append(part)
        }
    }
}

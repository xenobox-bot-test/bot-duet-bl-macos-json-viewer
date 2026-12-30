import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class RecentSearches {
    static let limit = 10
    static let longestText = 500
    static let tree = RecentSearches(key: "recentTreeSearches")
    static let keywords = RecentSearches(key: "recentKeywords")
    static let conditions = RecentSearches(key: "recentConditions")

    private(set) var texts: [String]
    @ObservationIgnored private let key: String
    @ObservationIgnored private let defaults: UserDefaults

    init(key: String, defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
        texts = defaults.stringArray(forKey: key) ?? []
    }

    func add(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 1, text.count <= Self.longestText, texts.first != text else { return }
        var others = texts.filter { $0 != text }
        if let last = others.first, text.hasPrefix(last) { others.removeFirst() }
        store(Array(([text] + others).prefix(Self.limit)))
    }

    func clear() {
        store([])
    }

    private func store(_ newTexts: [String]) {
        texts = newTexts
        defaults.set(newTexts, forKey: key)
    }
}

struct RecentSearchItems: View {
    let searches: RecentSearches
    let onChoose: (String) -> Void

    var body: some View {
        ForEach(searches.texts, id: \.self) { text in
            Button(String(text.prefix(80))) { onChoose(text) }
        }
        Divider()
        Button("Clear Recent Searches", action: searches.clear)
    }
}

private struct RecentSearchesModifier: ViewModifier {
    private static let pause = Duration.seconds(3)

    let searches: RecentSearches
    @Binding var text: String
    let isValid: Bool

    func body(content: Content) -> some View {
        content
            .onSubmit(remember)
            .overlay(alignment: .trailing) {
                if text.isEmpty, !searches.texts.isEmpty {
                    Menu {
                        RecentSearchItems(searches: searches) { text = $0 }
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .padding(.trailing, 4)
                    .accessibilityLabel("Recent Searches")
                    .help("Search for something again")
                }
            }
            .task(id: text) {
                try? await Task.sleep(for: Self.pause)
                if !Task.isCancelled { remember() }
            }
    }

    private func remember() {
        if isValid { searches.add(text) }
    }
}

extension View {
    func remembersSearches(in searches: RecentSearches, text: Binding<String>, isValid: Bool = true) -> some View {
        modifier(RecentSearchesModifier(searches: searches, text: text, isValid: isValid))
    }
}

import SwiftUI

struct TreeSearchBar: View {
    @Bindable var tree: TreeModel
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextField("Search or $.path", text: $tree.searchText)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 140, maxWidth: 240)
                .focused($isFocused)
                .onSubmit { tree.selectNextMatch() }
                .help("Text or a regular expression like /^id$/ finds keys and values. A JSONPath such as $.items[?(@.price > 10)] finds places.")
            if let error = tree.searchError {
                FilterErrorIcon(message: error.message, help: localized("\(error.message) at character \(error.position + 1)"))
            } else if !tree.searchText.isEmpty {
                if !tree.isPathSearch { InvalidExpressionIcon(query: tree.searchText) }
                Text(tree.searchSummary)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            Button("Previous Match", systemImage: "chevron.up", action: tree.selectPreviousMatch)
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(tree.matches.isEmpty)
            Button("Next Match", systemImage: "chevron.down", action: tree.selectNextMatch)
                .keyboardShortcut("g", modifiers: .command)
                .disabled(tree.matches.isEmpty)
            Toggle("Show Only Matches", systemImage: "line.3.horizontal.decrease.circle", isOn: $tree.showsOnlyMatches)
                .toggleStyle(.button)
                .help("Hide everything in the tree but the matches and what contains them")
            if tree.isPathSearch {
                Button("Copy Results", systemImage: "doc.on.doc") {
                    Task { Clipboard.copy(await tree.matchesText()) }
                }
                .disabled(tree.matches.isEmpty)
                .help("Copy the values found as a JSON list")
            }
        }
        .labelStyle(.iconOnly)
        .background {
            Button("Find") { isFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

import SwiftUI

struct TreeSearchBar: View {
    @Bindable var tree: TreeModel
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextField("Search keys and values", text: $tree.searchText)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 140, maxWidth: 240)
                .focused($isFocused)
                .onSubmit { tree.selectNextMatch() }
            if !tree.searchText.isEmpty {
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

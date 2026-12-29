import AppKit
import SwiftUI

struct FindRequest: Equatable {
    var number = 0
    var action = NSTextFinder.Action.showFindInterface

    mutating func ask(for action: NSTextFinder.Action) {
        number += 1
        self.action = action
    }
}

struct FindTextButtons: View {
    @Binding var request: FindRequest
    var canReplace = false

    var body: some View {
        Button("Find", systemImage: "magnifyingglass") { request.ask(for: .showFindInterface) }
            .keyboardShortcut("f", modifiers: .command)
            .labelStyle(.iconOnly)
            .help("Find in the text")
            .background {
                Group {
                    Button("Find Next") { request.ask(for: .nextMatch) }
                        .keyboardShortcut("g", modifiers: .command)
                    Button("Find Previous") { request.ask(for: .previousMatch) }
                        .keyboardShortcut("g", modifiers: [.command, .shift])
                    if canReplace {
                        Button("Find and Replace") { request.ask(for: .showReplaceInterface) }
                            .keyboardShortcut("f", modifiers: [.command, .option])
                    }
                }
                .opacity(0)
                .accessibilityHidden(true)
            }
    }
}

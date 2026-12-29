import SwiftUI

public struct ViewCommands: Commands {
    @FocusedValue(DocumentTabs.self) private var tabs: DocumentTabs?

    private static let levels = 1...5

    public init() {}

    public var body: some Commands {
        CommandGroup(before: .toolbar) {
            ForEach(ViewMode.allCases) { mode in
                Button("Show \(mode.title)") { tabs?.selected.mode = mode }
                    .keyboardShortcut(mode.key, modifiers: [.command, .option])
                    .disabled(tabs?.selected.modes.contains(mode) != true)
            }
            Divider()
            Menu("Expand to Level") {
                ForEach(Self.levels, id: \.self) { level in
                    Button("Level \(level)") { tabs?.selected.activeTree?.expand(toLevel: level) }
                        .keyboardShortcut(KeyEquivalent(Character("\(level)")), modifiers: [.command, .control])
                }
            }
            .disabled(tabs?.selected.activeTree == nil || tabs?.selected.mode != .tree)
            Button("Back to Earlier Item") { tabs?.selected.tree?.goBack() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .control])
                .disabled(tabs?.selected.tree?.history.canGoBack != true || tabs?.selected.mode != .tree)
            Button("Forward to Later Item") { tabs?.selected.tree?.goForward() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .control])
                .disabled(tabs?.selected.tree?.history.canGoForward != true || tabs?.selected.mode != .tree)
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { tabs?.isShowingShortcuts = true }
                .keyboardShortcut("/", modifiers: .command)
                .disabled(tabs == nil)
        }
    }
}

extension ViewMode {
    var title: String {
        localized(String.LocalizationValue(rawValue))
    }

    var key: KeyEquivalent {
        switch self {
        case .tree:
            return "1"
        case .table:
            return "2"
        case .formatted:
            return "3"
        case .raw:
            return "4"
        case .diff:
            return "5"
        }
    }
}

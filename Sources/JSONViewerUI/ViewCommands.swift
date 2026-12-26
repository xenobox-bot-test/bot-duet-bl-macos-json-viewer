import SwiftUI

public struct ViewCommands: Commands {
    @FocusedValue(DocumentTabs.self) private var tabs: DocumentTabs?

    public init() {}

    public var body: some Commands {
        CommandGroup(before: .toolbar) {
            ForEach(ViewMode.allCases) { mode in
                Button("Show \(mode.title)") { tabs?.selected.mode = mode }
                    .keyboardShortcut(mode.key, modifiers: [.command, .option])
                    .disabled(tabs?.selected.modes.contains(mode) != true)
            }
            Divider()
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

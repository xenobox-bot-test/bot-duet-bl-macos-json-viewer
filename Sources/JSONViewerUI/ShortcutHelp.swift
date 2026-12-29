import SwiftUI

struct ShortcutGroup: Identifiable {
    struct Entry: Identifiable {
        let keys: String
        let action: String

        var id: String {
            keys
        }
    }

    let title: String
    let entries: [Entry]

    var id: String {
        title
    }

    static var all: [ShortcutGroup] {
        [
            ShortcutGroup(title: localized("Files and tabs"), entries: [
                Entry(keys: "⌘O", action: localized("Open a file")),
                Entry(keys: "⌘P", action: localized("Open a tab or a file by its name")),
                Entry(keys: "⌥⌘O", action: localized("Open a folder and list its files")),
                Entry(keys: "⇧⌘O", action: localized("Open a web address or a curl command")),
                Entry(keys: "⇧⌘R", action: localized("Run a command and follow what it prints")),
                Entry(keys: "⌘R", action: localized("Read the document again")),
                Entry(keys: "⇧⌘N", action: localized("Open the copied text in a new tab")),
                Entry(keys: "⌘T  ⌘W", action: localized("New tab, close the tab")),
                Entry(keys: "⇧⌘T", action: localized("Open the last closed tab again")),
                Entry(keys: "⌃Tab  ⌘1–⌘9", action: localized("Next tab, tab by its number")),
                Entry(keys: "⌘S  ⌥⌘S", action: localized("Save, save under another name")),
                Entry(keys: "⌘,", action: localized("Open the settings"))
            ]),
            ShortcutGroup(title: localized("Finding"), entries: [
                Entry(keys: "⌘F", action: localized("Find in this view")),
                Entry(keys: "⌥⌘F", action: localized("Find and replace in Raw")),
                Entry(keys: "⌘G  ⇧⌘G", action: localized("Next match, previous match")),
                Entry(keys: "⇧⌘F", action: localized("Find in all tabs")),
                Entry(keys: "⌘E", action: localized("Go to the mistake in the text"))
            ]),
            ShortcutGroup(title: localized("Views"), entries: [
                Entry(keys: "⌥⌘1–⌥⌘5", action: localized("Tree, Table, Formatted, Raw, Diff")),
                Entry(keys: "⌘L", action: localized("Follow a log, go to a line in Raw and Formatted")),
                Entry(keys: "⌘+  ⌘-  ⌘0", action: localized("Bigger text, smaller text, usual size"))
            ]),
            ShortcutGroup(title: localized("Tree"), entries: [
                Entry(keys: "←  →", action: localized("Collapse, expand")),
                Entry(keys: "⌥←  ⌥→", action: localized("Collapse, expand with everything inside")),
                Entry(keys: "⌃⌘←  ⌃⌘→", action: localized("Go back or forward in the tree")),
                Entry(keys: "⌃⌘1–⌃⌘5", action: localized("Expand the tree to a level")),
                Entry(keys: "⌥↑  ⌥↓", action: localized("Move the selected item"))
            ]),
            ShortcutGroup(title: localized("Logs"), entries: [
                Entry(keys: "⌥⌘↓  ⌥⌘↑", action: localized("Next error, previous error")),
                Entry(keys: "⌥⌘L", action: localized("Go to a line or a time of the log")),
                Entry(keys: "⇧⌘L", action: localized("Show the selected line in the full log")),
                Entry(keys: "⇧⌘K", action: localized("Color the keyword and show all lines")),
                Entry(keys: "⌘D", action: localized("Mark the selected line")),
                Entry(keys: "⌘]  ⌘[", action: localized("Next mark, previous mark")),
                Entry(keys: "⇧⌘C", action: localized("Copy a summary of the lines shown")),
                Entry(keys: "⇧⌘S", action: localized("Save the lines or rows shown"))
            ])
        ]
    }
}

struct ShortcutHelpView: View {
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Keyboard Shortcuts")
                    .font(.title2.bold())
                Spacer()
                Button("Done", action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(ShortcutGroup.all) { group in
                        Text(group.title)
                            .font(.headline)
                            .padding(.top, 8)
                            .gridCellColumns(2)
                        ForEach(group.entries) { entry in
                            GridRow {
                                Text(entry.keys)
                                    .monospaced()
                                    .foregroundStyle(.secondary)
                                Text(entry.action)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(width: 520, height: 480)
    }
}

struct ShortcutHelpSheet: ViewModifier {
    let tabs: DocumentTabs

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { tabs.isShowingShortcuts },
            set: { tabs.isShowingShortcuts = $0 }
        )) {
            ShortcutHelpView { tabs.isShowingShortcuts = false }
        }
    }
}

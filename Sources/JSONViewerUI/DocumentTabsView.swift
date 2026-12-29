import AppKit
import SwiftUI

public struct DocumentTabsView: View {
    private let tabs: DocumentTabs
    private let savedFilters: SavedFilters?
    private let textSize: TextSize

    public init(tabs: DocumentTabs, savedFilters: SavedFilters? = nil, textSize: TextSize? = nil) {
        self.textSize = textSize ?? .shared
        self.tabs = tabs
        self.savedFilters = savedFilters
    }

    public var body: some View {
        HStack(spacing: 0) {
            if tabs.folder.url != nil {
                FolderSidebar(folder: tabs.folder, tabs: tabs)
                Divider()
            }
            VStack(spacing: 0) {
                if tabs.tabs.count > 1 {
                    DocumentTabBar(tabs: tabs)
                    Divider()
                }
                ContentView(model: tabs.selected, savedFilters: savedFilters, tabs: tabs)
                    .id(ObjectIdentifier(tabs.selected))
            }
            .frame(minWidth: tabs.folder.url == nil ? nil : SmallestWindowSize.documentWidth)
        }
        .environment(\.textSize, textSize.points)
        .background {
            Button("Bigger Text") { textSize.increase() }
                .keyboardShortcut("=", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .focusedSceneValue(tabs)
        .background(WindowCloseGuard(tabs: tabs))
        .modifier(UnsavedTabAlert(tabs: tabs))
        .modifier(AddressAlert(tabs: tabs))
        .modifier(CommandAlert(tabs: tabs))
        .onAppear { OpenTextService.shared.open(in: tabs) }
        .modifier(TabSearchSheet(tabs: tabs))
        .modifier(QuickOpenSheet(tabs: tabs))
        .modifier(ShortcutHelpSheet(tabs: tabs))
        .modifier(UnseenErrorWatch(tabs: tabs))
    }
}

struct DocumentTabBar: View {
    let tabs: DocumentTabs

    var body: some View {
        HStack(spacing: 4) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(tabs.tabs.enumerated()), id: \.element.id) { index, model in
                            DocumentTabItem(tabs: tabs, model: model, number: index + 1)
                        }
                    }
                }
                .onChange(of: tabs.selected.id, initial: true) { _, id in reader.scrollTo(id) }
            }
            Button("New Tab", systemImage: "plus") { tabs.add() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("New Tab")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }
}

struct DocumentTabItem: View {
    private static let numberedTabs = 9

    let tabs: DocumentTabs
    let model: DocumentModel
    let number: Int

    var body: some View {
        let title = tabs.title(of: model)
        let isSelected = tabs.selected === model
        HStack(spacing: 4) {
            Button { tabs.select(model) } label: {
                Text(model.isEdited ? "● \(title)" : title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(minWidth: 60, maxWidth: 180, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .keyboardShortcut(numberShortcut)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .help(model.fileURL?.path ?? title)
            UnseenErrorBadge(count: model.unseenErrors)
            Button("Close \(title)", systemImage: "xmark") { tabs.requestClose(model) }
                .labelStyle(.iconOnly)
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .help("Close Tab")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            isSelected ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.1),
            in: RoundedRectangle(cornerRadius: 6)
        )
        .contextMenu { TabMenuItems(tabs: tabs, model: model) }
    }

    private var numberShortcut: KeyboardShortcut? {
        guard number <= Self.numberedTabs, let digit = "\(number)".first else { return nil }
        return KeyboardShortcut(KeyEquivalent(digit))
    }
}

public struct TabCommands: Commands {
    @FocusedValue(DocumentTabs.self) private var tabs: DocumentTabs?

    public init() {}

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open Address…") { tabs?.isAskingForAddress = true }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(tabs == nil)
            Button("Open Folder…") {
                if let tabs { FolderBrowser.choose(for: tabs) }
            }
            .keyboardShortcut("o", modifiers: [.command, .option])
            .disabled(tabs == nil)
            Button("Open Quickly…") { tabs?.quickOpen.isShown = true }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(tabs == nil)
            Button("Run Command…") { tabs?.isAskingForCommand = true }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(tabs == nil)
            Button("Reload") {
                guard let tabs else { return }
                Task { await tabs.selected.reload() }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(tabs?.selected.canReload != true)
            Divider()
            Button("New Tab") { tabs?.add() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(tabs == nil)
            Button("New Tab From Clipboard") { tabs?.openText(Clipboard.text()) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(tabs == nil)
            Button("Reopen Closed Tab") {
                guard let tabs else { return }
                Task { await tabs.reopenLastClosed() }
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(tabs?.canReopen != true)
        }
        CommandGroup(after: .textEditing) {
            Button("Find in All Tabs…") { tabs?.search.isShown = true }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(tabs == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save") {
                if let tabs { DocumentSaving.save(tabs.selected, in: tabs) }
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(tabs?.selected.canSave != true)
            Button("Save As…") {
                if let tabs { DocumentSaving.saveAs(tabs.selected, in: tabs) }
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(tabs?.selected.text.isEmpty != false)
            Divider()
            Button("Close Tab", action: closeTab)
                .keyboardShortcut("w", modifiers: .command)
            Button("Close Window", action: closeWindow)
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }
        CommandGroup(before: .windowList) {
            Button("Show Previous Tab") { tabs?.selectPrevious() }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
                .disabled(tabs == nil)
            Button("Show Next Tab") { tabs?.selectNext() }
                .keyboardShortcut(.tab, modifiers: .control)
                .disabled(tabs == nil)
            Divider()
        }
    }

    private func closeTab() {
        if let tabs, tabs.tabs.count > 1 {
            tabs.requestClose(tabs.selected)
        } else {
            closeWindow()
        }
    }

    private func closeWindow() {
        guard let window = NSApp.keyWindow else { return }
        if let tabs, !(window is NSPanel) {
            UnsavedChanges.close(window, showing: tabs)
        } else {
            window.performClose(nil)
        }
    }
}

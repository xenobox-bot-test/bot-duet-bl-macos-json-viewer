import Foundation
import JSONViewerCore
import SwiftUI

struct TreeActions {
    let showInRaw: (TreePath) -> Void
    let edit: (TreePath, ValueDraft.Part) -> Void
    let duplicate: (TreePath) -> Void
    let remove: (TreePath) -> Void
    let move: (TreePath, MoveDirection) -> Void
}

enum MoveDirection: Int {
    case up = -1
    case down = 1
}

struct ValueDraft: Equatable {
    enum Part {
        case key
        case value
        case newItem
    }

    let path: TreePath
    let place: String
    var source: String
    var part = Part.value
    var newKey: String?
}

private struct SourceEdit: Sendable {
    let range: Range<Int>
    let source: String
}

extension DocumentModel {
    func draft(at path: TreePath, part: ValueDraft.Part = .value) async -> ValueDraft? {
        guard canShowInRaw, let place = tree?.pathText(at: path) else { return nil }
        switch part {
        case .key:
            return tree?.keyText(at: path).map { ValueDraft(path: path, place: place, source: $0, part: .key) }
        case .newItem:
            guard let container = jsonValue?.value(at: path), container.isContainer else { return nil }
            var draft = ValueDraft(path: path, place: place, source: "", part: .newItem)
            if case .object = container { draft.newKey = "" }
            return draft
        case .value:
            break
        }
        let text = text
        return await Task.detached {
            JSONSource.utf8Range(of: path, in: text).map { range in
                ValueDraft(path: path, place: place, source: JSONSource.text(in: range, of: text))
            }
        }.value
    }

    func apply(_ draft: ValueDraft, undoManager: UndoManager?) async {
        let path = draft.path
        switch draft.part {
        case .key:
            guard draft.source != tree?.keyText(at: path) else { return }
            guard !hasKey(draft.source, inObjectAt: Array(path.dropLast())) else {
                fileError = localized("\(draft.place): the object already has the key \"\(draft.source)\"")
                return
            }
            let source = JSONFormatter.quoted(draft.source)
            await change(localized("Rename Key"), undoManager: undoManager) { text in
                JSONSource.item(at: path, in: text)?.key.map { SourceEdit(range: $0, source: source) }
            }
        case .value:
            guard let source = JSONSource.value(from: draft.source) else {
                fileError = localized("\(draft.place): \(draft.source) is not a JSON value")
                return
            }
            await change(localized("Edit Value"), undoManager: undoManager) { text in
                JSONSource.utf8Range(of: path, in: text).map { SourceEdit(range: $0, source: source) }
            }
        case .newItem:
            await addItem(draft, undoManager: undoManager)
        }
    }

    private func addItem(_ draft: ValueDraft, undoManager: UndoManager?) async {
        let (path, key) = (draft.path, draft.newKey)
        guard let source = JSONSource.value(from: draft.source) else {
            fileError = localized("\(draft.place): \(draft.source) is not a JSON value")
            return
        }
        guard key?.isEmpty != true else {
            fileError = localized("\(draft.place): the new item needs a key")
            return
        }
        if let key, hasKey(key, inObjectAt: path) {
            fileError = localized("\(draft.place): the object already has the key \"\(key)\"")
            return
        }
        guard let count = jsonValue?.value(at: path)?.childCount else { return }
        tree?.expand(path)
        await change(localized("Add Item"), undoManager: undoManager) { text in
            JSONSource.insertion(of: source, key: key, afterItems: count, at: path, in: text).map {
                SourceEdit(range: $0.range, source: $0.source)
            }
        }
    }

    func removeItem(at path: TreePath, undoManager: UndoManager?) async {
        await change(localized("Delete Item"), undoManager: undoManager) { text in
            JSONSource.item(at: path, in: text).map { SourceEdit(range: $0.removal, source: "") }
        }
    }

    func duplicateItem(at path: TreePath, undoManager: UndoManager?) async {
        await change(localized("Duplicate Item"), undoManager: undoManager) { text in
            JSONSource.item(at: path, in: text).map { item in
                let copy = "," + JSONSource.spacing(in: item.separator, of: text) + JSONSource.text(in: item.whole, of: text)
                return SourceEdit(range: item.value.upperBound..<item.value.upperBound, source: copy)
            }
        }
    }

    func moveItem(at path: TreePath, _ direction: MoveDirection, undoManager: UndoManager?) async {
        guard let neighbor = neighbor(of: path, direction) else { return }
        if case .array = jsonValue?.value(at: Array(path.dropLast())) { tree?.selection = neighbor }
        let (first, second) = direction == .up ? (neighbor, path) : (path, neighbor)
        await change(localized("Move Item"), undoManager: undoManager) { text in
            JSONSource.exchange(first, withNext: second, in: text).map {
                SourceEdit(range: $0.range, source: $0.source)
            }
        }
    }

    private func neighbor(of path: TreePath, _ direction: MoveDirection) -> TreePath? {
        guard let position = path.last, let count = jsonValue?.value(at: Array(path.dropLast()))?.childCount else {
            return nil
        }
        let moved = position + direction.rawValue
        return (0..<count).contains(moved) ? Array(path.dropLast()) + [moved] : nil
    }

    func use(_ change: JSONChange, undoManager: UndoManager?) async {
        await waitForParse()
        guard let document = jsonValue else { return }
        let place = change.leftPlace
        let name = localized("Use This Change")
        guard let value = change.right else {
            guard let path = place.path(in: document), document.value(at: path) == change.left else { return }
            await self.change(name, undoManager: undoManager) { text in
                JSONSource.item(at: path, in: text).map { SourceEdit(range: $0.removal, source: "") }
            }
            return
        }
        if change.left != nil {
            guard let path = place.path(in: document), document.value(at: path) == change.left else { return }
            await self.change(name, undoManager: undoManager) { text in
                JSONSource.utf8Range(of: path, in: text).map { range in
                    SourceEdit(range: range, source: JSONSource.source(for: value, at: range.lowerBound, in: text))
                }
            }
            return
        }
        let parent = JSONLocation(components: Array(place.components.dropLast()))
        guard let path = parent.path(in: document), let container = document.value(at: path) else { return }
        await self.change(name, undoManager: undoManager) { text in
            Self.insertion(of: value, at: place.components.last, into: container, at: path, in: text)
        }
    }

    private nonisolated static func insertion(
        of value: JSONValue,
        at component: PathComponent?,
        into container: JSONValue,
        at path: TreePath,
        in text: String
    ) -> SourceEdit? {
        let count = container.childCount
        let index: Int
        var key: String?
        switch (component, container) {
        case (.key(let name)?, .object(let members)) where !members.contains(where: { $0.key == name }):
            index = count
            key = name
        case (.index(let position)?, .array):
            index = min(position, count)
        default:
            return nil
        }
        let nearby = count == 0
            ? JSONSource.utf8Range(of: path, in: text)
            : JSONSource.item(at: path + [min(index, count - 1)], in: text)?.whole
        guard let nearby else { return nil }
        let source = JSONSource.source(for: value, at: nearby.lowerBound, in: text)
        let insertion = index < count
            ? JSONSource.insertion(of: source, beforeItem: index, ofListAt: path, in: text)
            : JSONSource.insertion(of: source, key: key, afterItems: count, at: path, in: text)
        return insertion.map { SourceEdit(range: $0.range, source: $0.source) }
    }

    func applyFormat(undoManager: UndoManager?) async {
        let formatter = formatter
        guard formatter.style != .yaml else { return }
        await change(localized("Format Text"), undoManager: undoManager) { text in
            guard let value = try? JSONParser().parse(text) else { return nil }
            let ending = text.utf8.last == Self.lineFeed ? "\n" : ""
            return SourceEdit(range: 0..<text.utf8.count, source: formatter.string(from: value) + ending)
        }
    }

    private nonisolated static var lineFeed: UInt8 {
        10
    }

    private func hasKey(_ key: String, inObjectAt path: TreePath) -> Bool {
        guard case .object(let members)? = jsonValue?.value(at: path) else { return false }
        return members.contains { $0.key == key }
    }

    private func change(
        _ name: String,
        undoManager: UndoManager?,
        by makeEdit: @escaping @Sendable (String) -> SourceEdit?
    ) async {
        guard canShowInRaw else { return }
        let (text, contentID) = (text, rawText.contentID)
        let edit = await Task.detached { makeEdit(text) }.value
        guard let edit, rawText.contentID == contentID else { return }
        replaceText(in: edit.range, with: edit.source, name: name, undoManager: undoManager)
    }

    private func replaceText(in range: Range<Int>, with source: String, name: String, undoManager: UndoManager?) {
        var edited = text
        let start = edited.utf8.index(edited.startIndex, offsetBy: range.lowerBound)
        let end = edited.utf8.index(start, offsetBy: range.count)
        let replaced = String(edited[start..<end])
        guard replaced != source else { return }
        edited.replaceSubrange(start..<end, with: source)
        text = edited
        let contentID = rawText.contentID
        let editedRange = range.lowerBound..<(range.lowerBound + source.utf8.count)
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                guard model.rawText.contentID == contentID else { return }
                model.replaceText(in: editedRange, with: replaced, name: name, undoManager: undoManager)
            }
        }
        undoManager?.setActionName(name)
    }
}

struct ValueEditAlert: ViewModifier {
    let model: DocumentModel
    @Binding var draft: ValueDraft?
    @Environment(\.undoManager) private var undoManager
    @State private var source = ""
    @State private var newKey = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: draft) { _, draft in
                guard let draft else { return }
                source = draft.source
                newKey = draft.newKey ?? ""
            }
            .alert(
                title,
                isPresented: Binding(get: { draft != nil }, set: { if !$0 { draft = nil } }),
                presenting: draft
            ) { draft in
                if draft.newKey != nil {
                    TextField("Key", text: $newKey)
                }
                TextField(fieldName(of: draft), text: $source)
                Button(buttonName(of: draft)) { change(draft) }
                    .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            } message: { draft in
                Text(message(for: draft))
            }
    }

    private var title: String {
        switch draft?.part {
        case .key:
            return localized("Rename Key")
        case .newItem:
            return localized("Add Item")
        case .value, nil:
            return localized("Edit Value")
        }
    }

    private func buttonName(of draft: ValueDraft) -> String {
        draft.part == .newItem ? localized("Add") : localized("Change")
    }

    private func fieldName(of draft: ValueDraft) -> String {
        draft.part == .key ? localized("Key") : localized("JSON value")
    }

    private func message(for draft: ValueDraft) -> String {
        draft.part == .key ? draft.place : localized("\(draft.place)\nWords without quotes are kept as text.")
    }

    private func change(_ draft: ValueDraft) {
        var edited = draft
        edited.source = source
        if draft.newKey != nil { edited.newKey = newKey }
        Task { await model.apply(edited, undoManager: undoManager) }
    }
}

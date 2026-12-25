import Foundation
import JSONViewerCore
import SwiftUI

struct TreeActions {
    let showInRaw: (TreePath) -> Void
    let edit: (TreePath, ValueDraft.Part) -> Void
    let duplicate: (TreePath) -> Void
    let remove: (TreePath) -> Void
}

struct ValueDraft: Equatable {
    enum Part {
        case key
        case value
    }

    let path: TreePath
    let place: String
    var source: String
    var part = Part.value
}

private struct SourceEdit: Sendable {
    let range: Range<Int>
    let source: String
}

extension DocumentModel {
    func draft(at path: TreePath, part: ValueDraft.Part = .value) async -> ValueDraft? {
        guard canShowInRaw, let place = tree?.pathText(at: path) else { return nil }
        if part == .key {
            return tree?.keyText(at: path).map { ValueDraft(path: path, place: place, source: $0, part: .key) }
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
            guard !hasKey(draft.source, besideItemAt: path) else {
                fileError = "\(draft.place): the object already has the key \"\(draft.source)\""
                return
            }
            let source = JSONFormatter.quoted(draft.source)
            await change("Rename Key", undoManager: undoManager) { text in
                JSONSource.item(at: path, in: text)?.key.map { SourceEdit(range: $0, source: source) }
            }
        case .value:
            guard let source = JSONSource.value(from: draft.source) else {
                fileError = "\(draft.place): \(draft.source) is not a JSON value"
                return
            }
            await change("Edit Value", undoManager: undoManager) { text in
                JSONSource.utf8Range(of: path, in: text).map { SourceEdit(range: $0, source: source) }
            }
        }
    }

    func removeItem(at path: TreePath, undoManager: UndoManager?) async {
        await change("Delete Item", undoManager: undoManager) { text in
            JSONSource.item(at: path, in: text).map { SourceEdit(range: $0.removal, source: "") }
        }
    }

    func duplicateItem(at path: TreePath, undoManager: UndoManager?) async {
        await change("Duplicate Item", undoManager: undoManager) { text in
            JSONSource.item(at: path, in: text).map { item in
                let copy = "," + JSONSource.text(in: item.separator, of: text) + JSONSource.text(in: item.whole, of: text)
                return SourceEdit(range: item.value.upperBound..<item.value.upperBound, source: copy)
            }
        }
    }

    func applyFormat(undoManager: UndoManager?) async {
        let formatter = formatter
        await change("Format Text", undoManager: undoManager) { text in
            guard let value = try? JSONParser().parse(text) else { return nil }
            let ending = text.utf8.last == Self.lineFeed ? "\n" : ""
            return SourceEdit(range: 0..<text.utf8.count, source: formatter.string(from: value) + ending)
        }
    }

    private nonisolated static var lineFeed: UInt8 {
        10
    }

    private func hasKey(_ key: String, besideItemAt path: TreePath) -> Bool {
        guard case .object(let members)? = jsonValue?.value(at: Array(path.dropLast())) else { return false }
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

    func body(content: Content) -> some View {
        content
            .onChange(of: draft) { _, draft in
                if let draft { source = draft.source }
            }
            .alert(
                title,
                isPresented: Binding(get: { draft != nil }, set: { if !$0 { draft = nil } }),
                presenting: draft
            ) { draft in
                TextField(fieldName(of: draft), text: $source)
                Button("Change") { change(draft) }
                    .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            } message: { draft in
                Text(message(for: draft))
            }
    }

    private var title: String {
        draft?.part == .key ? "Rename Key" : "Edit Value"
    }

    private func fieldName(of draft: ValueDraft) -> String {
        draft.part == .key ? "Key" : "JSON value"
    }

    private func message(for draft: ValueDraft) -> String {
        draft.part == .key ? draft.place : "\(draft.place)\nWords without quotes are kept as text."
    }

    private func change(_ draft: ValueDraft) {
        var edited = draft
        edited.source = source
        Task { await model.apply(edited, undoManager: undoManager) }
    }
}

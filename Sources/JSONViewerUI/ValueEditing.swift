import Foundation
import JSONViewerCore
import SwiftUI

struct TreeActions {
    let showInRaw: (TreePath) -> Void
    let edit: (TreePath) -> Void
}

struct ValueDraft: Equatable {
    let path: TreePath
    let place: String
    var source: String
}

extension DocumentModel {
    func draft(at path: TreePath) async -> ValueDraft? {
        guard canShowInRaw, let place = tree?.pathText(at: path) else { return nil }
        let text = text
        return await Task.detached {
            JSONSource.utf8Range(of: path, in: text).map { range in
                ValueDraft(path: path, place: place, source: String(decoding: Array(text.utf8.dropFirst(range.lowerBound).prefix(range.count)), as: UTF8.self))
            }
        }.value
    }

    func apply(_ draft: ValueDraft, undoManager: UndoManager?) async {
        guard let source = JSONSource.value(from: draft.source) else {
            fileError = "\(draft.place): \(draft.source) is not a JSON value"
            return
        }
        let (text, contentID) = (text, rawText.contentID)
        let range = await Task.detached { JSONSource.utf8Range(of: draft.path, in: text) }.value
        guard let range, rawText.contentID == contentID else { return }
        replaceText(in: range, with: source, undoManager: undoManager)
    }

    private func replaceText(in range: Range<Int>, with source: String, undoManager: UndoManager?) {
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
                model.replaceText(in: editedRange, with: replaced, undoManager: undoManager)
            }
        }
        undoManager?.setActionName("Edit Value")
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
                "Edit Value",
                isPresented: Binding(get: { draft != nil }, set: { if !$0 { draft = nil } }),
                presenting: draft
            ) { draft in
                TextField("JSON value", text: $source)
                Button("Change") { change(draft) }
                    .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            } message: { draft in
                Text("\(draft.place)\nWords without quotes are kept as text.")
            }
    }

    private func change(_ draft: ValueDraft) {
        var edited = draft
        edited.source = source
        Task { await model.apply(edited, undoManager: undoManager) }
    }
}

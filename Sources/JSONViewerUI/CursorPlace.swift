import JSONViewerCore
import Observation
import SwiftUI

@MainActor
@Observable
final class CursorPlace {
    static let longestText = 32 * 1_048_576

    private(set) var location: JSONLocation?
    @ObservationIgnored private var offset: Int?
    @ObservationIgnored private var task: Task<Void, Never>?

    func move(to offset: Int, in text: String, of tree: TreeModel?) {
        self.offset = offset
        find(in: text, of: tree)
    }

    func forget() {
        offset = nil
        clear()
    }

    func find(in text: String, of tree: TreeModel?) {
        guard let offset, let tree, text.utf8.count <= CursorPlace.longestText else { return clear() }
        task?.cancel()
        task = Task { [weak self, weak tree] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let path = await Task.detached { JSONSource.path(atUTF16Offset: offset, in: text) }.value
            guard !Task.isCancelled else { return }
            self?.location = path.flatMap { tree?.outline.location(of: $0) }
        }
    }

    func waitForLocation() async {
        await task?.value
    }

    private func clear() {
        task?.cancel()
        if location != nil { location = nil }
    }
}

struct CursorPlaceButton: View {
    let location: JSONLocation
    let onShow: (JSONLocation) -> Void

    var body: some View {
        Button { onShow(location) } label: {
            Text(location.description)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .buttonStyle(.plain)
        .help("The place of the cursor. Click to see it in the tree.")
    }
}

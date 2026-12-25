import SwiftUI

struct OutdatedBanner: View {
    let model: DocumentModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(.secondary)
            Text(model.isEdited
                ? "\(model.title) changed on disk. Saving asks before replacing those changes."
                : "\(model.title) changed on disk")
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if model.canFollow {
                Button("Follow") { model.startFollowing() }
                    .help("Add the new lines and keep showing more as they are written")
            }
            if model.canReload {
                Button("Reload") { Task { await model.reload() } }
            }
            Button("Dismiss", systemImage: "xmark") { model.dismissOutdated() }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .help("Keep showing what was read before")
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.yellow.opacity(0.18))
    }
}

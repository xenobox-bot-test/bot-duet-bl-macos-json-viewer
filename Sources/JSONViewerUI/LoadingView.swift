import SwiftUI

struct LoadingView: View {
    static let delay = Duration.milliseconds(200)

    let loading: FileLoading
    let onCancel: () -> Void
    @State private var isVisible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Opening \(loading.name)")
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 10) {
                ProgressView(value: loading.fraction)
                Text(loading.fraction, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .shadow(radius: 8)
        .opacity(isVisible ? 1 : 0)
        .task {
            try? await Task.sleep(for: Self.delay)
            isVisible = true
        }
    }
}

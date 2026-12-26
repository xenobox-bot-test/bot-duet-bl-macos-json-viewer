import AppKit
import SwiftUI

@MainActor
enum DockBadge {
    private static var counts: [ObjectIdentifier: Int] = [:]

    static var label: String? {
        let total = counts.values.reduce(0, +)
        return total > 0 ? "\(total)" : nil
    }

    static func show(_ count: Int, for tabs: DocumentTabs) {
        counts[ObjectIdentifier(tabs)] = count > 0 ? count : nil
        NSApplication.shared.dockTile.badgeLabel = label
    }
}

struct UnseenErrorWatch: ViewModifier {
    let tabs: DocumentTabs

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                tabs.selected.markErrorsSeen()
            }
            .onChange(of: tabs.unseenErrors, initial: true) { _, count in DockBadge.show(count, for: tabs) }
            .onDisappear { DockBadge.show(0, for: tabs) }
    }
}

struct UnseenErrorBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(count, format: .number)
                .font(.caption2.bold())
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.red, in: Capsule())
                .accessibilityLabel("\(count) new errors")
                .help("New errors since you last looked")
        }
    }
}

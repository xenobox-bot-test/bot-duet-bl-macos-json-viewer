import AppKit
import SwiftUI

public struct SmallestWindowSize: ViewModifier {
    static let documentWidth: CGFloat = 640
    private static let height: CGFloat = 420
    private static let dividerWidth: CGFloat = 1

    private let tabs: DocumentTabs

    public init(tabs: DocumentTabs) {
        self.tabs = tabs
    }

    public func body(content: Content) -> some View {
        let width = tabs.folder.url == nil
            ? Self.documentWidth : Self.documentWidth + FolderSidebar.width + Self.dividerWidth
        content
            .frame(minWidth: width, minHeight: Self.height)
            .background(WindowWidener(width: width))
    }
}

private struct WindowWidener: NSViewRepresentable {
    let width: CGFloat

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        let width = width
        Task { [weak view] in
            guard let window = view?.window, let content = window.contentView else { return }
            WindowWidener.widen(window, by: width - content.frame.width)
        }
    }

    private static func widen(_ window: NSWindow, by amount: CGFloat) {
        guard amount > 0, !window.styleMask.contains(.fullScreen) else { return }
        var frame = window.frame
        frame.size.width += amount
        if let screen = window.screen?.visibleFrame, frame.maxX > screen.maxX {
            frame.origin.x = max(screen.minX, screen.maxX - frame.width)
        }
        window.setFrame(frame, display: true)
    }
}

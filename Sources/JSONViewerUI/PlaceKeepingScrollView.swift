import AppKit

struct ScrollPlace {
    let origin: NSPoint
    let revision: Int
    let selection: AnyHashable?

    func isValid(revision: Int, selection: AnyHashable?) -> Bool {
        self.revision == revision && self.selection == selection
    }
}

final class PlaceKeepingScrollView: NSScrollView {
    private var origin: NSPoint?

    func restore(_ place: ScrollPlace) {
        origin = place.origin
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let origin, contentView.bounds.height > 0 else { return }
        self.origin = nil
        (documentView as? NSTableView)?.tile()
        let area = NSRect(origin: origin, size: contentView.bounds.size)
        contentView.scroll(to: contentView.constrainBoundsRect(area).origin)
        reflectScrolledClipView(contentView)
    }
}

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
    private var centeredRow: Int?

    func restore(_ place: ScrollPlace) {
        origin = place.origin
        needsLayout = true
    }

    func center(row: Int) {
        centeredRow = row
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = contentView.bounds.height
        guard height > 0, origin != nil || centeredRow != nil else { return }
        let tableView = documentView as? NSTableView
        tableView?.tile()
        if let centeredRow, let tableView {
            origin = NSPoint(x: 0, y: tableView.rect(ofRow: centeredRow).midY - height / 2)
        }
        centeredRow = nil
        guard let origin else { return }
        self.origin = nil
        let area = NSRect(origin: origin, size: contentView.bounds.size)
        contentView.scroll(to: contentView.constrainBoundsRect(area).origin)
        reflectScrolledClipView(contentView)
    }
}

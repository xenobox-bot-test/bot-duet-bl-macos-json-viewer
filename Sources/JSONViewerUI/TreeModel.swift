import JSONViewerCore
import Observation

@MainActor
@Observable
public final class TreeModel {
    public var selection: TreePath?
    public private(set) var outline: TreeOutline

    public init(outline: TreeOutline) {
        self.outline = outline
    }

    public var selectedLocation: JSONLocation? {
        selection.flatMap { outline.location(of: $0) }
    }

    public func toggle(_ path: TreePath) {
        outline.toggle(path)
    }

    public func setSelectionExpanded(_ expanded: Bool) {
        guard let selection else { return }
        outline.setExpanded(expanded, at: selection)
    }

    public func expandAll() {
        outline.expandAll()
    }

    public func collapseAll() {
        outline.collapseAll()
    }
}

import JSONViewerCore

struct TreeHistory {
    private static let limit = 100

    private var earlier: [JSONLocation] = []
    private var later: [JSONLocation] = []

    var canGoBack: Bool {
        !earlier.isEmpty
    }

    var canGoForward: Bool {
        !later.isEmpty
    }

    mutating func leave(_ place: JSONLocation?) {
        later.removeAll()
        guard let place, place != earlier.last else { return }
        earlier.append(place)
        if earlier.count > TreeHistory.limit { earlier.removeFirst() }
    }

    mutating func goBack(from place: JSONLocation?, in root: JSONValue) -> TreePath? {
        while let previous = earlier.popLast() {
            guard let path = previous.path(in: root) else { continue }
            if let place { later.append(place) }
            return path
        }
        return nil
    }

    mutating func goForward(from place: JSONLocation?, in root: JSONValue) -> TreePath? {
        while let next = later.popLast() {
            guard let path = next.path(in: root) else { continue }
            if let place { earlier.append(place) }
            return path
        }
        return nil
    }
}

extension TreeModel {
    func reference(at path: TreePath) -> TreePath? {
        JSONReference.path(from: outline.value(at: path), in: outline.root)
    }

    func goToReference(at path: TreePath) {
        guard let target = reference(at: path) else { return }
        selection = path
        show(target)
    }

    func goBack() {
        let place = selectedLocation
        guard let path = history.goBack(from: place, in: outline.root) else { return }
        move(to: path)
    }

    func goForward() {
        let place = selectedLocation
        guard let path = history.goForward(from: place, in: outline.root) else { return }
        move(to: path)
    }
}

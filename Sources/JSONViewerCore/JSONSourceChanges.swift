extension JSONSource {
    public static func canUse(_ changes: [JSONChange], in text: String) -> Bool {
        changes.count <= 1 || changes.count <= 1_000_000_000 / max(text.utf8.count, 1)
    }

    public static func edit(
        using changes: [JSONChange],
        from document: JSONValue,
        in text: String
    ) -> (range: Range<Int>, source: String)? {
        let steps = changes.compactMap { ChangeStep($0, in: document) }.sorted()
        guard !steps.isEmpty, steps.count == changes.count else { return nil }
        var added: [TreePath: Int] = [:]
        var edited = text
        for step in steps {
            guard let edit = step.edit(in: edited, added: added[step.container, default: 0]) else { return nil }
            guard steps.count > 1 else { return edit }
            let start = edited.utf8.index(edited.startIndex, offsetBy: edit.range.lowerBound)
            let end = edited.utf8.index(start, offsetBy: edit.range.count)
            edited.replaceSubrange(start..<end, with: edit.source)
            added[step.container, default: 0] += step.addedCount
        }
        return (0..<text.utf8.count, edited)
    }
}

private struct ChangeStep: Comparable {
    private enum Action: Equatable {
        case replace(JSONValue)
        case remove
        case insert(JSONValue, key: String?, count: Int)
    }

    private let id: Int
    private let path: TreePath
    private let action: Action

    init?(_ change: JSONChange, in document: JSONValue) {
        id = change.id
        let place = change.leftPlace
        if let left = change.left {
            guard let path = place.path(in: document), document.value(at: path) == left else { return nil }
            self.path = path
            action = change.right.map(Action.replace) ?? .remove
            return
        }
        let parent = JSONLocation(components: Array(place.components.dropLast()))
        guard let value = change.right, let path = parent.path(in: document),
              let container = document.value(at: path) else { return nil }
        let count = container.childCount
        switch (place.components.last, container) {
        case (.key(let key)?, .object(let members)) where !members.contains(where: { $0.key == key }):
            self.path = path + [Int.max]
            action = .insert(value, key: key, count: count)
        case (.index(let position)?, .array):
            self.path = path + [min(position, count)]
            action = .insert(value, key: nil, count: count)
        default:
            return nil
        }
    }

    var container: TreePath {
        Array(path.dropLast())
    }

    var addedCount: Int {
        switch action {
        case .replace:
            return 0
        case .remove:
            return -1
        case .insert:
            return 1
        }
    }

    static func < (first: ChangeStep, second: ChangeStep) -> Bool {
        guard first.path == second.path else { return second.path.lexicographicallyPrecedes(first.path) }
        switch (first.action, second.action) {
        case (.insert(_, let key, _), .insert):
            return key == nil ? first.id > second.id : first.id < second.id
        case (.insert, _):
            return false
        case (_, .insert):
            return true
        default:
            return first.id < second.id
        }
    }

    func edit(in text: String, added: Int) -> (range: Range<Int>, source: String)? {
        switch action {
        case .replace(let value):
            return JSONSource.utf8Range(of: path, in: text).map { range in
                (range, JSONSource.source(for: value, at: range.lowerBound, in: text))
            }
        case .remove:
            return JSONSource.item(at: path, in: text).map { ($0.removal, "") }
        case .insert(let value, let key, let count):
            return insertion(of: value, key: key, into: count + added, in: text)
        }
    }

    private func insertion(
        of value: JSONValue,
        key: String?,
        into count: Int,
        in text: String
    ) -> (range: Range<Int>, source: String)? {
        let index = min(path.last ?? 0, count)
        let nearby = count == 0
            ? JSONSource.utf8Range(of: container, in: text)
            : JSONSource.item(at: container + [min(index, count - 1)], in: text)?.whole
        guard let nearby else { return nil }
        let source = JSONSource.source(for: value, at: nearby.lowerBound, in: text)
        return index < count
            ? JSONSource.insertion(of: source, beforeItem: index, ofListAt: container, in: text)
            : JSONSource.insertion(of: source, key: key, afterItems: count, at: container, in: text)
    }
}

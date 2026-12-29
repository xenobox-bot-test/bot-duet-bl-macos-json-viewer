public typealias TreePath = [Int]

public struct TreeRow: Identifiable, Hashable, Sendable {
    public enum Label: Hashable, Sendable {
        case root
        case key(String)
        case index(Int)
    }

    public enum Kind: Hashable, Sendable {
        case null
        case bool
        case number
        case string
        case array(count: Int)
        case object(count: Int)
    }

    public let id: TreePath
    public let label: Label
    public let kind: Kind
    public let text: String
    public let isExpanded: Bool

    public var depth: Int {
        id.count
    }

    public var isContainer: Bool {
        switch kind {
        case .array, .object:
            return true
        case .null, .bool, .number, .string:
            return false
        }
    }

    public var isExpandable: Bool {
        switch kind {
        case .array(let count), .object(let count):
            return count > 0
        case .null, .bool, .number, .string:
            return false
        }
    }
}

public struct TreeOutline: Sendable {
    public static let defaultRowLimit = 200_000
    static let keptRowLimit = 20_000

    public let root: JSONValue
    public private(set) var rows: [TreeRow] = []
    private var expandedPaths: Set<TreePath> = []
    private var filter: TreeFilter?
    private var unfiltered: (rows: [TreeRow], expandedPaths: Set<TreePath>)?

    public init(root: JSONValue, expandedDepth: Int = 1) {
        self.root = root
        markExpanded(root, at: [], depth: expandedDepth)
        rebuildRows()
    }

    public func isExpanded(_ path: TreePath) -> Bool {
        expandedPaths.contains(path)
    }

    public func rowIndex(of path: TreePath) -> Int? {
        var lower = 0
        var upper = rows.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if rows[middle].id.lexicographicallyPrecedes(path) {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower < rows.count && rows[lower].id == path ? lower : nil
    }

    public mutating func toggle(_ path: TreePath) {
        setExpanded(!isExpanded(path), at: path)
    }

    public mutating func setExpanded(_ expanded: Bool, at path: TreePath) {
        guard expanded != isExpanded(path),
              let index = rowIndex(of: path),
              rows[index].isExpandable,
              let value = value(at: path) else { return }
        if expanded {
            expandedPaths.insert(path)
        } else {
            expandedPaths.remove(path)
        }
        var end = index + 1
        while end < rows.count, rows[end].depth > path.count {
            end += 1
        }
        var replacement: [TreeRow] = []
        appendRows(for: value, label: rows[index].label, at: path, into: &replacement)
        rows.replaceSubrange(index..<end, with: replacement)
    }

    public mutating func expandAll(
        in start: TreePath = [],
        levels: Int = .max,
        rowLimit: Int = TreeOutline.defaultRowLimit
    ) {
        guard let value = value(at: start), value.childCount > 0 else { return }
        let previouslyExpanded = expandedPaths
        let rowsOutside = start.isEmpty ? 0 : rows.lazy.filter { !$0.id.starts(with: start) }.count
        removeExpandedPaths(in: start)
        var remaining = rowLimit - rowsOutside - 1
        var queue: [(path: TreePath, value: JSONValue)] = [(start, value)]
        var next = 0
        while next < queue.count {
            let (path, value) = queue[next]
            next += 1
            guard value.childCount > 0, value.childCount <= remaining else { continue }
            remaining -= value.childCount
            expandedPaths.insert(path)
            guard path.count - start.count + 1 < levels else { continue }
            for position in 0..<value.childCount {
                let child = value.child(at: position)
                if child.isContainer { queue.append((path + [position], child)) }
            }
        }
        if !expandedPaths.contains(start) { expandedPaths = previouslyExpanded }
        rebuildRows()
    }

    public mutating func collapseAll(in start: TreePath = []) {
        removeExpandedPaths(in: start)
        rebuildRows()
    }

    private mutating func removeExpandedPaths(in start: TreePath) {
        expandedPaths = start.isEmpty ? [] : expandedPaths.filter { !$0.starts(with: start) }
    }

    public var expansion: TreeExpansion? {
        guard (unfiltered?.rows ?? rows).count <= TreeOutline.keptRowLimit else { return nil }
        return expansion(of: root, at: [], in: unfiltered?.expandedPaths ?? expandedPaths)
    }

    public mutating func expand(like expansion: TreeExpansion) {
        expandedPaths = []
        markExpanded(root, at: [], like: expansion)
        rebuildRows()
    }

    public mutating func reveal(_ path: TreePath) {
        guard value(at: path) != nil else { return }
        for length in 0..<path.count {
            setExpanded(true, at: Array(path.prefix(length)))
        }
    }

    public var isFiltered: Bool {
        filter != nil
    }

    public mutating func showOnly(_ matches: [TreePath]) {
        if unfiltered == nil { unfiltered = (rows, expandedPaths) }
        let filter = TreeFilter(matches: matches)
        self.filter = filter
        expandedPaths = Set(filter.shownPositions.keys).union([[]])
        rebuildRows()
    }

    public mutating func showEverything() {
        guard let unfiltered else { return }
        filter = nil
        (rows, expandedPaths) = unfiltered
        self.unfiltered = nil
    }

    public func value(at path: TreePath) -> JSONValue? {
        root.value(at: path)
    }

    public func location(of path: TreePath) -> JSONLocation? {
        var current = root
        var components: [PathComponent] = []
        for position in path {
            guard (0..<current.childCount).contains(position) else { return nil }
            if case .object(let members) = current {
                components.append(.key(members[position].key))
            } else {
                components.append(.index(position))
            }
            current = current.child(at: position)
        }
        return JSONLocation(components: components)
    }

    private mutating func markExpanded(_ value: JSONValue, at path: TreePath, depth: Int) {
        guard depth > 0, value.childCount > 0 else { return }
        expandedPaths.insert(path)
        guard depth > 1 else { return }
        for position in 0..<value.childCount {
            markExpanded(value.child(at: position), at: path + [position], depth: depth - 1)
        }
    }

    private func expansion(of value: JSONValue, at path: TreePath, in paths: Set<TreePath>) -> TreeExpansion? {
        guard paths.contains(path) else { return nil }
        var expansion = TreeExpansion()
        for position in 0..<value.childCount {
            let child = value.child(at: position)
            guard child.isContainer else { continue }
            expansion.children[value.pathComponent(at: position)] = self.expansion(
                of: child,
                at: path + [position],
                in: paths
            )
        }
        return expansion
    }

    private mutating func markExpanded(_ value: JSONValue, at path: TreePath, like expansion: TreeExpansion) {
        guard value.childCount > 0 else { return }
        expandedPaths.insert(path)
        guard !expansion.children.isEmpty else { return }
        for position in 0..<value.childCount {
            guard let child = expansion.children[value.pathComponent(at: position)] else { continue }
            markExpanded(value.child(at: position), at: path + [position], like: child)
        }
    }

    private mutating func rebuildRows() {
        var rebuilt: [TreeRow] = []
        appendRows(for: root, label: .root, at: [], into: &rebuilt)
        rows = rebuilt
    }

    private func appendRows(
        for value: JSONValue,
        label: TreeRow.Label,
        at path: TreePath,
        into output: inout [TreeRow]
    ) {
        let expanded = isExpanded(path)
        output.append(TreeRow(
            id: path,
            label: label,
            kind: value.rowKind,
            text: value.rowText,
            isExpanded: expanded
        ))
        guard expanded else { return }
        if let positions = filter?.shownPositions[path] {
            for position in positions {
                let label = value.childLabel(at: position)
                appendRows(for: value.child(at: position), label: label, at: path + [position], into: &output)
            }
            return
        }
        switch value {
        case .array(let elements):
            for (position, element) in elements.enumerated() {
                appendRows(for: element, label: .index(position), at: path + [position], into: &output)
            }
        case .object(let members):
            for (position, member) in members.enumerated() {
                appendRows(for: member.value, label: .key(member.key), at: path + [position], into: &output)
            }
        case .null, .bool, .number, .string:
            return
        }
    }
}

public struct TreeExpansion: Hashable, Sendable {
    fileprivate(set) var children: [PathComponent: TreeExpansion] = [:]
}

private struct TreeFilter: Sendable {
    private(set) var shownPositions: [TreePath: [Int]] = [[]: []]

    init(matches: [TreePath]) {
        let matched = Set(matches)
        for match in matches.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            let ancestors = (0..<match.count).map { Array(match.prefix($0)) }
            guard !ancestors.contains(where: matched.contains) else { continue }
            for (ancestor, position) in zip(ancestors, match) where shownPositions[ancestor]?.last != position {
                shownPositions[ancestor, default: []].append(position)
            }
        }
        if matched.contains([]) { shownPositions[[]] = nil }
    }
}

extension JSONValue {
    static let previewLength = 300

    public func value(at path: TreePath) -> JSONValue? {
        var current = self
        for position in path {
            guard (0..<current.childCount).contains(position) else { return nil }
            current = current.child(at: position)
        }
        return current
    }

    func child(at position: Int) -> JSONValue {
        switch self {
        case .array(let elements):
            return elements[position]
        case .object(let members):
            return members[position].value
        case .null, .bool, .number, .string:
            preconditionFailure("Scalars have no children")
        }
    }

    func pathComponent(at position: Int) -> PathComponent {
        guard case .object(let members) = self else { return .index(position) }
        return .key(members[position].key)
    }

    func childLabel(at position: Int) -> TreeRow.Label {
        guard case .object(let members) = self else { return .index(position) }
        return .key(members[position].key)
    }

    var rowKind: TreeRow.Kind {
        switch self {
        case .null:
            return .null
        case .bool:
            return .bool
        case .number:
            return .number
        case .string:
            return .string
        case .array(let elements):
            return .array(count: elements.count)
        case .object(let members):
            return .object(count: members.count)
        }
    }

    public var previewText: String {
        guard isContainer else { return rowText }
        let limit = 20
        let isTruncated = childCount > limit
        let preview: JSONValue
        switch self {
        case .array(let elements):
            preview = .array(elements.prefix(limit).map(\.shallowPreview))
        case .object(let members):
            preview = .object(members.prefix(limit).map { JSONMember(key: $0.key, value: $0.value.shallowPreview) })
        case .null, .bool, .number, .string:
            preview = self
        }
        let text = JSONFormatter(style: .compact).string(from: preview)
        return isTruncated ? text + " …" : text
    }

    private var shallowPreview: JSONValue {
        switch self {
        case .array, .object:
            return .string(rowText)
        case .string(let text):
            return .string(String(text.prefix(JSONValue.previewLength)))
        case .null, .bool, .number:
            return self
        }
    }

    public var rowText: String {
        switch self {
        case .null:
            return "null"
        case .bool(let flag):
            return flag ? "true" : "false"
        case .number(let number):
            return number.literal
        case .string(let text):
            let preview = text.prefix(JSONValue.previewLength)
            return JSONFormatter.quoted(String(preview)) + (preview.endIndex < text.endIndex ? "…" : "")
        case .array(let elements):
            return "[\(elements.count)]"
        case .object(let members):
            return "{\(members.count)}"
        }
    }
}

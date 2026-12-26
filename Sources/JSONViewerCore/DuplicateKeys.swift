extension JSONValue {
    public static let duplicateKeyLimit = 1_000

    public func duplicateKeys(limit: Int = JSONValue.duplicateKeyLimit) -> [TreePath] {
        var found: [TreePath] = []
        var path: TreePath = []
        collectDuplicateKeys(at: &path, into: &found, limit: limit)
        return found
    }

    private func collectDuplicateKeys(at path: inout TreePath, into found: inout [TreePath], limit: Int) {
        guard found.count < limit, !Task.isCancelled else { return }
        switch self {
        case .array(let elements):
            for (position, element) in elements.enumerated() where element.isContainer {
                path.append(position)
                element.collectDuplicateKeys(at: &path, into: &found, limit: limit)
                path.removeLast()
            }
        case .object(let members):
            let repeated = JSONValue.repeatedPositions(in: members)
            for (position, member) in members.enumerated() {
                let isRepeated = repeated.contains(position)
                guard isRepeated || member.value.isContainer else { continue }
                path.append(position)
                if isRepeated, found.count < limit { found.append(path) }
                member.value.collectDuplicateKeys(at: &path, into: &found, limit: limit)
                path.removeLast()
            }
        case .null, .bool, .number, .string:
            return
        }
    }

    private static func repeatedPositions(in members: [JSONMember]) -> Set<Int> {
        guard members.count > 1 else { return [] }
        var keys = Set<String>(minimumCapacity: members.count)
        var positions: Set<Int> = []
        for (position, member) in members.enumerated() where !keys.insert(member.key).inserted {
            positions.insert(position)
        }
        return positions
    }
}

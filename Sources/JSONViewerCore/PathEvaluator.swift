struct PathEvaluator {
    let root: JSONValue

    func matches(for segments: [PathSegment], from start: JSONMatch, limit: Int = .max) -> [JSONMatch] {
        guard let last = segments.last else { return [start] }
        let current = segments.dropLast().reduce([start]) { apply($1, to: $0, limit: .max) }
        return Array(apply(last, to: current, limit: limit).prefix(limit))
    }

    private func apply(_ segment: PathSegment, to matches: [JSONMatch], limit: Int) -> [JSONMatch] {
        var results: [JSONMatch] = []
        for match in matches where results.count < limit {
            select(segment, from: match, into: &results, limit: limit)
        }
        return results
    }

    private func select(
        _ segment: PathSegment,
        from match: JSONMatch,
        into results: inout [JSONMatch],
        limit: Int
    ) {
        for selector in segment.selectors {
            select(selector, from: match, into: &results)
        }
        guard segment.isRecursive else { return }
        for child in children(of: match) where results.count < limit {
            select(segment, from: child, into: &results, limit: limit)
        }
    }

    private func select(_ selector: PathSelector, from match: JSONMatch, into results: inout [JSONMatch]) {
        switch selector {
        case .wildcard:
            results.append(contentsOf: children(of: match))
        case .filter(let expression):
            for child in children(of: match) where evaluate(expression, at: child.value) {
                results.append(child)
            }
        case .key(let key):
            if let value = match.value[key] {
                results.append(JSONMatch(location: match.location.appending(.key(key)), value: value))
            }
        case .index(let index):
            guard case .array(let elements) = match.value else { return }
            let resolved = index < 0 ? elements.count + index : index
            guard elements.indices.contains(resolved) else { return }
            results.append(element(resolved, of: elements, in: match))
        case .slice(let start, let end, let step):
            guard case .array(let elements) = match.value else { return }
            for index in sliceIndices(start: start, end: end, step: step, count: elements.count) {
                results.append(element(index, of: elements, in: match))
            }
        }
    }

    private func element(_ index: Int, of elements: [JSONValue], in match: JSONMatch) -> JSONMatch {
        JSONMatch(location: match.location.appending(.index(index)), value: elements[index])
    }

    private func children(of match: JSONMatch) -> [JSONMatch] {
        switch match.value {
        case .array(let elements):
            return elements.indices.map { element($0, of: elements, in: match) }
        case .object(let members):
            return members.map { member in
                JSONMatch(location: match.location.appending(.key(member.key)), value: member.value)
            }
        case .null, .bool, .number, .string:
            return []
        }
    }

    private func sliceIndices(start: Int?, end: Int?, step: Int, count: Int) -> StrideTo<Int> {
        func resolve(_ index: Int) -> Int {
            index < 0 ? index + count : index
        }
        if step > 0 {
            let lower = min(max(resolve(start ?? 0), 0), count)
            let upper = min(max(resolve(end ?? count), 0), count)
            return stride(from: lower, to: upper, by: step)
        }
        let upper = min(max(start.map(resolve) ?? count - 1, -1), count - 1)
        let lower = min(max(end.map(resolve) ?? -1, -1), count - 1)
        return stride(from: upper, to: lower, by: step)
    }

    func evaluate(_ expression: FilterExpression, at current: JSONValue) -> Bool {
        switch expression {
        case .exists(let operand):
            return !values(of: operand, at: current).isEmpty
        case .and(let left, let right):
            return evaluate(left, at: current) && evaluate(right, at: current)
        case .or(let left, let right):
            return evaluate(left, at: current) || evaluate(right, at: current)
        case .not(let inner):
            return !evaluate(inner, at: current)
        case .comparison(let left, let comparison, let right):
            let leftValue = values(of: left, at: current).first
            let rightValue = values(of: right, at: current).first
            return compare(leftValue, comparison, rightValue)
        }
    }

    private func values(of operand: FilterOperand, at current: JSONValue) -> [JSONValue] {
        switch operand {
        case .literal(let value):
            return [value]
        case .query(let startsAtRoot, let segments):
            let start = JSONMatch(location: .root, value: startsAtRoot ? root : current)
            return matches(for: segments, from: start).map(\.value)
        }
    }

    private func compare(_ left: JSONValue?, _ comparison: ComparisonOperator, _ right: JSONValue?) -> Bool {
        switch comparison {
        case .equal:
            return isEqual(left, right)
        case .notEqual:
            return !isEqual(left, right)
        case .less:
            return isLess(left, right)
        case .greater:
            return isLess(right, left)
        case .lessOrEqual:
            return isLess(left, right) || isEqual(left, right)
        case .greaterOrEqual:
            return isLess(right, left) || isEqual(left, right)
        }
    }

    private func isEqual(_ left: JSONValue?, _ right: JSONValue?) -> Bool {
        guard let left, let right else { return left == nil && right == nil }
        return left.isEquivalent(to: right)
    }

    private func isLess(_ left: JSONValue?, _ right: JSONValue?) -> Bool {
        switch (left, right) {
        case (.number(let first)?, .number(let second)?):
            guard let first = first.doubleValue, let second = second.doubleValue else { return false }
            return first < second
        case (.string(let first)?, .string(let second)?):
            return first < second
        default:
            return false
        }
    }
}

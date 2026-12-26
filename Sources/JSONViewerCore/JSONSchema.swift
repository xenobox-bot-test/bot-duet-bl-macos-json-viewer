import Foundation

public struct SchemaProblem: Hashable, Sendable {
    public let path: TreePath
    public let location: JSONLocation
    public let message: String
}

public struct SchemaReport: Hashable, Sendable {
    public var problems: [SchemaProblem] = []
    public var uncheckedKeywords: [String] = []
    public var isLimited = false

    public init() {}
}

public struct JSONSchema: Sendable {
    public static let problemLimit = 1_000

    public let root: JSONValue

    public init?(root: JSONValue) {
        switch root {
        case .object, .bool:
            self.root = root
        case .null, .number, .string, .array:
            return nil
        }
    }

    public func report(on value: JSONValue, limit: Int = JSONSchema.problemLimit) -> SchemaReport {
        let check = SchemaCheck(root: root, limit: limit)
        check.check(value, against: root, at: SchemaPlace(path: [], components: []))
        var report = SchemaReport()
        report.problems = check.problems
        report.uncheckedKeywords = check.uncheckedKeywords.sorted()
        report.isLimited = check.isFull
        return report
    }
}

private struct SchemaPlace {
    let path: TreePath
    let components: [PathComponent]

    func child(_ position: Int, _ component: PathComponent) -> SchemaPlace {
        SchemaPlace(path: path + [position], components: components + [component])
    }
}

private struct SchemaVisit: Hashable {
    let reference: String
    let path: TreePath
}

private final class SchemaCheck {
    private static let unchecked: Set<String> = [
        "format", "unevaluatedProperties", "unevaluatedItems", "dependentSchemas", "dependencies",
        "$dynamicRef", "$recursiveRef", "contentSchema",
    ]

    let root: JSONValue
    let limit: Int
    private(set) var problems: [SchemaProblem] = []
    private(set) var uncheckedKeywords: Set<String> = []
    private var references: [String: JSONValue?] = [:]
    private var expressions: [String: NSRegularExpression?] = [:]
    private var visits: Set<SchemaVisit> = []

    init(root: JSONValue, limit: Int) {
        self.root = root
        self.limit = limit
    }

    var isFull: Bool {
        problems.count >= limit
    }

    func check(_ value: JSONValue, against schema: JSONValue, at place: SchemaPlace) {
        guard !isFull, !Task.isCancelled else { return }
        if schema == .bool(false) { return report("is not allowed here", at: place) }
        guard case .object(let keywords) = schema else { return }
        for keyword in keywords {
            guard !isFull else { return }
            if SchemaCheck.unchecked.contains(keyword.key) { uncheckedKeywords.insert(keyword.key) }
            check(value, keyword.key, keyword.value, in: schema, at: place)
        }
    }

    private func check(_ value: JSONValue, _ keyword: String, _ rule: JSONValue, in schema: JSONValue, at place: SchemaPlace) {
        switch keyword {
        case "$ref":
            follow(rule, for: value, at: place)
        case "type":
            let names = SchemaCheck.strings(rule)
            guard !names.isEmpty, !names.contains(where: value.hasSchemaType) else { return }
            let separator = localized(" or ")
            report("should be \(names.joined(separator: separator)), not \(value.schemaTypeName)", at: place)
        case "enum":
            guard case .array(let choices) = rule else { return }
            let normalized = value.normalized
            guard !choices.contains(where: { $0.normalized == normalized }) else { return }
            report("should be one of \(SchemaCheck.list(choices))", at: place)
        case "const":
            guard rule.normalized != value.normalized else { return }
            report("should be \(SchemaCheck.text(rule))", at: place)
        case "allOf", "anyOf", "oneOf", "not", "if":
            checkCombination(value, keyword, rule, in: schema, at: place)
        default:
            switch value {
            case .object(let members):
                check(members, keyword, rule, in: schema, at: place)
            case .array(let elements):
                check(elements, keyword, rule, in: schema, at: place)
            case .string(let text):
                check(text, keyword, rule, at: place)
            case .number(let number):
                check(number, keyword, rule, at: place)
            case .null, .bool:
                return
            }
        }
    }

    private func checkCombination(
        _ value: JSONValue, _ keyword: String, _ rule: JSONValue, in schema: JSONValue, at place: SchemaPlace
    ) {
        switch keyword {
        case "allOf":
            for part in SchemaCheck.elements(rule) { check(value, against: part, at: place) }
        case "anyOf":
            let parts = SchemaCheck.elements(rule)
            guard !parts.isEmpty, !parts.contains(where: { accepts(value, $0, at: place) }) else { return }
            if parts.count == 1 { return check(value, against: parts[0], at: place) }
            report("fits none of the \(parts.count) allowed forms", at: place)
        case "oneOf":
            let parts = SchemaCheck.elements(rule)
            let matching = parts.filter { accepts(value, $0, at: place) }.count
            guard !parts.isEmpty, matching != 1 else { return }
            report(
                matching == 0
                    ? "fits none of the \(parts.count) allowed forms"
                    : "fits \(matching) forms where only one is allowed",
                at: place
            )
        case "not":
            if accepts(value, rule, at: place) { report("has a form that is not allowed", at: place) }
        default:
            let branch = accepts(value, rule, at: place) ? schema["then"] : schema["else"]
            if let branch { check(value, against: branch, at: place) }
        }
    }

    private func check(
        _ members: [JSONMember], _ keyword: String, _ rule: JSONValue, in schema: JSONValue, at place: SchemaPlace
    ) {
        switch keyword {
        case "required":
            let keys = Set(members.map(\.key))
            for key in SchemaCheck.strings(rule) where !keys.contains(key) {
                report("needs the key \"\(key)\"", at: place)
            }
        case "properties":
            guard case .object(let properties) = rule else { return }
            let schemas = Dictionary(properties.map { ($0.key, $0.value) }, uniquingKeysWith: { $1 })
            for (position, member) in members.enumerated() {
                guard let schema = schemas[member.key] else { continue }
                check(member.value, against: schema, at: place.child(position, .key(member.key)))
            }
        case "patternProperties":
            guard case .object(let patterns) = rule else { return }
            for pattern in patterns {
                for (position, member) in members.enumerated() where matches(member.key, pattern.key) {
                    check(member.value, against: pattern.value, at: place.child(position, .key(member.key)))
                }
            }
        case "additionalProperties":
            var known: Set<String> = []
            if case .object(let properties)? = schema["properties"] { known = Set(properties.map(\.key)) }
            var patterns: [String] = []
            if case .object(let members)? = schema["patternProperties"] { patterns = members.map(\.key) }
            for (position, member) in members.enumerated() {
                guard !known.contains(member.key), !patterns.contains(where: { matches(member.key, $0) }) else { continue }
                let place = place.child(position, .key(member.key))
                if rule == .bool(false) {
                    report("is a key that the schema does not know", at: place)
                } else {
                    check(member.value, against: rule, at: place)
                }
            }
        case "propertyNames":
            for (position, member) in members.enumerated()
            where !accepts(.string(member.key), rule, at: place.child(position, .key(member.key))) {
                report("has a name that is not allowed", at: place.child(position, .key(member.key)))
            }
        case "minProperties":
            guard let count = SchemaCheck.count(rule), members.count < count else { return }
            report("should have at least \(count) keys, not \(members.count)", at: place)
        case "maxProperties":
            guard let count = SchemaCheck.count(rule), members.count > count else { return }
            report("should have at most \(count) keys, not \(members.count)", at: place)
        case "dependentRequired":
            guard case .object(let rules) = rule else { return }
            let keys = Set(members.map(\.key))
            for rule in rules where keys.contains(rule.key) {
                for key in SchemaCheck.strings(rule.value) where !keys.contains(key) {
                    report("needs the key \"\(key)\" because it has \"\(rule.key)\"", at: place)
                }
            }
        default:
            return
        }
    }

    private func check(
        _ elements: [JSONValue], _ keyword: String, _ rule: JSONValue, in schema: JSONValue, at place: SchemaPlace
    ) {
        switch keyword {
        case "prefixItems":
            check(elements, inOrder: SchemaCheck.elements(rule), at: place)
        case "items":
            if case .array(let schemas) = rule { return check(elements, inOrder: schemas, at: place) }
            let first = schema["prefixItems"].map { SchemaCheck.elements($0).count } ?? 0
            check(elements, from: first, against: rule, at: place)
        case "additionalItems":
            guard case .array(let schemas)? = schema["items"] else { return }
            check(elements, from: schemas.count, against: rule, at: place)
        case "contains":
            let matching = elements.enumerated().filter {
                accepts($0.element, rule, at: place.child($0.offset, .index($0.offset)))
            }.count
            let least = schema["minContains"].flatMap(SchemaCheck.count) ?? 1
            if matching < least { report("should hold at least \(least) matching items, not \(matching)", at: place) }
            if let most = schema["maxContains"].flatMap(SchemaCheck.count), matching > most {
                report("should hold at most \(most) matching items, not \(matching)", at: place)
            }
        case "minItems":
            guard let count = SchemaCheck.count(rule), elements.count < count else { return }
            report("should have at least \(count) items, not \(elements.count)", at: place)
        case "maxItems":
            guard let count = SchemaCheck.count(rule), elements.count > count else { return }
            report("should have at most \(count) items, not \(elements.count)", at: place)
        case "uniqueItems":
            guard rule == .bool(true) else { return }
            var seen: [JSONValue: Int] = [:]
            for (position, element) in elements.enumerated() {
                let normalized = element.normalized
                if let first = seen[normalized] {
                    report("is the same as item \(first)", at: place.child(position, .index(position)))
                } else {
                    seen[normalized] = position
                }
            }
        default:
            return
        }
    }

    private func check(_ elements: [JSONValue], inOrder schemas: [JSONValue], at place: SchemaPlace) {
        for (position, (element, schema)) in zip(elements, schemas).enumerated() {
            check(element, against: schema, at: place.child(position, .index(position)))
        }
    }

    private func check(_ elements: [JSONValue], from first: Int, against schema: JSONValue, at place: SchemaPlace) {
        for (position, element) in elements.enumerated().dropFirst(first) {
            guard !isFull else { return }
            check(element, against: schema, at: place.child(position, .index(position)))
        }
    }

    private func check(_ text: String, _ keyword: String, _ rule: JSONValue, at place: SchemaPlace) {
        switch keyword {
        case "minLength":
            guard let count = SchemaCheck.count(rule), text.unicodeScalars.count < count else { return }
            report("should be at least \(count) characters long", at: place)
        case "maxLength":
            guard let count = SchemaCheck.count(rule), text.unicodeScalars.count > count else { return }
            report("should be at most \(count) characters long", at: place)
        case "pattern":
            guard case .string(let pattern) = rule, !matches(text, pattern) else { return }
            report("does not match \(pattern)", at: place)
        default:
            return
        }
    }

    private func check(_ number: JSONNumber, _ keyword: String, _ rule: JSONValue, at place: SchemaPlace) {
        guard case .number(let bound) = rule, let value = number.doubleValue, let limit = bound.doubleValue else { return }
        switch keyword {
        case "minimum" where value < limit:
            report("should be at least \(bound.literal), not \(number.literal)", at: place)
        case "maximum" where value > limit:
            report("should be at most \(bound.literal), not \(number.literal)", at: place)
        case "exclusiveMinimum" where value <= limit:
            report("should be more than \(bound.literal), not \(number.literal)", at: place)
        case "exclusiveMaximum" where value >= limit:
            report("should be less than \(bound.literal), not \(number.literal)", at: place)
        case "multipleOf" where limit > 0:
            let ratio = value / limit
            guard abs(ratio - ratio.rounded()) > 1e-9 * max(1, abs(ratio)) else { return }
            report("should be a multiple of \(bound.literal), not \(number.literal)", at: place)
        default:
            return
        }
    }

    private func follow(_ rule: JSONValue, for value: JSONValue, at place: SchemaPlace) {
        guard case .string(let reference) = rule else { return }
        guard let schema = target(of: reference) else {
            uncheckedKeywords.insert("$ref \(reference)")
            return
        }
        let visit = SchemaVisit(reference: reference, path: place.path)
        guard visits.insert(visit).inserted else { return }
        check(value, against: schema, at: place)
        visits.remove(visit)
    }

    private func target(of reference: String) -> JSONValue? {
        if let known = references[reference] { return known }
        let found = findTarget(of: reference)
        references[reference] = .some(found)
        return found
    }

    private func findTarget(of reference: String) -> JSONValue? {
        var reference = reference
        if case .string(let id)? = root["$id"], reference.hasPrefix(id) { reference.removeFirst(id.count) }
        if reference.isEmpty || reference == "#" { return root }
        guard reference.hasPrefix("#") else { return nil }
        let fragment = String(reference.dropFirst())
        guard fragment.hasPrefix("/") else { return SchemaCheck.anchored(fragment, in: root) }
        var current = root
        for part in fragment.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
            let key = (part.removingPercentEncoding ?? String(part))
                .replacing("~1", with: "/")
                .replacing("~0", with: "~")
            guard let next = current[key] ?? Int(key).flatMap({ current[$0] }) else { return nil }
            current = next
        }
        return current
    }

    private static func anchored(_ name: String, in value: JSONValue) -> JSONValue? {
        switch value {
        case .object(let members):
            if value["$anchor"] == .string(name) || value["$id"] == .string("#\(name)") { return value }
            return members.lazy.compactMap { anchored(name, in: $0.value) }.first
        case .array(let elements):
            return elements.lazy.compactMap { anchored(name, in: $0) }.first
        case .null, .bool, .number, .string:
            return nil
        }
    }

    private func accepts(_ value: JSONValue, _ schema: JSONValue, at place: SchemaPlace) -> Bool {
        let check = SchemaCheck(root: root, limit: 1)
        check.references = references
        check.expressions = expressions
        check.visits = visits
        check.check(value, against: schema, at: place)
        uncheckedKeywords.formUnion(check.uncheckedKeywords)
        references = check.references
        expressions = check.expressions
        return check.problems.isEmpty
    }

    private func matches(_ text: String, _ pattern: String) -> Bool {
        let expression: NSRegularExpression?
        if let known = expressions[pattern] {
            expression = known
        } else {
            expression = try? NSRegularExpression(pattern: pattern)
            expressions[pattern] = .some(expression)
        }
        guard let expression else {
            uncheckedKeywords.insert("pattern \(pattern)")
            return true
        }
        return expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private func report(_ message: String.LocalizationValue, at place: SchemaPlace) {
        guard !isFull else { return }
        problems.append(SchemaProblem(
            path: place.path,
            location: JSONLocation(components: place.components),
            message: localized(message)
        ))
    }

    private static func strings(_ rule: JSONValue) -> [String] {
        switch rule {
        case .string(let text):
            return [text]
        case .array(let elements):
            return elements.flatMap { element -> [String] in
                guard case .string(let text) = element else { return [] }
                return [text]
            }
        case .null, .bool, .number, .object:
            return []
        }
    }

    private static func elements(_ rule: JSONValue) -> [JSONValue] {
        guard case .array(let elements) = rule else { return [] }
        return elements
    }

    private static func count(_ rule: JSONValue) -> Int? {
        guard case .number(let number) = rule else { return nil }
        return number.doubleValue.flatMap(Int.init(exactly:))
    }

    private static func list(_ choices: [JSONValue]) -> String {
        let shown = choices.prefix(8).map(text).joined(separator: ", ")
        return choices.count > 8 ? localized("\(shown) and \(choices.count - 8) more") : shown
    }

    private static func text(_ value: JSONValue) -> String {
        let text = JSONFormatter(style: .compact).string(from: value)
        return text.count > 60 ? "\(text.prefix(60))…" : text
    }
}

extension JSONValue {
    fileprivate var schemaTypeName: String {
        switch self {
        case .null: "null"
        case .bool: "boolean"
        case .number: "number"
        case .string: "string"
        case .array: "array"
        case .object: "object"
        }
    }

    fileprivate func hasSchemaType(_ name: String) -> Bool {
        if name == "integer", case .number(let number) = self {
            return number.doubleValue.map { $0 == $0.rounded() } ?? false
        }
        return name == schemaTypeName
    }

    fileprivate var normalized: JSONValue {
        switch self {
        case .null, .bool, .string:
            return self
        case .number(let number):
            guard let value = number.doubleValue, abs(value) < 9_007_199_254_740_992 else { return self }
            return .number(JSONNumber(literal: "\(value == 0 ? 0 : value)"))
        case .array(let elements):
            return .array(elements.map(\.normalized))
        case .object(let members):
            return .object(members.map { JSONMember(key: $0.key, value: $0.value.normalized) }.sorted { $0.key < $1.key })
        }
    }
}

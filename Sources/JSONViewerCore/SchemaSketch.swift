extension Shape {
    private static let version = "https://json-schema.org/draft/2020-12/schema"

    var schemaText: String {
        var members = [JSONMember(key: "$schema", value: .string(Shape.version))]
        if case .object(let described) = schema { members += described }
        return JSONFormatter().string(from: .object(members)) + "\n"
    }

    private var schema: JSONValue {
        var types: [String] = []
        if objectCount > 0 { types.append("object") }
        if elements != nil { types.append("array") }
        if hasString { types.append("string") }
        if hasFraction {
            types.append("number")
        } else if hasInteger {
            types.append("integer")
        }
        if hasBool { types.append("boolean") }
        if hasNull { types.append("null") }
        guard !types.isEmpty else { return .object([]) }
        let type = types.count == 1 ? JSONValue.string(types[0]) : .array(types.map(JSONValue.string))
        var members = [JSONMember(key: "type", value: type)]
        if objectCount > 0 {
            let properties = fields.map { JSONMember(key: $0.key, value: $0.shape.schema) }
            let required = fields.filter { !isMissingSometimes($0) }.map { JSONValue.string($0.key) }
            members.append(JSONMember(key: "properties", value: .object(properties)))
            if !required.isEmpty { members.append(JSONMember(key: "required", value: .array(required))) }
        }
        if let elements, elements.valueCount > 0 { members.append(JSONMember(key: "items", value: elements.schema)) }
        return .object(members)
    }
}

struct GoTypeWriter {
    private var names = UsedNames([])
    private var declarations: [String] = []

    mutating func code(of shape: Shape, named name: String) -> String {
        let type = typeName(for: shape, named: name)
        if type != name {
            declarations.insert("type \(names.unique(name)) \(type)", at: 0)
        }
        return declarations.joined(separator: "\n\n") + "\n"
    }

    private mutating func typeName(for shape: Shape, named name: String) -> String {
        guard shape.kindCount == 1 else { return "any" }
        if let elements = shape.elements { return "[]" + typeName(for: elements, named: TypeName.element(of: name)) }
        let type: String
        if shape.hasBool {
            type = "bool"
        } else if shape.hasFraction {
            type = "float64"
        } else if shape.hasInteger {
            type = "int64"
        } else if shape.hasString {
            type = "string"
        } else {
            type = declare(shape, named: names.unique(name))
        }
        return shape.hasNull ? "*" + type : type
    }

    private mutating func declare(_ shape: Shape, named name: String) -> String {
        let position = declarations.count
        declarations.append("")
        var fieldNames = UsedNames([])
        var fields: [(name: String, type: String, tag: String)] = []
        for field in shape.fields {
            let plain = TypeName.type(field.key)
            let fieldName = fieldNames.unique(plain.first?.isUppercase == true ? plain : "Field" + plain)
            var type = typeName(for: field.shape, named: plain)
            let isOptional = shape.isMissingSometimes(field)
            if isOptional, type != "any", !type.hasPrefix("*"), !type.hasPrefix("[") { type = "*" + type }
            fields.append((fieldName, type, GoTypeWriter.tag(for: field.key, isOptional: isOptional)))
        }
        let nameWidth = fields.map(\.name.count).max() ?? 0
        let typeWidth = fields.map(\.type.count).max() ?? 0
        let lines = fields.map { field in
            let gap = String(repeating: " ", count: nameWidth - field.name.count + 1)
            let tagGap = String(repeating: " ", count: typeWidth - field.type.count + 1)
            return "\t" + field.name + gap + field.type + tagGap + field.tag
        }
        declarations[position] = (["type \(name) struct {"] + lines + ["}"]).joined(separator: "\n")
        return name
    }

    private static func tag(for key: String, isOptional: Bool) -> String {
        let tag = "json:" + JSONFormatter.quoted(key + (isOptional ? ",omitempty" : ""))
        return tag.contains("`") ? JSONFormatter.quoted(tag) : "`\(tag)`"
    }
}

struct Uncompared<Value> {
    var value: Value
}

extension Uncompared: Sendable where Value: Sendable {}

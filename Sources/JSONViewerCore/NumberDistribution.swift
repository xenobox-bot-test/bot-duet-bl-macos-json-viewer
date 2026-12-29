import Foundation

public struct NumberDistribution: Equatable, Sendable {
    public struct Bin: Equatable, Sendable {
        public let range: Range<Double>
        public internal(set) var count: Int

        public var isOpen: Bool {
            range.upperBound == .infinity
        }
    }

    private static let mostBins = 24
    private static let leastCountForTail = 40
    private static let tailShare = 0.98
    private static let tailLength = 3.0

    public private(set) var bins: [Bin]

    public init?(_ numbers: [Double]) {
        let sorted = numbers.filter(\.isFinite).sorted()
        guard let first = sorted.first, let last = sorted.last, first < last else { return nil }
        let usual = sorted[Int(Double(sorted.count - 1) * NumberDistribution.tailShare)]
        let hasTail = sorted.count >= NumberDistribution.leastCountForTail && usual > first
            && last - first > (usual - first) * NumberDistribution.tailLength
        let end = hasTail ? usual : last
        let step = NumberDistribution.step(for: end - first)
        guard step.isFinite, step > 0 else { return nil }
        let start = (first / step).rounded(.down)
        let count = Int((end / step).rounded(.down) - start) + 1
        guard count > 0, count <= NumberDistribution.mostBins * 2 else { return nil }
        let edges = (0...count).map { (start + Double($0)) * step }
        var bins = zip(edges, edges.dropFirst()).map { Bin(range: $0..<$1, count: 0) }
        if hasTail { bins.append(Bin(range: edges[count]..<Double.infinity, count: 0)) }
        var place = 0
        for number in sorted {
            while place < bins.count - 1, number >= bins[place].range.upperBound { place += 1 }
            bins[place].count += 1
        }
        self.bins = bins
    }

    private static func step(for length: Double) -> Double {
        let rough = length / Double(mostBins)
        let power = pow(10, floor(log10(rough)))
        let choice = [1, 2, 5].first { $0 * power >= rough } ?? 10
        return choice * power
    }
}

public extension JSONTable {
    func distribution(of column: Column, rows: [Int]) -> NumberDistribution? {
        NumberDistribution(rows.compactMap { row in
            guard case .number(let number)? = value(row: row, column: column) else { return nil }
            return number.doubleValue
        })
    }
}

import JSONViewerCore
import SwiftUI

struct NumberHistogram: View {
    static let barAreaHeight = 56.0

    let distribution: NumberDistribution
    let onSelect: (Range<Double>) -> Void
    @State private var hoveredBar: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            GeometryReader { geometry in
                let width = geometry.size.width
                let count = distribution.bins.count
                Canvas { context, size in
                    draw(in: context, size: size)
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        hoveredBar = LogTimelineView.bar(at: location.x, width: width, count: count)
                    case .ended:
                        hoveredBar = nil
                    }
                }
                .onTapGesture { location in
                    let bin = distribution.bins[LogTimelineView.bar(at: location.x, width: width, count: count)]
                    if bin.count > 0 { onSelect(bin.range) }
                }
            }
            .frame(height: Self.barAreaHeight)
            .help("Click a bar to show only the rows with those numbers")
            .accessibilityRepresentation {
                HStack {
                    ForEach(distribution.bins.indices.filter { distribution.bins[$0].count > 0 }, id: \.self) { index in
                        Button(Self.title(of: distribution.bins[index])) { onSelect(distribution.bins[index].range) }
                    }
                }
            }
            Text(caption)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    static func title(of bin: NumberDistribution.Bin) -> String {
        let rows = bin.count == 1 ? localized("1 row") : localized("\(bin.count) rows")
        return "\(title(of: bin.range)), \(rows)"
    }

    static func title(of range: Range<Double>) -> String {
        range.upperBound == .infinity
            ? localized("\(shown(range.lowerBound)) or more")
            : localized("\(shown(range.lowerBound)) to below \(shown(range.upperBound))")
    }

    private static func shown(_ number: Double) -> String {
        number.formatted(.number.precision(.significantDigits(1...6)).locale(Locale(identifier: "en_US")))
    }

    private var caption: String {
        if let hoveredBar, distribution.bins.indices.contains(hoveredBar) {
            return Self.title(of: distribution.bins[hoveredBar])
        }
        let end = distribution.bins.last { !$0.isOpen }?.range.upperBound ?? 0
        return "\(Self.shown(distribution.bins[0].range.lowerBound)) – \(Self.shown(end))\(distribution.bins.last?.isOpen == true ? " …" : "")"
    }

    private func draw(in context: GraphicsContext, size: CGSize) {
        let highest = distribution.bins.map(\.count).max() ?? 0
        guard highest > 0 else { return }
        let slotWidth = size.width / Double(distribution.bins.count)
        for (index, bin) in distribution.bins.enumerated() {
            let slot = CGRect(x: Double(index) * slotWidth, y: 0, width: slotWidth, height: size.height)
            if index == hoveredBar { context.fill(Path(slot), with: .color(.primary.opacity(0.1))) }
            guard bin.count > 0 else { continue }
            let height = max(size.height * Double(bin.count) / Double(highest), 2)
            let bar = CGRect(x: slot.minX, y: size.height - height, width: max(slotWidth - 1, 1), height: height)
            context.fill(Path(bar), with: .color(bin.isOpen ? Color.orange : Color.accentColor))
        }
    }
}

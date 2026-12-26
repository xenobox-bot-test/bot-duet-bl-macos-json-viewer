import JSONViewerCore
import SwiftUI

struct LogFieldTrendView: View {
    static let height = 44.0

    let trend: LogFieldTrend
    let onSelect: (Int) -> Void
    @State private var hoveredBar: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            GeometryReader { geometry in
                Canvas { context, size in
                    draw(in: context, size: size)
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        hoveredBar = bar(at: location.x, width: geometry.size.width)
                    case .ended:
                        hoveredBar = nil
                    }
                }
                .onTapGesture { location in
                    onSelect(bar(at: location.x, width: geometry.size.width))
                }
            }
            .frame(height: Self.height)
            .help("Dark is the median and light is the largest value. Click to show only that time.")
            .accessibilityLabel("Values over time")
            Text(caption)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    var caption: String {
        let last = trend.bars.count - 1
        guard let hoveredBar, hoveredBar <= last else {
            let times = trend.timeline.times(of: 0...last)
            return localized("\(times.start) to \(times.end)")
        }
        let start = trend.timeline.times(of: hoveredBar...hoveredBar).start
        return "\(start), \(trend.bars[hoveredBar]?.text ?? "no values")"
    }

    private func bar(at x: Double, width: Double) -> Int {
        LogTimelineView.bar(at: x, width: width, count: trend.bars.count)
    }

    private func draw(in context: GraphicsContext, size: CGSize) {
        let highest = trend.bars.compactMap { $0?.maximum }.max() ?? 0
        guard highest > 0 else { return }
        let slotWidth = size.width / Double(trend.bars.count)
        for (index, bar) in trend.bars.enumerated() {
            guard let bar else { continue }
            for (amount, opacity) in [(bar.maximum, 0.35), (bar.median, 0.9)] where amount > 0 {
                let height = max(size.height * amount / highest, 1)
                let area = CGRect(
                    x: Double(index) * slotWidth,
                    y: size.height - height,
                    width: max(slotWidth - 1, 1),
                    height: height
                )
                context.fill(Path(area), with: .color(.accentColor.opacity(index == hoveredBar ? 1 : opacity)))
            }
        }
    }
}

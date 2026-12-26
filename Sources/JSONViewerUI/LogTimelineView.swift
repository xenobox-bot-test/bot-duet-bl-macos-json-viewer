import JSONViewerCore
import SwiftUI

struct LogTimelineView: View {
    static let barAreaHeight = 48.0

    let log: LogModel
    @State private var hoveredBar: Int?
    @State private var draggedBars: ClosedRange<Int>?

    var body: some View {
        VStack(spacing: 2) {
            if let timeline = log.timeline {
                bars(of: timeline)
                caption(for: timeline)
            } else {
                Text("No times found in these lines")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: Self.barAreaHeight)
                if log.hasTimeLimit { allTimesButton }
            }
        }
        .font(.caption)
        .controlSize(.small)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    static func bar(at x: Double, width: Double, count: Int) -> Int {
        guard width > 0, count > 0 else { return 0 }
        return min(max(Int(x / width * Double(count)), 0), count - 1)
    }

    static func summary(of bar: LogTimeline.Bar) -> String {
        var parts = [bar.lines == 1 ? localized("1 line") : localized("\(bar.lines) lines")]
        if bar.errors > 0 { parts.append(bar.errors == 1 ? localized("1 error") : localized("\(bar.errors) errors")) }
        if bar.warnings > 0 {
            parts.append(bar.warnings == 1 ? localized("1 warning") : localized("\(bar.warnings) warnings"))
        }
        return parts.joined(separator: ", ")
    }

    private var allTimesButton: some View {
        Button("Show All Times", action: log.clearTimes)
    }

    private func bars(of timeline: LogTimeline) -> some View {
        GeometryReader { geometry in
            let count = timeline.bars.count
            let width = geometry.size.width
            Canvas { context, size in
                draw(timeline, in: context, size: size)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hoveredBar = Self.bar(at: location.x, width: width, count: count)
                case .ended:
                    hoveredBar = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let ends = [drag.startLocation.x, drag.location.x].map {
                            Self.bar(at: $0, width: width, count: count)
                        }
                        draggedBars = min(ends[0], ends[1])...max(ends[0], ends[1])
                    }
                    .onEnded { _ in
                        if let draggedBars { log.limitTime(to: draggedBars, of: timeline) }
                        draggedBars = nil
                    }
            )
        }
        .frame(height: Self.barAreaHeight)
        .help("Click a bar or drag across several to show only those times")
        .accessibilityRepresentation {
            HStack {
                ForEach(timeline.bars.indices.filter { timeline.bars[$0].lines > 0 }, id: \.self) { index in
                    Button("\(timeline.times(of: index...index).start), \(Self.summary(of: timeline.bars[index]))") {
                        log.limitTime(to: index...index, of: timeline)
                    }
                }
            }
        }
    }

    private func draw(_ timeline: LogTimeline, in context: GraphicsContext, size: CGSize) {
        let highest = timeline.bars.map(\.lines).max() ?? 0
        guard highest > 0 else { return }
        let slotWidth = size.width / Double(timeline.bars.count)
        if let marked = draggedBars ?? hoveredBar.map({ $0...$0 }) {
            let area = CGRect(
                x: Double(marked.lowerBound) * slotWidth,
                y: 0,
                width: Double(marked.count) * slotWidth,
                height: size.height
            )
            context.fill(Path(area), with: .color(.primary.opacity(0.1)))
        }
        for (index, bar) in timeline.bars.enumerated() where bar.lines > 0 {
            let height = max(size.height * Double(bar.lines) / Double(highest), 2)
            var bottom = size.height
            for (count, color) in [
                (bar.errors, LogLevel.error.color),
                (bar.warnings, LogLevel.warning.color),
                (bar.lines - bar.errors - bar.warnings, LogLevel.info.color.opacity(0.6))
            ] where count > 0 {
                let partHeight = height * Double(count) / Double(bar.lines)
                let part = CGRect(
                    x: Double(index) * slotWidth,
                    y: bottom - partHeight,
                    width: max(slotWidth - 1, 1),
                    height: partHeight
                )
                context.fill(Path(part), with: .color(color))
                bottom -= partHeight
            }
        }
    }

    private func caption(for timeline: LogTimeline) -> some View {
        let all = 0...timeline.bars.count - 1
        let marked = (draggedBars ?? hoveredBar.map { $0...$0 })?.clamped(to: all)
        let times = timeline.times(of: marked ?? all)
        return HStack(spacing: 8) {
            Text("\(times.start) to \(times.end)")
                .monospacedDigit()
            Text(Self.summary(of: timeline.total(of: marked ?? all)))
                .foregroundStyle(.secondary)
            Spacer()
            if log.hasTimeLimit { allTimesButton }
        }
        .lineLimit(1)
    }
}

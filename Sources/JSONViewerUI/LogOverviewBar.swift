import JSONViewerCore
import SwiftUI

struct LogOverviewBar: View {
    private struct Content: Equatable {
        let log: ObjectIdentifier
        let revision: Int
        let marks: Set<LogEntry.ID>
    }

    private static let headerHeight: CGFloat = 28
    private static let markHeight: CGFloat = 3
    private static let pause = Duration.milliseconds(100)

    let log: LogModel
    @State private var overview: LogOverview?

    var body: some View {
        GeometryReader { area in
            Canvas { context, size in
                guard let overview else { return }
                for place in overview.places {
                    let position = CGFloat(place.part) / CGFloat(LogOverview.partCount)
                    let mark = CGRect(x: 1, y: position * (size.height - Self.markHeight), width: size.width - 2, height: Self.markHeight)
                    context.fill(Path(roundedRect: mark, cornerRadius: 1), with: .color(place.kind.color))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { point in
                guard let overview, area.size.height > 0 else { return }
                log.showLine(at: point.y / area.size.height, of: overview)
            }
        }
        .frame(width: 10)
        .padding(.top, Self.headerHeight)
        .background(Color(nsColor: .controlBackgroundColor))
        .help("Errors, warnings and marks in the log. Click one to go there.")
        .accessibilityHidden(true)
        .task(id: Content(log: ObjectIdentifier(log), revision: log.listRevision, marks: log.marks)) {
            if overview != nil { try? await Task.sleep(for: Self.pause) }
            guard !Task.isCancelled else { return }
            let result = await log.overview()
            if !Task.isCancelled { overview = result }
        }
    }
}

extension LogModel {
    func overview() async -> LogOverview {
        let entries = visibleEntries
        let marks = marks
        return await Task.detached { LogOverview(entries: entries, marks: marks) }.value
    }

    func showLine(at position: Double, of overview: LogOverview) {
        guard let row = overview.row(at: position), visibleEntries.indices.contains(row) else { return }
        reveal(visibleEntries[row].id)
    }
}

private extension LogOverview.Kind {
    var color: Color {
        switch self {
        case .warning:
            return LogLevel.warning.color.opacity(0.7)
        case .error:
            return LogLevel.error.color
        case .fatal:
            return LogLevel.fatal.color
        case .marked:
            return .yellow
        }
    }
}

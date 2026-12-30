import AppKit
import JSONViewerCore
import SwiftUI

struct LogOverviewBar: NSViewRepresentable {
    static let width: CGFloat = 10

    let log: LogModel
    let revision: Int
    let marks: Set<LogEntry.ID>

    func makeNSView(context: Context) -> LogOverviewView {
        let view = LogOverviewView()
        view.toolTip = localized("Errors, warnings and marks in the log. Click one to go there.")
        return view
    }

    func updateNSView(_ view: LogOverviewView, context: Context) {
        view.show(log, revision: revision, marks: marks)
    }
}

final class LogOverviewView: NSView {
    private struct Content: Equatable {
        let log: ObjectIdentifier
        let revision: Int
        let marks: Set<LogEntry.ID>
    }

    private static let headerHeight: CGFloat = 28
    private static let markHeight: CGFloat = 3
    private static let pause = Duration.milliseconds(100)

    private var log: LogModel?
    private var content: Content?
    private var overview: LogOverview?
    private var task: Task<Void, Never>?

    override var isFlipped: Bool { true }

    private var markArea: NSRect {
        NSRect(x: 1, y: Self.headerHeight, width: max(bounds.width - 2, 0), height: max(bounds.height - Self.headerHeight, 0))
    }

    func show(_ log: LogModel, revision: Int, marks: Set<LogEntry.ID>) {
        let content = Content(log: ObjectIdentifier(log), revision: revision, marks: marks)
        guard content != self.content else { return }
        let isChange = self.content != nil
        self.log = log
        self.content = content
        task?.cancel()
        task = Task { [weak self] in
            if isChange { try? await Task.sleep(for: Self.pause) }
            guard !Task.isCancelled else { return }
            let overview = await log.overview()
            guard !Task.isCancelled else { return }
            self?.overview = overview
            self?.needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        bounds.fill()
        guard let overview else { return }
        let area = markArea
        for place in overview.places {
            let position = CGFloat(place.part) / CGFloat(LogOverview.partCount)
            place.kind.color.setFill()
            NSRect(
                x: area.minX,
                y: area.minY + position * (area.height - Self.markHeight),
                width: area.width,
                height: Self.markHeight
            ).fill(using: .sourceOver)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let area = markArea
        guard let log, let overview, area.height > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        log.showLine(at: (point.y - area.minY) / area.height, of: overview)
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
    var color: NSColor {
        switch self {
        case .warning:
            return LogLevel.warning.nsColor.withAlphaComponent(0.7)
        case .error:
            return LogLevel.error.nsColor
        case .fatal:
            return LogLevel.fatal.nsColor
        case .marked:
            return .systemYellow
        }
    }
}

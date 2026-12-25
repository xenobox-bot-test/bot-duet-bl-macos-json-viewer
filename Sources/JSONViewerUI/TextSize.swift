import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
public final class TextSize {
    public static let shared = TextSize()
    nonisolated static let standard: CGFloat = 12
    private static let steps: [CGFloat] = [9, 10, 11, 12, 13, 14, 16, 18, 20, 24]
    private static let key = "textSize"

    public private(set) var points: CGFloat
    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = CGFloat(defaults.double(forKey: Self.key))
        points = Self.steps.contains(saved) ? saved : Self.standard
    }

    public var canIncrease: Bool {
        points < Self.steps[Self.steps.count - 1]
    }

    public var canDecrease: Bool {
        points > Self.steps[0]
    }

    public func increase() {
        guard let next = Self.steps.first(where: { $0 > points }) else { return }
        store(next)
    }

    public func decrease() {
        guard let next = Self.steps.last(where: { $0 < points }) else { return }
        store(next)
    }

    public func reset() {
        store(Self.standard)
    }

    private func store(_ newPoints: CGFloat) {
        points = newPoints
        defaults.set(Double(newPoints), forKey: Self.key)
    }
}

private struct TextSizeKey: EnvironmentKey {
    static let defaultValue = TextSize.standard
}

extension EnvironmentValues {
    var textSize: CGFloat {
        get { self[TextSizeKey.self] }
        set { self[TextSizeKey.self] = newValue }
    }
}

public struct TextSizeCommands: Commands {
    private let textSize: TextSize

    public init(textSize: TextSize) {
        self.textSize = textSize
    }

    public var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button("Bigger Text") { textSize.increase() }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(!textSize.canIncrease)
            Button("Smaller Text") { textSize.decrease() }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(!textSize.canDecrease)
            Button("Standard Text Size") { textSize.reset() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(textSize.points == TextSize.standard)
            Divider()
        }
    }
}

@MainActor
protocol TextSizedTable: AnyObject {
    var tableView: NSTableView? { get }
    var textSize: CGFloat { get set }
}

extension TextSizedTable {
    var textScale: CGFloat {
        textSize / TextSize.standard
    }

    func prepare(_ tableView: NSTableView, textSize: CGFloat) {
        self.textSize = textSize
        tableView.rowHeight = Self.rowHeight(for: textSize)
        for column in tableView.tableColumns { column.width *= textScale }
    }

    func resizeText(to newSize: CGFloat) {
        guard newSize != textSize, let tableView else { return }
        let ratio = newSize / textSize
        let oldHeight = tableView.rowHeight + tableView.intercellSpacing.height
        textSize = newSize
        tableView.rowHeight = Self.rowHeight(for: newSize)
        for column in tableView.tableColumns { column.width *= ratio }
        tableView.reloadData()
        tableView.tile()
        guard let scrollView = tableView.enclosingScrollView else { return }
        let clipView = scrollView.contentView
        let inset = clipView.contentInsets.top
        let growth = (tableView.rowHeight + tableView.intercellSpacing.height) / oldHeight
        var area = clipView.bounds
        area.origin.y = (area.minY + inset) * growth - inset
        clipView.scroll(to: clipView.constrainBoundsRect(area).origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    private static func rowHeight(for textSize: CGFloat) -> CGFloat {
        (textSize * 5 / 3).rounded(.up)
    }
}

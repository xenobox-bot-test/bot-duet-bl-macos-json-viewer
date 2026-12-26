import SwiftUI

struct AdaptiveBar: Layout {
    private static let roundingSlack: CGFloat = 1

    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let rows = rows(in: proposal.width, subviews)
        let heights = rows.map { row in row.map(\.size.height).max() ?? 0 }
        let widths = rows.map { row in row.map(\.size.width).reduce(0, +) + spacing * CGFloat(max(row.count - 1, 0)) }
        let needed = widths.max() ?? 0
        let offered = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0
        return CGSize(
            width: needed > offered + AdaptiveBar.roundingSlack ? needed : offered,
            height: heights.reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var top = bounds.minY
        for row in rows(in: bounds.width, subviews) {
            let height = row.map(\.size.height).max() ?? 0
            for (position, item) in row.enumerated() {
                let isTrailing = position > 0
                item.subview.place(
                    at: CGPoint(x: isTrailing ? bounds.maxX : bounds.minX, y: top + height / 2),
                    anchor: isTrailing ? .trailing : .leading,
                    proposal: ProposedViewSize(item.size)
                )
            }
            top += height + spacing
        }
    }

    private struct Item {
        let subview: LayoutSubview
        let size: CGSize
    }

    private func rows(in width: CGFloat?, _ subviews: Subviews) -> [[Item]] {
        let shown = subviews.filter { $0.sizeThatFits(.unspecified).width > 0 }
        guard let width else { return [shown.map { Item(subview: $0, size: $0.sizeThatFits(.unspecified)) }] }
        let narrowest = shown.map { $0.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width }
        let needed = narrowest.reduce(0, +) + spacing * CGFloat(max(shown.count - 1, 0))
        let separate = { shown.map { [Item(subview: $0, size: $0.sizeThatFits(ProposedViewSize(width: width, height: nil)))] } }
        guard needed <= width, let first = shown.first else { return separate() }
        let spare = width - needed
        let widest = min(first.sizeThatFits(.unspecified).width, narrowest[0] + spare)
        var row = [Item(subview: first, size: first.sizeThatFits(ProposedViewSize(width: widest, height: nil)))]
        var remaining = width - row[0].size.width
        for subview in shown.dropFirst() {
            remaining -= spacing
            let size = subview.sizeThatFits(ProposedViewSize(width: remaining, height: nil))
            remaining -= size.width
            row.append(Item(subview: subview, size: size))
        }
        return remaining < -AdaptiveBar.roundingSlack ? separate() : [row]
    }
}

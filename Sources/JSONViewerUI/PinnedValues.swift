import JSONViewerCore
import Observation
import SwiftUI

struct PinnedValue: Identifiable, Equatable {
    let location: JSONLocation
    var text: String?
    var previousText: String?
    var hasJustChanged = false

    var id: JSONLocation {
        location
    }

    var name: String {
        guard location.components.count > 2 else { return location.description }
        let end = JSONLocation(components: Array(location.components.suffix(2))).description.dropFirst()
        return "…\(end)"
    }
}

@MainActor
@Observable
final class PinnedValues {
    static let limit = 20

    private(set) var items: [PinnedValue] = []

    func contains(_ location: JSONLocation) -> Bool {
        items.contains { $0.location == location }
    }

    func toggle(_ location: JSONLocation, in root: JSONValue) {
        if contains(location) {
            remove(location)
        } else if items.count < PinnedValues.limit {
            items.append(PinnedValue(location: location, text: PinnedValues.text(at: location, in: root)))
        }
    }

    func remove(_ location: JSONLocation) {
        items.removeAll { $0.location == location }
    }

    func removeAll() {
        items.removeAll()
    }

    func read(_ root: JSONValue) {
        guard !items.isEmpty else { return }
        items = items.map { item in
            var item = item
            let text = PinnedValues.text(at: item.location, in: root)
            item.hasJustChanged = text != item.text
            if item.hasJustChanged {
                item.previousText = item.text ?? localized("nothing")
                item.text = text
            }
            return item
        }
    }

    private static func text(at location: JSONLocation, in root: JSONValue) -> String? {
        guard let value = location.path(in: root).flatMap({ root.value(at: $0) }) else { return nil }
        return value.isContainer ? value.rowText : JSONFormatter(style: .compact).string(from: value)
    }
}

struct PinnedValuesBar: View {
    let pins: PinnedValues
    let onShow: (JSONLocation) -> Void

    var body: some View {
        WrappingRow(spacing: 6) {
            Text("Pinned values")
                .foregroundStyle(.secondary)
                .padding(.vertical, 2)
            ForEach(pins.items) { item in
                PinnedValueLabel(item: item, onShow: onShow, onRemove: pins.remove)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }
}

private struct PinnedValueLabel: View {
    private static let longestText = 28

    let item: PinnedValue
    let onShow: (JSONLocation) -> Void
    let onRemove: (JSONLocation) -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button { onShow(item.location) } label: {
                HStack(spacing: 4) {
                    Text(verbatim: item.name)
                        .foregroundStyle(.secondary)
                    if let previousText = item.previousText {
                        Text(verbatim: "\(short(previousText)) →")
                            .foregroundStyle(.secondary)
                    }
                    if let text = item.text {
                        Text(verbatim: short(text))
                    } else {
                        Text("nothing")
                            .italic()
                    }
                }
                .monospacedDigit()
                .lineLimit(1)
            }
            .disabled(item.text == nil)
            .help(item.location.description)
            Button("Unpin", systemImage: "xmark") { onRemove(item.location) }
                .labelStyle(.iconOnly)
                .imageScale(.small)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background((item.hasJustChanged ? Color.orange : Color.secondary).opacity(0.2), in: RoundedRectangle(cornerRadius: 5))
    }

    private func short(_ text: String) -> String {
        text.count > Self.longestText ? "\(text.prefix(Self.longestText))…" : text
    }
}

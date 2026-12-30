import AppKit

extension NSTableCellView {
    static func label(identifier: NSUserInterfaceItemIdentifier, hasDot: Bool = false) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier
        let field = NSTextField(labelWithString: "")
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(field)
        cell.textField = field
        let leading = hasDot ? cell.addDot().trailingAnchor : cell.leadingAnchor
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leading, constant: 2),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func addDot() -> NSImageView {
        let dot = NSImageView()
        dot.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)
        dot.imageScaling = .scaleProportionallyDown
        dot.setAccessibilityElement(false)
        dot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dot)
        imageView = dot
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8)
        ])
        return dot
    }
}

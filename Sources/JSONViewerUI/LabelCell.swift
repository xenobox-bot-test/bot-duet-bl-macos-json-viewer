import AppKit

extension NSTableCellView {
    static func label(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        LabelCell(identifier: identifier)
    }

    static func makeField() -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        return field
    }

    func placeField(from leading: CGFloat, to trailing: CGFloat) {
        guard let textField else { return }
        let height = textField.intrinsicContentSize.height
        textField.frame = NSRect(
            x: leading,
            y: ((bounds.height - height) / 2).rounded(.down),
            width: max(0, trailing - leading),
            height: height
        )
    }
}

private final class LabelCell: NSTableCellView {
    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        let field = Self.makeField()
        addSubview(field)
        textField = field
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("LabelCell is not created from a nib")
    }

    override func layout() {
        super.layout()
        placeField(from: 2, to: bounds.width - 2)
    }
}

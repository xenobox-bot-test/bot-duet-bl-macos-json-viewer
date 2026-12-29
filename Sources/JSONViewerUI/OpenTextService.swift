import AppKit

@MainActor
public final class OpenTextService: NSObject {
    public static let shared = OpenTextService()
    static let portName = "JSONViewer"

    private weak var tabs: DocumentTabs?
    private var waitingTexts: [String] = []

    public func register() {
        NSRegisterServicesProvider(self, OpenTextService.portName)
    }

    func open(in tabs: DocumentTabs) {
        self.tabs = tabs
        let texts = waitingTexts
        waitingTexts = []
        texts.forEach { tabs.openText($0) }
    }

    @objc func openText(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let text = pasteboard.string(forType: .string), text.contains(where: { !$0.isWhitespace }) else {
            error.pointee = localized("There is no text in the selection") as NSString
            return
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let tabs {
            tabs.openText(text)
        } else {
            waitingTexts.append(text)
        }
    }
}

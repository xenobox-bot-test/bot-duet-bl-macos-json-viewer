import ApplicationServices

struct AppInspector {
    private static let maximumDepth = 20

    let application: AXUIElement

    init(processIdentifier: pid_t) {
        application = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(application, 2)
    }

    private var windows: [AXUIElement] {
        attribute(kAXWindowsAttribute, of: application) as? [AXUIElement] ?? []
    }

    var windowTitles: [String] {
        windows.map { attribute(kAXTitleAttribute, of: $0) as? String ?? "?" }
    }

    func window(titled title: String) -> AXUIElement? {
        windows.first { attribute(kAXTitleAttribute, of: $0) as? String == title }
    }

    func move(_ window: AXUIElement, to frame: CGRect) {
        var origin = frame.origin
        var size = frame.size
        if let value = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
        if let value = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
    }

    func close(_ window: AXUIElement) {
        guard let button = attribute(kAXCloseButtonAttribute, of: window) else { return }
        AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
    }

    func text(_ name: String, of element: AXUIElement) -> String? {
        attribute(name, of: element) as? String
    }

    func focus(_ element: AXUIElement) {
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    }

    func bringToFront() {
        AXUIElementSetAttributeValue(application, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    @discardableResult
    func press(_ element: AXUIElement) -> AXError {
        AXUIElementPerformAction(element, kAXPressAction as CFString)
    }

    func element(_ roles: [String], named name: String, in root: AXUIElement? = nil) -> AXUIElement? {
        element(in: root ?? application, depth: 0) { element in
            text(kAXRoleAttribute, of: element).map(roles.contains) == true && names(of: element).contains(name)
        }
    }

    func element(_ roles: [String], where matches: (AXUIElement) -> Bool) -> AXUIElement? {
        element(in: application, depth: 0) { element in
            text(kAXRoleAttribute, of: element).map(roles.contains) == true && matches(element)
        }
    }

    private func element(in root: AXUIElement, depth: Int, where matches: (AXUIElement) -> Bool) -> AXUIElement? {
        if matches(root) { return root }
        guard depth < AppInspector.maximumDepth else { return nil }
        for child in children(of: root) {
            if let match = element(in: child, depth: depth + 1, where: matches) { return match }
        }
        return nil
    }

    func frame(ofItemNamed name: String, in window: AXUIElement) -> CGRect? {
        item(named: name, in: window, depth: 0).flatMap(frame(of:))
    }

    func outline(of element: AXUIElement, depth: Int = 0) -> String {
        let role = attribute(kAXRoleAttribute, of: element) as? String ?? "?"
        let line = String(repeating: " ", count: depth) + role + " " + names(of: element).joined(separator: "|")
        guard depth < AppInspector.maximumDepth else { return line }
        return ([line] + children(of: element).map { outline(of: $0, depth: depth + 1) }).joined(separator: "\n")
    }

    private func item(named name: String, in element: AXUIElement, depth: Int) -> AXUIElement? {
        if names(of: element).contains(name) { return element }
        guard depth < AppInspector.maximumDepth else { return nil }
        for child in children(of: element) {
            if let match = item(named: name, in: child, depth: depth + 1) { return match }
        }
        return nil
    }

    func names(of element: AXUIElement) -> [String] {
        ["AXFilename", kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute].compactMap {
            attribute($0, of: element) as? String
        }
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        attribute(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(kAXPositionAttribute, of: element),
              let extent = attribute(kAXSizeAttribute, of: element) else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(extent as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }
}

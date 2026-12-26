import AppKit
import XCTest

@MainActor
enum EventPump {
    static func run(for seconds: TimeInterval, until isDone: () -> Bool = { false }) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !isDone() {
            let event = NSApp.nextEvent(
                matching: .any,
                until: Date().addingTimeInterval(0.02),
                inMode: .default,
                dequeue: true
            )
            if let event { NSApp.sendEvent(event) }
        }
    }

    static func screenPoint(_ point: NSPoint) throws -> CGPoint {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        return CGPoint(x: point.x, y: screen.frame.height - point.y)
    }
}

struct MouseDrag: Sendable {
    let from: CGPoint
    let to: CGPoint

    func start() {
        Thread.detachNewThread { run() }
    }

    private func run() {
        post(.mouseMoved, at: from)
        Thread.sleep(forTimeInterval: 0.1)
        post(.leftMouseDown, at: from)
        Thread.sleep(forTimeInterval: 0.1)
        let steps = 25
        for step in 1...steps {
            let progress = CGFloat(step) / CGFloat(steps)
            post(.leftMouseDragged, at: CGPoint(
                x: from.x + (to.x - from.x) * progress,
                y: from.y + (to.y - from.y) * progress
            ))
            Thread.sleep(forTimeInterval: 0.02)
        }
        Thread.sleep(forTimeInterval: 0.3)
        post(.leftMouseUp, at: to)
    }

    private func post(_ type: CGEventType, at point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }
}

struct RightClick: Sendable {
    let at: CGPoint

    func start() {
        Thread.detachNewThread { run() }
    }

    private func run() {
        for type in [CGEventType.mouseMoved, .rightMouseDown, .rightMouseUp] {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .right)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.1)
        }
        Thread.sleep(forTimeInterval: 0.6)
        Keyboard.press(Keyboard.escapeKey)
    }
}

struct Keyboard: Sendable {
    static let returnKey: CGKeyCode = 36
    static let commandKey: CGKeyCode = 55
    static let shiftKey: CGKeyCode = 56
    static let optionKey: CGKeyCode = 58
    static let controlKey: CGKeyCode = 59
    static let escapeKey: CGKeyCode = 53
    static let tabKey: CGKeyCode = 48
    static let wKey: CGKeyCode = 13
    static let tKey: CGKeyCode = 17
    static let dKey: CGKeyCode = 2
    static let sKey: CGKeyCode = 1
    static let qKey: CGKeyCode = 12
    static let fKey: CGKeyCode = 3
    static let lKey: CGKeyCode = 37
    static let oKey: CGKeyCode = 31
    static let rKey: CGKeyCode = 15
    static let gKey: CGKeyCode = 5
    static let zKey: CGKeyCode = 6
    static let nKey: CGKeyCode = 45
    static let oneKey: CGKeyCode = 18
    static let fourKey: CGKeyCode = 21
    static let downArrowKey: CGKeyCode = 125

    static func press(_ key: CGKeyCode, with flags: CGEventFlags = []) {
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: isDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.05)
        }
        if !flags.isEmpty { releaseModifiers() }
    }

    private static func releaseModifiers() {
        for key in [commandKey, shiftKey, optionKey, controlKey] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
        Thread.sleep(forTimeInterval: 0.05)
    }

    static func type(_ text: String) {
        for character in text {
            let units = Array(String(character).utf16)
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: isDown)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.post(tap: .cghidEventTap)
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }
}

struct DoubleClick: Sendable {
    let at: CGPoint

    func start() {
        Thread.detachNewThread { run() }
    }

    private func run() {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: at, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.1)
        for click in 1...2 {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(click))
                event?.post(tap: .cghidEventTap)
                Thread.sleep(forTimeInterval: 0.04)
            }
        }
    }
}

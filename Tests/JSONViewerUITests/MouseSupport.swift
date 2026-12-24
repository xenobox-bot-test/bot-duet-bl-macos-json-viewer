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
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .right)?
                .post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.1)
        }
        Thread.sleep(forTimeInterval: 0.6)
        for isDown in [true, false] {
            CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: isDown)?.post(tap: .cghidEventTap)
        }
    }
}

import AppKit
import CoreGraphics

enum KeyCode {
    static let tab:        CGKeyCode = 48
    static let escape:     CGKeyCode = 53
    static let space:      CGKeyCode = 49
    static let cmd:        CGKeyCode = 55
    static let shift:      CGKeyCode = 56
    static let leftArrow:  CGKeyCode = 123
    static let rightArrow: CGKeyCode = 124
    static let downArrow:  CGKeyCode = 125
    static let upArrow:    CGKeyCode = 126
}

/// Wraps CGEvent synthesis for mouse + keyboard.
/// Uses `.hidSystemState` — `.combinedSessionState` leaks ghost modifiers into
/// the macOS app switcher, which breaks Cmd+Tab badly.
final class EventSynth {
    private let source: CGEventSource?
    private(set) var currentPos: CGPoint

    init() {
        self.source = CGEventSource(stateID: .hidSystemState)
        // Read the real cursor location at startup so the first synthesized move
        // doesn't yank the pointer across the screen.
        if let p = CGEvent(source: nil)?.location {
            self.currentPos = p
        } else {
            let b = CGDisplayBounds(CGMainDisplayID())
            self.currentPos = CGPoint(x: b.midX, y: b.midY)
        }
    }

    // MARK: - Mouse

    /// Move the cursor by (dx, dy). Uses a synthesized mouseMoved event rather
    /// than CGWarpMouseCursorPosition so that hover events fire correctly.
    /// No bounds clamping — CGEvent handles out-of-range positions gracefully,
    /// and clamping to the main display would trap the cursor on multi-monitor
    /// setups where the pointer physically lives on a secondary display.
    func moveCursor(dx: CGFloat, dy: CGFloat) {
        currentPos.x += dx
        currentPos.y += dy

        if let ev = CGEvent(
            mouseEventSource: source,
            mouseType: .mouseMoved,
            mouseCursorPosition: currentPos,
            mouseButton: .left
        ) {
            ev.post(tap: .cghidEventTap)
        }
    }

    func leftMouseDown() {
        postMouse(type: .leftMouseDown, button: .left)
    }

    func leftMouseUp() {
        postMouse(type: .leftMouseUp, button: .left)
    }

    func rightMouseDown() {
        postMouse(type: .rightMouseDown, button: .right)
    }

    func rightMouseUp() {
        postMouse(type: .rightMouseUp, button: .right)
    }

    private func postMouse(type: CGEventType, button: CGMouseButton) {
        if let ev = CGEvent(
            mouseEventSource: source,
            mouseType: type,
            mouseCursorPosition: currentPos,
            mouseButton: button
        ) {
            ev.post(tap: .cghidEventTap)
        }
    }

    func scroll(lines: Int32) {
        if let ev = CGEvent(
            scrollWheelEvent2Source: source,
            units: .line,
            wheelCount: 1,
            wheel1: lines,
            wheel2: 0,
            wheel3: 0
        ) {
            ev.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Keyboard

    func keyDown(_ keyCode: CGKeyCode, mods: CGEventFlags = []) {
        if let ev = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) {
            ev.flags = mods
            ev.post(tap: .cghidEventTap)
        }
    }

    func keyUp(_ keyCode: CGKeyCode, mods: CGEventFlags = []) {
        if let ev = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) {
            ev.flags = mods
            ev.post(tap: .cghidEventTap)
        }
    }

    /// keyDown → 1.5ms gap → keyUp. The gap matters: without it, fast apps
    /// (Chrome, terminals) occasionally swallow the keyUp on Sonoma+.
    func tapKey(_ keyCode: CGKeyCode, mods: CGEventFlags = []) {
        keyDown(keyCode, mods: mods)
        usleep(1500)
        keyUp(keyCode, mods: mods)
    }

    /// Cmd+Tab / Cmd+Shift+Tab via discrete events. A single flagged Tab event
    /// is unreliable for app-switcher on Sonoma+ — the WindowServer needs to
    /// observe Cmd as a distinct keyDown before the Tab arrives.
    func cmdTab(reverse: Bool) {
        keyDown(KeyCode.cmd)
        usleep(1500)
        if reverse {
            keyDown(KeyCode.shift, mods: .maskCommand)
            usleep(1500)
            keyDown(KeyCode.tab, mods: [.maskCommand, .maskShift])
            usleep(1500)
            keyUp(KeyCode.tab, mods: [.maskCommand, .maskShift])
            usleep(1500)
            keyUp(KeyCode.shift, mods: .maskCommand)
            usleep(1500)
        } else {
            keyDown(KeyCode.tab, mods: .maskCommand)
            usleep(1500)
            keyUp(KeyCode.tab, mods: .maskCommand)
            usleep(1500)
        }
        keyUp(KeyCode.cmd)
    }
}

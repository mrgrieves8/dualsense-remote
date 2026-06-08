import AppKit
import CoreGraphics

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
    func moveCursor(dx: CGFloat, dy: CGFloat) {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        var x = currentPos.x + dx
        var y = currentPos.y + dy
        if x < bounds.minX { x = bounds.minX }
        if x > bounds.maxX - 1 { x = bounds.maxX - 1 }
        if y < bounds.minY { y = bounds.minY }
        if y > bounds.maxY - 1 { y = bounds.maxY - 1 }
        currentPos = CGPoint(x: x, y: y)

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
        let cmd: CGKeyCode = 55      // Left Command
        let shift: CGKeyCode = 56    // Left Shift
        let tab: CGKeyCode = 48

        keyDown(cmd)
        usleep(1500)
        if reverse {
            keyDown(shift, mods: .maskCommand)
            usleep(1500)
            keyDown(tab, mods: [.maskCommand, .maskShift])
            usleep(1500)
            keyUp(tab, mods: [.maskCommand, .maskShift])
            usleep(1500)
            keyUp(shift, mods: .maskCommand)
            usleep(1500)
        } else {
            keyDown(tab, mods: .maskCommand)
            usleep(1500)
            keyUp(tab, mods: .maskCommand)
            usleep(1500)
        }
        keyUp(cmd)
    }
}

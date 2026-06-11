import AppKit
import CoreGraphics

enum KeyCode {
    static let tab:        CGKeyCode = 48
    static let escape:     CGKeyCode = 53
    static let space:      CGKeyCode = 49
    static let cmd:        CGKeyCode = 55
    static let shift:      CGKeyCode = 56
    static let slash:      CGKeyCode = 44
    static let c:          CGKeyCode = 8
    static let v:          CGKeyCode = 9
    static let backspace:  CGKeyCode = 51
    static let enter:      CGKeyCode = 36
    static let f4:         CGKeyCode = 118
    static let option:     CGKeyCode = 58
    static let fn:         CGKeyCode = 63
    static let leftArrow:  CGKeyCode = 123
    static let rightArrow: CGKeyCode = 124
    static let downArrow:  CGKeyCode = 125
    static let upArrow:    CGKeyCode = 126
}

/// Wraps CGEvent synthesis for mouse + keyboard.
/// Uses `.hidSystemState` so real and synthesised modifier state is shared —
/// `.combinedSessionState` leaks ghost modifiers into the app switcher.
final class EventSynth {
    private let source: CGEventSource?
    private(set) var currentPos: CGPoint

    /// Tracks which modifier keys are currently held via holdMod/releaseMod.
    /// Every outgoing event merges these flags so combos (L2+R1 = Cmd+click)
    /// work without any special-casing at the call site.
    private var heldMods: CGEventFlags = []

    init() {
        self.source = CGEventSource(stateID: .hidSystemState)
        if let p = CGEvent(source: nil)?.location {
            self.currentPos = p
        } else {
            let b = CGDisplayBounds(CGMainDisplayID())
            self.currentPos = CGPoint(x: b.midX, y: b.midY)
        }
    }

    // MARK: - Modifier hold/release

    func holdMod(_ mod: CGEventFlags, key: CGKeyCode) {
        heldMods.insert(mod)
        if let ev = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true) {
            ev.flags = heldMods
            ev.post(tap: .cghidEventTap)
        }
    }

    func releaseMod(_ mod: CGEventFlags, key: CGKeyCode) {
        heldMods.remove(mod)
        if let ev = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) {
            ev.flags = heldMods
            ev.post(tap: .cghidEventTap)
        }
    }

    func releaseAllMods() {
        if heldMods.contains(.maskCommand) { releaseMod(.maskCommand, key: KeyCode.cmd) }
        if heldMods.contains(.maskShift)   { releaseMod(.maskShift,   key: KeyCode.shift) }
        heldMods = []
    }

    // MARK: - Mouse

    func moveCursor(dx: CGFloat, dy: CGFloat) {
        currentPos.x += dx
        currentPos.y += dy
        let bounds = CGDisplayBounds(CGMainDisplayID())
        currentPos.x = max(bounds.minX, min(bounds.maxX - 1, currentPos.x))
        currentPos.y = max(bounds.minY, min(bounds.maxY - 1, currentPos.y))
        if let ev = CGEvent(
            mouseEventSource: source,
            mouseType: .mouseMoved,
            mouseCursorPosition: currentPos,
            mouseButton: .left
        ) {
            ev.flags = heldMods
            ev.post(tap: .cghidEventTap)
        }
    }

    func leftMouseDown(clickState: Int64 = 1) {
        if let ev = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: currentPos, mouseButton: .left) {
            ev.setIntegerValueField(.mouseEventClickState, value: clickState)
            ev.flags = heldMods
            ev.post(tap: .cghidEventTap)
        }
    }
    func leftMouseUp()    { postMouse(type: .leftMouseUp,    button: .left) }
    func rightMouseDown() { postMouse(type: .rightMouseDown, button: .right) }
    func rightMouseUp()   { postMouse(type: .rightMouseUp,   button: .right) }

    private func postMouse(type: CGEventType, button: CGMouseButton) {
        if let ev = CGEvent(
            mouseEventSource: source,
            mouseType: type,
            mouseCursorPosition: currentPos,
            mouseButton: button
        ) {
            ev.flags = heldMods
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

    func scrollPixels(_ pixels: Int32) {
        if let ev = CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 1,
            wheel1: pixels,
            wheel2: 0,
            wheel3: 0
        ) {
            ev.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Keyboard

    func keyDown(_ keyCode: CGKeyCode, mods: CGEventFlags = []) {
        if let ev = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) {
            ev.flags = mods.union(heldMods)
            ev.post(tap: .cghidEventTap)
        }
    }

    /// Sends a keyDown with the OS auto-repeat flag set — tells apps the key
    /// is being physically held, not just tapped.
    func keyRepeat(_ keyCode: CGKeyCode) {
        if let ev = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) {
            ev.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
            ev.flags = heldMods
            ev.post(tap: .cghidEventTap)
        }
    }

    func keyUp(_ keyCode: CGKeyCode, mods: CGEventFlags = []) {
        if let ev = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) {
            ev.flags = mods.union(heldMods)
            ev.post(tap: .cghidEventTap)
        }
    }

    /// keyDown → 1.5ms → keyUp, merging any held modifiers.
    func tapKey(_ keyCode: CGKeyCode, mods: CGEventFlags = []) {
        keyDown(keyCode, mods: mods)
        usleep(1500)
        keyUp(keyCode, mods: mods)
    }

    /// Types each character in `text` via Unicode injection, ~10ms per character.
    func typeText(_ text: String) {
        for scalar in text.unicodeScalars {
            var c = UniChar(scalar.value & 0xFFFF)
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
                down.post(tap: .cghidEventTap)
            }
            usleep(1500)
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
                up.post(tap: .cghidEventTap)
            }
            usleep(8000)
        }
    }
}

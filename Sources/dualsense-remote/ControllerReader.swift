import AppKit
import Foundation
import GameController

final class ControllerReader {
    private let synth: EventSynth

    private weak var controller: GCController?
    private var timer: DispatchSourceTimer?
    private let synthQueue = DispatchQueue(label: "com.amitellenbogen.dualsense-remote.synth")

    // Analog axes (polled each tick)
    private var rsX: Float = 0
    private var rsY: Float = 0
    private var lsX: Float = 0
    private var lsY: Float = 0
    private var l2Value: Float = 0
    private var r2Value: Float = 0

    // Held-button state
    private var leftMouseHeld      = false   // R1
    private var r1LastReleaseTime: TimeInterval = 0
    private var r1ClickCount:       Int64 = 0
    private let r1DoubleTapWindow:  TimeInterval = 0.350
    private var rightMouseHeld = false   // L1
    private var cmdHeld        = false   // L2
    private var shiftHeld      = false   // R2
    private var optionHeld     = false   // Dpad right
    private var spaceHeld      = false   // X
    private var spaceRepeatAt: TimeInterval = 0
    private let spaceInitialDelay:  TimeInterval = 0.400
    private let spaceRepeatInterval: TimeInterval = 0.033

    private var backspaceHeld      = false   // Dpad left
    private var backspaceRepeatAt: TimeInterval = 0
    private let backspaceInitialDelay:  TimeInterval = 0.250
    private let backspaceRepeatInterval: TimeInterval = 0.040

    // Edge detection for tap buttons (polled)
    private var prevCircle   = false
    private var prevSquare   = false
    private var prevTriangle = false
    private var prevL3       = false
    private var prevR3       = false
    private var prevDpadUp   = false
    private var prevShare    = false
    private var prevStart    = false
    private var prevPS       = false

    // Scroll mode (dpad down held)
    private var dpadDownHeld = false

    // Arrow-key state machine (left stick)
    private enum ArrowKey { case up, down, left, right }
    private enum ArrowState {
        case none
        case pressed(ArrowKey, at: TimeInterval)
        case repeating(ArrowKey, nextAt: TimeInterval)
    }
    private var lsArrowState: ArrowState = .none

    // Tuning
    private let mouseDeadzone:     Float        = 0.12
    private let mouseExponent:     Float        = 1.6
    private let maxPxPerSecond:    Float        = 1400
    private let tickHz:            Double       = 60
    private let triggerOn:         Float        = 0.55
    private let triggerOff:        Float        = 0.40
    private let arrowDeadzone:     Float        = 0.5
    private let arrowInitialDelay: TimeInterval = 0.120
    private let arrowRepeat:       TimeInterval = 0.040

    private let scrollDeadzone:       Float = 0.12
    private let scrollExponent:       Float = 1.6
    private let maxScrollPxPerSecond: Float = 800

    init(synth: EventSynth) {
        self.synth = synth
    }

    func start() {
        GCController.shouldMonitorBackgroundEvents = true
        GCController.startWirelessControllerDiscovery(completionHandler: {})

        NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main
        ) { [weak self] note in
            guard let gc = note.object as? GCController else { return }
            self?.bind(gc)
        }
        NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main
        ) { [weak self] note in
            guard let gc = note.object as? GCController else { return }
            self?.unbind(gc)
        }

        for gc in GCController.controllers() { bind(gc) }
    }

    // MARK: - Bind / Unbind

    private func bind(_ gc: GCController) {
        if controller === gc { return }
        print("[dualsense-remote] Controller connected: \(gc.vendorName ?? "unknown")")
        guard gc.extendedGamepad != nil else {
            print("[dualsense-remote] Controller has no extendedGamepad profile; ignoring.")
            return
        }
        controller = gc
        startTimer()
    }

    private func unbind(_ gc: GCController) {
        guard controller === gc else { return }
        print("[dualsense-remote] Controller disconnected.")
        timer?.cancel(); timer = nil
        releaseAll()
        controller = nil
    }

    private func releaseAll() {
        if leftMouseHeld  { synth.leftMouseUp();  leftMouseHeld  = false }
        if rightMouseHeld { synth.rightMouseUp(); rightMouseHeld = false }
        if cmdHeld        { synth.releaseMod(.maskCommand,  key: KeyCode.cmd);    cmdHeld    = false }
        if shiftHeld      { synth.releaseMod(.maskShift,    key: KeyCode.shift);  shiftHeld  = false }
        if optionHeld     { synth.releaseMod(.maskAlternate, key: KeyCode.option); optionHeld = false }
        if spaceHeld      { synth.keyUp(KeyCode.space); spaceHeld = false }
    }

    // MARK: - Timer

    private func startTimer() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        let ns = DispatchTimeInterval.nanoseconds(Int(1_000_000_000.0 / tickHz))
        t.schedule(deadline: .now() + ns, repeating: ns)
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    // MARK: - Tick (polls all input each frame)

    private func tick() {
        guard let gp = controller?.extendedGamepad else { return }

        // Sample axes
        rsX = gp.rightThumbstick.xAxis.value
        rsY = gp.rightThumbstick.yAxis.value
        lsX = gp.leftThumbstick.xAxis.value
        lsY = gp.leftThumbstick.yAxis.value
        l2Value = gp.leftTrigger.value
        r2Value = gp.rightTrigger.value
        let now = Date().timeIntervalSinceReferenceDate

        // Dpad ↑ → F4
        let dpadUpNow = gp.dpad.up.isPressed
        if dpadUpNow && !prevDpadUp {
            synthQueue.async { [weak self] in self?.synth.tapKey(KeyCode.f4) }
        }
        prevDpadUp = dpadUpNow

        // Dpad ↓ → hold for scroll mode
        dpadDownHeld = gp.dpad.down.isPressed

        // Dpad ← → Backspace (hold to repeat)
        let dpadLeftNow = gp.dpad.left.isPressed
        if !backspaceHeld && dpadLeftNow {
            backspaceHeld = true
            backspaceRepeatAt = now + backspaceInitialDelay
            synthQueue.async { [weak self] in self?.synth.tapKey(KeyCode.backspace) }
        } else if backspaceHeld && dpadLeftNow && now >= backspaceRepeatAt {
            backspaceRepeatAt = now + backspaceRepeatInterval
            synthQueue.async { [weak self] in self?.synth.tapKey(KeyCode.backspace) }
        } else if backspaceHeld && !dpadLeftNow {
            backspaceHeld = false
        }

        // Dpad → → Option modifier (hold)
        let dpadRightNow = gp.dpad.right.isPressed
        if !optionHeld && dpadRightNow {
            optionHeld = true
            synth.holdMod(.maskAlternate, key: KeyCode.option)
        } else if optionHeld && !dpadRightNow {
            optionHeld = false
            synth.releaseMod(.maskAlternate, key: KeyCode.option)
        }

        // R1 → left mouse (hold); multi-tap → double/triple-click
        if !leftMouseHeld && gp.rightShoulder.isPressed {
            leftMouseHeld = true
            if now - r1LastReleaseTime < r1DoubleTapWindow {
                r1ClickCount = min(r1ClickCount + 1, 3)
            } else {
                r1ClickCount = 1
            }
            synth.leftMouseDown(clickState: r1ClickCount)
        } else if leftMouseHeld && !gp.rightShoulder.isPressed {
            leftMouseHeld = false
            r1LastReleaseTime = now
            synth.leftMouseUp()
        }

        // L1 → right mouse (hold)
        if !rightMouseHeld && gp.leftShoulder.isPressed {
            rightMouseHeld = true
            synth.rightMouseDown()
        } else if rightMouseHeld && !gp.leftShoulder.isPressed {
            rightMouseHeld = false
            synth.rightMouseUp()
        }

        // L2 → Cmd modifier (hold, with hysteresis)
        if !cmdHeld && l2Value > triggerOn {
            cmdHeld = true
            synth.holdMod(.maskCommand, key: KeyCode.cmd)
        } else if cmdHeld && l2Value < triggerOff {
            cmdHeld = false
            synth.releaseMod(.maskCommand, key: KeyCode.cmd)
        }

        // R2 → Shift modifier (hold, with hysteresis)
        if !shiftHeld && r2Value > triggerOn {
            shiftHeld = true
            synth.holdMod(.maskShift, key: KeyCode.shift)
        } else if shiftHeld && r2Value < triggerOff {
            shiftHeld = false
            synth.releaseMod(.maskShift, key: KeyCode.shift)
        }

        // X → spacebar with auto-repeat so Claude Code detects hold
        if !spaceHeld && gp.buttonA.isPressed {
            spaceHeld = true
            spaceRepeatAt = now + spaceInitialDelay
            synth.keyDown(KeyCode.space)
        } else if spaceHeld && gp.buttonA.isPressed && now >= spaceRepeatAt {
            spaceRepeatAt = now + spaceRepeatInterval
            synth.keyRepeat(KeyCode.space)
        } else if spaceHeld && !gp.buttonA.isPressed {
            spaceHeld = false
            synth.keyUp(KeyCode.space)
        }

        // Circle → Escape (tap on press edge)
        let circleNow = gp.buttonB.isPressed
        if circleNow && !prevCircle {
            synthQueue.async { [weak self] in self?.synth.tapKey(KeyCode.escape) }
        }
        prevCircle = circleNow

        // Square → Tab (tap on press edge)
        let squareNow = gp.buttonX.isPressed
        if squareNow && !prevSquare {
            synthQueue.async { [weak self] in self?.synth.tapKey(KeyCode.tab) }
        }
        prevSquare = squareNow

        // Triangle → Enter
        let triNow = gp.buttonY.isPressed
        if triNow && !prevTriangle {
            synthQueue.async { [weak self] in self?.synth.tapKey(KeyCode.enter) }
        }
        prevTriangle = triNow

        // Share (Create) → / (slash, to start Claude slash commands)
        let shareNow = gp.buttonOptions?.isPressed ?? false
        if shareNow && !prevShare {
            synthQueue.async { [weak self] in self?.synth.tapKey(KeyCode.slash) }
        }
        prevShare = shareNow

        // Start (Options ☰) → dictation (Fn double-tap)
        let startNow = gp.buttonMenu.isPressed
        if startNow && !prevStart {
            synthQueue.async { [weak self] in
                self?.synth.tapKey(KeyCode.fn)
                usleep(80_000)
                self?.synth.tapKey(KeyCode.fn)
            }
        }
        prevStart = startNow

        // L3 (left stick click) → Cmd+C
        let l3Now = gp.leftThumbstickButton?.isPressed ?? false
        if l3Now && !prevL3 {
            synthQueue.async { [weak self] in self?.synth.tapKey(KeyCode.c, mods: .maskCommand) }
        }
        prevL3 = l3Now

        // R3 (right stick click) → Cmd+V
        let r3Now = gp.rightThumbstickButton?.isPressed ?? false
        if r3Now && !prevR3 {
            synthQueue.async { [weak self] in self?.synth.tapKey(KeyCode.v, mods: .maskCommand) }
        }
        prevR3 = r3Now

        // PS button → type "Claude"
        let psNow = gp.buttonHome?.isPressed ?? false
        if psNow && !prevPS {
            print("[dualsense-remote] PS button fired (buttonHome=\(String(describing: gp.buttonHome)))")
            synthQueue.async { [weak self] in self?.synth.typeText("Claude") }
        }
        prevPS = psNow

        tickMouseMove()
        tickLsArrows()
    }

    // MARK: - Mouse movement

    private func tickMouseMove() {
        if dpadDownHeld {
            let py = scrollAccelerated(rsY)
            if py != 0 { synth.scrollPixels(Int32(py)) }
            return
        }
        let dx = accelerated(rsX)
        let dy = -accelerated(rsY)
        if dx == 0 && dy == 0 { return }
        synth.moveCursor(dx: CGFloat(dx), dy: CGFloat(dy))
    }

    private func scrollAccelerated(_ raw: Float) -> Float {
        let absV = abs(raw)
        if absV <= scrollDeadzone { return 0 }
        let norm = (absV - scrollDeadzone) / (1 - scrollDeadzone)
        return (raw < 0 ? -1 : 1) * powf(norm, scrollExponent) * (maxScrollPxPerSecond / Float(tickHz))
    }

    private func accelerated(_ raw: Float) -> Float {
        let absV = abs(raw)
        if absV <= mouseDeadzone { return 0 }
        let norm = (absV - mouseDeadzone) / (1 - mouseDeadzone)
        return (raw < 0 ? -1 : 1) * powf(norm, mouseExponent) * (maxPxPerSecond / Float(tickHz))
    }

    // MARK: - Left stick → arrow keys

    private func tickLsArrows() {
        tickArrows(
            key: currentLsArrow(),
            state: &lsArrowState,
            now: Date().timeIntervalSinceReferenceDate
        )
    }

    private func currentLsArrow() -> ArrowKey? {
        let ax = abs(lsX), ay = abs(lsY)
        if ax < arrowDeadzone && ay < arrowDeadzone { return nil }
        if ay >= ax { return lsY > 0 ? .up : .down }
        return lsX > 0 ? .right : .left
    }

    // MARK: - Arrow state machine

    private func tickArrows(key: ArrowKey?, state: inout ArrowState, now: TimeInterval) {
        switch state {
        case .none:
            guard let k = key else { return }
            tapArrow(k); state = .pressed(k, at: now)

        case .pressed(let held, let at):
            guard let k = key else { state = .none; return }
            if k != held { tapArrow(k); state = .pressed(k, at: now); return }
            if now - at >= arrowInitialDelay {
                tapArrow(k); state = .repeating(k, nextAt: now + arrowRepeat)
            }

        case .repeating(let held, let nextAt):
            guard let k = key else { state = .none; return }
            if k != held { tapArrow(k); state = .pressed(k, at: now); return }
            if now >= nextAt { tapArrow(k); state = .repeating(k, nextAt: now + arrowRepeat) }
        }
    }

    private func tapArrow(_ k: ArrowKey) {
        let code: CGKeyCode
        switch k {
        case .up:    code = KeyCode.upArrow
        case .down:  code = KeyCode.downArrow
        case .left:  code = KeyCode.leftArrow
        case .right: code = KeyCode.rightArrow
        }
        synth.tapKey(code)
    }
}

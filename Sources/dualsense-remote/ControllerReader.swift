import AppKit
import Foundation
import GameController

/// Owns all gamepad state + the 60Hz tick that translates analog values
/// into mouse/keyboard events.
final class ControllerReader {
    private let synth: EventSynth
    private let monitor: AppMonitor
    private let pttGate: PTTGate

    private weak var controller: GCController?
    private var timer: DispatchSourceTimer?

    /// Dedicated serial queue for blocking key-synth calls (cmdTab, tapKey)
    /// fired from button handlers. Keeps the 60Hz main-queue tick free of
    /// usleep-driven jitter while modifier-heavy sequences run.
    /// CGEvent APIs are thread-safe so dispatching off main is fine.
    private let synthQueue = DispatchQueue(label: "com.amitellenbogen.dualsense-remote.synth")

    // Right stick state (sampled in element handler, applied in tick).
    private var rsX: Float = 0
    private var rsY: Float = 0

    // Trigger state.
    private var l2Value: Float = 0
    private var r2Value: Float = 0
    private var leftMouseHeld = false
    private var rightMouseHeld = false

    // Dpad state.
    private var dpadUp = false
    private var dpadDown = false
    private var lastScrollAt: TimeInterval = 0

    // Left stick → arrow key state machine.
    private enum ArrowKey { case up, down, left, right }
    private enum ArrowState {
        case none
        case pressed(ArrowKey, at: TimeInterval)
        case repeating(ArrowKey, nextAt: TimeInterval)
    }
    private var arrowState: ArrowState = .none
    private var lsX: Float = 0
    private var lsY: Float = 0

    // PTT (cross button) — track last edge to avoid duplicate press()/release().
    private var crossPressed = false
    private var micPressed = false

    // Mouse-movement tuning.
    private let mouseDeadzone: Float = 0.12
    private let mouseExponent: Float = 1.6
    private let maxPxPerSecond: Float = 1400
    private let tickHz: Double = 60

    // Trigger hysteresis thresholds.
    private let triggerOnThreshold: Float = 0.55
    private let triggerOffThreshold: Float = 0.40

    // Arrow-key timings.
    private let arrowDeadzone: Float = 0.5
    private let arrowInitialDelay: TimeInterval = 0.120
    private let arrowRepeatInterval: TimeInterval = 0.040

    // Dpad scroll rate-limit.
    private let scrollInterval: TimeInterval = 0.080

    init(synth: EventSynth, monitor: AppMonitor, pttGate: PTTGate) {
        self.synth = synth
        self.monitor = monitor
        self.pttGate = pttGate
    }

    func start() {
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

        // Bind whatever's already connected when we start.
        for gc in GCController.controllers() {
            bind(gc)
        }
    }

    // MARK: - Bind / Unbind

    private func bind(_ gc: GCController) {
        if controller === gc { return }
        print("[dualsense-remote] Controller connected: \(gc.vendorName ?? "unknown")")

        guard let gp = gc.extendedGamepad else {
            print("[dualsense-remote] Controller has no extendedGamepad profile; ignoring.")
            return
        }
        controller = gc

        // Per-element handlers — `extendedGamepad.valueChangedHandler` fires for
        // EVERY element and gives us less context, so we bind individuals.
        gp.rightThumbstick.valueChangedHandler = { [weak self] _, x, y in
            self?.rsX = x
            self?.rsY = y
        }
        gp.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            self?.lsX = x
            self?.lsY = y
        }
        gp.leftTrigger.valueChangedHandler = { [weak self] _, value, _ in
            self?.l2Value = value
        }
        gp.rightTrigger.valueChangedHandler = { [weak self] _, value, _ in
            self?.r2Value = value
        }
        gp.rightShoulder.valueChangedHandler = { [weak self] _, _, pressed in
            guard let self else { return }
            if pressed {
                // Cmd+Opt+Right → next Chrome tab.
                self.synthQueue.async { [weak self] in
                    self?.synth.tapKey(KeyCode.rightArrow, mods: [.maskCommand, .maskAlternate])
                }
            }
        }
        gp.leftShoulder.valueChangedHandler = { [weak self] _, _, pressed in
            guard let self else { return }
            if pressed {
                // Cmd+Opt+Left → prev Chrome tab.
                self.synthQueue.async { [weak self] in
                    self?.synth.tapKey(KeyCode.leftArrow, mods: [.maskCommand, .maskAlternate])
                }
            }
        }
        gp.buttonY.valueChangedHandler = { [weak self] _, _, pressed in
            guard let self else { return }
            if pressed {
                self.synthQueue.async { [weak self] in
                    self?.synth.cmdTab(reverse: false)
                }
            }
        }
        gp.buttonX.valueChangedHandler = { [weak self] _, _, pressed in
            guard let self else { return }
            if pressed {
                self.synthQueue.async { [weak self] in
                    self?.synth.cmdTab(reverse: true)
                }
            }
        }
        gp.buttonB.valueChangedHandler = { [weak self] _, _, pressed in
            guard let self else { return }
            if pressed {
                self.synthQueue.async { [weak self] in
                    self?.synth.tapKey(KeyCode.escape)
                }
            }
        }
        gp.buttonA.valueChangedHandler = { [weak self] _, _, pressed in
            guard let self else { return }
            if pressed && !self.crossPressed {
                self.crossPressed = true
                if self.monitor.isClaudeCodeContext() {
                    self.pttGate.press()
                }
            } else if !pressed && self.crossPressed {
                self.crossPressed = false
                // Always release — never leave a held space behind.
                self.pttGate.release()
            }
        }
        gp.dpad.valueChangedHandler = { [weak self] _, x, y in
            guard let self else { return }
            self.dpadUp = y > 0.5
            self.dpadDown = y < -0.5
            _ = x // left/right are unbound
        }

        // Mic button — best-effort. Some firmwares don't expose it.
        if let mic = gc.physicalInputProfile.buttons["Button Mic"] {
            mic.valueChangedHandler = { [weak self] _, _, pressed in
                guard let self else { return }
                if pressed && !self.micPressed {
                    self.micPressed = true
                    if self.monitor.isClaudeCodeContext() {
                        self.pttGate.press()
                    }
                } else if !pressed && self.micPressed {
                    self.micPressed = false
                    self.pttGate.release()
                }
            }
        } else {
            print("[dualsense-remote] Mic button not exposed by this controller; skipping.")
        }

        startTimer()
    }

    private func unbind(_ gc: GCController) {
        guard controller === gc else { return }
        print("[dualsense-remote] Controller disconnected.")
        timer?.cancel()
        timer = nil
        pttGate.forceRelease()
        if leftMouseHeld {
            synth.leftMouseUp()
            leftMouseHeld = false
        }
        if rightMouseHeld {
            synth.rightMouseUp()
            rightMouseHeld = false
        }
        controller = nil
    }

    // MARK: - Tick

    private func startTimer() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        let interval = DispatchTimeInterval.nanoseconds(Int(1_000_000_000.0 / tickHz))
        t.schedule(deadline: .now() + interval, repeating: interval)
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    private func tick() {
        tickMouseMove()
        tickTriggers()
        tickDpadScroll()
        tickArrowKeys()
    }

    // MARK: - Mouse move

    private func tickMouseMove() {
        let dx = accelerated(rsX)
        // GameController Y is +up; CGEvent Y is +down. Invert.
        let dy = -accelerated(rsY)
        if dx == 0 && dy == 0 { return }
        synth.moveCursor(dx: CGFloat(dx), dy: CGFloat(dy))
    }

    /// delta = sign(v) * ((|v| - deadzone) / (1 - deadzone))^exponent
    ///         * (maxPxPerSec / tickHz)
    private func accelerated(_ raw: Float) -> Float {
        let absV = abs(raw)
        if absV <= mouseDeadzone { return 0 }
        let normalized = (absV - mouseDeadzone) / (1 - mouseDeadzone)
        let curved = powf(normalized, mouseExponent)
        let pxPerTick = maxPxPerSecond / Float(tickHz)
        return (raw < 0 ? -1 : 1) * curved * pxPerTick
    }

    // MARK: - Triggers (with hysteresis)

    private func tickTriggers() {
        // R2 → left click.
        if !leftMouseHeld && r2Value > triggerOnThreshold {
            leftMouseHeld = true
            synth.leftMouseDown()
        } else if leftMouseHeld && r2Value < triggerOffThreshold {
            leftMouseHeld = false
            synth.leftMouseUp()
        }
        // L2 → right click.
        if !rightMouseHeld && l2Value > triggerOnThreshold {
            rightMouseHeld = true
            synth.rightMouseDown()
        } else if rightMouseHeld && l2Value < triggerOffThreshold {
            rightMouseHeld = false
            synth.rightMouseUp()
        }
    }

    // MARK: - Dpad scroll

    private func tickDpadScroll() {
        if !dpadUp && !dpadDown { return }
        let now = Date().timeIntervalSinceReferenceDate
        if now - lastScrollAt < scrollInterval { return }
        lastScrollAt = now
        synth.scroll(lines: dpadUp ? 3 : -3)
    }

    // MARK: - Arrow keys state machine

    private func tickArrowKeys() {
        let key = currentArrowKey()
        let now = Date().timeIntervalSinceReferenceDate

        switch arrowState {
        case .none:
            guard let k = key else { return }
            tapArrow(k)
            arrowState = .pressed(k, at: now)

        case .pressed(let held, let at):
            guard let k = key else {
                arrowState = .none
                return
            }
            if k != held {
                tapArrow(k)
                arrowState = .pressed(k, at: now)
                return
            }
            if now - at >= arrowInitialDelay {
                tapArrow(k)
                arrowState = .repeating(k, nextAt: now + arrowRepeatInterval)
            }

        case .repeating(let held, let nextAt):
            guard let k = key else {
                arrowState = .none
                return
            }
            if k != held {
                tapArrow(k)
                arrowState = .pressed(k, at: now)
                return
            }
            if now >= nextAt {
                tapArrow(k)
                arrowState = .repeating(k, nextAt: now + arrowRepeatInterval)
            }
        }
    }

    private func currentArrowKey() -> ArrowKey? {
        // Prefer whichever axis is deflected further.
        let ax = abs(lsX)
        let ay = abs(lsY)
        if ax < arrowDeadzone && ay < arrowDeadzone { return nil }
        if ay >= ax {
            return lsY > 0 ? .up : .down
        } else {
            return lsX > 0 ? .right : .left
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

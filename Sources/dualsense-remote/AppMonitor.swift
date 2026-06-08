import AppKit
import Foundation

/// Tracks whether spacebar is currently held for push-to-talk and ensures
/// keyDown / keyUp are always balanced — even when focus changes mid-press.
/// Uses a reference count so multiple concurrent PTT sources (cross + mic)
/// can't shadow each other: releasing one source while the other is still
/// physically held keeps the spacebar down.
final class PTTGate {
    private var pressCount = 0
    private let synth: EventSynth

    init(synth: EventSynth) {
        self.synth = synth
    }

    func press() {
        pressCount += 1
        if pressCount == 1 {
            synth.keyDown(KeyCode.space)
        }
    }

    func release() {
        guard pressCount > 0 else { return }
        pressCount -= 1
        if pressCount == 0 {
            synth.keyUp(KeyCode.space)
        }
    }

    /// Used when focus leaves the terminal mid-press — guarantees we don't
    /// leave a dangling spacebar held down in the next app.
    func forceRelease() {
        if pressCount > 0 {
            pressCount = 0
            synth.keyUp(KeyCode.space)
        }
    }
}

/// Watches frontmost app and decides whether PTT is allowed.
final class AppMonitor {
    private let pttGate: PTTGate
    private(set) var frontmostBundleID: String?
    private let allowlist: Set<String>

    private static let builtinAllowlist: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "co.zeit.hyper",
        "io.alacritty",
    ]

    init(pttGate: PTTGate) {
        self.pttGate = pttGate

        var merged = AppMonitor.builtinAllowlist
        let overridePath = ("~/.config/dualsense-remote/ptt-allowlist.txt" as NSString)
            .expandingTildeInPath
        if let text = try? String(contentsOfFile: overridePath, encoding: .utf8) {
            for rawLine in text.split(separator: "\n") {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix("#") { continue }
                merged.insert(line)
            }
        }
        self.allowlist = merged

        self.frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let newBundle = app?.bundleIdentifier
            let wasAllowed = self.isAllowed(self.frontmostBundleID)
            self.frontmostBundleID = newBundle
            let nowAllowed = self.isAllowed(newBundle)
            // If we're leaving an allowed terminal, drop any held PTT spacebar.
            if wasAllowed && !nowAllowed {
                self.pttGate.forceRelease()
            }
        }
    }

    private func isAllowed(_ bundle: String?) -> Bool {
        guard let bundle else { return false }
        return allowlist.contains(bundle)
    }

    func isClaudeCodeContext() -> Bool {
        return isAllowed(frontmostBundleID)
    }
}

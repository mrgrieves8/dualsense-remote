import AppKit
import GameController
import Foundation

// Disable stdout buffering so log lines appear in the file immediately
// rather than being held in the C stdio block buffer until it fills (4KB).
setbuf(stdout, nil)

// MARK: - --probe mode

if CommandLine.arguments.contains("--probe") {
    GCController.startWirelessControllerDiscovery(completionHandler: {})

    let deadline = Date().addingTimeInterval(3.0)
    _ = NotificationCenter.default.addObserver(
        forName: .GCControllerDidConnect, object: nil, queue: .main
    ) { note in
        if let gc = note.object as? GCController {
            print(gc.vendorName ?? "unknown")
            exit(0)
        }
    }

    // Check if anything is already attached.
    if let gc = GCController.controllers().first {
        print(gc.vendorName ?? "unknown")
        exit(0)
    }

    // Spin RunLoop until deadline or a controller shows up.
    while Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    fputs("[dualsense-remote] No controller detected within 3s.\n", stderr)
    exit(1)
}

// MARK: - Normal startup

// Accessibility is required for CGEvent synthesis but AXIsProcessTrustedWithOptions
// is unreliable for ad-hoc signed LaunchAgent daemons on macOS 26+.
// Grant manually: System Settings → Privacy & Security → Accessibility → /usr/local/bin/dualsense-remote
// Verify it works by moving the right stick and watching the cursor.

// Initialise NSApplication properly so GCController delivers input callbacks
// in the background. Bare RunLoop.main.run() skips AppKit event processing
// which the GameController framework depends on for HID report dispatch.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)  // no Dock icon, no menu bar

let synth = EventSynth()
let reader = ControllerReader(synth: synth)
reader.start()

_ = synth; _ = reader

DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
    if GCController.controllers().isEmpty {
        fputs("[dualsense-remote] No controller detected after 5s. Check Input Monitoring permission.\n", stderr)
    }
}

let isAccessible = AXIsProcessTrustedWithOptions(nil as CFDictionary?)
if isAccessible {
    fputs("[dualsense-remote] Accessibility: GRANTED — event synthesis active.\n", stderr)
} else {
    fputs("[dualsense-remote] Accessibility: NOT GRANTED — events will be no-ops.\n", stderr)
    fputs("  System Settings → Privacy & Security → Accessibility → add DualSense Remote\n", stderr)
    fputs("  Then: launchctl kickstart -k gui/\(getuid())/com.amitellenbogen.dualsense-remote\n", stderr)
}

print("[dualsense-remote] Running. Ctrl-C to stop.")
app.run()

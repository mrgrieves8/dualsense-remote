import AppKit
import ApplicationServices
import GameController
import Foundation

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

let options = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true]
let trusted = AXIsProcessTrustedWithOptions(options as CFDictionary)
if !trusted {
    fputs("""
    [dualsense-remote] Accessibility NOT granted.
      System Settings → Privacy & Security → Accessibility
      Add and enable: /usr/local/bin/dualsense-remote
      Then: launchctl kickstart -k gui/$(id -u)/com.amitellenbogen.dualsense-remote\n
    """, stderr)
    fputs("[dualsense-remote] Running without Accessibility — all event synthesis will be a no-op until permission is granted and the service is restarted.\n", stderr)
}

let synth = EventSynth()
let pttGate = PTTGate(synth: synth)
let monitor = AppMonitor(pttGate: pttGate)
let reader = ControllerReader(synth: synth, monitor: monitor, pttGate: pttGate)
reader.start()

// Keep strong references alive for the lifetime of the process.
_ = synth
_ = pttGate
_ = monitor
_ = reader

DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
    if GCController.controllers().isEmpty {
        fputs("[dualsense-remote] No controller detected after 5s. Check Input Monitoring permission.\n", stderr)
    }
}

print("[dualsense-remote] Running. Ctrl-C to stop.")
RunLoop.main.run()

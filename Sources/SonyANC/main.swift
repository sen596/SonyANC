import Cocoa

// Enforce single running instance so multiple launches do not collide over exclusive Bluetooth RFCOMM access.
let bundleID = Bundle.main.bundleIdentifier ?? "com.sonyanc.macOS"
let currentPID = ProcessInfo.processInfo.processIdentifier
let otherInstances = NSRunningApplication
    .runningApplications(withBundleIdentifier: bundleID)
    .filter { $0.processIdentifier != currentPID }

for runningApp in otherInstances {
    runningApp.terminate()
}

if !otherInstances.isEmpty {
    let gracefulDeadline = Date().addingTimeInterval(0.8)
    while Date() < gracefulDeadline && otherInstances.contains(where: { !$0.isTerminated }) {
        Thread.sleep(forTimeInterval: 0.05)
    }

    // Fallback if an older instance was blocked inside a modal NSAlert loop and ignored `terminate()`.
    let stubbornInstances = otherInstances.filter { !$0.isTerminated }
    for runningApp in stubbornInstances {
        runningApp.forceTerminate()
    }
    if !stubbornInstances.isEmpty {
        let forceDeadline = Date().addingTimeInterval(0.3)
        while Date() < forceDeadline && stubbornInstances.contains(where: { !$0.isTerminated }) {
            Thread.sleep(forTimeInterval: 0.05)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()

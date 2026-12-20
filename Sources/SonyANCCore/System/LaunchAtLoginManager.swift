import Foundation
import ServiceManagement

/// Manages macOS Launch at Login registration using `SMAppService` on macOS 13+ with a safe macOS 12 fallback.
public struct LaunchAtLoginManager {
    private static func legacyItemMatchesCurrentBundle(_ rawOutput: String) -> Bool {
        let currentPath = Bundle.main.bundlePath
        let items = rawOutput
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return items.contains { $0 == currentPath }
    }

    /// Checks or updates whether the application is registered to launch at login.
    public static var isEnabled: Bool {
        get {
            if #available(macOS 13.0, *) {
                return SMAppService.mainApp.status == .enabled
            } else {
                let checkScript = "tell application \"System Events\" to get path of every login item"
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", checkScript]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice

                do {
                    try process.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    if process.terminationStatus == 0,
                       let output = String(data: data, encoding: .utf8) {
                        return legacyItemMatchesCurrentBundle(output)
                    }
                } catch {
                    TelemetryLogger.shared.log(
                        "Failed to query legacy login items: \(error.localizedDescription)",
                        category: "LaunchAtLogin"
                    )
                }
                return false
            }
        }
        set {
            _ = setEnabled(newValue)
        }
    }

    /// Updates Launch at Login registration and returns a user-facing error message on failure, or `nil` on success.
    @discardableResult
    public static func setEnabled(_ enabled: Bool) -> String? {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                return nil
            } catch {
                let message = "SMAppService registration failed: \(error.localizedDescription)"
                TelemetryLogger.shared.log(message, category: "LaunchAtLogin")
                return "Could not update Launch at Login. Make sure SonyANC.app is installed in your Applications folder and try again.\n\n(\(error.localizedDescription))"
            }
        } else {
            // Pass the bundle path via argv instead of interpolating it into AppleScript source.
            let script = enabled
                ? """
                  on run argv
                      set targetPath to item 1 of argv
                      tell application "System Events"
                          if not (exists (first login item whose path is targetPath)) then
                              make new login item at end with properties {path:targetPath, hidden:false}
                          end if
                      end tell
                  end run
                  """
                : """
                  on run argv
                      set targetPath to item 1 of argv
                      tell application "System Events"
                          delete (every login item whose path is targetPath)
                      end tell
                  end run
                  """
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script, Bundle.main.bundlePath]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice

            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    TelemetryLogger.shared.log(
                        "Legacy login item update exited with status \(process.terminationStatus)",
                        category: "LaunchAtLogin"
                    )
                    return "Could not update Login Items. Check System Preferences → Security & Privacy → Automation for permission."
                }
                return nil
            } catch {
                TelemetryLogger.shared.log(
                    "Legacy login item update failed: \(error.localizedDescription)",
                    category: "LaunchAtLogin"
                )
                return "Could not update Login Items: \(error.localizedDescription)"
            }
        }
    }
}

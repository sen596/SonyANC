import Darwin
import Foundation
import os.log

/// Thread-safe unified and file-backed telemetry logger with automatic log rotation and owner-only permissions.
public final class TelemetryLogger {
    public static let shared = TelemetryLogger()

    private static let maxLogBytes: UInt64 = 2 * 1024 * 1024 // 2 MB

    private let queue = DispatchQueue(label: "com.sonyanc.telemetry", qos: .utility)
    private let osLogger = Logger(subsystem: "com.sonyanc.macOS", category: "Telemetry")
    // Strictly confined to `queue` because `ISO8601DateFormatter` is not guaranteed thread-safe.
    private let dateFormatter: ISO8601DateFormatter

    private init() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.dateFormatter = formatter
    }

    public func log(_ message: String, category: String = "General") {
        let now = Date()
        queue.async { [weak self] in
            guard let self = self else { return }
            let timestamp = self.dateFormatter.string(from: now)
            let formattedLine = "[\(timestamp)] [\(category)] \(message)\n"

            // Do not mark `privacy: .public` so macOS Unified Logging redacts dynamic runtime strings by default.
            self.osLogger.info("\(formattedLine)")
            self.appendLine(formattedLine)
        }
    }

    private func appendLine(_ line: String) {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return
        }
        let dir = appSupport.appendingPathComponent("SonyANC", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } else {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }

        let logFile = dir.appendingPathComponent("telemetry.log")
        rotateIfNeeded(at: logFile)

        guard let data = line.data(using: .utf8), !data.isEmpty else { return }

        // Create/open with owner-only mode (0600) atomically and refuse to follow symlinks.
        let fd = Darwin.open(logFile.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }

        // Tighten mode if a pre-existing file had broader permissions.
        _ = Darwin.fchmod(fd, S_IRUSR | S_IWUSR)

        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < rawBuf.count {
                let res = Darwin.write(fd, base.advanced(by: written), rawBuf.count - written)
                if res <= 0 {
                    break
                }
                written += res
            }
        }
    }

    private func rotateIfNeeded(at logFile: URL) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logFile.path),
              let fileSize = attrs[.size] as? UInt64,
              fileSize >= Self.maxLogBytes else {
            return
        }

        let rotatedFile = logFile.deletingLastPathComponent().appendingPathComponent("telemetry.log.1")
        try? FileManager.default.removeItem(at: rotatedFile)
        try? FileManager.default.moveItem(at: logFile, to: rotatedFile)
        _ = Darwin.chmod(rotatedFile.path, S_IRUSR | S_IWUSR)
    }
}

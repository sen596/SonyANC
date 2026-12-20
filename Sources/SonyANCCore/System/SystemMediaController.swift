import Foundation

/// Abstraction over macOS system media playback control for deterministic unit testing.
public protocol MediaPlaybackControlling: AnyObject {
    func pause()
    func play()
}

/// Manages cross-application macOS media playback control (Safari, Chrome, Brave, Music, etc.)
/// directly via Apple's private `MediaRemote.framework`.
public final class SystemMediaController: MediaPlaybackControlling {
    public static let shared = SystemMediaController()

    private typealias MRMediaRemoteSendCommandFunc = @convention(c) (UInt32, UnsafeMutableRawPointer?) -> Bool

    // Initialized once in `init()` so singleton creation via `static let shared` is thread-safe.
    private let sendCommand: MRMediaRemoteSendCommandFunc?

    private init() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW) else {
            TelemetryLogger.shared.log("Failed to open MediaRemote.framework.", category: "MediaPlayback")
            self.sendCommand = nil
            return
        }
        guard let sym = dlsym(handle, "MRMediaRemoteSendCommand") else {
            TelemetryLogger.shared.log("Symbol MRMediaRemoteSendCommand not resolved.", category: "MediaPlayback")
            self.sendCommand = nil
            return
        }
        self.sendCommand = unsafeBitCast(sym, to: MRMediaRemoteSendCommandFunc.self)
    }

    /// Pauses active media playback across macOS.
    public func pause() {
        guard let send = sendCommand else { return }
        let success = send(1, nil) // 1 = MRMediaRemoteCommand.pause
        TelemetryLogger.shared.log("MediaRemote PAUSE dispatched (success=\(success))", category: "MediaPlayback")
    }

    /// Resumes active media playback across macOS.
    public func play() {
        guard let send = sendCommand else { return }
        let success = send(0, nil) // 0 = MRMediaRemoteCommand.play
        TelemetryLogger.shared.log("MediaRemote PLAY dispatched (success=\(success))", category: "MediaPlayback")
    }
}
